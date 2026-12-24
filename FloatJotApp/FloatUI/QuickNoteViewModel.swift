import Foundation
import NoteCore
import Observation

@MainActor
@Observable
public final class QuickNoteViewModel {
    public enum SaveState: Equatable {
        case idle
        case saving
        case saved(Date)
        case error(String)
    }

    public var bookTitle: String = "未归类"
    public var chapter: String = ""
    public var author: String?
    public var sourceURL: String?
    public var sourceApp: String = ""
    public var bundleIdentifier: String?
    public var isFallbackUnclassified: Bool = true

    // MARK: 003-non-reading-capture 显式上下文模式状态

    /// 显式上下文模式（跟随前台应用 / 闪念），持久化于 `AppPreferences.contextMode`（REQ-201 / REQ-208）。
    public var contextMode: ContextMode
    /// Agent 对话会话主题草稿，持久化于 `AppPreferences.agentTopicDraft`；空白时回退为来源应用名。
    public var agentTopic: String
    /// 跟随应用模式下最近一次前台上下文判定结果（闪念模式恒为 `.none`）。
    public var resolvedContext: ResolvedContext = .none

    public var currentEntry: QuickNoteEntry = QuickNoteEntry()
    public var unorganizedEntries: [QuickNoteEntry] = []
    public var focusToken: Int = 0

    public var saveState: SaveState = .idle
    public var permissionBannerMessage: String?
    public var permissionBannerKind: PermissionKind?
    public var copyFeedbackMessage: String?

    // MARK: 004-clipboard-image-paste 速记图片附件状态

    /// 当前速记草稿的附件项（占位中 → 就绪）；仅在内存中随当前会话存在，不跨会话恢复。
    public var attachments: [DraftAttachmentItem] = []
    /// 最近一次粘贴失败的可读提示（解码失败 / 暂存写入失败）。
    public var attachmentNoticeMessage: String?

    private let contextCapturer: ContextCapturing
    private let noteStore: NoteStoring
    private let promptAssembler: PromptAssembling
    private let nonReadingStore: NonReadingNoteStoring
    private let nonReadingAssembler: NonReadingPromptAssembling
    private let foregroundContextResolver: ForegroundContextResolving
    private let clipboard: ClipboardWriting
    private let preferencesStore: PreferencesStoring
    private let debounceDuration: Duration
    private let permissionPollInterval: Duration
    private let clipboardImageReader: ClipboardImageReading
    private let imageNormalizer: ImageFormatNormalizing
    private let attachmentStaging: DraftAttachmentStaging

    private var debounceTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private var permissionWatchTask: Task<Void, Never>?
    private var isPanelVisible: Bool = false

    /// 占位附件项 → 后台准备任务（移除占位项时取消）。
    private var attachmentTasks: [String: Task<Void, Never>] = [:]
    /// 本会话内成功暂存的 `fileName` → 暂存文件 URL（按引用计数决定删除时机）。
    private var stagedFileURLs: [String: URL] = [:]
    /// 暂存 `fileName` → 落盘时实际写入笔记 `assets/` 的 `fileName`（哈希前缀碰撞时会改名）。
    private var archivedFileNameByStagedFileName: [String: String] = [:]
    /// 从归档条目解析还原的附件 `fileName` → 笔记 `assets/` 中的既有文件 URL（切换条目回来时用于显示缩略图与幂等重存）。
    private var hydratedArchiveFileURLs: [String: URL] = [:]
    /// 本次会话已移除的附件 `fileName`：下次归档成功后若笔记全文不再引用则定向删除 `assets/` 文件。
    private var pendingRemovedFileNames: Set<String> = []
    /// 会话结束（收起浮窗）已清空附件项后，为保持重复 `flushPendingSave` 归档内容一致而记住的引用。
    private var clearedSessionReferences: [AttachmentReference] = []

    public init(
        contextCapturer: ContextCapturing,
        noteStore: NoteStoring,
        promptAssembler: PromptAssembling,
        clipboard: ClipboardWriting,
        preferencesStore: PreferencesStoring,
        nonReadingStore: NonReadingNoteStoring = NonReadingNoteRepository(),
        nonReadingAssembler: NonReadingPromptAssembling = NonReadingPromptAssembler(),
        foregroundContextResolver: ForegroundContextResolving? = nil,
        debounceDuration: Duration = .milliseconds(500),
        permissionPollInterval: Duration = .seconds(1),
        clipboardImageReader: ClipboardImageReading = SystemClipboardImageReader(),
        imageNormalizer: ImageFormatNormalizing = DefaultImageFormatNormalizer(),
        attachmentStaging: DraftAttachmentStaging = DraftAttachmentStaging()
    ) {
        self.contextCapturer = contextCapturer
        self.noteStore = noteStore
        self.promptAssembler = promptAssembler
        self.nonReadingStore = nonReadingStore
        self.nonReadingAssembler = nonReadingAssembler
        // 未显式注入时复用 contextCapturer（若其已实现前台判定协议），否则以其采集结果做降级映射。
        self.foregroundContextResolver = foregroundContextResolver
            ?? (contextCapturer as? ForegroundContextResolving)
            ?? ContextCapturerForegroundResolver(capturer: contextCapturer)
        self.clipboard = clipboard
        self.preferencesStore = preferencesStore
        self.debounceDuration = debounceDuration
        self.permissionPollInterval = permissionPollInterval
        self.clipboardImageReader = clipboardImageReader
        self.imageNormalizer = imageNormalizer
        self.attachmentStaging = attachmentStaging
        self.contextMode = preferencesStore.current.contextMode
        self.agentTopic = preferencesStore.current.agentTopicDraft
    }

