import Testing
import Foundation
@testable import NoteCore

@Suite("NoteCore Prompt 白板内核测试")
struct PromptBoardCoreTests {
    private let sampleMarkdown = """
    # 技术调研报告

    这是总体引言。

    ## 架构选型

    我们对比了 **Swift 原生** 与 Electron 方案。

    ```bash
    # 这是代码块里的注释，不是 Markdown 标题
    echo "hello"
    ```

    ### 原生优势

    启动快、内存低，适合常驻菜单栏。

    ## 3.2 竞品对比

    竞品 A 偏重知识库，竞品 B 聚焦 [轻量化工具](https://example.com)。

    ## 总结与下一步

    先落地 v1.5 Prompt 白板。
    """

    // MARK: - Reference Parsing

    @Test("解析 @绝对路径#章节标题、无章节 @路径、多引用与忽略邮箱")
    func testParseReferences() {
        let text = """
        联系 dev@example.com 不应被误识别。
        请对比：
        @/Users/foo/调研报告.md#竞品对比
        @/Users/foo/调研报告.md#3.2 竞品对比
        @/Users/foo/简单文档.md
        行内参考 @/Users/foo/报告.md#架构选型，以及 @/Users/foo/报告.md#总结与下一步。
        """

        let refs = PromptRenderer.parseReferences(in: text)
        #expect(refs.count == 5)
        #expect(refs[0].mark == ReferenceMark(filePath: "/Users/foo/调研报告.md", chapterTitle: "竞品对比"))
        #expect(refs[1].mark == ReferenceMark(filePath: "/Users/foo/调研报告.md", chapterTitle: "3.2 竞品对比"))
        #expect(refs[2].mark == ReferenceMark(filePath: "/Users/foo/简单文档.md", chapterTitle: nil))
        #expect(refs[3].mark == ReferenceMark(filePath: "/Users/foo/报告.md", chapterTitle: "架构选型"))
        #expect(refs[4].mark == ReferenceMark(filePath: "/Users/foo/报告.md", chapterTitle: "总结与下一步"))
    }

    @Test("中文路径、空格（如 iCloud Drive）与括号特殊字符解析")
    func testParseChineseAndSpacesPath() {
        let path = "/Users/vincentfeng/Library/Mobile Documents/com~apple~CloudDocs/notes/调研 报告 (v2).md"
        let text = "请结合 @\(path)#3.2 竞品对比 (2026) 给出重构建议"

        let refs = PromptRenderer.parseReferences(in: text)
        #expect(refs.count == 1)
        #expect(refs[0].mark.filePath == path)
        #expect(refs[0].mark.chapterTitle == "3.2 竞品对比 (2026) 给出重构建议")

        let standalone = "请结合：\n@\(path)#3.2 竞品对比 (2026)\n给出重构建议"
        let refsStandalone = PromptRenderer.parseReferences(in: standalone)
        #expect(refsStandalone.count == 1)
        #expect(refsStandalone[0].mark.filePath == path)
        #expect(refsStandalone[0].mark.chapterTitle == "3.2 竞品对比 (2026)")
    }

    // MARK: - MarkdownHeadingLocator

    @Test("章节定位：精确选区、代码块忽略、内联样式剥离降级与标题本身")
    func testChapterTitleLocator() {
        // 代码块后仍能正确归属到「架构选型」，不会被 `# 这是代码块里的注释` 干扰
        let afterFence = MarkdownHeadingLocator.chapterTitle(for: "echo \"hello\"", in: sampleMarkdown)
        #expect(afterFence == "架构选型")

        // 子章节定位
        let subSection = MarkdownHeadingLocator.chapterTitle(for: "启动快、内存低", in: sampleMarkdown)
        #expect(subSection == "原生优势")

        // 选中带内联语法的纯文本（模拟 Typora WebKit 选区不含 ** 或 [text](url)）
        let plainSelection = MarkdownHeadingLocator.chapterTitle(for: "我们对比了 Swift 原生 与 Electron 方案", in: sampleMarkdown)
        #expect(plainSelection == "架构选型")

        let linkPlainSelection = MarkdownHeadingLocator.chapterTitle(for: "竞品 B 聚焦 轻量化工具", in: sampleMarkdown)
        #expect(linkPlainSelection == "3.2 竞品对比")

        // 选中标题本身
        let headingItself = MarkdownHeadingLocator.chapterTitle(for: "总结与下一步", in: sampleMarkdown)
        #expect(headingItself == "总结与下一步")

        // 找不到或空选区
        #expect(MarkdownHeadingLocator.chapterTitle(for: "   \n ", in: sampleMarkdown) == nil)
        #expect(MarkdownHeadingLocator.chapterTitle(for: "完全不存在的一段话", in: sampleMarkdown) == nil)
    }

