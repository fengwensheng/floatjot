import Foundation
import NoteCore
import Testing
@testable import FloatJot

@MainActor
private func quickNoteWaitUntil(
    timeout: TimeInterval = 3,
    _ condition: () -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

private final class MockContextCapturer: ContextCapturing, @unchecked Sendable {
    var contextToReturn: ReadingContext = .unclassified()
    var selectionToReturn: SelectionCaptureResult = .empty
    var permissionsToReturn: PermissionSnapshot = PermissionSnapshot(accessibilityGranted: true)

    var captureContextCallCount = 0
    var captureSelectionCallCount = 0
    var checkPermissionsCallCount = 0
    var openSettingsCallCount = 0

    func captureActiveReadingContext() async -> ReadingContext {
        captureContextCallCount += 1
        return contextToReturn
    }

    func captureSelectedText() async -> SelectionCaptureResult {
        captureSelectionCallCount += 1
        return selectionToReturn
    }

    func checkPermissions() -> PermissionSnapshot {
        checkPermissionsCallCount += 1
        return permissionsToReturn
    }

    func openSystemPermissionSettings(_ kind: PermissionKind) {
        openSettingsCallCount += 1
    }
}

@MainActor
private final class MockPanelController: PanelControlling {
    var isVisible = false
    var showCount = 0
    var hideCount = 0

    func showAndFocus() {
        isVisible = true
        showCount += 1
    }

    func hide() {
        isVisible = false
        hideCount += 1
    }

    func toggle() {
        isVisible ? hide() : showAndFocus()
    }
}

private final class MockClipboardWriter: ClipboardWriting, @unchecked Sendable {
    var lastWritten: String?
    func writePlainText(_ text: String) {
        lastWritten = text
    }
}

@Suite("Task 5: QuickNoteViewModel 编排与复制集成测试 (IT-03 / IT-04)")
struct QuickNoteViewModelTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FloatJotVMTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    private func makeHarness(tempDir: URL) -> (
        vm: QuickNoteViewModel,
        capturer: MockContextCapturer,
        panel: MockPanelController,
        clipboard: MockClipboardWriter,
        prefs: UserDefaultsPreferencesStore,
        cleanup: () -> Void
    ) {
        let suiteName = "VMTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let prefs = UserDefaultsPreferencesStore(userDefaults: defaults)
        prefs.update { $0.notesDirectoryPath = tempDir.path }

        let capturer = MockContextCapturer()
        let panel = MockPanelController()
        let clipboard = MockClipboardWriter()

        let vm = QuickNoteViewModel(
            contextCapturer: capturer,
            noteStore: BookNoteRepository(),
            promptAssembler: PromptAssembler(),
            clipboard: clipboard,
            preferencesStore: prefs,
            debounceDuration: .milliseconds(50),
            permissionPollInterval: .milliseconds(30)
        )

        return (vm, capturer, panel, clipboard, prefs, {
            defaults.removePersistentDomain(forName: suiteName)
        })
    }

    @Test("IT-03: 有选区摘录、无选区摘录、权限缺失手改书名、多条回看与空内容不落盘")
    @MainActor
    func testIT03OrchestrationFlows() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let h = makeHarness(tempDir: tempDir)
        defer { h.cleanup() }

        // 1. 有选区一键摘录 + 自动防抖落盘
        h.capturer.contextToReturn = ReadingContext(
            sourceApp: "Safari",
            bundleIdentifier: "com.apple.Safari",
            bookTitle: "认知觉醒",
            chapter: "第一章",
            sourceURL: "https://weread.qq.com/web/reader/1"
        )
        h.capturer.selectionToReturn = .captured("元认知是人类独有的自我觉察能力。")

        await h.vm.handleQuickExcerpt(panelController: h.panel)
        #expect(h.panel.isVisible)
        #expect(h.vm.currentEntry.quote == "元认知是人类独有的自我觉察能力。")
        #expect(h.vm.bookTitle == "认知觉醒")

        h.vm.updateThought("第一条思考")
        // 触发收起前同步 flush（不等防抖定时器）
        h.vm.flushPendingSave()
        #expect(h.vm.unorganizedEntries.count == 1)

        // 2. 无选区触发摘录 -> 不插入空白引用块
        h.panel.isVisible = false
        h.capturer.selectionToReturn = .empty
        await h.vm.handleQuickExcerpt(panelController: h.panel)
        #expect(h.vm.currentEntry.quote == nil)

        h.vm.updateThought("第二条纯想法")
        let savedSecond = await quickNoteWaitUntil { h.vm.unorganizedEntries.count == 2 }
        #expect(savedSecond)

        // 3. 回看并切换编辑第一条未整理条目
        let first = h.vm.unorganizedEntries[0]
        h.vm.selectEntry(first)
        #expect(h.vm.currentEntry.id == first.id)
        #expect(h.vm.currentEntry.thought == "第一条思考")

        // 4. 权限缺失降级并手动改会话主题（003 起未归类降级为 Agent 对话，不再把窗口标题当书名）
        h.panel.isVisible = false
        h.capturer.permissionsToReturn = PermissionSnapshot(accessibilityGranted: false)
        h.capturer.selectionToReturn = .permissionDenied
        h.capturer.contextToReturn = .unclassified()
        await h.vm.handleQuickExcerpt(panelController: h.panel)
        #expect(h.vm.permissionBannerMessage != nil)
        #expect(h.vm.bookTitle == "")
        h.vm.updateBookTitle("手改书名")
        h.vm.updateThought("降级下也能写")
        h.vm.flushPendingSave()
        #expect(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("手改书名.md").path))

        // 5. 空内容直接收起不落盘
        h.vm.startNewEntry()
        h.vm.updateBookTitle("绝不创建空文件")
        h.vm.flushPendingSave()
        #expect(!FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("绝不创建空文件.md").path))
    }

    @Test("IT-04: 默认未整理汇总复制、仅当前条复制与自定义模板")
    @MainActor
    func testIT04CopyModesAndTemplate() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let h = makeHarness(tempDir: tempDir)
        defer { h.cleanup() }

        let repo = BookNoteRepository()
        let ctx = ReadingContext(sourceApp: "Chrome", bookTitle: "测试之书", sourceURL: "https://weread.qq.com/x")
        _ = try repo.upsertEntry(QuickNoteEntry(id: "e1", quote: "已整理引用", thought: "已整理想法", status: .organized), context: ctx, in: tempDir)
        _ = try repo.upsertEntry(QuickNoteEntry(id: "e2", quote: "未整理引用A", thought: "未整理想法A", status: .raw), context: ctx, in: tempDir)
        _ = try repo.upsertEntry(QuickNoteEntry(id: "e3", quote: nil, thought: "未整理想法B", status: .raw), context: ctx, in: tempDir)

        h.capturer.contextToReturn = ctx
        await h.vm.refreshReadingContextAndEntries()
        h.vm.selectEntry(h.vm.unorganizedEntries[1]) // 选中 e3

        // 默认汇总：排除 e1，包含 e2 和 e3
        h.vm.copyForAI(mode: .allUnorganized)
        let allText = h.clipboard.lastWritten ?? ""
        #expect(!allText.contains("已整理引用"))
        #expect(allText.contains("未整理引用A"))
        #expect(allText.contains("未整理想法B"))

        // 仅当前条 + 自定义模板
        h.prefs.update { $0.promptTemplate = "BOOK={{book}}\n{{notes}}" }
        h.vm.copyForAI(mode: .currentEntryOnly)
        let singleText = h.clipboard.lastWritten ?? ""
        #expect(singleText.hasPrefix("BOOK=测试之书\n"))
        #expect(singleText.contains("未整理想法B"))
        #expect(!singleText.contains("未整理引用A"))

        // 空当前条点击「仅当前条」不得改写剪贴板，也不得复制全部笔记
        h.vm.startNewEntry()
        h.clipboard.lastWritten = "KEEP_ME"
        h.vm.copyForAI(mode: .currentEntryOnly)
        #expect(h.clipboard.lastWritten == "KEEP_ME")

        // 仅有摘录无想法时，「仅当前条」应只复制该单条
        h.vm.updateQuote("只有摘录没有想法")
        h.vm.copyForAI(mode: .currentEntryOnly)
        let quoteOnlyText = h.clipboard.lastWritten ?? ""
        #expect(quoteOnlyText.contains("只有摘录没有想法"))
        #expect(!quoteOnlyText.contains("未整理引用A"))
    }

    @Test("辅助功能授权从 false 变为 true 后顶部权限提示条自动清除")
    @MainActor
    func testPermissionBannerClearsAfterGrant() async {
        let tempDir = try! makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let h = makeHarness(tempDir: tempDir)
        defer { h.cleanup() }

        h.capturer.permissionsToReturn = PermissionSnapshot(accessibilityGranted: false)
        await h.vm.refreshReadingContextAndEntries()
        #expect(h.vm.permissionBannerMessage != nil)

        h.capturer.permissionsToReturn = PermissionSnapshot(accessibilityGranted: true)
        h.vm.refreshPermissions()
        #expect(h.vm.permissionBannerMessage == nil)
        #expect(h.vm.permissionBannerKind == nil)
    }

    @Test("浮窗可见且缺失权限时轻量轮询自动清除提示条，隐藏后停止观察")
    @MainActor
    func testPermissionWatcherClearsBannerAutomaticallyWhenVisible() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let h = makeHarness(tempDir: tempDir)
        defer { h.cleanup() }

        h.capturer.permissionsToReturn = PermissionSnapshot(accessibilityGranted: false)
        h.vm.setPanelVisible(true)
        #expect(h.vm.permissionBannerMessage != nil)
        #expect(h.vm.permissionBannerKind == .accessibility)

        // 不手动调用 refreshPermissions，等待轮询自动发现权限已授予
        h.capturer.permissionsToReturn = PermissionSnapshot(accessibilityGranted: true)
        let cleared = await quickNoteWaitUntil { h.vm.permissionBannerMessage == nil }
        #expect(cleared)
        #expect(h.vm.permissionBannerMessage == nil)
        #expect(h.vm.permissionBannerKind == nil)

        // 隐藏浮窗后停止观察，不应产生异常
        h.vm.setPanelVisible(false)
    }
}