    /// 草稿是否非空：纯文本 / 摘录 / 仅图片（无文字）均视为非空条目。
    public var hasDraftContent: Bool {
        !currentEntry.isEmpty || !attachments.isEmpty
    }

    // MARK: - Mode & Archive Routing

    public var isFlashMode: Bool { contextMode == .flash }

    /// 当前条目来源（供界面显示来源标签 / 复制文案使用）。
    public var currentSourceDisplayName: String {
        nonReadingArchiveTarget.map { nonReadingSource(for: $0).displayName } ?? QuickNoteSource.reading.displayName
    }

    /// 当前归档落点；`nil` 表示走 v1 / v1.5 读书按书归档路径。
    public var nonReadingArchiveTarget: NonReadingArchiveTarget? {
        switch contextMode {
        case .flash:
            return .flash
        case .followFrontmost:
            switch resolvedContext {
            case .reading:
                return nil
            case let .nonReading(appName, _):
                return .agentConversation(topic: effectiveAgentTopic(fallbackAppName: appName))
            case .none:
                return .agentConversation(topic: effectiveAgentTopic(fallbackAppName: ""))
            }
        }
    }

    /// 显式切换上下文模式并写入偏好（切到「闪念」后下次呼出仍沿用）。
    public func setContextMode(_ mode: ContextMode) {
        contextMode = mode
        preferencesStore.update { $0.contextMode = mode }
        if mode == .flash {
            applyFlashModeState()
        }
        reloadUnorganizedEntries()
    }

    /// 元数据条「跟随应用 / 闪念」分段开关点选：立即写入偏好、无确认弹窗与额外输入步骤（REQ-201 / AC-201）。
    /// 切回「跟随应用」时重新判定前台上下文；未落盘的旧模式草稿先落回旧落点，随后开启新模式的干净条目，
    /// 避免同一条目被同时写进两个归档目标。
    public func switchContextMode(_ mode: ContextMode) async {
        guard contextMode != mode else { return }
        let hadDraft = hasDraftContent
        if hadDraft {
            flushPendingSave()
            clearAttachmentsAfterFlush(rememberReferences: false)
        }
        setContextMode(mode)
        if mode == .followFrontmost {
            await refreshReadingContextAndEntries()
        }
        if hadDraft {
            let isReading = nonReadingArchiveTarget == nil
            let trimmedChapter = chapter.trimmingCharacters(in: .whitespacesAndNewlines)
            currentEntry = QuickNoteEntry(
                chapter: isReading && !trimmedChapter.isEmpty ? chapter : nil,
                source: sourceForCurrentMode()
            )
            saveState = .idle
            focusToken += 1
        }
    }

    /// 浮窗元数据条的展示状态（`QuickNotePanelView.headerBar`），集中分支判定便于集成测试断言。
    public var metadataBarState: QuickNoteMetadataBarState {
        if isFlashMode {
            return QuickNoteMetadataBarState(
                mode: .flash,
                fields: .flash(sourceBadge: QuickNoteSource.flash.displayName)
            )
        }
        if nonReadingArchiveTarget != nil {
            let appName = resolvedAppName.trimmingCharacters(in: .whitespacesAndNewlines)
            let placeholder = appName.isEmpty ? "会话主题" : "会话主题（默认 \(appName)）"
            return QuickNoteMetadataBarState(
                mode: contextMode,
                fields: .agentConversation(
                    sourceBadge: currentSourceDisplayName,
                    topic: agentTopic,
                    topicPlaceholder: placeholder
                )
            )
        }
        return QuickNoteMetadataBarState(
            mode: contextMode,
            fields: .reading(bookTitle: bookTitle, chapter: chapter)
        )
    }

    /// 改写 Agent 对话会话主题草稿并切换归档目标（空白时落盘回退为来源应用名）。
    public func updateAgentTopic(_ newTopic: String) {
        guard agentTopic != newTopic else { return }
        agentTopic = newTopic
        preferencesStore.update { $0.agentTopicDraft = newTopic }
        reloadUnorganizedEntries()
        scheduleDebouncedSave()
    }

    // MARK: - Panel Lifecycle

    public func setPanelVisible(_ visible: Bool) {
        isPanelVisible = visible
        if visible {
            refreshPermissions()
        } else {
            stopPermissionWatch()
            flushPendingSave()
            clearAttachmentsAfterFlush(rememberReferences: true, retainOnError: true)
        }
    }

    public func handleTogglePanel(panelController: PanelControlling) async {
        if panelController.isVisible {
            setPanelVisible(false)
            flushPendingSave()
            panelController.hide()
            return
        }

        prepareEntryForNewSession(quote: nil)
        panelController.showAndFocus()
        isPanelVisible = true
        focusToken += 1
        await refreshReadingContextAndEntries()
    }

