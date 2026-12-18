import Testing
import Foundation
@testable import NoteCore

@Suite("NoteCore 非读书条目模型与归档内核测试")
struct NonReadingCoreTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NonReadingCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeDate(year: Int = 2026, month: Int = 12, day: Int = 18, hour: Int = 10, minute: Int = 0) -> Date {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        return Calendar.current.date(from: comps) ?? Date()
    }

    // MARK: - 模型与来源

    @Test("QuickNoteEntry 来源缺省为 reading，ContextMode 编解码稳定")
    func testModelDefaultsAndContextMode() throws {
        let defaultEntry = QuickNoteEntry(id: "e-default", thought: "普通速记")
        #expect(defaultEntry.source == .reading)

        let flashEntry = QuickNoteEntry(id: "e-flash", thought: "闪念", source: .flash)
        #expect(flashEntry.source == .flash)
        #expect(flashEntry.source.displayName == "闪念")

        let agentEntry = QuickNoteEntry(
            id: "e-agent",
            thought: "对话想法",
            source: .agentConversation(appName: "Claude")
        )
        #expect(agentEntry.source.displayName == "Agent 对话 · Claude")
        #expect(QuickNoteSource.agentConversation(appName: "  ").displayName == "Agent 对话")

        #expect(ContextMode.followFrontmost.rawValue == "follow_frontmost")
        #expect(ContextMode.flash.rawValue == "flash")

        let data = try JSONEncoder().encode(ContextMode.flash)
        let decoded = try JSONDecoder().decode(ContextMode.self, from: data)
        #expect(decoded == .flash)

        #expect(NonReadingArchiveTarget.flash.archiveName == "闪念")
        #expect(NonReadingArchiveTarget.flash.sanitizedFileName == "闪念")
        #expect(NonReadingArchiveTarget.agentConversation(topic: "   ").archiveName == "Agent 对话")
        #expect(NonReadingArchiveTarget.agentConversation(topic: "   ").sanitizedFileName == "Agent 对话")
    }

    // MARK: - AC-204: 无章节/无引用条目与来源元数据往返

    @Test("闪念与 Agent 条目无章节无引用读写往返，元数据注释含 source/app")
    func testNonReadingEntryRoundTrip() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let repo = NonReadingNoteRepository()
        let createdAt = makeDate()

        let flashEntry = QuickNoteEntry(
            id: "20261218-100000-aaaa",
            createdAt: createdAt,
            chapter: nil,
            quote: nil,
            thought: "闪念想法：把提示词片段按场景归档",
            source: .flash
        )
        let flashDoc = try repo.upsertEntry(flashEntry, target: .flash, in: tempDir)
        #expect(flashDoc.fileURL.lastPathComponent == "闪念.md")

        let flashText = try String(contentsOf: flashDoc.fileURL, encoding: .utf8)
        #expect(flashText.contains("source=flash"))
        #expect(flashText.contains("## 2026-12-18 10:00"))
        #expect(!flashText.contains(" · "))
        // 无原文引用：不应输出任何 `>` 引用块行（排除 HTML 注释结尾的 `-->`）
        #expect(!flashText.components(separatedBy: "\n").contains { $0.hasPrefix(">") })

        let rawCreatedAt = TimeInterval(createdAt.timeIntervalSince1970)
        let reloadedFlash = try repo.loadDocument(target: .flash, in: tempDir)
        let parsedFlashEntry = try #require(reloadedFlash?.entries.first)
        #expect(parsedFlashEntry.id == "20261218-100000-aaaa")
        #expect(parsedFlashEntry.source == .flash)
        #expect(parsedFlashEntry.chapter == nil)
        #expect(parsedFlashEntry.quote == nil)
        #expect(parsedFlashEntry.thought == "闪念想法：把提示词片段按场景归档")
        #expect(abs(parsedFlashEntry.createdAt.timeIntervalSince1970 - Double(Int(rawCreatedAt / 60) * 60)) <= 1)

        // Agent 对话：应用名含中文与空格，需 URL 编码写入并原样解析回来
        let agentApp = "微信读书 Claude & Co"
        let agentEntry = QuickNoteEntry(
            id: "20261218-100500-bbbb",
            createdAt: makeDate(hour: 10, minute: 5),
            thought: "Agent 对话里聊到的结构化思路",
            source: .agentConversation(appName: agentApp)
        )
        let target = NonReadingArchiveTarget.agentConversation(topic: "Claude Code 会话")
        let agentDoc = try repo.upsertEntry(agentEntry, target: target, in: tempDir)
        #expect(agentDoc.fileURL.lastPathComponent == "Claude Code 会话.md")

        let agentText = try String(contentsOf: agentDoc.fileURL, encoding: .utf8)
        #expect(agentText.contains("source=agent"))
        #expect(agentText.contains("app="))
        // 元数据注释行内不得出现原始空格或中文
        let metaLine = try #require(agentText.components(separatedBy: "\n").first { $0.hasPrefix("<!--") })
        #expect(!metaLine.contains("微信"))
        #expect(!metaLine.contains("Claude &"))

        let reloadedAgent = try repo.loadDocument(target: target, in: tempDir)
        let parsedAgentEntry = try #require(reloadedAgent?.entries.first)
        #expect(parsedAgentEntry.source == .agentConversation(appName: agentApp))
        #expect(parsedAgentEntry.chapter == nil)
        #expect(parsedAgentEntry.quote == nil)
        #expect(parsedAgentEntry.thought == "Agent 对话里聊到的结构化思路")
        // frontmatter 承载归档名
        #expect(reloadedAgent?.frontmatter.book == "Claude Code 会话")
        #expect(reloadedFlash?.frontmatter.book == "闪念")
    }

    @Test("旧注释无 source 解析为 reading，readfloat 前缀新旧写法兼容")
    func testLegacyCommentAndReadFloatCompatibility() {
        let codec = BookMarkdownCodec()
        let markdown = """
        ---
        book: 兼容之书
        ---

        ## 2026-12-03 18:00 · 第一章
        <!-- readfloat: id=legacy-1 status=raw -->

        > 旧版引用

        旧版想法

        ## 2026-12-03 18:05
        <!-- floatjot: id=legacy-2 status=organized -->

        无来源键的新版旧条目

        ## 2026-12-03 18:10
        <!-- readfloat: id=legacy-3 status=raw source=flash -->

        旧前缀的闪念条目

        ## 2026-12-03 18:15
        <!-- readfloat: id=legacy-4 status=raw source=agent app=ChatGPT -->

        旧前缀的 Agent 条目
        """

        let parsed = codec.parse(markdown, fallbackTitle: "兼容之书")
        #expect(parsed.entries.count == 4)
        #expect(parsed.entries[0].source == .reading)
        #expect(parsed.entries[0].quote == "旧版引用")
        #expect(parsed.entries[0].thought == "旧版想法")
        #expect(parsed.entries[1].source == .reading)
        #expect(parsed.entries[1].status == .organized)
        #expect(parsed.entries[2].source == .flash)
        #expect(parsed.entries[3].source == .agentConversation(appName: "ChatGPT"))

        // 读书条目序列化不追加 source 键，保持 v1 / v1.5 格式不变
        let readingMarkdown = codec.serialize(codec.parse(
            """
            ---
            book: 回归之书
            ---

            ## 2026-12-03 18:00 · 第一章
            <!-- floatjot: id=r-1 status=raw -->

            > 原文

            想法
            """,
            fallbackTitle: "回归之书"
        ))
        #expect(readingMarkdown.contains("<!-- floatjot: id=r-1 status=raw -->"))
        #expect(!readingMarkdown.contains("source="))
    }

    // MARK: - AC-209 / AC-211 / AC-210 / 路径安全

    @Test("主题含中文/空格/非法字符经清洗后可落盘并再次读取")
    func testTopicSanitizationAndReRead() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let repo = NonReadingNoteRepository()
        let rawTopic = "我的 会话/主题:第一版*?<>|"
        let target = NonReadingArchiveTarget.agentConversation(topic: rawTopic)
        let expectedFileName = "\(FilenameSanitizer.sanitize(rawTopic)).md"
        #expect(expectedFileName == "我的 会话 主题 第一版.md")

        let entry = QuickNoteEntry(
            id: "20261218-110000-cccc",
            createdAt: makeDate(hour: 11),
            thought: "主题清洗后的想法",
            source: .agentConversation(appName: "Claude Code")
        )
        let doc = try repo.upsertEntry(entry, target: target, in: tempDir)
        #expect(doc.fileURL.lastPathComponent == expectedFileName)
        #expect(FileManager.default.fileExists(atPath: doc.fileURL.path))

        let reloaded = try repo.loadDocument(target: target, in: tempDir)
        #expect(reloaded?.entries.count == 1)
        #expect(reloaded?.entries.first?.thought == "主题清洗后的想法")
        #expect(reloaded?.entries.first?.source == .agentConversation(appName: "Claude Code"))

        // 空主题回退为「Agent 对话」，不生成空文件名、不建目录
        let blankTarget = NonReadingArchiveTarget.agentConversation(topic: "   ")
        let blankDoc = try repo.upsertEntry(
            QuickNoteEntry(id: "20261218-110500-dddd", thought: "空主题想法", source: .agentConversation(appName: "")),
            target: blankTarget,
            in: tempDir
        )
        #expect(blankDoc.fileURL.lastPathComponent == "Agent 对话.md")
    }

    @Test("路径不得越出笔记目录，且永不写入历史未归类.md")
    func testPathContainmentAndNeverWriteUnclassified() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let repo = NonReadingNoteRepository()
        let traversalTarget = NonReadingArchiveTarget.agentConversation(topic: "../../../etc/passwd")
        let doc = try repo.upsertEntry(
            QuickNoteEntry(id: "20261218-120000-eeee", thought: "穿越尝试", source: .agentConversation(appName: "Claude")),
            target: traversalTarget,
            in: tempDir
        )

        let basePath = tempDir.standardizedFileURL.path + "/"
        #expect(doc.fileURL.standardizedFileURL.path.hasPrefix(basePath))
        #expect(doc.fileURL.lastPathComponent == "etc passwd.md")
        #expect(FileManager.default.fileExists(atPath: doc.fileURL.path))

        // 主题清洗后落到「未归类」时不得写入历史兜底文件
        let legacyNameTarget = NonReadingArchiveTarget.agentConversation(topic: "///...///")
        let legacyDoc = try repo.upsertEntry(
            QuickNoteEntry(id: "20261218-120500-ffff", thought: "不得写未归类", source: .agentConversation(appName: "Claude")),
            target: legacyNameTarget,
            in: tempDir
        )
        #expect(legacyDoc.fileURL.lastPathComponent != "未归类.md")
        #expect(!FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("未归类.md").path))
    }

    @Test("闪念.md 与主题.md 无损追加：保留外部手写段落与手改 status")
    func testLosslessAppendWithExternalEdits() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let repo = NonReadingNoteRepository()

        // 闪念.md
        let e1 = QuickNoteEntry(
            id: "20261218-130000-0001",
            createdAt: makeDate(hour: 13),
            thought: "第一条闪念",
            source: .flash
        )
        _ = try repo.upsertEntry(e1, target: .flash, in: tempDir)

        let e1Updated = QuickNoteEntry(
            id: "20261218-130000-0001",
            createdAt: makeDate(hour: 13),
            thought: "第一条闪念（防抖更新）",
            source: .flash
        )
        let afterDebounce = try repo.upsertEntry(e1Updated, target: .flash, in: tempDir)
        #expect(afterDebounce.entries.count == 1)
        #expect(afterDebounce.entries.first?.thought == "第一条闪念（防抖更新）")

        // 模拟外部编辑器手改：追加手写段落并改第一条为 organized
        let rawText = try String(contentsOf: afterDebounce.fileURL, encoding: .utf8)
        let externallyEdited = rawText
            .replacingOccurrences(of: "status=raw", with: "status=organized", options: [], range: rawText.range(of: "status=raw"))
            + "\n## 我的外部手写总结\n这段是我在 Typora 里手写的闪念总结，不能丢失。\n"
        try externallyEdited.write(to: afterDebounce.fileURL, atomically: true, encoding: .utf8)

        let e2 = QuickNoteEntry(
            id: "20261218-130500-0002",
            createdAt: makeDate(hour: 13, minute: 5),
            thought: "第二条闪念",
            source: .flash
        )
        let finalDoc = try repo.upsertEntry(e2, target: .flash, in: tempDir)
        let finalText = try String(contentsOf: finalDoc.fileURL, encoding: .utf8)

        #expect(finalText.contains("## 我的外部手写总结"))
        #expect(finalText.contains("这段是我在 Typora 里手写的闪念总结，不能丢失。"))
        #expect(finalDoc.entries.count == 2)

        let unorganized = try repo.unorganizedEntries(target: .flash, in: tempDir)
        #expect(unorganized.map(\.id) == ["20261218-130500-0002"])

        // 主题 .md 同样无损追加
        let target = NonReadingArchiveTarget.agentConversation(topic: "性能讨论")
        let a1 = QuickNoteEntry(
            id: "20261218-131000-0003",
            createdAt: makeDate(hour: 13, minute: 10),
            thought: "先做最小可行实现",
            source: .agentConversation(appName: "Claude Code")
        )
        _ = try repo.upsertEntry(a1, target: target, in: tempDir)
        let topicURL = tempDir.appendingPathComponent("性能讨论.md")
        let topicRaw = try String(contentsOf: topicURL, encoding: .utf8)
        let topicEdited = "手写前言：下面是和 Claude Code 的讨论记录。\n\n" + topicRaw
        try topicEdited.write(to: topicURL, atomically: true, encoding: .utf8)

        let a2 = QuickNoteEntry(
            id: "20261218-131500-0004",
            createdAt: makeDate(hour: 13, minute: 15),
            thought: "再补一条性能观察",
            source: .agentConversation(appName: "Claude Code")
        )
        let topicDoc = try repo.upsertEntry(a2, target: target, in: tempDir)
        let topicFinalText = try String(contentsOf: topicDoc.fileURL, encoding: .utf8)
        #expect(topicFinalText.contains("手写前言：下面是和 Claude Code 的讨论记录。"))
        #expect(topicDoc.entries.count == 2)
        #expect(topicDoc.entries.first?.thought == "先做最小可行实现")
    }

    @Test("空白条目不建文件、不追加空条目，已有文件内容不变")
    func testEmptyEntryDoesNotCreateFile() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let repo = NonReadingNoteRepository()
        let emptyFlash = QuickNoteEntry(
            id: "20261218-140000-1111",
            thought: "   \n  ",
            source: .flash
        )

        let doc = try repo.upsertEntry(emptyFlash, target: .flash, in: tempDir)
        #expect(!FileManager.default.fileExists(atPath: doc.fileURL.path))
        #expect(doc.entries.isEmpty)

        let emptyTopicTarget = NonReadingArchiveTarget.agentConversation(topic: "空主题文件")
        let topicDoc = try repo.upsertEntry(
            QuickNoteEntry(id: "20261218-140100-2222", thought: "", source: .agentConversation(appName: "Claude")),
            target: emptyTopicTarget,
            in: tempDir
        )
        #expect(!FileManager.default.fileExists(atPath: topicDoc.fileURL.path))

        // 已有文件时，空条目不改变既有内容
        let realEntry = QuickNoteEntry(
            id: "20261218-140200-3333",
            createdAt: makeDate(hour: 14, minute: 2),
            thought: "真实闪念",
            source: .flash
        )
        let written = try repo.upsertEntry(realEntry, target: .flash, in: tempDir)
        let before = try String(contentsOf: written.fileURL, encoding: .utf8)
        _ = try repo.upsertEntry(emptyFlash, target: .flash, in: tempDir)
        let after = try String(contentsOf: written.fileURL, encoding: .utf8)
        #expect(before == after)
    }

    @Test("历史未归类.md 只读兼容：可解析且新写入不改写该文件")
    func testLegacyUnclassifiedReadOnly() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let legacyFile = tempDir.appendingPathComponent("未归类.md")
        let legacyContent = """
        ---
        book: 未归类
        ---

        ## 2026-11-01 09:00 · 旧章节
        <!-- readfloat: id=old-1 status=raw -->

        > 旧引用

        历史兜底想法
        """
        try legacyContent.write(to: legacyFile, atomically: true, encoding: .utf8)

        let codec = BookMarkdownCodec()
        let parsed = codec.parse(legacyContent, fallbackTitle: "未归类")
        #expect(parsed.entries.count == 1)
        #expect(parsed.entries.first?.source == .reading)
        #expect(parsed.entries.first?.thought == "历史兜底想法")

        let repo = NonReadingNoteRepository()
        _ = try repo.upsertEntry(
            QuickNoteEntry(id: "20261218-150000-4444", thought: "新的闪念", source: .flash),
            target: .flash,
            in: tempDir
        )
        _ = try repo.upsertEntry(
            QuickNoteEntry(
                id: "20261218-150100-5555",
                thought: "新的 Agent 记录",
                source: .agentConversation(appName: "ChatGPT")
            ),
            target: .agentConversation(topic: "新主题"),
            in: tempDir
        )

        let legacyAfter = try String(contentsOf: legacyFile, encoding: .utf8)
        #expect(legacyAfter == legacyContent)
    }

    @Test("目录不可用（路径为普通文件）时抛出 directoryUnavailable")
    func testDirectoryUnavailableError() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileAsDirectory = tempDir.appendingPathComponent("not-a-directory")
        try Data("x".utf8).write(to: fileAsDirectory)

        let repo = NonReadingNoteRepository()
        #expect(throws: NoteStorageError.directoryUnavailable(fileAsDirectory)) {
            _ = try repo.upsertEntry(
                QuickNoteEntry(id: "20261218-160000-6666", thought: "写入失败", source: .flash),
                target: .flash,
                in: fileAsDirectory
            )
        }
    }

    // MARK: - AC-205: 复制文本组装

    @Test("NonReadingPromptAssembler 输出含来源/时间/正文的纯 Markdown，支持两种模式")
    func testPromptAssemblerAllAndCurrent() {
        let assembler = NonReadingPromptAssembler()
        let flashEntry = QuickNoteEntry(
            id: "p-1",
            createdAt: makeDate(hour: 10, minute: 0),
            thought: "闪念正文：把编辑习惯写成约束",
            status: .organized,
            source: .flash
        )
        let agentEntry = QuickNoteEntry(
            id: "p-2",
            createdAt: makeDate(hour: 11, minute: 30),
            thought: "Agent 对话正文：先确认接口契约",
            status: .raw,
            source: .agentConversation(appName: "Claude Code")
        )
        let entries = [flashEntry, agentEntry]

        let all = assembler.assemble(entries: entries, mode: .allUnorganized, currentEntryID: "p-1", template: "")
        #expect(all.contains("闪念正文：把编辑习惯写成约束") == false)
        #expect(all.contains("Agent 对话正文：先确认接口契约"))
        #expect(all.contains("来源：Agent 对话 · Claude Code"))
        #expect(all.contains("时间：2026-12-18 11:30"))
        #expect(all.contains("### 2026-12-18 11:30 · Agent 对话 · Claude Code"))

        let current = assembler.assemble(entries: entries, mode: .currentEntryOnly, currentEntryID: "p-1", template: "")
        #expect(current.contains("闪念正文：把编辑习惯写成约束"))
        #expect(current.contains("来源：闪念"))
        #expect(current.contains("时间：2026-12-18 10:00"))
        #expect(!current.contains("Agent 对话正文：先确认接口契约"))

        let custom = assembler.assemble(
            entries: entries,
            mode: .currentEntryOnly,
            currentEntryID: "p-2",
            template: "内容:\n{{notes}}"
        )
        #expect(custom.hasPrefix("内容:\n"))
        #expect(custom.contains("Agent 对话正文：先确认接口契约"))

        let empty = assembler.assemble(entries: entries, mode: .currentEntryOnly, currentEntryID: "不存在", template: "")
        #expect(empty.contains(NonReadingPromptAssembler.emptyPlaceholder))

        let noUnorganized = assembler.assemble(
            entries: [flashEntry],
            mode: .allUnorganized,
            currentEntryID: nil,
            template: ""
        )
        #expect(noUnorganized.contains(NonReadingPromptAssembler.emptyPlaceholder))
    }
}