// MARK: - 003-non-reading-capture: Task 4 ViewModel 模式编排集成测试

private final class MockForegroundResolver: ForegroundContextResolving, @unchecked Sendable {
    var resultToReturn: ResolvedContext = .none
    var callCount = 0

    func resolveForegroundContext() async -> ResolvedContext {
        callCount += 1
        return resultToReturn
    }
}

private final class SpyNonReadingStore: NonReadingNoteStoring, @unchecked Sendable {
    private let inner = NonReadingNoteRepository()
    var upsertTargets: [NonReadingArchiveTarget] = []
    var loadTargets: [NonReadingArchiveTarget] = []
    var unorganizedTargets: [NonReadingArchiveTarget] = []

    func loadDocument(
        target: NonReadingArchiveTarget,
        in directory: URL
    ) throws(NoteStorageError) -> BookNoteDocument? {
        loadTargets.append(target)
        return try inner.loadDocument(target: target, in: directory)
    }

    func upsertEntry(
        _ entry: QuickNoteEntry,
        target: NonReadingArchiveTarget,
        in directory: URL
    ) throws(NoteStorageError) -> BookNoteDocument {
        upsertTargets.append(target)
        return try inner.upsertEntry(entry, target: target, in: directory)
    }

    func unorganizedEntries(
        target: NonReadingArchiveTarget,
        in directory: URL
    ) throws(NoteStorageError) -> [QuickNoteEntry] {
        unorganizedTargets.append(target)
        return try inner.unorganizedEntries(target: target, in: directory)
    }
}

