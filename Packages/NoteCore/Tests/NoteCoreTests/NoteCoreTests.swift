import Testing
import Foundation
@testable import NoteCore

@Suite("NoteCore 领域内核与无损归档测试")
struct NoteCoreTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NoteCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - IT-02: 标题解析与文件名清洗

    @Test("微信读书网页版多种标题格式与普通网页解析")
    func testBookTitleParser() {
        let parser = BookTitleParser()

        let weReadStandard = parser.parse(
            windowTitle: "设计心理学 - 第三章 设计的本质 - 微信读书 - Google Chrome",
            url: "https://weread.qq.com/web/reader/123",
            appName: "Google Chrome",
            bundleIdentifier: "com.google.Chrome"
        )
        #expect(weReadStandard.bookTitle == "设计心理学")
        #expect(weReadStandard.chapter == "第三章 设计的本质")
        #expect(!weReadStandard.isFallbackUnclassified)

        let weReadChapterFirst = parser.parse(
            windowTitle: "第4章 交互细节 - 重塑设计 — Safari",
            url: "https://weread.qq.com/web/reader/456",
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari"
        )
        #expect(weReadChapterFirst.bookTitle == "重塑设计")
        #expect(weReadChapterFirst.chapter == "第4章 交互细节")

        let normalWeb = parser.parse(
            windowTitle: "Swift 6 Concurrency Guide - Arc",
            url: "https://swift.org/documentation",
            appName: "Arc",
            bundleIdentifier: "company.thebrowser.Browser"
        )
        #expect(normalWeb.bookTitle == "Swift 6 Concurrency Guide")
        #expect(normalWeb.chapter == nil)
        #expect(!normalWeb.isFallbackUnclassified)

        let emptyFallback = parser.parse(
            windowTitle: "   ",
            url: nil,
            appName: nil,
            bundleIdentifier: nil
        )
        #expect(emptyFallback.bookTitle == "未归类")
        #expect(emptyFallback.isFallbackUnclassified)

        // 微信读书无空格连字符与中文数字章节（如「二 干支符号模型」）
        let weReadCompact = parser.parse(
            windowTitle: "八字入门-微信读书",
            url: "https://weread.qq.com/web/reader/789",
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari"
        )
        #expect(weReadCompact.bookTitle == "八字入门")

        let weReadChineseNumeral = parser.parse(
            windowTitle: "二 干支符号模型 - 命理基础 - 微信读书",
            url: "https://weread.qq.com/web/reader/790",
            appName: "Google Chrome",
            bundleIdentifier: "com.google.Chrome"
        )
        #expect(weReadChineseNumeral.bookTitle == "命理基础")
        #expect(weReadChineseNumeral.chapter == "二 干支符号模型")

        // 微信读书真实四段式标题：<书名> - <章节> - <作者> - 微信读书
        let weReadFourParts = parser.parse(
            windowTitle: "命运的求索——中国命理学简史及推演方法 - 二 干支符号模型 - 陆致极 - 微信读书",
            url: "https://weread.qq.com/web/reader/b00326e0",
            appName: "微信读书",
            bundleIdentifier: "com.google.Chrome.app.magamgmomalmppfcmkgppgboggkfiphd"
        )
        #expect(weReadFourParts.bookTitle == "命运的求索——中国命理学简史及推演方法")
        #expect(weReadFourParts.chapter == "二 干支符号模型")
        #expect(weReadFourParts.author == "陆致极")
        #expect(!weReadFourParts.isFallbackUnclassified)
    }

    @Test("非法文件名与路径穿越清洗及超长截断")
    func testFilenameSanitizer() {
        #expect(FilenameSanitizer.sanitize("../etc/passwd:test*book?") == "etc passwd test book")
        #expect(FilenameSanitizer.sanitize("///...///") == "未归类")

        let longTitle = String(repeating: "书", count: 100)
        let sanitizedLong = FilenameSanitizer.sanitize(longTitle)
        #expect(sanitizedLong.count == 80)
    }

    // MARK: - IT-01: 无损局部写回与外部手改兼容

    @Test("单书归档、同 ID 原地防抖更新、外部手改与 status: organized 兼容")
    func testLosslessUpsertAndExternalEdits() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let repo = BookNoteRepository()
        let context = ReadingContext(
            sourceApp: "Safari",
            bundleIdentifier: "com.apple.Safari",
            bookTitle: "置身事内",
            chapter: "第一章",
            sourceURL: "https://weread.qq.com/web/reader/abc"
        )

        let entry1 = QuickNoteEntry(
            id: "20261203-191000-0001",
            chapter: "第一章",
            quote: "政府与市场的关系\n并非非此即彼",
            thought: "初稿想法"
        )
        _ = try repo.upsertEntry(entry1, context: context, in: tempDir)

        // 同 ID 防抖原地更新，不应出现两条
        var updatedEntry1 = entry1
        updatedEntry1.thought = "防抖更新后的完整想法"
        let docAfterDebounce = try repo.upsertEntry(updatedEntry1, context: context, in: tempDir)
        #expect(docAfterDebounce.entries.count == 1)
        #expect(docAfterDebounce.entries.first?.thought == "防抖更新后的完整想法")

        // 追加第 2 条
        let entry2 = QuickNoteEntry(
            id: "20261203-191200-0002",
            chapter: "第二章",
            quote: nil,
            thought: "第二条独立想法"
        )
        let doc2 = try repo.upsertEntry(entry2, context: context, in: tempDir)
        #expect(doc2.entries.count == 2)

        // 模拟外部编辑器插入手写章节，并将第 1 条设为 status=organized，第 2 条内手写 status: organized
        let rawText = try String(contentsOf: doc2.fileURL, encoding: .utf8)
        let externalModified = rawText
            .replacingOccurrences(of: "status=raw", with: "status=organized", options: [], range: rawText.range(of: "status=raw"))
            + "\n## 我的外部手写总结\n这段是我在 Typora 里手写的总结，不能丢失。\n"
        try externalModified.write(to: doc2.fileURL, atomically: true, encoding: .utf8)

        // 追加第 3 条
        let entry3 = QuickNoteEntry(
            id: "20261203-191500-0003",
            chapter: "第三章",
            quote: "土地财政的演变",
            thought: "第三条新想法"
        )
        let finalDoc = try repo.upsertEntry(entry3, context: context, in: tempDir)
        let finalText = try String(contentsOf: finalDoc.fileURL, encoding: .utf8)

        #expect(finalText.contains("## 我的外部手写总结"))
        #expect(finalText.contains("这段是我在 Typora 里手写的总结，不能丢失。"))
        #expect(finalDoc.entries.count == 3)

        let unorganized = try repo.unorganizedEntries(forBookTitle: "置身事内", in: tempDir)
        #expect(unorganized.map(\.id) == ["20261203-191200-0002", "20261203-191500-0003"])
    }

    @Test("写入 floatjot 标签并向下兼容旧版 readfloat 标签")
    func testFloatJotTagAndLegacyReadFloatCompatibility() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let repo = BookNoteRepository()
        let context = ReadingContext(sourceApp: "Safari", bookTitle: "兼容之书")
        let legacyFile = tempDir.appendingPathComponent("兼容之书.md")
        let legacyMarkdown = """
        ---
        book: 兼容之书
        ---

        ## 2026-12-03 18:00 · 第一章
        <!-- readfloat: id=legacy-1 status=raw -->

        > 旧版引用

        旧版想法
        """
        try legacyMarkdown.write(to: legacyFile, atomically: true, encoding: .utf8)

        let updatedLegacy = QuickNoteEntry(
            id: "legacy-1",
            chapter: "第一章",
            quote: "旧版引用",
            thought: "更新后的想法"
        )
        let doc = try repo.upsertEntry(updatedLegacy, context: context, in: tempDir)
        #expect(doc.entries.count == 1)
        #expect(doc.entries.first?.thought == "更新后的想法")

        let written = try String(contentsOf: doc.fileURL, encoding: .utf8)
        #expect(written.contains("<!-- floatjot: id=legacy-1 status=raw -->"))
        #expect(!written.contains("<!-- readfloat:"))
    }

    @Test("空条目不落盘，以及手写 status: organized 识别")
    func testEmptyEntryGuardAndExplicitOrganizedTag() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let repo = BookNoteRepository()
        let context = ReadingContext(sourceApp: "Safari", bookTitle: "空测试书")
        let emptyEntry = QuickNoteEntry(id: "20261203-192000-aaaa", quote: "  ", thought: "\n ")

        let doc = try repo.upsertEntry(emptyEntry, context: context, in: tempDir)
        #expect(!FileManager.default.fileExists(atPath: doc.fileURL.path))

        let taggedEntry = QuickNoteEntry(
            id: "20261203-192100-bbbb",
            quote: "原文",
            thought: "想法\nstatus: organized"
        )
        _ = try repo.upsertEntry(taggedEntry, context: context, in: tempDir)
        let unorganized = try repo.unorganizedEntries(forBookTitle: "空测试书", in: tempDir)
        #expect(unorganized.isEmpty)
    }

    // MARK: - PromptAssembler

    @Test("PromptAssembler 未整理汇总、仅当前单条及自定义模板")
    func testPromptAssembler() {
        let assembler = PromptAssembler()
        let fm = BookFrontmatter(book: "原则", author: "瑞·达利欧", sourceURL: "https://weread.qq.com/web/reader/p")
        let e1 = QuickNoteEntry(id: "id-1", quote: "痛苦加反思等于进步", thought: "记下来", status: .organized)
        let e2 = QuickNoteEntry(id: "id-2", quote: "极度透明", thought: "团队协作参考", status: .raw)
        let doc = BookNoteDocument(frontmatter: fm, entries: [e1, e2], fileURL: URL(fileURLWithPath: "/tmp/原则.md"))

        let allPrompt = assembler.assemble(document: doc, mode: .allUnorganized, currentEntryID: "id-2", template: "")
        #expect(allPrompt.contains("原则"))
        #expect(!allPrompt.contains("痛苦加反思等于进步"))
        #expect(allPrompt.contains("> 极度透明"))
        #expect(allPrompt.contains("团队协作参考"))

        let singleCustom = assembler.assemble(
            document: doc,
            mode: .currentEntryOnly,
            currentEntryID: "id-1",
            template: "书={{book}}|作者={{author}}|内容:\n{{notes}}"
        )
        #expect(singleCustom.contains("书=原则|作者=瑞·达利欧|内容:"))
        #expect(singleCustom.contains("> 痛苦加反思等于进步"))
        #expect(!singleCustom.contains("极度透明"))
    }
}
