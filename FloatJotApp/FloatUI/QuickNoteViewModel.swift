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
        debounceDuration: Duration = .milliseconds(500),
        permissionPollInterval: Duration = .seconds(1)
    ) {
        self.contextCapturer = contextCapturer
        self.noteStore = noteStore
        self.promptAssembler = promptAssembler
        self.clipboard = clipboard
        self.preferencesStore = preferencesStore
        self.debounceDuration = debounceDuration
        self.permissionPollInterval = permissionPollInterval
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
        let context = await contextCapturer.captureActiveReadingContext()
        applyReadingContext(context)
        refreshPermissions(context: context)
        reloadUnorganizedEntries()
    }

    /// 从零重新评估系统权限并更新或清除顶部提示条。
    public func refreshPermissions(context: ReadingContext? = nil) {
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
            permissionBannerMessage = "未授予浏览器「自动化」权限，已自动降级为「\(bookTitle)」。"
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
        currentEntry = QuickNoteEntry(
            chapter: chapter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : chapter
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

    private func prepareEntryForNewSession(quote: String?) {
        if !currentEntry.isEmpty {
            flushPendingSave()
        }
        let cleanQuote = quote?.trimmingCharacters(in: .whitespacesAndNewlines)
        currentEntry = QuickNoteEntry(
            chapter: chapter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : chapter,
            quote: (cleanQuote?.isEmpty == false) ? cleanQuote : nil,
            thought: ""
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

    private func reloadUnorganizedEntries() {
        let dir = preferencesStore.current.notesDirectoryURL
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
