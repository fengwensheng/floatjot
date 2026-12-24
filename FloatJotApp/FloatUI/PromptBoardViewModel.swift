import Foundation
import NoteCore
import Observation

/// 浮窗顶层标签页。
public enum PanelTab: String, Codable, CaseIterable, Equatable, Sendable {
    case quickNote
    case promptBoard

    public var displayName: String {
        switch self {
        case .quickNote: "速记"
        case .promptBoard: "Prompt 白板"
        }
    }
}

/// Prompt 白板视图模型：管理草稿自动保存、章节引用采集与插入、引用/展开两种复制模式与偏好同步。
@MainActor
@Observable
public final class PromptBoardViewModel {
    public enum SaveState: Equatable {
        case idle
        case saving
        case saved(Date)
        case error(String)
    }

    public var draftText: String
    public var copyMode: PromptCopyMode
    public var templateText: String?
    public var activeTab: PanelTab = .quickNote
    public var selectedRange: NSRange
    public var focusToken: Int = 0

    public var saveState: SaveState = .idle
    public var copyFeedbackMessage: String?
    public var statusBannerMessage: String?
    public var isAccessibilityDenied: Bool = false

    public var manualPathPromptVisible: Bool = false
    public var manualPathInput: String = ""
    public var manualPathHintFileName: String?
    public var pendingManualSelection: String?

    // MARK: 004-clipboard-image-paste 白板图片附件状态

    /// 白板草稿的附件项（占位中 → 就绪）；随草稿 sidecar 持久化并在重开 / 重启时恢复。
    public var attachments: [DraftAttachmentItem] = []
    /// 最近一次粘贴失败的可读提示（解码失败 / 暂存写入失败）。
    public var attachmentNoticeMessage: String?

    public var draftStoragePath: String {
        draftStore.storageURL.path
    }

    public var referenceCount: Int {
        PromptRenderer.parseReferences(in: draftText).count
    }

    private let markdownContextProvider: MarkdownEditorContextProviding
    private let draftStore: PromptBoardDraftStoring
    private let clipboard: ClipboardWriting
    private let preferencesStore: PreferencesStoring
    private let contextCapturer: ContextCapturing
    private let fileLoader: @Sendable (String) throws -> String
    private let debounceDuration: Duration
    private let clipboardImageReader: ClipboardImageReading
    private let imageNormalizer: ImageFormatNormalizing
    private let attachmentStaging: DraftAttachmentStaging

    private var debounceTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private nonisolated(unsafe) var preferencesObserverID: UUID?
    /// 占位附件项 → 后台准备任务（移除占位项时取消）。
    private var attachmentTasks: [String: Task<Void, Never>] = [:]