    @Test("章节正文截取：包含子标题、遇同级标题截断、末章到文末、缺失返回 nil")
    func testSectionBodyExtraction() {
        let arch = MarkdownHeadingLocator.sectionBody(for: "架构选型", in: sampleMarkdown)
        #expect(arch != nil)
        #expect(arch!.contains("## 架构选型"))
        #expect(arch!.contains("### 原生优势"))
        #expect(arch!.contains("启动快、内存低"))
        #expect(!arch!.contains("## 3.2 竞品对比"))

        let last = MarkdownHeadingLocator.sectionBody(for: "总结与下一步", in: sampleMarkdown)
        #expect(last == "## 总结与下一步\n\n先落地 v1.5 Prompt 白板。")

        let missing = MarkdownHeadingLocator.sectionBody(for: "不存在的章节", in: sampleMarkdown)
        #expect(missing == nil)
    }

    // MARK: - PromptRenderer

    @Test("引用模式与展开模式渲染（含正常、无章节全文件、章节缺失、文件缺失）")
    func testRenderReferenceAndExpandModes() {
        let validPath = "/Users/foo/调研 报告.md"
        let missingPath = "/Users/foo/已删除.md"
        let draft = """
        请分析以下内容：
        @\(validPath)#3.2 竞品对比
        @\(validPath)#不存在的章节
        @\(missingPath)#任意章节
        """

        enum FakeError: Error { case notFound }
        let loader: (String) throws -> String = { path in
            if path == validPath { return sampleMarkdown }
            throw FakeError.notFound
        }

        // 引用模式：原样保留
        let refResult = PromptRenderer.render(draft, mode: .reference, fileLoader: loader)
        #expect(refResult == draft)

        // 展开模式：正常展开 + 缺失占位
        let expandResult = PromptRenderer.render(draft, mode: .expand, fileLoader: loader)
        #expect(expandResult.contains("## 3.2 竞品对比"))
        #expect(expandResult.contains("竞品 A 偏重知识库"))
        #expect(expandResult.contains("[引用章节未找到：\(validPath)#不存在的章节]"))
        #expect(expandResult.contains("[引用文件不存在：\(missingPath)]"))
        #expect(expandResult.hasPrefix("请分析以下内容："))

        // 无章节 @路径：展开整篇文件
        let wholeFile = PromptRenderer.render("全文：\n@\(validPath)", mode: .expand, fileLoader: loader)
        #expect(wholeFile.contains("# 技术调研报告"))
        #expect(wholeFile.contains("先落地 v1.5 Prompt 白板。"))
    }

    @Test("空白板不产生垃圾内容与自定义模板包裹")
    func testEmptyDraftAndTemplateWrapping() {
        let empty = PromptRenderer.render("   \n\t ", mode: .reference, template: "前置模板：\n{{prompt}}") { _ in "" }
        #expect(empty.isEmpty)

        let withPlaceholder = PromptRenderer.render(
            "帮我审视方案",
            mode: .reference,
            template: "你是架构师。\n---\n{{prompt}}\n---"
        ) { _ in "" }
        #expect(withPlaceholder == "你是架构师。\n---\n帮我审视方案\n---")

        let prefixOnly = PromptRenderer.render(
            "帮我审视方案",
            mode: .reference,
            template: "请简洁回答："
        ) { _ in "" }
        #expect(prefixOnly == "请简洁回答：\n\n帮我审视方案")
    }

    // MARK: - PromptBoardDraftStore

    @Test("草稿文件原子持久化与重置")
    func testFileDraftStore() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PromptBoardDraftStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("PromptBoard/draft.txt")
        let store = FilePromptBoardDraftStore(storageURL: fileURL)

        // 初始文件不存在 → 返回空白稿不报错
        #expect(store.load() == PromptBoardDraft(text: ""))

        // 保存并恢复
        let draft = PromptBoardDraft(text: "请看 @/tmp/报告.md#架构选型")
        try store.save(draft)
        #expect(store.load() == draft)

        // 重置后恢复为空
        try store.reset()
        #expect(store.load() == PromptBoardDraft(text: ""))
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test("回归：含顿号/全角括号/方括号的中文标题、紧贴中文引用与行内正文后缀展开")
    func testChinesePunctuationHeadingsAndInlineProseExpand() {
        let doc = """
        # [002-prompt-board] 需求规格（Proposal）

        ## 一、架构与接口（v1.5）

        核心是 NoteCore 纯逻辑内核。

        ## 为什么选 Swift？

        原生启动快。
        """
        let path = "/Users/foo/调研 报告.md"
        let draft = """
        请看@\(path)#一、架构与接口（v1.5）
        再看 @\(path)#为什么选 Swift？ 帮我提炼要点
        还有 @/tmp/不存在的文件.md#幽灵章节
        """

        enum FakeErr: Error { case missing }
        let expanded = PromptRenderer.render(draft, mode: .expand) { p in
            if p == path { return doc }
            throw FakeErr.missing
        }

        #expect(expanded.contains("## 一、架构与接口（v1.5）"))
        #expect(expanded.contains("核心是 NoteCore 纯逻辑内核。"))
        #expect(expanded.contains("## 为什么选 Swift？"))
        #expect(expanded.contains("原生启动快。 帮我提炼要点"))
        #expect(expanded.contains("[引用文件不存在：/tmp/不存在的文件.md]"))
        #expect(!expanded.contains("[引用章节未找到"))
    }
}