    /// 严格遵循防焦点竞争时序：先采集选区 -> 再弹出浮窗注入引用区并聚焦想法区。
    public func handleQuickExcerpt(panelController: PanelControlling) async {
        // 闪念模式零系统调用：不采集选区，不触发任何 AX / AppleScript（REQ-203 / AC-202）。
        if contextMode == .flash {
            prepareEntryForNewSession(quote: nil)
            panelController.showAndFocus()
            isPanelVisible = true
            focusToken += 1
            await refreshReadingContextAndEntries()
            return
        }

        let captureResult = await contextCapturer.captureSelectedText()

        switch captureResult {
        case let .captured(text):
            prepareEntryForNewSession(quote: text)
        case .empty:
            prepareEntryForNewSession(quote: nil)
        case .permissionDenied:
            prepareEntryForNewSession(quote: nil)
            permissionBannerMessage = "未授予「辅助功能」权限，无法自动摘录选中文本（仍可手动输入或前往设置授权）。"
            permissionBannerKind = .accessibility
        }

        panelController.showAndFocus()
        isPanelVisible = true
        focusToken += 1
        await refreshReadingContextAndEntries()
    }

    public func refreshReadingContextAndEntries() async {
        // 闪念模式直接跳过 contextCapturer：零 AX / AppleScript 调用、无权限提示（REQ-203 / AC-202）。
        if contextMode == .flash {
            applyFlashModeState()
            reloadUnorganizedEntries()
            return
        }

        let resolved = await foregroundContextResolver.resolveForegroundContext()
        applyResolvedContext(resolved)

        var readingContext: ReadingContext?
        if case let .reading(context) = resolved {
            readingContext = context
        }
        refreshPermissions(context: readingContext)
        reloadUnorganizedEntries()
    }

    /// 从零重新评估系统权限并更新或清除顶部提示条。
    public func refreshPermissions(context: ReadingContext? = nil) {
        // 闪念模式不触发权限探测，也不显示任何权限提示条（REQ-203）。
        if contextMode == .flash {
            permissionBannerMessage = nil
            permissionBannerKind = nil
            stopPermissionWatch()
            return
        }

        let permissions = contextCapturer.checkPermissions()
        if !permissions.accessibilityGranted {
            permissionBannerMessage = "尚未授予「辅助功能」权限，一键摘录将受限。"
            permissionBannerKind = .accessibility
            if isPanelVisible {
                startPermissionWatchIfNeeded()
            }
            return
        }

        let targetBundleID = context?.bundleIdentifier ?? bundleIdentifier
        let isUnclassified = context?.isFallbackUnclassified ?? isFallbackUnclassified
        if let targetBundleID,
           isUnclassified,
           permissions.automationDeniedBrowsers.contains(targetBundleID) {
            let degradedLabel = nonReadingArchiveTarget?.archiveName ?? bookTitle
            permissionBannerMessage = "未授予浏览器「自动化」权限，已自动降级为「\(degradedLabel)」。"
            permissionBannerKind = .automation(browserBundleID: targetBundleID)
            if isPanelVisible {
                startPermissionWatchIfNeeded()
            }
            return
        }

        permissionBannerMessage = nil
        permissionBannerKind = nil
        stopPermissionWatch()
    }

    // MARK: - Clipboard Image Attachments (004)

