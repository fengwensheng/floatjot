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

    private var debounceTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private nonisolated(unsafe) var preferencesObserverID: UUID?

    public init(
        markdownContextProvider: MarkdownEditorContextProviding,
        draftStore: PromptBoardDraftStoring = FilePromptBoardDraftStore(),
        clipboard: ClipboardWriting,
        preferencesStore: PreferencesStoring,
        contextCapturer: ContextCapturing,
        fileLoader: @escaping @Sendable (String) throws -> String = { path in
            try String(contentsOfFile: path, encoding: .utf8)
        },
        debounceDuration: Duration = .milliseconds(400)
    ) {
        self.markdownContextProvider = markdownContextProvider
        self.draftStore = draftStore
        self.clipboard = clipboard
        self.preferencesStore = preferencesStore
        self.contextCapturer = contextCapturer
        self.fileLoader = fileLoader
        self.debounceDuration = debounceDuration

        let loadedDraft = draftStore.load()
        self.draftText = loadedDraft.text
        self.selectedRange = NSRange(location: (loadedDraft.text as NSString).length, length: 0)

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
        draftText = ""
        selectedRange = NSRange(location: 0, length: 0)
        manualPathPromptVisible = false
        manualPathInput = ""
        manualPathHintFileName = nil
        pendingManualSelection = nil
        do {
            try draftStore.reset()
            saveState = .idle
            showCopyFeedback("已清空白板草稿")
        } catch {
            saveState = .error("清空白板草稿失败：\(error.localizedDescription)")
        }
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
            try draftStore.save(PromptBoardDraft(text: draftText))
            saveState = .saved(Date())
        } catch {
            // 磁盘写失败时仅提示，不丢内存态
            saveState = .error("白板草稿保存失败（内存内容已保留）：\(error.localizedDescription)")
        }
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
