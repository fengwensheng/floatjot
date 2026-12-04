import Foundation
import NoteCore
import Testing
@testable import FloatJot

private final class MockContextCapturer: ContextCapturing, @unchecked Sendable {
    var contextToReturn: ReadingContext = .unclassified()
    var selectionToReturn: SelectionCaptureResult = .empty
    var permissionsToReturn: PermissionSnapshot = PermissionSnapshot(accessibilityGranted: true)

    func captureActiveReadingContext() async -> ReadingContext { contextToReturn }
    func captureSelectedText() async -> SelectionCaptureResult { selectionToReturn }
    func checkPermissions() -> PermissionSnapshot { permissionsToReturn }
    func openSystemPermissionSettings(_ kind: PermissionKind) {}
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
        try await Task.sleep(for: .milliseconds(90))
        #expect(h.vm.unorganizedEntries.count == 2)

        // 3. 回看并切换编辑第一条未整理条目
        let first = h.vm.unorganizedEntries[0]
        h.vm.selectEntry(first)
        #expect(h.vm.currentEntry.id == first.id)
        #expect(h.vm.currentEntry.thought == "第一条思考")

        // 4. 权限缺失降级并手动修改书名
        h.panel.isVisible = false
        h.capturer.permissionsToReturn = PermissionSnapshot(accessibilityGranted: false)
        h.capturer.selectionToReturn = .permissionDenied
        h.capturer.contextToReturn = .unclassified()
        await h.vm.handleQuickExcerpt(panelController: h.panel)
        #expect(h.vm.permissionBannerMessage != nil)
        #expect(h.vm.bookTitle == "未归类")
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
        try await Task.sleep(for: .milliseconds(120))
        #expect(h.vm.permissionBannerMessage == nil)
        #expect(h.vm.permissionBannerKind == nil)

        // 隐藏浮窗后停止观察，不应产生异常
        h.vm.setPanelVisible(false)
    }
}