    /// `Cmd+V` 入口：剪贴板为图片时消费事件（主线程仅取快照 + 追加占位项），否则返回 `false` 回退纯文本粘贴。
    public func handlePasteCommand() -> Bool {
        guard let snapshot = clipboardImageReader.snapshotImage() else {
            return false
        }
        attachmentNoticeMessage = nil
        clearedSessionReferences = []
        let itemID = UUID().uuidString
        attachments.append(DraftAttachmentItem(id: itemID))

        let normalizer = imageNormalizer
        let assetsDirectory = attachmentStaging.quickNoteAssetsDirectory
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

    /// 移除附件项：占位态（`reference == nil`）取消其后台任务且不残留暂存文件；已就绪项按引用计数删除暂存文件并触发重新归档。
    public func removeAttachment(id: String) {
        guard let index = attachments.firstIndex(where: { $0.id == id }) else { return }
        let item = attachments.remove(at: index)
        if let task = attachmentTasks.removeValue(forKey: id) {
            task.cancel()
        }
        clearedSessionReferences = []
        if let fileName = item.reference?.fileName {
            pendingRemovedFileNames.insert(fileName)
            discardStagedFileIfUnreferenced(fileName: fileName)
            if !attachments.contains(where: { $0.reference?.fileName == fileName }) {
                hydratedArchiveFileURLs.removeValue(forKey: fileName)
            }
        }
        scheduleDebouncedSave()
    }

    // MARK: - Editing & Debounced Auto-Save

    public func updateThought(_ newThought: String) {
        guard currentEntry.thought != newThought else { return }
        currentEntry.thought = newThought
        scheduleDebouncedSave()
    }

    public func updateQuote(_ newQuote: String?) {
        currentEntry.quote = newQuote
        scheduleDebouncedSave()
    }

    public func updateBookTitle(_ newTitle: String) {
        // 非读书降级时「书名」输入位承载的是会话主题（不猜窗口标题、不写 bookTitle）。
        if nonReadingArchiveTarget != nil {
            updateAgentTopic(newTitle)
            return
        }
        bookTitle = newTitle
        isFallbackUnclassified = newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        reloadUnorganizedEntries()
        scheduleDebouncedSave()
    }

    public func updateChapter(_ newChapter: String) {
        chapter = newChapter
        currentEntry.chapter = newChapter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : newChapter
        scheduleDebouncedSave()
    }

    public func selectEntry(_ entry: QuickNoteEntry) {
        flushPendingSave()
        clearAttachmentsAfterFlush(rememberReferences: false)
        let hydrated = hydrateArchivedAttachments(from: entry.thought)
        currentEntry = entry
        currentEntry.thought = hydrated.thought
        attachments = hydrated.items
        hydratedArchiveFileURLs = hydrated.sourceURLs
        for item in hydrated.items {
            if let fileName = item.reference?.fileName {
                archivedFileNameByStagedFileName[fileName] = fileName
            }
        }
        attachmentNoticeMessage = nil
        if let ch = entry.chapter {
            chapter = ch
        }
        focusToken += 1
    }

    public func startNewEntry() {
        flushPendingSave()
        clearAttachmentsAfterFlush(rememberReferences: false)
        let isReading = nonReadingArchiveTarget == nil
        currentEntry = QuickNoteEntry(
            chapter: isReading && !chapter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? chapter : nil,
            source: sourceForCurrentMode()
        )
        saveState = .idle
        focusToken += 1
    }

    public func flushPendingSave() {
        debounceTask?.cancel()
        debounceTask = nil
        persistCurrentEntrySync()
    }

    // MARK: - Copy for AI

    public func copyForAI(mode: CopyMode) {
        if let target = nonReadingArchiveTarget {
            copyNonReadingForAI(mode: mode, target: target)
            return
        }

        let dir = preferencesStore.current.notesDirectoryURL
        let title = effectiveBookTitle()
        let template = preferencesStore.current.promptTemplate

        if mode == .currentEntryOnly {
            guard hasDraftContent else {
                showCopyFeedback("当前条为空，请先输入想法或摘录")
                return
            }
            flushPendingSave()
            let entryForCopy = archivedEntry(from: currentEntry, references: currentEntryAttachmentReferences)
            let singleDoc = BookNoteDocument(
                frontmatter: BookFrontmatter(book: title, sourceURL: sourceURL),
                entries: [entryForCopy],
                fileURL: dir.appendingPathComponent("\(FilenameSanitizer.sanitize(title)).md")
            )
            let prompt = promptAssembler.assemble(
                document: singleDoc,
                mode: .currentEntryOnly,
                currentEntryID: currentEntry.id,
                template: template,
                baseDirectory: dir
            )
            clipboard.writePlainText(prompt)
            showCopyFeedback("已复制当前速记与 Prompt")
            return
        }

        flushPendingSave()

        let doc: BookNoteDocument
        do {
            if let loaded = try noteStore.loadDocument(forBookTitle: title, in: dir) {
                doc = loaded
            } else {
                doc = BookNoteDocument(
                    frontmatter: BookFrontmatter(book: title, sourceURL: sourceURL),
                    entries: currentEntry.isEmpty ? [] : [currentEntry],
                    fileURL: dir.appendingPathComponent("\(FilenameSanitizer.sanitize(title)).md")
                )
            }
        } catch {
            saveState = .error("读取归档失败：\(error.localizedDescription)")
            return
        }

        let hasUnorganized = doc.entries.contains { $0.status == .raw }
        guard hasUnorganized else {
            showCopyFeedback("本书暂无未整理速记")
            return
        }

        let prompt = promptAssembler.assemble(
            document: doc,
            mode: .allUnorganized,
            currentEntryID: currentEntry.id,
            template: template,
            baseDirectory: dir
        )
        clipboard.writePlainText(prompt)
        showCopyFeedback("已复制本书未整理速记与 Prompt")
    }

    public func dismissPermissionBanner() {
        permissionBannerMessage = nil
        permissionBannerKind = nil
        stopPermissionWatch()
    }

    public func openBannerPermissionSettings() {
        let target = permissionBannerKind ?? .accessibility
        contextCapturer.openSystemPermissionSettings(target)
    }

    public func openAccessibilitySettings() {
        contextCapturer.openSystemPermissionSettings(.accessibility)
    }

    // MARK: - Private

    private func copyNonReadingForAI(mode: CopyMode, target: NonReadingArchiveTarget) {
        let dir = preferencesStore.current.notesDirectoryURL
        // 非读书条目使用 NonReadingPromptAssembler 自带默认模板（读书 promptTemplate 含 {{book}} 等书场景占位符）。
        let template = ""

        if mode == .currentEntryOnly {
            guard hasDraftContent else {
                showCopyFeedback("当前条为空，请先输入想法或摘录")
                return
            }
            flushPendingSave()
            let entry = normalizedCurrentEntryForNonReading(target: target)
            let prompt = nonReadingAssembler.assemble(
                entries: [entry],
                mode: .currentEntryOnly,
                currentEntryID: entry.id,
                template: template,
                baseDirectory: dir
            )
            clipboard.writePlainText(prompt)
            showCopyFeedback("已复制当前条目与 Prompt")
            return
        }

        flushPendingSave()

        let entries: [QuickNoteEntry]
        do {
            if let loaded = try nonReadingStore.loadDocument(target: target, in: dir) {
                entries = loaded.entries
            } else {
                entries = currentEntry.isEmpty ? [] : [normalizedCurrentEntryForNonReading(target: target)]
            }
        } catch {
            saveState = .error("读取归档失败：\(error.localizedDescription)")
            return
        }

        let hasUnorganized = entries.contains { $0.status == .raw }
        guard hasUnorganized else {
            showCopyFeedback("暂无未整理速记")
            return
        }

        let prompt = nonReadingAssembler.assemble(
            entries: entries,
            mode: .allUnorganized,
            currentEntryID: currentEntry.id,
            template: template,
            baseDirectory: dir
        )
        clipboard.writePlainText(prompt)
        showCopyFeedback("已复制未整理条目与 Prompt")
    }

    private func prepareEntryForNewSession(quote: String?) {
        if hasDraftContent {
            flushPendingSave()
        }
        clearAttachmentsAfterFlush(rememberReferences: false)
        let cleanQuote = quote?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isReading = nonReadingArchiveTarget == nil
        let trimmedChapter = chapter.trimmingCharacters(in: .whitespacesAndNewlines)
        currentEntry = QuickNoteEntry(
            chapter: isReading && !trimmedChapter.isEmpty ? chapter : nil,
            quote: (cleanQuote?.isEmpty == false) ? cleanQuote : nil,
            thought: "",
            source: sourceForCurrentMode()
        )
        saveState = .idle
    }

    private func applyReadingContext(_ context: ReadingContext) {
        sourceApp = context.sourceApp
        bundleIdentifier = context.bundleIdentifier
        bookTitle = context.bookTitle
        chapter = context.chapter ?? ""
        author = context.author
        sourceURL = context.sourceURL
        isFallbackUnclassified = context.isFallbackUnclassified

        if let ch = context.chapter, !ch.isEmpty {
            currentEntry.chapter = ch
        }
    }

    /// 非阅读降级：绝不把窗口标题当书名（`bookTitle` 保持空），只记录来源应用名与可得的 bundle id。
    private func applyNonReadingContext(appName: String, bundleIdentifier: String?) {
        sourceApp = appName
        self.bundleIdentifier = bundleIdentifier
        bookTitle = ""
        chapter = ""
        author = nil
        sourceURL = nil
        isFallbackUnclassified = true
        currentEntry.chapter = nil
        currentEntry.source = .agentConversation(appName: appName)
    }

    private func applyResolvedContext(_ resolved: ResolvedContext) {
        resolvedContext = resolved
        switch resolved {
        case let .reading(context):
            applyReadingContext(context)
            currentEntry.source = .reading
        case let .nonReading(appName, bundleID):
            applyNonReadingContext(appName: appName, bundleIdentifier: bundleID)
        case .none:
            applyNonReadingContext(appName: "", bundleIdentifier: nil)
        }
    }

    /// 闪念模式：清空一切前台上下文，杜绝残留的书名/章节被写入。
    private func applyFlashModeState() {
        resolvedContext = .none
        sourceApp = ""
        bundleIdentifier = nil
        bookTitle = ""
        chapter = ""
        author = nil
        sourceURL = nil
        isFallbackUnclassified = true
        currentEntry.chapter = nil
        // 闪念条目无原文引用（REQ-204 / REQ-206）：切到闪念后不残留阅读摘录块。
        currentEntry.quote = nil
        currentEntry.source = .flash
        permissionBannerMessage = nil
        permissionBannerKind = nil
        stopPermissionWatch()
    }

    private func reloadUnorganizedEntries() {
        let dir = preferencesStore.current.notesDirectoryURL
        if let target = nonReadingArchiveTarget {
            do {
                unorganizedEntries = try nonReadingStore.unorganizedEntries(target: target, in: dir)
            } catch {
                unorganizedEntries = []
            }
            return
        }
        do {
            unorganizedEntries = try noteStore.unorganizedEntries(forBookTitle: effectiveBookTitle(), in: dir)
        } catch {
            unorganizedEntries = []
        }
    }

    private func scheduleDebouncedSave() {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.debounceDuration)
            guard !Task.isCancelled else { return }
            self.persistCurrentEntrySync()
        }
    }

    private func persistCurrentEntrySync() {
        let references = currentEntryAttachmentReferences
        guard !currentEntry.isEmpty || !references.isEmpty else {
            saveState = .idle
            return
        }

        saveState = .saving
        let dir = preferencesStore.current.notesDirectoryURL

        // 非读书条目：路由到 NonReadingNoteStoring（闪念.md / <主题>.md），永不写未归类.md（REQ-205）。
        if let target = nonReadingArchiveTarget {
            currentEntry.source = nonReadingSource(for: target)
            currentEntry.chapter = nil
            let noteFileURL = dir.appendingPathComponent("\(target.sanitizedFileName).md", isDirectory: false)
            do {
                let entry = try entryByMaterializingAttachments(
                    currentEntry,
                    references: references,
                    noteFileURL: noteFileURL
                )
                let doc = try nonReadingStore.upsertEntry(entry, target: target, in: dir)
                unorganizedEntries = doc.entries.filter { $0.status == .raw }
                saveState = .saved(Date())
                rollbackRemovedAssetFiles(noteFileURL: doc.fileURL)
            } catch {
                saveState = .error("无法写入笔记目录：\(dir.path)")
            }
            return
        }

        currentEntry.source = .reading
        let title = effectiveBookTitle()
        let context = ReadingContext(
            sourceApp: sourceApp,
            bundleIdentifier: bundleIdentifier,
            bookTitle: title,
            chapter: chapter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : chapter,
            author: author,
            sourceURL: sourceURL,
            isFallbackUnclassified: isFallbackUnclassified
        )
        let noteFileURL = dir.appendingPathComponent("\(FilenameSanitizer.sanitize(title)).md", isDirectory: false)

        do {
            let entry = try entryByMaterializingAttachments(
                currentEntry,
                references: references,
                noteFileURL: noteFileURL
            )
            let doc = try noteStore.upsertEntry(entry, context: context, in: dir)
            unorganizedEntries = doc.entries.filter { $0.status == .raw }
            saveState = .saved(Date())
            rollbackRemovedAssetFiles(noteFileURL: doc.fileURL)
        } catch {
            saveState = .error("无法写入笔记目录：\(dir.path)")
        }
    }

    // MARK: - Attachment Archive / Rollback Helpers

    /// 当前条目应归档 / 复制的图片引用：优先取内存附件项；会话结束后沿用清空前记住的引用保证重复落盘内容一致。
    private var currentEntryAttachmentReferences: [AttachmentReference] {
        if attachments.isEmpty, !clearedSessionReferences.isEmpty {
            return clearedSessionReferences
        }
        return attachments.compactMap(\.reference)
    }

    // MARK: - Archived Entry Attachment Hydration

    /// 从归档条目的正文解析 `![](assets/<文件名>)` 行：从编辑区剥离路径行，按笔记同级 `assets/` 还原缩略图附件项。
    /// 仅解析文件存在且文件名合规的 `assets/` 相对引用；其它文本（外链、缺失文件、普通正文）原样保留。
    private func hydrateArchivedAttachments(
        from thought: String
    ) -> (thought: String, items: [DraftAttachmentItem], sourceURLs: [String: URL]) {
        guard thought.contains("![") else {
            return (thought, [], [:])
        }
        let assetsDirectory = preferencesStore.current.notesDirectoryURL
            .appendingPathComponent(NoteAttachmentStore.assetsDirectoryName, isDirectory: true)
        let lines = thought.components(separatedBy: "\n")
        var keptLines: [String] = []
        var items: [DraftAttachmentItem] = []
        var sourceURLs: [String: URL] = [:]

        for line in lines {
            guard let fileName = Self.assetFileName(inPureImageLine: line),
                  let format = Self.attachmentFormat(forFileName: fileName),
                  let fileURL = NoteAttachmentStore.fileURL(for: fileName, in: assetsDirectory),
                  FileManager.default.fileExists(atPath: fileURL.path),
                  let data = try? Data(contentsOf: fileURL) else {
                keptLines.append(line)
                continue
            }
            let reference = AttachmentReference(
                id: UUID().uuidString,
                fileName: fileName,
                format: format
            )
            let thumbnail = imageNormalizer.thumbnail(
                for: data,
                maxPixel: attachmentThumbnailMaxPixel
            )
            items.append(
                DraftAttachmentItem(
                    id: reference.id,
                    reference: reference,
                    thumbnail: thumbnail
                )
            )
            sourceURLs[fileName] = fileURL
        }

        guard !items.isEmpty else {
            return (thought, [], [:])
        }

        var cleanedThought = keptLines.joined(separator: "\n")
        while let last = cleanedThought.last,
              last == "\n" || last == "\r" || last == " " || last == "\t" {
            cleanedThought.removeLast()
        }
        return (cleanedThought, items, sourceURLs)
    }

    private static func assetFileName(inPureImageLine line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("!["), trimmed.hasSuffix(")"),
              let separator = trimmed.range(of: "](") else {
            return nil
        }
        var target = String(trimmed[separator.upperBound..<trimmed.index(before: trimmed.endIndex)])
            .trimmingCharacters(in: .whitespaces)
        guard !target.contains("\n"), !target.contains("\r") else { return nil }
        if target.hasPrefix("<"), target.hasSuffix(">") {
            target = String(target.dropFirst().dropLast())
        }
        let prefix = "\(NoteAttachmentStore.assetsDirectoryName)/"
        guard target.hasPrefix(prefix) else { return nil }
        let fileName = String(target.dropFirst(prefix.count))
        guard AttachmentFileNamePolicy.isValidFileName(fileName),
              attachmentFormat(forFileName: fileName) != nil else {
            return nil
        }
        return fileName
    }

    private static func attachmentFormat(forFileName fileName: String) -> AttachmentFormat? {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "png":
            return .png
        case "jpg":
            return .jpeg
        case "gif":
            return .gif
        default:
            return nil
        }
    }

    /// 组合条目正文：`thought` +（有附件时空一行）+ 每条 `![](assets/<fileName>)` 一行。
    private func archivedEntry(from entry: QuickNoteEntry, references: [AttachmentReference]) -> QuickNoteEntry {
        guard !references.isEmpty else { return entry }
        var updated = entry
        let imageLines = references.map { reference -> String in
            let fileName = archivedFileNameByStagedFileName[reference.fileName] ?? reference.fileName
            return MarkdownImageSyntax.imageLine(
                path: "\(NoteAttachmentStore.assetsDirectoryName)/\(fileName)"
            )
        }.joined(separator: "\n")
        let baseThought = entry.thought.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.thought = baseThought.isEmpty ? imageLines : "\(baseThought)\n\n\(imageLines)"
        return updated
    }

    /// 把暂存图片 `materialize` 到笔记文件同级 `assets/` 并组合正文；任一步失败抛出以便保留草稿与暂存文件。
    private func entryByMaterializingAttachments(
        _ entry: QuickNoteEntry,
        references: [AttachmentReference],
        noteFileURL: URL
    ) throws -> QuickNoteEntry {
        guard !references.isEmpty else { return entry }
        let assetsDirectory = noteFileURL
            .deletingLastPathComponent()
            .appendingPathComponent(NoteAttachmentStore.assetsDirectoryName, isDirectory: true)

        for reference in references {
            if let hydratedURL = hydratedArchiveFileURLs[reference.fileName],
               isInSameAssetsDirectory(hydratedURL, assetsDirectory),
               FileManager.default.fileExists(atPath: hydratedURL.path) {
                // 切换条目还原的既有归档图片：目标 `assets/` 内文件已存在，直接保留原文件名与字节。
                archivedFileNameByStagedFileName[reference.fileName] = reference.fileName
                continue
            }
            let sourceURL = stagedFileURL(for: reference.fileName)
            guard let data = try? Data(contentsOf: sourceURL) else {
                throw NoteStorageError.readFailed("无法读取草稿图片暂存文件：\(reference.fileName)")
            }
            let materialized = try NoteAttachmentStore.materialize(
                data: data,
                format: reference.format,
                pixelWidth: reference.pixelWidth,
                pixelHeight: reference.pixelHeight,
                into: assetsDirectory
            )
            archivedFileNameByStagedFileName[reference.fileName] = materialized.fileName
        }
        return archivedEntry(from: entry, references: references)
    }

    /// 归档成功后回滚已移除附件：仅当该笔记文件全文不再引用该 `fileName` 时定向删除 `assets/` 文件。
    private func rollbackRemovedAssetFiles(noteFileURL: URL) {
        guard !pendingRemovedFileNames.isEmpty else { return }
        let assetsDirectory = noteFileURL
            .deletingLastPathComponent()
            .appendingPathComponent(NoteAttachmentStore.assetsDirectoryName, isDirectory: true)
        let content = (try? String(contentsOf: noteFileURL, encoding: .utf8)) ?? ""
        for stagedFileName in Array(pendingRemovedFileNames) {
            let fileName = archivedFileNameByStagedFileName[stagedFileName] ?? stagedFileName
            if !content.contains(fileName) {
                NoteAttachmentStore.removeFile(named: fileName, in: assetsDirectory)
                pendingRemovedFileNames.remove(stagedFileName)
            }
        }
    }

    private func stagedFileURL(for fileName: String) -> URL {
        stagedFileURLs[fileName]
            ?? hydratedArchiveFileURLs[fileName]
            ?? attachmentStaging.quickNoteAssetsDirectory.appendingPathComponent(fileName, isDirectory: false)
    }

    private func isInSameAssetsDirectory(_ fileURL: URL, _ assetsDirectory: URL) -> Bool {
        fileURL.standardizedFileURL.deletingLastPathComponent().standardizedFileURL
            == assetsDirectory.standardizedFileURL
    }

    /// 按当前会话附件项引用计数删除暂存文件：仍有其它附件项引用同一 `fileName` 时保留。
    private func discardStagedFileIfUnreferenced(fileName: String) {
        let stillReferenced = attachments.contains { $0.reference?.fileName == fileName }
        guard !stillReferenced else { return }
        let url = stagedFileURLs[fileName]
            ?? attachmentStaging.quickNoteAssetsDirectory.appendingPathComponent(fileName, isDirectory: false)
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
        stagedFileURLs.removeValue(forKey: fileName)
    }

    /// 会话结束 / 条目切换：`flushPendingSave` 之后清空附件项并删除无引用暂存文件。
    /// - `rememberReferences`: 收起浮窗后 `currentEntry` 仍保留，记住引用使重复归档不丢图片行；
    /// - `retainOnError`: 归档失败时保留附件 / 缩略图 / 暂存文件以便重试（`saveState == .error`）。
    private func clearAttachmentsAfterFlush(rememberReferences: Bool, retainOnError: Bool = false) {
        if case .error = saveState, retainOnError { return }
        let hasLiveAttachments = !attachments.isEmpty || !attachmentTasks.isEmpty
        if hasLiveAttachments {
            let references = attachments.compactMap(\.reference)
            for task in attachmentTasks.values {
                task.cancel()
            }
            attachmentTasks.removeAll()
            attachments.removeAll()
            let fileNames = Set(stagedFileURLs.keys).union(references.map(\.fileName))
            for fileName in fileNames {
                discardStagedFileIfUnreferenced(fileName: fileName)
            }
            if rememberReferences {
                clearedSessionReferences = references
            }
        }
        if !rememberReferences {
            clearedSessionReferences = []
            hydratedArchiveFileURLs.removeAll()
        }
    }

    private func finishAttachmentPreparation(itemID: String, outcome: AttachmentPreparationOutcome) {
        attachmentTasks.removeValue(forKey: itemID)

        switch outcome {
        case let .ready(prepared):
            stagedFileURLs[prepared.reference.fileName] = prepared.stagedFileURL
            guard let index = attachments.firstIndex(where: { $0.id == itemID }) else {
                discardStagedFileIfUnreferenced(fileName: prepared.reference.fileName)
                return
            }
            attachments[index].reference = prepared.reference
            attachments[index].thumbnail = prepared.thumbnail
            attachments[index].failureMessage = nil
            scheduleDebouncedSave()

        case .normalizationFailed:
            attachments.removeAll { $0.id == itemID }
            presentAttachmentNotice("无法读取剪贴板图片")

        case let .stagingFailed(detail):
            attachments.removeAll { $0.id == itemID }
            presentAttachmentNotice("无法暂存剪贴板图片：\(detail)")

        case let .cancelled(stagedFileURL):
            if let stagedFileURL {
                let fileName = stagedFileURL.lastPathComponent
                stagedFileURLs[fileName] = stagedFileURL
                discardStagedFileIfUnreferenced(fileName: fileName)
            }
        }
    }

    private func presentAttachmentNotice(_ message: String) {
        attachmentNoticeMessage = message
        showCopyFeedback(message)
    }

    /// 后台执行归一化 → 暂存落盘 → 缩略图（非隔离 async 函数运行在全局并发执行器，不阻塞主线程）。
    private nonisolated static func prepareAttachment(
        snapshot: ClipboardImageSnapshot,
        normalizer: any ImageFormatNormalizing,
        assetsDirectory: URL
    ) async -> AttachmentPreparationOutcome {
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
            maxPixel: attachmentThumbnailMaxPixel
        )
        return .ready(
            PreparedAttachment(reference: reference, thumbnail: thumbnail, stagedFileURL: fileURL)
        )
    }

    private func normalizedCurrentEntryForNonReading(target: NonReadingArchiveTarget) -> QuickNoteEntry {
        var entry = currentEntry
        entry.source = nonReadingSource(for: target)
        entry.chapter = nil
        return archivedEntry(from: entry, references: currentEntryAttachmentReferences)
    }

    private func nonReadingSource(for target: NonReadingArchiveTarget) -> QuickNoteSource {
        switch target {
        case .flash:
            return .flash
        case .agentConversation:
            return .agentConversation(appName: resolvedAppName)
        }
    }

    private func sourceForCurrentMode() -> QuickNoteSource {
        nonReadingArchiveTarget.map { nonReadingSource(for: $0) } ?? .reading
    }

    private var resolvedAppName: String {
        if case let .nonReading(appName, _) = resolvedContext {
            return appName
        }
        return sourceApp
    }

    /// 会话主题空白时回退为来源应用名；两者皆空时由 `NonReadingArchiveTarget` 兜底为「Agent 对话」。
    private func effectiveAgentTopic(fallbackAppName: String) -> String {
        let trimmedTopic = agentTopic.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTopic.isEmpty { return trimmedTopic }
        return fallbackAppName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func effectiveBookTitle() -> String {
        let trimmed = bookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未归类" : trimmed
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

    private func startPermissionWatchIfNeeded() {
        guard isPanelVisible, permissionBannerMessage != nil else { return }
        guard permissionWatchTask == nil else { return }

        permissionWatchTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(for: self.permissionPollInterval)
                guard !Task.isCancelled else { break }
                guard self.isPanelVisible, self.permissionBannerMessage != nil else { break }
                self.refreshPermissions()
            }
            self?.permissionWatchTask = nil
        }
    }

    private func stopPermissionWatch() {
        permissionWatchTask?.cancel()
        permissionWatchTask = nil
    }
}

/// 当注入的 `ContextCapturing` 未实现 `ForegroundContextResolving` 时的兜底映射：
/// 非兜底结果 → `.reading`；兜底未归类 → 丢弃窗口标题，仅保留来源应用名与 bundle id 的 `.nonReading`。
private struct ContextCapturerForegroundResolver: ForegroundContextResolving {
    let capturer: ContextCapturing

    func resolveForegroundContext() async -> ResolvedContext {
        let context = await capturer.captureActiveReadingContext()
        guard context.isFallbackUnclassified else {
            return .reading(context)
        }
        return .nonReading(
            appName: context.sourceApp,
            bundleIdentifier: context.bundleIdentifier
        )
    }
}

/// 缩略图最大边（`design.md` 2.2.2：固定 256px）。
private let attachmentThumbnailMaxPixel = 256

/// 后台附件准备结果（跨执行器回传主线程）。
private enum AttachmentPreparationOutcome: Sendable {
    case ready(PreparedAttachment)
    case normalizationFailed
    case stagingFailed(String)
    case cancelled(stagedFileURL: URL?)
}