    public init(
        markdownContextProvider: MarkdownEditorContextProviding,
        draftStore: PromptBoardDraftStoring = FilePromptBoardDraftStore(),
        clipboard: ClipboardWriting,
        preferencesStore: PreferencesStoring,
        contextCapturer: ContextCapturing,
        fileLoader: @escaping @Sendable (String) throws -> String = { path in
            try String(contentsOfFile: path, encoding: .utf8)
        },
        clipboardImageReader: ClipboardImageReading = SystemClipboardImageReader(),
        imageNormalizer: ImageFormatNormalizing = DefaultImageFormatNormalizer(),
        attachmentStaging: DraftAttachmentStaging = DraftAttachmentStaging(),
        debounceDuration: Duration = .milliseconds(400)
    ) {
        self.markdownContextProvider = markdownContextProvider
        self.draftStore = draftStore
        self.clipboard = clipboard
        self.preferencesStore = preferencesStore
        self.contextCapturer = contextCapturer
        self.fileLoader = fileLoader
        self.debounceDuration = debounceDuration
        self.clipboardImageReader = clipboardImageReader
        self.imageNormalizer = imageNormalizer
        self.attachmentStaging = attachmentStaging

        let loadedDraft = draftStore.load()
        self.draftText = loadedDraft.text
        self.selectedRange = NSRange(location: (loadedDraft.text as NSString).length, length: 0)
        // 草稿恢复：按暂存目录校验文件存在，缺失的附件静默丢弃（sidecar 损坏时 `load()` 已按空附件处理）。
        self.attachments = Self.restoreAttachments(
            from: loadedDraft.attachments,
            assetsDirectory: attachmentStaging.promptBoardAssetsDirectory,
            normalizer: imageNormalizer
        )

        let prefs = preferencesStore.current
        self.copyMode = prefs.promptBoardCopyMode
        let trimmedTpl = prefs.promptBoardTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        self.templateText = trimmedTpl.isEmpty ? nil : prefs.promptBoardTemplate

        self.isAccessibilityDenied = !contextCapturer.checkPermissions().accessibilityGranted

        self.preferencesObserverID = preferencesStore.observeChanges { [weak self] updated in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.copyMode != updated.promptBoardCopyMode {
                    self.copyMode = updated.promptBoardCopyMode
                }
                let trimmed = updated.promptBoardTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
                let normalized: String? = trimmed.isEmpty ? nil : updated.promptBoardTemplate
                if self.templateText != normalized {
                    self.templateText = normalized
                }
            }
        }
    }

    deinit {
        if let id = preferencesObserverID {
            preferencesStore.removeObserver(id)
        }
    }

    // MARK: - Tab & Draft Editing

    public func selectTab(_ tab: PanelTab) {
        guard activeTab != tab else { return }
        if activeTab == .promptBoard {
            flushPendingSave()
        }
        activeTab = tab
        if tab == .promptBoard {
            refreshPermissions()
            focusToken += 1
        }
    }

    public func updateDraftText(_ newText: String) {
        guard draftText != newText else { return }
        draftText = newText
        autosaveIfNeeded()
    }

    public func setCopyMode(_ mode: PromptCopyMode) {
        guard copyMode != mode else { return }
        copyMode = mode
        preferencesStore.update { $0.promptBoardCopyMode = mode }
    }

    public func autosaveIfNeeded() {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.debounceDuration)
            guard !Task.isCancelled else { return }
            self.persistDraftSync()
        }
    }

    public func flushPendingSave() {
        debounceTask?.cancel()
        debounceTask = nil
        persistDraftSync()
    }

    public func resetDraft() {
        debounceTask?.cancel()
        debounceTask = nil
        let referencedFileNames = Set(attachments.compactMap { $0.reference?.fileName })
        for task in attachmentTasks.values {
            task.cancel()
        }
        attachmentTasks.removeAll()
        attachments.removeAll()
        attachmentNoticeMessage = nil
        draftText = ""
        selectedRange = NSRange(location: 0, length: 0)
        manualPathPromptVisible = false
        manualPathInput = ""
        manualPathHintFileName = nil
        pendingManualSelection = nil
        for fileName in referencedFileNames {
            NoteAttachmentStore.removeFile(
                named: fileName,
                in: attachmentStaging.promptBoardAssetsDirectory
            )
        }
        do {
            try draftStore.reset()
            saveState = .idle
            showCopyFeedback("已清空白板草稿")
        } catch {
            saveState = .error("清空白板草稿失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Clipboard Image Attachments (004)

    /// `Cmd+V` 入口：剪贴板为图片时消费事件（主线程仅取快照 + 追加占位项），否则返回 `false` 回退纯文本粘贴。
    public func handlePasteCommand() -> Bool {
        guard let snapshot = clipboardImageReader.snapshotImage() else {
            return false
        }
        attachmentNoticeMessage = nil
        let itemID = UUID().uuidString
        attachments.append(DraftAttachmentItem(id: itemID))

        let normalizer = imageNormalizer
        let assetsDirectory = attachmentStaging.promptBoardAssetsDirectory
        attachmentTasks[itemID] = Task { @MainActor [weak self] in
            let outcome = await Self.prepareAttachment(
                snapshot: snapshot,
                normalizer: normalizer,
                assetsDirectory: assetsDirectory
            )
            guard let self else { return }
            self.finishAttachmentPreparation(itemID: itemID, outcome: outcome)
        }
        return true
    }

    /// 移除附件项：占位态（`reference == nil`）取消其后台任务且不残留暂存文件；
    /// 已就绪项仅在草稿内无其它附件项引用该 `fileName` 时删除暂存文件。
    public func removeAttachment(id: String) {
        guard let index = attachments.firstIndex(where: { $0.id == id }) else { return }
        let item = attachments.remove(at: index)
        if let task = attachmentTasks.removeValue(forKey: id) {
            task.cancel()
        }
        if let fileName = item.reference?.fileName {
            discardStagedFileIfUnreferenced(fileName: fileName)
        }
        autosaveIfNeeded()
    }

    // MARK: - Reference Capture & Insertion

    /// 浮窗内点击「插入章节引用」导致临时切焦采集后，用于恢复浮窗焦点的回调。
    public var onRestorePanelFocus: (() -> Void)?

    /// 触发采集并把 `@路径#章节` 插入指定光标位置（异步封装，供 UI 按钮直接调用）。
    public func insertReference(at range: NSRange) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.captureAndInsertReference(at: range)
            self.onRestorePanelFocus?()
            self.focusToken += 1
        }
    }

    /// 快捷键复用入口（防焦点竞争）：先在前台 Markdown 编辑器完成路径与选区采集，再弹出并聚焦浮窗。
    public func handleHotkeyInsertReference(panelController: PanelControlling) async {
        await captureAndInsertReference(at: selectedRange)
        activeTab = .promptBoard
        panelController.showAndFocus()
        focusToken += 1
    }

    /// 核心异步采集与插入逻辑（可供单测/集成测试直接 `await`）。
    public func captureAndInsertReference(at range: NSRange? = nil) async {
        let targetRange = range ?? selectedRange
        let ctx: MarkdownDocumentContext
        do {
            ctx = try await markdownContextProvider.currentMarkdownDocument()
        } catch {
            openManualPathFallback(
                fileName: nil,
                selection: nil,
                message: "采集编辑器上下文失败，可手动粘贴文件路径。"
            )
            return
        }

        isAccessibilityDenied = ctx.isAccessibilityDenied

        // 1. 无法获取完整路径（权限缺失 / 非受支持 Markdown 编辑器 / AX 不可用）→ 降级手动补路径
        guard let filePath = ctx.filePath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !filePath.isEmpty else {
            let message: String
            if ctx.isAccessibilityDenied {
                message = "未授予「辅助功能」权限，无法自动读取编辑器路径（可手动粘贴路径或前往授权）。"
            } else if !ctx.isSupportedMarkdownEditor {
                message = "当前前台非受支持的 Markdown 编辑器，已降级为手动输入路径。"
            } else if let name = ctx.fileName, !name.isEmpty {
                message = "仅读取到文件名「\(name)」，请手动粘贴或选择完整路径。"
            } else {
                message = "未能自动读取文档完整路径，请手动粘贴或选择完整路径。"
            }
            openManualPathFallback(fileName: ctx.fileName, selection: ctx.selectedText, message: message)
            return
        }

        // 2. AC-111：无选中文本时不插入空标记
        guard let selection = ctx.selectedText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !selection.isEmpty else {
            statusBannerMessage = "未检测到选中文本，未插入空引用标记。"
            return
        }

        // 3. 在 NoteCore 中按选区定位所属章节标题
        var chapter: String?
        if let markdown = try? fileLoader(filePath) {
            chapter = MarkdownHeadingLocator.chapterTitle(for: selection, in: markdown)
        }

        let mark = ReferenceMark(filePath: filePath, chapterTitle: chapter)
        insertText(mark.formatted, at: targetRange)
        manualPathPromptVisible = false
        statusBannerMessage = nil
        flushPendingSave()
        showCopyFeedback(chapter != nil ? "已插入章节引用" : "已插入文件引用")
    }

    public func openManualPathInput() {
        manualPathPromptVisible = true
        if manualPathHintFileName == nil {
            statusBannerMessage = nil
        }
    }

    public func dismissManualPathInput() {
        manualPathPromptVisible = false
        manualPathInput = ""
        manualPathHintFileName = nil
        pendingManualSelection = nil
    }

    public func confirmManualPathInsertion() {
        let trimmed = manualPathInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            statusBannerMessage = "请输入或选择有效的本地 Markdown 文件绝对路径。"
            return
        }

        let expanded = (trimmed as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else {
            statusBannerMessage = "路径须为绝对路径（以 / 或 ~/ 开头）。"
            return
        }

        var chapter: String?
        var warningMessage: String?

        do {
            let markdown = try fileLoader(expanded)
            if let selection = pendingManualSelection?.trimmingCharacters(in: .whitespacesAndNewlines),
               !selection.isEmpty {
                chapter = MarkdownHeadingLocator.chapterTitle(for: selection, in: markdown)
            }
        } catch {
            warningMessage = "目标文件当前不存在，已按路径插入引用（展开模式将显示缺失占位）。"
        }

        let mark = ReferenceMark(filePath: expanded, chapterTitle: chapter)
        insertText(mark.formatted, at: selectedRange)
        manualPathPromptVisible = false
        manualPathInput = ""
        manualPathHintFileName = nil
        pendingManualSelection = nil
        statusBannerMessage = warningMessage
        flushPendingSave()
        showCopyFeedback("已插入手动引用")
    }

    // MARK: - Copy to Pasteboard

    public func copyToPasteboard() {
        flushPendingSave()
        let rendered = PromptRenderer.render(
            draftText,
            mode: copyMode,
            template: templateText,
            attachments: resolvedAttachmentAbsolutePaths(),
            fileLoader: fileLoader
        )
        guard !rendered.isEmpty else {
            showCopyFeedback("白板为空，未复制")
            return
        }
        clipboard.writePlainText(rendered)
        switch copyMode {
        case .reference:
            showCopyFeedback("已复制（引用模式）")
        case .expand:
            showCopyFeedback("已复制（展开模式）")
        }
    }

    // MARK: - Permissions

    public func refreshPermissions() {
        let granted = contextCapturer.checkPermissions().accessibilityGranted
        isAccessibilityDenied = !granted
        if granted, let msg = statusBannerMessage, msg.contains("辅助功能") {
            statusBannerMessage = nil
        }
    }

    public func openAccessibilitySettings() {
        contextCapturer.openSystemPermissionSettings(.accessibility)
    }

    public func dismissStatusBanner() {
        statusBannerMessage = nil
    }

    // MARK: - Private

    private func openManualPathFallback(fileName: String?, selection: String?, message: String) {
        manualPathHintFileName = fileName
        pendingManualSelection = selection
        manualPathPromptVisible = true
        statusBannerMessage = message
    }

    private func insertText(_ insertion: String, at range: NSRange) {
        let nsText = draftText as NSString
        let loc = max(0, min(range.location, nsText.length))
        let len = max(0, min(range.length, nsText.length - loc))
        let safeRange = NSRange(location: loc, length: len)

        // 若光标前有非空白字符，自动补一个空格避免粘连
        var prefix = ""
        if loc > 0 {
            let prevChar = nsText.substring(with: NSRange(location: loc - 1, length: 1))
            if prevChar != " " && prevChar != "\n" && prevChar != "\t" {
                prefix = " "
            }
        }

        let payload = prefix + insertion
        draftText = nsText.replacingCharacters(in: safeRange, with: payload)
        let newCursor = loc + (payload as NSString).length
        selectedRange = NSRange(location: newCursor, length: 0)
    }

    private func persistDraftSync() {
        saveState = .saving
        do {
            try draftStore.save(
                PromptBoardDraft(
                    text: draftText,
                    attachments: attachments.compactMap(\.reference)
                )
            )
            saveState = .saved(Date())
        } catch {
            // 磁盘写失败时仅提示，不丢内存态
            saveState = .error("白板草稿保存失败（内存内容已保留）：\(error.localizedDescription)")
        }
    }

    // MARK: - Attachment Helpers (004)

    /// 把当前就绪附件解析为暂存区绝对路径（同一 `fileName` 去重，保留首次出现顺序）。
    private func resolvedAttachmentAbsolutePaths() -> [String] {
        var seen: Set<String> = []
        var paths: [String] = []
        let assetsDirectory = attachmentStaging.promptBoardAssetsDirectory
        for item in attachments {
            guard let fileName = item.reference?.fileName, !seen.contains(fileName) else { continue }
            seen.insert(fileName)
            guard let fileURL = NoteAttachmentStore.fileURL(for: fileName, in: assetsDirectory) else { continue }
            paths.append(fileURL.standardizedFileURL.path)
        }
        return paths
    }

    /// 按当前草稿附件项引用计数删除暂存文件：仍有其它附件项引用同一 `fileName` 时保留。
    private func discardStagedFileIfUnreferenced(fileName: String) {
        let stillReferenced = attachments.contains { $0.reference?.fileName == fileName }
        guard !stillReferenced else { return }
        NoteAttachmentStore.removeFile(named: fileName, in: attachmentStaging.promptBoardAssetsDirectory)
    }

    private func finishAttachmentPreparation(itemID: String, outcome: BoardAttachmentPreparationOutcome) {
        attachmentTasks.removeValue(forKey: itemID)

        switch outcome {
        case let .ready(prepared):
            guard let index = attachments.firstIndex(where: { $0.id == itemID }) else {
                discardStagedFileIfUnreferenced(fileName: prepared.reference.fileName)
                return
            }
            attachments[index].reference = prepared.reference
            attachments[index].thumbnail = prepared.thumbnail
            attachments[index].failureMessage = nil
            autosaveIfNeeded()

        case .normalizationFailed:
            attachments.removeAll { $0.id == itemID }
            presentAttachmentNotice("无法读取剪贴板图片")

        case let .stagingFailed(detail):
            attachments.removeAll { $0.id == itemID }
            presentAttachmentNotice("无法暂存剪贴板图片：\(detail)")

        case let .cancelled(stagedFileURL):
            if let stagedFileURL {
                discardStagedFileIfUnreferenced(fileName: stagedFileURL.lastPathComponent)
            }
        }
    }

    private func presentAttachmentNotice(_ message: String) {
        attachmentNoticeMessage = message
        showCopyFeedback(message)
    }

    /// 从 sidecar 引用恢复附件项：暂存文件缺失 / 非法名静默丢弃，缩略图按 256px 最大边生成。
    private nonisolated static func restoreAttachments(
        from references: [AttachmentReference],
        assetsDirectory: URL,
        normalizer: any ImageFormatNormalizing
    ) -> [DraftAttachmentItem] {
        guard !references.isEmpty else { return [] }
        return references.compactMap { reference in
            guard let fileURL = NoteAttachmentStore.fileURL(for: reference.fileName, in: assetsDirectory),
                  FileManager.default.fileExists(atPath: fileURL.path),
                  let data = try? Data(contentsOf: fileURL) else {
                return nil
            }
            let thumbnail = normalizer.thumbnail(
                for: data,
                maxPixel: promptBoardAttachmentThumbnailMaxPixel
            )
            return DraftAttachmentItem(
                id: reference.id,
                reference: reference,
                thumbnail: thumbnail
            )
        }
    }

    /// 后台执行归一化 → 暂存落盘 → 缩略图（非隔离 async 函数运行在全局并发执行器，不阻塞主线程）。
    private nonisolated static func prepareAttachment(
        snapshot: ClipboardImageSnapshot,
        normalizer: any ImageFormatNormalizing,
        assetsDirectory: URL
    ) async -> BoardAttachmentPreparationOutcome {
        if Task.isCancelled {
            return .cancelled(stagedFileURL: nil)
        }
        guard let normalized = normalizer.normalize(snapshot) else {
            return .normalizationFailed
        }
        if Task.isCancelled {
            return .cancelled(stagedFileURL: nil)
        }
        let reference: AttachmentReference
        do {
            reference = try NoteAttachmentStore.materialize(
                data: normalized.data,
                format: normalized.format,
                pixelWidth: normalized.pixelWidth,
                pixelHeight: normalized.pixelHeight,
                into: assetsDirectory
            )
        } catch {
            return .stagingFailed(error.localizedDescription)
        }
        let fileURL = assetsDirectory.appendingPathComponent(reference.fileName, isDirectory: false)
        if Task.isCancelled {
            return .cancelled(stagedFileURL: fileURL)
        }
        let thumbnail = normalizer.thumbnail(
            for: normalized.data,
            maxPixel: promptBoardAttachmentThumbnailMaxPixel
        )
        return .ready(
            PreparedAttachment(reference: reference, thumbnail: thumbnail, stagedFileURL: fileURL)
        )
    }

    private func showCopyFeedback(_ text: String) {
        copyFeedbackMessage = text
        feedbackTask?.cancel()
        feedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled else { return }
            self?.copyFeedbackMessage = nil
        }
    }
}

/// 缩略图最大边（`design.md` 2.2.2：固定 256px）。
private let promptBoardAttachmentThumbnailMaxPixel = 256

/// 后台附件准备结果（跨执行器回传主线程）。
private enum BoardAttachmentPreparationOutcome: Sendable {
    case ready(PreparedAttachment)
    case normalizationFailed
    case stagingFailed(String)
    case cancelled(stagedFileURL: URL?)
}
