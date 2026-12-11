import Foundation
import NoteCore
import Testing
@testable import FloatJot

private final class SpyClipboard: ClipboardWriting, @unchecked Sendable {
    var writtenTexts: [String] = []
    var lastText: String? { writtenTexts.last }

    func writePlainText(_ text: String) {
        writtenTexts.append(text)
    }
}

@MainActor
private final class SpyPanelController: PanelControlling {
    var isVisible: Bool = false
    var events: [String] = []

    func showAndFocus() {
        isVisible = true
        events.append("showAndFocus")
    }

    func hide() {
        isVisible = false
        events.append("hide")
    }

    func toggle() {
        if isVisible { hide() } else { showAndFocus() }
    }
}

private struct MockMarkdownContextProvider: MarkdownEditorContextProviding {
    let handler: @Sendable () async throws -> MarkdownDocumentContext
    func currentMarkdownDocument() async throws -> MarkdownDocumentContext {
        try await handler()
    }
}

private final class StubContextCapturer: ContextCapturing, @unchecked Sendable {
    var snapshot: PermissionSnapshot
    var openedSettings: [PermissionKind] = []

    init(accessibilityGranted: Bool = true) {
        self.snapshot = PermissionSnapshot(accessibilityGranted: accessibilityGranted)
    }

    func captureActiveReadingContext() async -> ReadingContext {
        ReadingContext(sourceApp: "Safari", bookTitle: "速记书名")
    }

    func captureSelectedText() async -> SelectionCaptureResult {
        .captured("速记摘录")
    }

    func checkPermissions() -> PermissionSnapshot {
        snapshot
    }

    func openSystemPermissionSettings(_ kind: PermissionKind) {
        openedSettings.append(kind)
    }
}

