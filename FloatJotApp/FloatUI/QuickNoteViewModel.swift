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

    private var debounceTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private var permissionWatchTask: Task<Void, Never>?
    private var isPanelVisible: Bool = false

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
        permissionPollInterval: Duration = .seconds(1)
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
        self.contextMode = preferencesStore.current.contextMode
        self.agentTopic = preferencesStore.current.agentTopicDraft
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
        let hadDraft = !currentEntry.isEmpty
        if hadDraft {
            flushPendingSave()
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
        currentEntry = entry
        if let ch = entry.chapter {
            chapter = ch
        }
        focusToken += 1
    }

    public func startNewEntry() {
        flushPendingSave()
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
            guard !currentEntry.isEmpty else {
                showCopyFeedback("当前条为空，请先输入想法或摘录")
                return
            }
            flushPendingSave()
            let singleDoc = BookNoteDocument(
                frontmatter: BookFrontmatter(book: title, sourceURL: sourceURL),
                entries: [currentEntry],
                fileURL: dir.appendingPathComponent("\(FilenameSanitizer.sanitize(title)).md")
            )
            let prompt = promptAssembler.assemble(
                document: singleDoc,
                mode: .currentEntryOnly,
                currentEntryID: currentEntry.id,
                template: template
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
            template: template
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
            guard !currentEntry.isEmpty else {
                showCopyFeedback("当前条为空，请先输入想法或摘录")
                return
            }
            flushPendingSave()
            let entry = normalizedCurrentEntryForNonReading(target: target)
            let prompt = nonReadingAssembler.assemble(
                entries: [entry],
                mode: .currentEntryOnly,
                currentEntryID: entry.id,
                template: template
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
            template: template
        )
        clipboard.writePlainText(prompt)
        showCopyFeedback("已复制未整理条目与 Prompt")
    }

    private func prepareEntryForNewSession(quote: String?) {
        if !currentEntry.isEmpty {
            flushPendingSave()
        }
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
        guard !currentEntry.isEmpty else {
            saveState = .idle
            return
        }

        saveState = .saving
        let dir = preferencesStore.current.notesDirectoryURL

        // 非读书条目：路由到 NonReadingNoteStoring（闪念.md / <主题>.md），永不写未归类.md（REQ-205）。
        if let target = nonReadingArchiveTarget {
            currentEntry.source = nonReadingSource(for: target)
            currentEntry.chapter = nil
            do {
                let doc = try nonReadingStore.upsertEntry(currentEntry, target: target, in: dir)
                unorganizedEntries = doc.entries.filter { $0.status == .raw }
                saveState = .saved(Date())
            } catch {
                saveState = .error("无法写入笔记目录：\(dir.path)")
            }
            return
        }

        currentEntry.source = .reading
        let context = ReadingContext(
            sourceApp: sourceApp,
            bundleIdentifier: bundleIdentifier,
            bookTitle: effectiveBookTitle(),
            chapter: chapter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : chapter,
            author: author,
            sourceURL: sourceURL,
            isFallbackUnclassified: isFallbackUnclassified
        )

        do {
            let doc = try noteStore.upsertEntry(currentEntry, context: context, in: dir)
            unorganizedEntries = doc.entries.filter { $0.status == .raw }
            saveState = .saved(Date())
        } catch {
            saveState = .error("无法写入笔记目录：\(dir.path)")
        }
    }

    private func normalizedCurrentEntryForNonReading(target: NonReadingArchiveTarget) -> QuickNoteEntry {
        var entry = currentEntry
        entry.source = nonReadingSource(for: target)
        entry.chapter = nil
        return entry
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