private final class SpyNonReadingPromptAssembler: NonReadingPromptAssembling, @unchecked Sendable {
    private let inner = NonReadingPromptAssembler()
    var callCount = 0
    var modes: [CopyMode] = []

    func assemble(
        entries: [QuickNoteEntry],
        mode: CopyMode,
        currentEntryID: String?,
        template: String
    ) -> String {
        callCount += 1
        modes.append(mode)
        return inner.assemble(entries: entries, mode: mode, currentEntryID: currentEntryID, template: template)
    }
}

private final class SpyReadingPromptAssembler: PromptAssembling, @unchecked Sendable {
    private let inner = PromptAssembler()
    var callCount = 0

    func assemble(
        document: BookNoteDocument,
        mode: CopyMode,
        currentEntryID: String?,
        template: String
    ) -> String {
        callCount += 1
        return inner.assemble(document: document, mode: mode, currentEntryID: currentEntryID, template: template)
    }
}

@Suite("Task 4 (003): QuickNoteViewModel 模式编排（落盘 / 未整理列表 / 复制路由）")
struct NonReadingViewModelTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FloatJotNRVMTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    private func makeHarness(
        tempDir: URL,
        suiteName: String,
        preferencesStore: UserDefaultsPreferencesStore? = nil,
        cleanupDomain: Bool = true
    ) -> (
        vm: QuickNoteViewModel,
        capturer: MockContextCapturer,
        resolver: MockForegroundResolver,
        panel: MockPanelController,
        clipboard: MockClipboardWriter,
        nonReadingStore: SpyNonReadingStore,
        nonReadingAssembler: SpyNonReadingPromptAssembler,
        readingAssembler: SpyReadingPromptAssembler,
        prefs: UserDefaultsPreferencesStore,
        cleanup: () -> Void
    ) {
        let defaults = UserDefaults(suiteName: suiteName)!
        let prefs = preferencesStore ?? UserDefaultsPreferencesStore(userDefaults: defaults)
        if preferencesStore == nil {
            prefs.update { $0.notesDirectoryPath = tempDir.path }
        }

        let capturer = MockContextCapturer()
        let resolver = MockForegroundResolver()
        let panel = MockPanelController()
        let clipboard = MockClipboardWriter()
        let nonReadingStore = SpyNonReadingStore()
        let nonReadingAssembler = SpyNonReadingPromptAssembler()
        let readingAssembler = SpyReadingPromptAssembler()

        let vm = QuickNoteViewModel(
            contextCapturer: capturer,
            noteStore: BookNoteRepository(),
            promptAssembler: readingAssembler,
            clipboard: clipboard,
            preferencesStore: prefs,
            nonReadingStore: nonReadingStore,
            nonReadingAssembler: nonReadingAssembler,
            foregroundContextResolver: resolver,
            debounceDuration: .milliseconds(50),
            permissionPollInterval: .milliseconds(30)
        )

        return (vm, capturer, resolver, panel, clipboard, nonReadingStore, nonReadingAssembler, readingAssembler, prefs, {
            if cleanupDomain {
                defaults.removePersistentDomain(forName: suiteName)
            }
        })
    }

    @Test("AC-202 / AC-201: 闪念模式零 ContextCapture 调用、无权限提示、落盘闪念.md 且模式持久化")
    @MainActor
    func testFlashModeZeroCaptureAndPersist() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suiteName = "NRVMTests.flash.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let prefs = UserDefaultsPreferencesStore(userDefaults: defaults)
        prefs.update { $0.notesDirectoryPath = tempDir.path }

        let h = makeHarness(tempDir: tempDir, suiteName: suiteName, preferencesStore: prefs, cleanupDomain: false)
        // 权限未授予 + 存在书场景上下文，验证闪念模式完全不触碰它们
        h.capturer.permissionsToReturn = PermissionSnapshot(accessibilityGranted: false)
        h.capturer.contextToReturn = ReadingContext(sourceApp: "Claude", bookTitle: "不该出现的书名")
        h.resolver.resultToReturn = .nonReading(appName: "Claude", bundleIdentifier: "com.anthropic.claudefordesktop")

        h.vm.setContextMode(.flash)
        #expect(h.vm.contextMode == .flash)
        #expect(h.vm.nonReadingArchiveTarget == .flash)

        await h.vm.refreshReadingContextAndEntries()
        #expect(h.capturer.captureContextCallCount == 0)
        #expect(h.capturer.checkPermissionsCallCount == 0)
        #expect(h.resolver.callCount == 0)
        #expect(h.vm.permissionBannerMessage == nil)
        #expect(h.vm.permissionBannerKind == nil)
        #expect(h.vm.bookTitle == "")
        #expect(h.vm.chapter == "")
        #expect(h.vm.currentEntry.chapter == nil)

        // 闪念模式按快捷摘录也不得调用 captureSelectedText
        await h.vm.handleQuickExcerpt(panelController: h.panel)
        #expect(h.capturer.captureSelectionCallCount == 0)
        #expect(h.capturer.captureContextCallCount == 0)
        #expect(h.capturer.checkPermissionsCallCount == 0)
        #expect(h.vm.permissionBannerMessage == nil)

        // 闪念条目落盘 闪念.md（无 source=flash / 无章节 / 无引用块）
        h.vm.updateThought("闪念想法：把灵感随手记下来")
        h.vm.flushPendingSave()
        #expect(h.vm.saveState != .idle)

        let flashFile = tempDir.appendingPathComponent("闪念.md")
        #expect(FileManager.default.fileExists(atPath: flashFile.path))
        let flashText = try String(contentsOf: flashFile, encoding: .utf8)
        #expect(flashText.contains("闪念想法：把灵感随手记下来"))
        #expect(flashText.contains("source=flash"))
        #expect(!FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("未归类.md").path))
        #expect(h.vm.unorganizedEntries.count == 1)
        #expect(h.vm.unorganizedEntries.first?.source == .flash)
        #expect(h.nonReadingStore.upsertTargets == [.flash])
        // 落盘目标始终没有经过 contextCapturer
        #expect(h.capturer.captureContextCallCount == 0)

        // AC-201: 切到闪念后重建 ViewModel，contextMode 仍为 .flash
        let rebuilt = makeHarness(tempDir: tempDir, suiteName: suiteName, preferencesStore: prefs, cleanupDomain: false)
        #expect(rebuilt.vm.contextMode == .flash)
        // 重建后（模拟再次呼出）仍不触发任何 ContextCapturing 调用与权限提示
        await rebuilt.vm.refreshReadingContextAndEntries()
        #expect(rebuilt.capturer.captureContextCallCount == 0)
        #expect(rebuilt.capturer.checkPermissionsCallCount == 0)
        #expect(rebuilt.vm.permissionBannerMessage == nil)
        #expect(rebuilt.vm.unorganizedEntries.count == 1)

        // 底部状态：切回跟随应用后即可恢复上下文采集
        h.vm.setContextMode(.followFrontmost)
        await h.vm.refreshReadingContextAndEntries()
        #expect(h.resolver.callCount == 1)
        #expect(h.vm.resolvedContext == .nonReading(appName: "Claude", bundleIdentifier: "com.anthropic.claudefordesktop"))
    }

    @Test("AC-203 / AC-209: 跟随应用 + 非阅读降级落 <主题>.md，bookTitle 为空且主题回退/清洗正确")
    @MainActor
    func testFollowFrontmostNonReadingFallbackAndTopicSanitization() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suiteName = "NRVMTests.nonReading.\(UUID().uuidString)"
        let h = makeHarness(tempDir: tempDir, suiteName: suiteName)
        defer { h.cleanup() }

        h.resolver.resultToReturn = .nonReading(
            appName: "Claude",
            bundleIdentifier: "com.anthropic.claudefordesktop"
        )
        await h.vm.refreshReadingContextAndEntries()
        #expect(h.vm.contextMode == .followFrontmost)
        #expect(h.vm.resolvedContext == .nonReading(appName: "Claude", bundleIdentifier: "com.anthropic.claudefordesktop"))
        // 非阅读降级绝不把窗口标题当书名（AC-203）
        #expect(h.vm.bookTitle == "")
        #expect(h.vm.sourceApp == "Claude")
        #expect(h.vm.bundleIdentifier == "com.anthropic.claudefordesktop")
        #expect(h.vm.currentSourceDisplayName == "Agent 对话 · Claude")

        // 主题空白 → 回退来源应用名 Claude
        h.vm.updateThought("和 Claude 讨论的接口契约")
        h.vm.flushPendingSave()
        let claudeFile = tempDir.appendingPathComponent("Claude.md")
        #expect(FileManager.default.fileExists(atPath: claudeFile.path))
        let claudeText = try String(contentsOf: claudeFile, encoding: .utf8)
        #expect(claudeText.contains("和 Claude 讨论的接口契约"))
        #expect(claudeText.contains("source=agent"))
        #expect(claudeText.contains("app=Claude"))
        #expect(!FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("未归类.md").path))
        #expect(h.vm.unorganizedEntries.count == 1)
        #expect(h.vm.unorganizedEntries.first?.source == .agentConversation(appName: "Claude"))
        #expect(h.vm.unorganizedEntries.first?.chapter == nil)

        // 主题含中文/空格/非法字符：清洗后落盘（AC-209）
        let rawTopic = "我的 会话/主题:第一版*?<>|"
        h.vm.updateAgentTopic(rawTopic)
        h.vm.flushPendingSave()
        let sanitizedFileName = "\(FilenameSanitizer.sanitize(rawTopic)).md"
        #expect(sanitizedFileName == "我的 会话 主题 第一版.md")
        let topicFile = tempDir.appendingPathComponent(sanitizedFileName)
        #expect(FileManager.default.fileExists(atPath: topicFile.path))
        let topicText = try String(contentsOf: topicFile, encoding: .utf8)
        #expect(topicText.contains("和 Claude 讨论的接口契约"))
        #expect(h.vm.unorganizedEntries.count == 1)
        // 偏好的主题草稿已持久化，且从未写入 未归类.md
        let rebuiltPrefs = UserDefaultsPreferencesStore(
            userDefaults: UserDefaults(suiteName: suiteName)!
        )
        #expect(rebuiltPrefs.current.agentTopicDraft == rawTopic)
        #expect(!FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("未归类.md").path))

        // 前台彻底取不到应用（.none）时：来源记为 Agent 对话，仍不写 未归类.md
        let noneDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: noneDir) }
        let suiteName2 = "NRVMTests.none.\(UUID().uuidString)"
        let h2 = makeHarness(tempDir: noneDir, suiteName: suiteName2)
        defer { h2.cleanup() }
        h2.resolver.resultToReturn = .none
        await h2.vm.refreshReadingContextAndEntries()
        #expect(h2.vm.resolvedContext == .none)
        #expect(h2.vm.bookTitle == "")
        #expect(h2.vm.currentSourceDisplayName == "Agent 对话")
        h2.vm.updateThought("没有任何前台信息时记下的想法")
        h2.vm.flushPendingSave()
        #expect(FileManager.default.fileExists(atPath: noneDir.appendingPathComponent("Agent 对话.md").path))
        #expect(!FileManager.default.fileExists(atPath: noneDir.appendingPathComponent("未归类.md").path))
        #expect(h2.vm.unorganizedEntries.first?.source == .agentConversation(appName: ""))
    }

    @Test("AC-212 / AC-210: 目录不可写落为 saveState == .error 且保留输入；空白条目不落盘不建文件")
    @MainActor
    func testErrorKeepsThoughtAndBlankEntryDoesNotCreateFile() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let h = makeHarness(tempDir: tempDir, suiteName: "NRVMTests.error.\(UUID().uuidString)")
        defer { h.cleanup() }

        // AC-210: 空白条目不落盘、不建文件
        h.vm.setContextMode(.flash)
        await h.vm.refreshReadingContextAndEntries()
        h.vm.updateThought("   \n  ")
        h.vm.flushPendingSave()
        #expect(h.vm.saveState == .idle)
        #expect(!FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("闪念.md").path))
        #expect(h.nonReadingStore.upsertTargets.isEmpty)

        // AC-212: 笔记目录不可用（路径被普通文件占据）时落为 .error 且保留当前输入
        let blockedPath = tempDir.appendingPathComponent("not-a-directory")
        try Data("x".utf8).write(to: blockedPath)
        h.prefs.update { $0.notesDirectoryPath = blockedPath.path }

        h.vm.updateThought("目录不可写时也不能丢的想法")
        h.vm.flushPendingSave()
        guard case let .error(message) = h.vm.saveState else {
            Issue.record("目录不可写时应落为 saveState == .error，实际为 \(h.vm.saveState)")
            return
        }
        #expect(message.contains(blockedPath.path))
        #expect(h.vm.currentEntry.thought == "目录不可写时也不能丢的想法")

        // 复制路径读取失败同样落为 .error 且不影响输入
        h.vm.copyForAI(mode: .allUnorganized)
        #expect(h.clipboard.lastWritten == nil)

        // 空白当前条点击「仅当前条」沿用 v1 提示语义、不改写剪贴板
        h.vm.startNewEntry()
        h.clipboard.lastWritten = "KEEP_ME"
        h.vm.copyForAI(mode: .currentEntryOnly)
        #expect(h.clipboard.lastWritten == "KEEP_ME")
    }

    @Test("AC-205 / AC-213: 复制按当前归档目标路由 NonReadingPromptAssembling / PromptAssembling")
    @MainActor
    func testCopyRoutingBetweenNonReadingAndReading() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. 非读书条目 → NonReadingPromptAssembling
        let h = makeHarness(tempDir: tempDir, suiteName: "NRVMTests.copyNR.\(UUID().uuidString)")
        defer { h.cleanup() }

        h.resolver.resultToReturn = .nonReading(appName: "ChatGPT", bundleIdentifier: "com.openai.chat")
        await h.vm.refreshReadingContextAndEntries()
        h.vm.updateThought("非读书条目正文：先确认接口契约")
        h.vm.flushPendingSave()

        h.vm.copyForAI(mode: .allUnorganized)
        #expect(h.nonReadingAssembler.callCount == 1)
        #expect(h.nonReadingAssembler.modes == [.allUnorganized])
        #expect(h.readingAssembler.callCount == 0)
        let copiedAll = h.clipboard.lastWritten ?? ""
        #expect(copiedAll.contains("非读书条目正文：先确认接口契约"))
        #expect(copiedAll.contains("Agent 对话 · ChatGPT"))
        #expect(copiedAll.contains("来源：Agent 对话 · ChatGPT"))
        #expect(copiedAll.contains("时间："))
        #expect(!copiedAll.contains("{{book}}"))

        h.vm.copyForAI(mode: .currentEntryOnly)
        #expect(h.nonReadingAssembler.callCount == 2)
        #expect(h.nonReadingAssembler.modes == [.allUnorganized, .currentEntryOnly])
        #expect(h.readingAssembler.callCount == 0)
        #expect((h.clipboard.lastWritten ?? "").contains("非读书条目正文：先确认接口契约"))

        // 2. 读书条目（微信读书 / Typora 类前台）→ 仍走 PromptAssembling
        let readingDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: readingDir) }
        let h2 = makeHarness(tempDir: readingDir, suiteName: "NRVMTests.copyReading.\(UUID().uuidString)")
        defer { h2.cleanup() }

        let readingContext = ReadingContext(
            sourceApp: "Safari",
            bundleIdentifier: "com.apple.Safari",
            bookTitle: "认知觉醒",
            chapter: "第一章",
            sourceURL: "https://weread.qq.com/web/reader/1"
        )
        h2.resolver.resultToReturn = .reading(readingContext)
        await h2.vm.refreshReadingContextAndEntries()
        #expect(h2.vm.bookTitle == "认知觉醒")
        #expect(h2.vm.currentEntry.source == .reading)
        h2.vm.updateThought("读书条目想法")
        h2.vm.flushPendingSave()
        #expect(FileManager.default.fileExists(atPath: readingDir.appendingPathComponent("认知觉醒.md").path))

        h2.vm.copyForAI(mode: .allUnorganized)
        #expect(h2.readingAssembler.callCount == 1)
        #expect(h2.nonReadingAssembler.callCount == 0)
        let readingCopied = h2.clipboard.lastWritten ?? ""
        #expect(readingCopied.contains("读书条目想法"))
        #expect(readingCopied.contains("认知觉醒"))
        // v1 读书归档仍走按书文件，未产生任何非读书落点
        #expect(!FileManager.default.fileExists(atPath: readingDir.appendingPathComponent("闪念.md").path))
        #expect(h2.nonReadingStore.upsertTargets.isEmpty)
    }
}