@Suite("002-prompt-board 端到端集成测试")
struct PromptBoardIntegrationTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PromptBoardIntegration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makePreferencesStore() -> (UserDefaultsPreferencesStore, String) {
        let suite = "PromptBoardIntegrationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (UserDefaultsPreferencesStore(userDefaults: defaults), suite)
    }

    // MARK: - AC-101: 双标签切换与草稿持久化恢复

    @Test("AC-101: 切标签不丢内容、防抖自动保存草稿，重启重建 ViewModel 原样恢复")
    @MainActor
    func testTabSwitchAndDraftPersistenceAcrossRestart() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let (prefs, suite) = makePreferencesStore()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let draftURL = dir.appendingPathComponent("PromptBoard/draft.txt")
        let draftStore = FilePromptBoardDraftStore(storageURL: draftURL)
        let clipboard = SpyClipboard()
        let stubContext = StubContextCapturer()

        let vm = PromptBoardViewModel(
            markdownContextProvider: MockMarkdownContextProvider { MarkdownDocumentContext() },
            draftStore: draftStore,
            clipboard: clipboard,
            preferencesStore: prefs,
            contextCapturer: stubContext,
            debounceDuration: .milliseconds(40)
        )

        vm.selectTab(.promptBoard)
        vm.updateDraftText("请帮我审视：\n@/Users/foo/调研报告.md#架构选型")

        // 切回速记标签，立即触发 flush
        vm.selectTab(.quickNote)
        #expect(vm.activeTab == .quickNote)
        #expect(FileManager.default.fileExists(atPath: draftURL.path))

        // 模拟 App 重启：用同一 draftStore 重建 ViewModel
        let restartedVM = PromptBoardViewModel(
            markdownContextProvider: MockMarkdownContextProvider { MarkdownDocumentContext() },
            draftStore: draftStore,
            clipboard: clipboard,
            preferencesStore: prefs,
            contextCapturer: stubContext
        )
        #expect(restartedVM.draftText == "请帮我审视：\n@/Users/foo/调研报告.md#架构选型")
        #expect(restartedVM.referenceCount == 1)

        // 重置草稿
        restartedVM.resetDraft()
        #expect(restartedVM.draftText.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: draftURL.path))
    }

    // MARK: - AC-102 / AC-103 / AC-104: 快捷键插入引用闭环 + 两种复制模式

    @Test("AC-102/103/104: Typora 选区快捷键先采再显，插入 @路径#章节，引用与展开复制均正确")
    @MainActor
    func testHotkeyInsertReferenceAndBothCopyModes() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let (prefs, suite) = makePreferencesStore()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        // 真实写入含中文与空格的 .md 文件（兼验 AC-112）
        let mdURL = dir.appendingPathComponent("调研 报告 (v1.5).md")
        let markdownContent = """
        # 技术调研

        ## 竞品对比

        竞品 A 偏重重型知识库，FloatJot 聚焦轻量化阅读与 Prompt 组织。

        ## 总结

        保持零 API Key 本地优先。
        """
        try markdownContent.write(to: mdURL, atomically: true, encoding: .utf8)

        let panel = SpyPanelController()
        let clipboard = SpyClipboard()
        let draftStore = FilePromptBoardDraftStore(storageURL: dir.appendingPathComponent("draft.txt"))

        let provider = MockMarkdownContextProvider {
            await MainActor.run {
                panel.events.append("capture")
            }
            return MarkdownDocumentContext(
                filePath: mdURL.path,
                fileName: mdURL.lastPathComponent,
                selectedText: "FloatJot 聚焦轻量化阅读",
                isAccessibilityDenied: false,
                isSupportedMarkdownEditor: true
            )
        }

        let vm = PromptBoardViewModel(
            markdownContextProvider: provider,
            draftStore: draftStore,
            clipboard: clipboard,
            preferencesStore: prefs,
            contextCapturer: StubContextCapturer()
        )
        vm.activeTab = .promptBoard
        vm.updateDraftText("请根据以下章节提炼核心卖点：\n")
        vm.selectedRange = NSRange(location: (vm.draftText as NSString).length, length: 0)

        // 触发快捷键复用入口
        await vm.handleHotkeyInsertReference(panelController: panel)

        // 验证防焦点竞争顺序：先 capture 再 showAndFocus
        #expect(panel.events == ["capture", "showAndFocus"])
        #expect(panel.isVisible)

        // AC-102：插入的是引用标记而非原文
        let expectedMark = "@\(mdURL.path)#竞品对比"
        #expect(vm.draftText.contains(expectedMark))
        #expect(!vm.draftText.contains("竞品 A 偏重重型知识库"))

        // AC-103：默认引用模式复制
        #expect(vm.copyMode == .reference)
        vm.copyToPasteboard()
        #expect(clipboard.lastText == "请根据以下章节提炼核心卖点：\n\(expectedMark)")

        // AC-104：展开模式复制
        vm.setCopyMode(.expand)
        vm.copyToPasteboard()
        let expanded = clipboard.lastText ?? ""
        #expect(expanded.contains("请根据以下章节提炼核心卖点："))
        #expect(expanded.contains("## 竞品对比"))
        #expect(expanded.contains("竞品 A 偏重重型知识库"))
        #expect(!expanded.contains("## 总结"))
    }

    // MARK: - AC-106 / AC-109 / AC-110 / AC-111: 权限降级、非 Markdown 编辑器、边界场景

    @Test("AC-106/109/110/111: 权限缺失与非 Markdown 降级手动补路径，空白板/空选区不生垃圾")
    @MainActor
    func testPermissionDegradationAndEdgeCases() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let (prefs, suite) = makePreferencesStore()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let clipboard = SpyClipboard()
        let draftStore = FilePromptBoardDraftStore(storageURL: dir.appendingPathComponent("draft.txt"))
        let stubCtx = StubContextCapturer(accessibilityGranted: false)

        // 1. 空白板复制不产生垃圾内容（AC-111）
        let deniedVM = PromptBoardViewModel(
            markdownContextProvider: MockMarkdownContextProvider {
                MarkdownDocumentContext(
                    filePath: nil,
                    fileName: "未归类.md",
                    selectedText: nil,
                    isAccessibilityDenied: true,
                    isSupportedMarkdownEditor: true
                )
            },
            draftStore: draftStore,
            clipboard: clipboard,
            preferencesStore: prefs,
            contextCapturer: stubCtx
        )
        deniedVM.copyToPasteboard()
        #expect(clipboard.writtenTexts.isEmpty)

        // 2. 无辅助功能权限采集 → 不崩溃，弹出手动路径兜底 + 权限提示（AC-106）
        await deniedVM.captureAndInsertReference()
        #expect(deniedVM.isAccessibilityDenied)
        #expect(deniedVM.manualPathPromptVisible)
        #expect(deniedVM.manualPathHintFileName == "未归类.md")
        #expect(deniedVM.draftText.isEmpty)

        // 3. 手动填入不存在路径仍可插入引用，展开模式输出明确占位（AC-109）
        deniedVM.manualPathInput = "/tmp/nonexistent-floatjot-file.md"
        deniedVM.confirmManualPathInsertion()
        #expect(deniedVM.draftText == "@/tmp/nonexistent-floatjot-file.md")
        deniedVM.setCopyMode(.expand)
        deniedVM.copyToPasteboard()
        #expect(clipboard.lastText == "[引用文件不存在：/tmp/nonexistent-floatjot-file.md]")

        // 4. 非 Markdown 编辑器前台 → 降级为手动输入路径（AC-110）
        let nonMdVM = PromptBoardViewModel(
            markdownContextProvider: MockMarkdownContextProvider {
                MarkdownDocumentContext(
                    filePath: nil,
                    fileName: nil,
                    selectedText: nil,
                    isAccessibilityDenied: false,
                    isSupportedMarkdownEditor: false
                )
            },
            draftStore: FilePromptBoardDraftStore(storageURL: dir.appendingPathComponent("draft2.txt")),
            clipboard: clipboard,
            preferencesStore: prefs,
            contextCapturer: StubContextCapturer(accessibilityGranted: true)
        )
        await nonMdVM.captureAndInsertReference()
        #expect(nonMdVM.manualPathPromptVisible)
        #expect(nonMdVM.statusBannerMessage?.contains("非受支持的 Markdown 编辑器") == true)

        // 5. 有路径但无选区 → 不插入空标记（AC-111）
        let emptySelVM = PromptBoardViewModel(
            markdownContextProvider: MockMarkdownContextProvider {
                MarkdownDocumentContext(
                    filePath: "/tmp/some.md",
                    fileName: "some.md",
                    selectedText: "   \n ",
                    isAccessibilityDenied: false,
                    isSupportedMarkdownEditor: true
                )
            },
            draftStore: FilePromptBoardDraftStore(storageURL: dir.appendingPathComponent("draft3.txt")),
            clipboard: clipboard,
            preferencesStore: prefs,
            contextCapturer: StubContextCapturer(accessibilityGranted: true)
        )
        await emptySelVM.captureAndInsertReference()
        #expect(emptySelVM.draftText.isEmpty)
    }

    // MARK: - Task 4: 偏好设置扩展与实时联动

    @Test("Task 4: 白板默认复制模式与自定义模板持久化，实时同步 ViewModel 且兼容旧版偏好 JSON")
    @MainActor
    func testPromptBoardSettingsPersistenceAndLegacyDecode() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let (prefs, suite) = makePreferencesStore()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let clipboard = SpyClipboard()
        let vm = PromptBoardViewModel(
            markdownContextProvider: MockMarkdownContextProvider { MarkdownDocumentContext() },
            draftStore: FilePromptBoardDraftStore(storageURL: dir.appendingPathComponent("draft.txt")),
            clipboard: clipboard,
            preferencesStore: prefs,
            contextCapturer: StubContextCapturer()
        )

        // 在偏好设置中修改默认复制模式和白板模板
        prefs.update {
            $0.promptBoardCopyMode = .expand
            $0.promptBoardTemplate = "请用中文简洁回答：\n{{prompt}}"
        }
        try? await Task.sleep(for: .milliseconds(30))

        #expect(vm.copyMode == .expand)
        #expect(vm.templateText == "请用中文简洁回答：\n{{prompt}}")

        vm.updateDraftText("总结核心结论")
        vm.copyToPasteboard()
        #expect(clipboard.lastText == "请用中文简洁回答：\n总结核心结论")

        // 重建 PreferencesStore 验证持久化
        let reloadedPrefs = UserDefaultsPreferencesStore(userDefaults: UserDefaults(suiteName: suite)!)
        #expect(reloadedPrefs.current.promptBoardCopyMode == .expand)
        #expect(reloadedPrefs.current.promptBoardTemplate == "请用中文简洁回答：\n{{prompt}}")

        // 向下兼容旧版 v1 JSON（无 promptBoard* 字段）
        let legacyJSON = """
        {
          "notesDirectoryPath": "/tmp/v1-notes",
          "edgeHandleEnabled": true,
          "edgeHandleSide": "right",
          "promptTemplate": "旧模板"
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: legacyJSON)
        #expect(decoded.notesDirectoryPath == "/tmp/v1-notes")
        #expect(decoded.promptBoardCopyMode == .reference)
        #expect(decoded.promptBoardTemplate == "")
    }

    // MARK: - AC-107: 性能验收（常规规模本地 .md 单次展开 <= 200ms）

    @Test("AC-107: 常规规模本地 Markdown 文档单次引用展开耗时 <= 200ms")
    func testExpandPerformanceWithinBudget() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        var sections: [String] = ["# 大型技术调研报告"]
        for i in 1...150 {
            sections.append("## 章节 \(i)\n\n这是第 \(i) 章的正文说明，包含若干关键结论与实现细节。\n")
        }
        let mdURL = dir.appendingPathComponent("large-report.md")
        try sections.joined(separator: "\n").write(to: mdURL, atomically: true, encoding: .utf8)

        let draft = "请对比：\n@\(mdURL.path)#章节 42\n@\(mdURL.path)#章节 128"
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            let output = PromptRenderer.render(draft, mode: .expand) { path in
                try String(contentsOfFile: path, encoding: .utf8)
            }
            #expect(output.contains("这是第 42 章的正文说明"))
            #expect(output.contains("这是第 128 章的正文说明"))
        }

        #expect(elapsed < .milliseconds(200))
    }
}