// MARK: - 003-non-reading-capture: Task 5 元数据条交互与端到端集成验证点（design.md 第 5 节）

@Suite("Task 5 (003): 元数据条交互与端到端集成验证点（AC-201～AC-213）")
struct NonReadingMetadataBarIntegrationTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FloatJotBarTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    private func makeHarness(
        tempDir: URL,
        defaults: UserDefaults
    ) -> (
        vm: QuickNoteViewModel,
        capturer: MockContextCapturer,
        resolver: MockForegroundResolver,
        panel: MockPanelController,
        clipboard: MockClipboardWriter,
        nonReadingStore: SpyNonReadingStore,
        nonReadingAssembler: SpyNonReadingPromptAssembler,
        readingAssembler: SpyReadingPromptAssembler,
        prefs: UserDefaultsPreferencesStore
    ) {
        let prefs = UserDefaultsPreferencesStore(userDefaults: defaults)
        prefs.update { $0.notesDirectoryPath = tempDir.path }

        let capturer = MockContextCapturer()
        let resolver = MockForegroundResolver()
        let panel = MockPanelController()
        let clipboard = MockClipboardWriter()
        let nonReadingStore = SpyNonReadingStore()
        let nonReadingAssembler = SpyNonReadingPromptAssembler()
        let readingAssembler = SpyReadingPromptAssembler()

        let vm = QuickNoteViewModel(
            contextCapturer: capturer,
            noteStore: BookNoteRepository(),
            promptAssembler: readingAssembler,
            clipboard: clipboard,
            preferencesStore: prefs,
            nonReadingStore: nonReadingStore,
            nonReadingAssembler: nonReadingAssembler,
            foregroundContextResolver: resolver,
            debounceDuration: .milliseconds(50),
            permissionPollInterval: .milliseconds(30)
        )

        return (vm, capturer, resolver, panel, clipboard, nonReadingStore, nonReadingAssembler, readingAssembler, prefs)
    }

    @Test("IT-5.1 / AC-201 / AC-213: 元数据条三分支展示状态（读书书名+章节 / 非阅读来源标签+会话主题 / 闪念隐藏章节与主题）")
    @MainActor
    func testMetadataBarStateForThreeModes() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suiteName = "BarTests.state.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let h = makeHarness(tempDir: tempDir, defaults: defaults)

        // 1. 默认「跟随应用」+ 读书前台：保持 v1 头部（书名 + 章节），不出现来源标签
        h.resolver.resultToReturn = .reading(
            ReadingContext(
                sourceApp: "Safari",
                bundleIdentifier: "com.apple.Safari",
                bookTitle: "认知觉醒",
                chapter: "第一章"
            )
        )
        await h.vm.refreshReadingContextAndEntries()
        let readingState = h.vm.metadataBarState
        #expect(readingState.mode == .followFrontmost)
        #expect(readingState.fields == .reading(bookTitle: "认知觉醒", chapter: "第一章"))
        #expect(readingState.showsBookField)
        #expect(readingState.showsChapterField)
        #expect(!readingState.showsTopicField)
        #expect(readingState.sourceBadgeText == nil)

        // 2. 切到「闪念」：隐藏章节与主题输入，仅保留「闪念」来源标签
        await h.vm.switchContextMode(.flash)
        let flashState = h.vm.metadataBarState
        #expect(flashState.mode == .flash)
        #expect(flashState.fields == .flash(sourceBadge: "闪念"))
        #expect(!flashState.showsBookField)
        #expect(!flashState.showsChapterField)
        #expect(!flashState.showsTopicField)
        #expect(flashState.sourceBadgeText == "闪念")
        // 视觉去重：分段开关已显示「闪念」，头部补充提示不再是重复的「闪念」文案
        #expect(QuickNoteMetadataBarState.flashModeHintText != flashState.sourceBadgeText)
        #expect(QuickNoteMetadataBarState.flashModeHintText == "不读取前台应用")

        // 3. 切回「跟随应用」+ Claude 非阅读降级：书名输入替换为会话主题 + 来源标签
        h.resolver.resultToReturn = .nonReading(
            appName: "Claude",
            bundleIdentifier: "com.anthropic.claudefordesktop"
        )
        await h.vm.switchContextMode(.followFrontmost)
        let agentState = h.vm.metadataBarState
        #expect(agentState.mode == .followFrontmost)
        #expect(
            agentState.fields == .agentConversation(
                sourceBadge: "Agent 对话 · Claude",
                topic: "",
                topicPlaceholder: "会话主题（默认 Claude）"
            )
        )
        #expect(!agentState.showsBookField)
        #expect(!agentState.showsChapterField)
        #expect(agentState.showsTopicField)
        #expect(agentState.sourceBadgeText == "Agent 对话 · Claude")

        // 前台彻底取不到应用时：来源标签退化为「Agent 对话」，不猜窗口标题
        h.resolver.resultToReturn = .none
        await h.vm.refreshReadingContextAndEntries()
        let noneState = h.vm.metadataBarState
        #expect(noneState.showsTopicField)
        #expect(noneState.sourceBadgeText == "Agent 对话")
        if case let .agentConversation(_, _, placeholder) = noneState.fields {
            #expect(placeholder == "会话主题")
        } else {
            Issue.record("前台缺失时应展示会话主题输入，实际为 \(noneState.fields)")
        }
    }

    @Test("IT-5.1 / AC-201: 分段开关点选即写入偏好、收起再唤出沿用闪念且不触碰笔记库；切回跟随应用重新判定")
    @MainActor
    func testSwitchContextModePersistsAndRefreshes() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suiteName = "BarTests.switch.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let h = makeHarness(tempDir: tempDir, defaults: defaults)
        h.capturer.permissionsToReturn = PermissionSnapshot(accessibilityGranted: false)
        h.resolver.resultToReturn = .nonReading(
            appName: "ChatGPT",
            bundleIdentifier: "com.openai.chat"
        )
        await h.vm.refreshReadingContextAndEntries()
        #expect(h.resolver.callCount == 1)
        #expect(h.vm.contextMode == .followFrontmost)

        // 点选「闪念」：立即写入偏好，不产生额外输入步骤、不写笔记目录、不新增前台判定
        await h.vm.switchContextMode(.flash)
        #expect(h.vm.contextMode == .flash)
        #expect(UserDefaultsPreferencesStore(userDefaults: defaults).current.contextMode == .flash)
        #expect(h.resolver.callCount == 1)
        #expect(h.vm.currentEntry.isEmpty)
        #expect(h.vm.saveState == .idle)
        #expect(h.vm.permissionBannerMessage == nil)
        let contentsAfterSwitch = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        #expect(contentsAfterSwitch.isEmpty)

        // 模拟「收起再唤出」：重建 ViewModel 后仍保持闪念，且唤出流程零 ContextCapture 调用
        let rebuilt = makeHarness(tempDir: tempDir, defaults: defaults)
        #expect(rebuilt.vm.contextMode == .flash)
        await rebuilt.vm.handleTogglePanel(panelController: rebuilt.panel)
        #expect(rebuilt.panel.isVisible)
        #expect(rebuilt.vm.contextMode == .flash)
        #expect(rebuilt.vm.metadataBarState.fields == .flash(sourceBadge: "闪念"))
        #expect(rebuilt.resolver.callCount == 0)
        #expect(rebuilt.capturer.captureContextCallCount == 0)
        #expect(rebuilt.capturer.captureSelectionCallCount == 0)
        #expect(rebuilt.capturer.checkPermissionsCallCount == 0)
        #expect(rebuilt.vm.permissionBannerMessage == nil)

        // 切回「跟随应用」：重新判定前台上下文并恢复对应头部
        rebuilt.resolver.resultToReturn = .nonReading(
            appName: "ChatGPT",
            bundleIdentifier: "com.openai.chat"
        )
        await rebuilt.vm.switchContextMode(.followFrontmost)
        #expect(rebuilt.resolver.callCount == 1)
        #expect(rebuilt.vm.contextMode == .followFrontmost)
        #expect(rebuilt.vm.metadataBarState.sourceBadgeText == "Agent 对话 · ChatGPT")
        #expect(UserDefaultsPreferencesStore(userDefaults: defaults).current.contextMode == .followFrontmost)
    }

    @Test("IT-5.3 / AC-209: 会话主题输入改写即更新偏好草稿与归档目标，空白回退来源应用名，特殊字符经清洗落盘")
    @MainActor
    func testTopicFieldEditingUpdatesDraftAndArchiveTarget() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suiteName = "BarTests.topic.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let h = makeHarness(tempDir: tempDir, defaults: defaults)
        h.resolver.resultToReturn = .nonReading(
            appName: "Claude",
            bundleIdentifier: "com.anthropic.claudefordesktop"
        )
        await h.vm.refreshReadingContextAndEntries()
        #expect(h.vm.nonReadingArchiveTarget == .agentConversation(topic: "Claude"))

        // 主题草稿默认空白：头部展示占位「会话主题（默认 Claude）」，落盘回退 Claude.md
        h.vm.updateThought("默认主题下的想法")
        h.vm.flushPendingSave()
        #expect(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("Claude.md").path))

        // 主题输入改写：立即更新偏好草稿与头部展示文本，并切换归档目标
        let rawTopic = "我的 会话/主题:第一版*?<>|"
        h.vm.updateAgentTopic(rawTopic)
        #expect(UserDefaultsPreferencesStore(userDefaults: defaults).current.agentTopicDraft == rawTopic)
        #expect(h.vm.nonReadingArchiveTarget == .agentConversation(topic: rawTopic))
        guard case let .agentConversation(badge, topic, _) = h.vm.metadataBarState.fields else {
            Issue.record("非阅读模式应展示会话主题输入")
            return
        }
        #expect(badge == "Agent 对话 · Claude")
        #expect(topic == rawTopic)

        h.vm.flushPendingSave()
        let sanitized = "\(FilenameSanitizer.sanitize(rawTopic)).md"
        #expect(sanitized == "我的 会话 主题 第一版.md")
        let topicFile = tempDir.appendingPathComponent(sanitized)
        #expect(FileManager.default.fileExists(atPath: topicFile.path))
        let topicText = try String(contentsOf: topicFile, encoding: .utf8)
        #expect(topicText.contains("默认主题下的想法"))
        #expect(topicText.contains("source=agent"))

        // 主题清空为纯空白：回退为来源应用名，不生成空文件名
        h.vm.updateAgentTopic("   ")
        #expect(h.vm.nonReadingArchiveTarget == .agentConversation(topic: "Claude"))
        h.vm.updateThought("空白主题回退后的想法")
        h.vm.flushPendingSave()
        let claudeText = try String(contentsOf: tempDir.appendingPathComponent("Claude.md"), encoding: .utf8)
        #expect(claudeText.contains("空白主题回退后的想法"))
        let dirContents = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        #expect(!dirContents.contains(".md"))
    }

    @Test("IT-5.1 交互边界: 切换模式时旧草稿落回旧落点，新模式从干净条目开始且不双写目标文件")
    @MainActor
    func testSwitchModeFlushesDraftToOldTargetWithoutCrossWriting() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suiteName = "BarTests.draft.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let h = makeHarness(tempDir: tempDir, defaults: defaults)
        h.resolver.resultToReturn = .reading(
            ReadingContext(sourceApp: "Safari", bookTitle: "认知觉醒", chapter: "第一章")
        )
        await h.vm.refreshReadingContextAndEntries()
        h.vm.updateThought("读书模式未落盘的想法")

        await h.vm.switchContextMode(.flash)
        // 旧草稿已按旧落点落到读书文件
        let bookText = try String(
            contentsOf: tempDir.appendingPathComponent("认知觉醒.md"),
            encoding: .utf8
        )
        #expect(bookText.contains("读书模式未落盘的想法"))
        // 闪念模式从干净条目开始，未创建闪念.md，也未把读书条目带进闪念
        #expect(!FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("闪念.md").path))
        #expect(h.vm.currentEntry.thought.isEmpty)
        #expect(h.vm.currentEntry.source == .flash)
        #expect(h.vm.saveState == .idle)

        h.vm.updateThought("闪念模式的新想法")
        h.vm.flushPendingSave()
        let flashText = try String(
            contentsOf: tempDir.appendingPathComponent("闪念.md"),
            encoding: .utf8
        )
        #expect(flashText.contains("闪念模式的新想法"))
        #expect(!flashText.contains("读书模式未落盘的想法"))
        let bookTextAfter = try String(
            contentsOf: tempDir.appendingPathComponent("认知觉醒.md"),
            encoding: .utf8
        )
        #expect(bookTextAfter == bookText)
    }

    @Test("IT-5.7 / AC-206: 目录中存在历史未归类.md 时可被解析、ViewModel 新写入不改动其字节")
    @MainActor
    func testLegacyUnclassifiedFileStaysReadOnlyAtIntegrationLevel() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let legacyURL = tempDir.appendingPathComponent("未归类.md")
        let legacyContent = """
        ---
        book: 未归类
        ---

        ## 2026-11-01 09:00 · 旧章节
        <!-- readfloat: id=old-1 status=raw -->

        > 历史引用

        历史兜底想法
        """
        try legacyContent.write(to: legacyURL, atomically: true, encoding: .utf8)

        // 历史文件可被 BookMarkdownCodec 正常解析（只读兼容）
        let parsed = BookMarkdownCodec().parse(legacyContent, fallbackTitle: "未归类")
        #expect(parsed.entries.count == 1)
        #expect(parsed.entries.first?.source == .reading)
        #expect(parsed.entries.first?.quote == "历史引用")

        let suiteName = "BarTests.legacy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // 闪念模式写入：只落 闪念.md，未整理列表不混入历史 未归类.md 内容
        let h = makeHarness(tempDir: tempDir, defaults: defaults)
        await h.vm.switchContextMode(.flash)
        h.vm.updateThought("新的闪念条目")
        h.vm.flushPendingSave()
        #expect(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("闪念.md").path))
        #expect(h.vm.unorganizedEntries.map(\.thought) == ["新的闪念条目"])

        // 跟随应用 + 非阅读降级写入：只落 <主题>.md
        h.resolver.resultToReturn = .nonReading(
            appName: "Claude",
            bundleIdentifier: "com.anthropic.claudefordesktop"
        )
        await h.vm.switchContextMode(.followFrontmost)
        h.vm.updateThought("新的 Agent 对话条目")
        h.vm.flushPendingSave()
        #expect(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("Claude.md").path))

        // 历史 未归类.md 字节完全不变
        let legacyAfter = try String(contentsOf: legacyURL, encoding: .utf8)
        #expect(legacyAfter == legacyContent)
    }
}
