import Testing
import Foundation
@testable import NoteCore

@Suite("004 附件内核与白板草稿 sidecar 测试")
struct AttachmentsCoreTests {
    private func makeTempDirectory(_ prefix: String = "FloatJotAttachmentsTests") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - 模型与命名策略

    @Test("AttachmentFormat 扩展名映射与 AttachmentReference 编解码往返")
    func testAttachmentFormatAndReference() throws {
        #expect(AttachmentFormat.png.fileExtension == "png")
        #expect(AttachmentFormat.jpeg.fileExtension == "jpg")
        #expect(AttachmentFormat.gif.fileExtension == "gif")

        let ref = AttachmentReference(
            id: "draft-item-1",
            fileName: "img-0123456789abcdef.png",
            format: .png,
            pixelWidth: 3024,
            pixelHeight: 1964
        )
        let data = try JSONEncoder().encode(ref)
        let decoded = try JSONDecoder().decode(AttachmentReference.self, from: data)
        #expect(decoded == ref)
        #expect(decoded.id == "draft-item-1")

        let minimal = AttachmentReference(fileName: "img-0123456789abcdef.gif", format: .gif)
        #expect(minimal.pixelWidth == nil)
        #expect(minimal.pixelHeight == nil)
        #expect(!minimal.id.isEmpty)
        #expect(minimal.id != AttachmentReference(fileName: "img-0123456789abcdef.gif", format: .gif).id)
    }

    @Test("内容寻址基础文件名与文件名白名单校验")
    func testFileNamePolicyBaseNameAndWhitelist() {
        // "hello" 的 sha256 前 16 位 hex
        let data = Data("hello".utf8)
        #expect(AttachmentFileNamePolicy.contentHashPrefix(for: data) == "2cf24dba5fb0a30e")
        #expect(
            AttachmentFileNamePolicy.baseFileName(for: data, format: .png)
                == "img-2cf24dba5fb0a30e.png"
        )
        #expect(
            AttachmentFileNamePolicy.baseFileName(for: data, format: .jpeg)
                == "img-2cf24dba5fb0a30e.jpg"
        )
        #expect(
            AttachmentFileNamePolicy.baseFileName(for: data, format: .gif)
                == "img-2cf24dba5fb0a30e.gif"
        )
        #expect(
            AttachmentFileNamePolicy.fileName(for: data, format: .png, existingIn: nil)
                == "img-2cf24dba5fb0a30e.png"
        )

        // 合法白名单
        #expect(AttachmentFileNamePolicy.isValidFileName("img-0123456789abcdef.png"))
        #expect(AttachmentFileNamePolicy.isValidFileName("img-0123456789abcdef.jpg"))
        #expect(AttachmentFileNamePolicy.isValidFileName("img-0123456789abcdef.gif"))
        #expect(AttachmentFileNamePolicy.isValidFileName("img-0123456789abcdef-2.png"))
        #expect(AttachmentFileNamePolicy.isValidFileName("img-0123456789abcdef-12.jpg"))

        // 非法：大写 hex、长度不对、扩展名不对、路径穿越、伪造目录前缀、换行
        #expect(!AttachmentFileNamePolicy.isValidFileName("img-0123456789ABCDEF.png"))
        #expect(!AttachmentFileNamePolicy.isValidFileName("img-0123456789abcde.png"))
        #expect(!AttachmentFileNamePolicy.isValidFileName("img-0123456789abcdef0.png"))
        #expect(!AttachmentFileNamePolicy.isValidFileName("img-0123456789abcdef.jpeg"))
        #expect(!AttachmentFileNamePolicy.isValidFileName("img-0123456789abcdef.PNG"))
        #expect(!AttachmentFileNamePolicy.isValidFileName("img-0123456789abcdef-2-3.png"))
        #expect(!AttachmentFileNamePolicy.isValidFileName("img-0123456789abcdef-.png"))
        #expect(!AttachmentFileNamePolicy.isValidFileName("../img-0123456789abcdef.png"))
        #expect(!AttachmentFileNamePolicy.isValidFileName("assets/img-0123456789abcdef.png"))
        #expect(!AttachmentFileNamePolicy.isValidFileName("/img-0123456789abcdef.png"))
        #expect(!AttachmentFileNamePolicy.isValidFileName("img-0123456789abcdef.png\n"))
        #expect(!AttachmentFileNamePolicy.isValidFileName(""))

        // 格式映射
        #expect(AttachmentFileNamePolicy.format(forValidFileName: "img-0123456789abcdef.png") == .png)
        #expect(AttachmentFileNamePolicy.format(forValidFileName: "img-0123456789abcdef-2.jpg") == .jpeg)
        #expect(AttachmentFileNamePolicy.format(forValidFileName: "img-0123456789abcdef.gif") == .gif)
        #expect(AttachmentFileNamePolicy.format(forValidFileName: "../evil.png") == nil)
    }

    // MARK: - NoteAttachmentStore

    @Test("materialize 内容寻址落盘、同字节幂等复用与像素信息记录")
    func testMaterializeIdempotentReuse() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let assetsDir = tempDir.appendingPathComponent("assets", isDirectory: true)

        let data = Data("fake-png-bytes".utf8)
        let ref1 = try NoteAttachmentStore.materialize(
            data: data,
            format: .png,
            pixelWidth: 800,
            pixelHeight: 600,
            into: assetsDir
        )
        #expect(ref1.fileName == AttachmentFileNamePolicy.baseFileName(for: data, format: .png))
        #expect(ref1.format == .png)
        #expect(ref1.pixelWidth == 800)
        #expect(ref1.pixelHeight == 600)

        let fileURL = assetsDir.appendingPathComponent(ref1.fileName)
        #expect(try Data(contentsOf: fileURL) == data)

        // 同字节再次落盘：复用同一文件名，不产生冗余文件
        let ref2 = try NoteAttachmentStore.materialize(
            data: data,
            format: .png,
            pixelWidth: 800,
            pixelHeight: 600,
            into: assetsDir
        )
        #expect(ref2.fileName == ref1.fileName)
        let entries = try FileManager.default.contentsOfDirectory(atPath: assetsDir.path)
        #expect(entries == [ref1.fileName])
        #expect(try Data(contentsOf: fileURL) == data)
    }

    @Test("materialize 哈希前缀冲突追加 -2 / -3 且既有文件字节不变（AC-411）")
    func testMaterializeCollisionSuffixDoesNotOverwrite() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let assetsDir = tempDir.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

        let data = Data("real-image-bytes".utf8)
        let base = AttachmentFileNamePolicy.baseFileName(for: data, format: .png)
        let stem = (base as NSString).deletingPathExtension

        // 预置同名但不同字节的既有文件
        let baseURL = assetsDir.appendingPathComponent(base)
        let existingBytes = Data("someone-else".utf8)
        try existingBytes.write(to: baseURL)

        let ref2 = try NoteAttachmentStore.materialize(data: data, format: .png, into: assetsDir)
        #expect(ref2.fileName == "\(stem)-2.png")
        #expect(try Data(contentsOf: baseURL) == existingBytes)
        #expect(try Data(contentsOf: assetsDir.appendingPathComponent("\(stem)-2.png")) == data)

        // 再预置 -2 为不同字节 → 应落到 -3
        let file2URL = assetsDir.appendingPathComponent("\(stem)-2.png")
        let occupy2 = Data("occupy-2".utf8)
        try occupy2.write(to: file2URL)
        let ref3 = try NoteAttachmentStore.materialize(data: data, format: .png, into: assetsDir)
        #expect(ref3.fileName == "\(stem)-3.png")
        #expect(try Data(contentsOf: baseURL) == existingBytes)
        #expect(try Data(contentsOf: file2URL) == occupy2)
        #expect(try Data(contentsOf: assetsDir.appendingPathComponent("\(stem)-3.png")) == data)
    }

    @Test("materialize 在 -2 命中同字节时复用 -2 而非继续追加")
    func testMaterializeReusesSameBytesInCollisionSlot() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let assetsDir = tempDir.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

        let data = Data("reuse-slot-bytes".utf8)
        let base = AttachmentFileNamePolicy.baseFileName(for: data, format: .jpeg)
        let stem = (base as NSString).deletingPathExtension

        try Data("other-at-base".utf8).write(to: assetsDir.appendingPathComponent(base))
        try data.write(to: assetsDir.appendingPathComponent("\(stem)-2.jpg"))

        let ref = try NoteAttachmentStore.materialize(data: data, format: .jpeg, into: assetsDir)
        #expect(ref.fileName == "\(stem)-2.jpg")
        let entries = try FileManager.default.contentsOfDirectory(atPath: assetsDir.path).sorted()
        #expect(entries == ["\(stem)-2.jpg", base].sorted())
    }

    @Test("materialize 按需创建 assets 目录，目录不可用抛 directoryUnavailable")
    func testMaterializeDirectoryCreationAndUnavailable() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 多级目录按需创建
        let nestedAssets = tempDir
            .appendingPathComponent("nested", isDirectory: true)
            .appendingPathComponent("assets", isDirectory: true)
        let ref = try NoteAttachmentStore.materialize(data: Data("x".utf8), format: .png, into: nestedAssets)
        #expect(FileManager.default.fileExists(atPath: nestedAssets.appendingPathComponent(ref.fileName).path))

        // assets 路径被普通文件占据
        let fileAsDir = tempDir.appendingPathComponent("blocked-assets")
        try Data("file".utf8).write(to: fileAsDir)
        #expect(throws: NoteStorageError.directoryUnavailable(fileAsDir)) {
            _ = try NoteAttachmentStore.materialize(data: Data("x".utf8), format: .png, into: fileAsDir)
        }

        // 父路径为普通文件导致无法创建
        let parentIsFile = fileAsDir.appendingPathComponent("assets", isDirectory: true)
        #expect(throws: NoteStorageError.directoryUnavailable(parentIsFile)) {
            _ = try NoteAttachmentStore.materialize(data: Data("x".utf8), format: .png, into: parentIsFile)
        }
    }

    @Test("fileURL 拒绝 ../ 与非法名，只接受白名单文件名；removeFile 定向删除且不存在时无操作")
    func testFileURLAndRemoveFile() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let assetsDir = tempDir.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

        let validName = "img-0123456789abcdef.png"
        let validURL = NoteAttachmentStore.fileURL(for: validName, in: assetsDir)
        #expect(validURL?.path == assetsDir.appendingPathComponent(validName).path)

        // 非法名与路径穿越一律返回 nil
        #expect(NoteAttachmentStore.fileURL(for: "../secret.png", in: assetsDir) == nil)
        #expect(NoteAttachmentStore.fileURL(for: "assets/../img-0123456789abcdef.png", in: assetsDir) == nil)
        #expect(NoteAttachmentStore.fileURL(for: "../img-0123456789abcdef.png", in: assetsDir) == nil)
        #expect(NoteAttachmentStore.fileURL(for: "sub/img-0123456789abcdef.png", in: assetsDir) == nil)
        #expect(NoteAttachmentStore.fileURL(for: "img-0123456789ABCDEF.png", in: assetsDir) == nil)
        #expect(NoteAttachmentStore.fileURL(for: "evil.png", in: assetsDir) == nil)
        #expect(NoteAttachmentStore.fileURL(for: "", in: assetsDir) == nil)

        // 目录外同名文件不受非法名删除影响
        let outsideFile = tempDir.appendingPathComponent("secret.png")
        try Data("keep-me".utf8).write(to: outsideFile)
        NoteAttachmentStore.removeFile(named: "../secret.png", in: assetsDir)
        #expect(FileManager.default.fileExists(atPath: outsideFile.path))

        // 合法文件定向删除
        let targetURL = assetsDir.appendingPathComponent(validName)
        try Data("payload".utf8).write(to: targetURL)
        let siblingURL = assetsDir.appendingPathComponent("img-0123456789abcdef-2.png")
        try Data("sibling".utf8).write(to: siblingURL)

        NoteAttachmentStore.removeFile(named: validName, in: assetsDir)
        #expect(!FileManager.default.fileExists(atPath: targetURL.path))
        #expect(FileManager.default.fileExists(atPath: siblingURL.path))

        // 不存在 / 非法名均无操作、不崩溃
        NoteAttachmentStore.removeFile(named: validName, in: assetsDir)
        NoteAttachmentStore.removeFile(named: "img-ffffffffffffffff.png", in: assetsDir)
        NoteAttachmentStore.removeFile(named: "../secret.png", in: assetsDir)
        #expect(FileManager.default.fileExists(atPath: siblingURL.path))
        #expect(FileManager.default.fileExists(atPath: outsideFile.path))
    }

    // MARK: - PromptBoardDraftStore sidecar

    @Test("draft.txt 纯文本字节格式不变，sidecar 往返读写，空附件不残留 sidecar（REQ-412 / AC-406）")
    func testDraftStoreSidecarRoundTripAndEmptyRemoval() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("PromptBoard/draft.txt")
        let store = FilePromptBoardDraftStore(storageURL: fileURL)

        let attachments = [
            AttachmentReference(
                id: "item-1",
                fileName: "img-0123456789abcdef.png",
                format: .png,
                pixelWidth: 100,
                pixelHeight: 200
            ),
            AttachmentReference(
                id: "item-2",
                fileName: "img-0123456789abcdef-2.jpg",
                format: .jpeg
            )
        ]
        let text = "请看 @/tmp/报告.md#架构选型\n第二行"
        let draft = PromptBoardDraft(text: text, attachments: attachments)
        try store.save(draft)

        // draft.txt 仍是纯文本，字节与 text.utf8 完全一致
        #expect(try Data(contentsOf: fileURL) == Data(text.utf8))
        #expect(FileManager.default.fileExists(atPath: store.sidecarURL.path))
        #expect(store.sidecarURL.lastPathComponent == "draft-attachments.json")
        #expect(store.sidecarURL.deletingLastPathComponent().path == fileURL.deletingLastPathComponent().path)

        // 往返读写
        #expect(store.load() == draft)

        // 附件清空后保存 → sidecar 被删除，draft.txt 仍为纯文本
        let textOnly = PromptBoardDraft(text: "只剩文本")
        try store.save(textOnly)
        #expect(!FileManager.default.fileExists(atPath: store.sidecarURL.path))
        #expect(try Data(contentsOf: fileURL) == Data("只剩文本".utf8))
        #expect(store.load() == textOnly)

        // reset 同时删除 sidecar 与 draft.txt
        try store.save(draft)
        #expect(FileManager.default.fileExists(atPath: store.sidecarURL.path))
        try store.reset()
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        #expect(!FileManager.default.fileExists(atPath: store.sidecarURL.path))
        #expect(store.load() == PromptBoardDraft(text: ""))
    }

    @Test("sidecar 缺失、损坏或字段非法时降级为空附件且 draft.txt 文本照常读取")
    func testDraftStoreSidecarFallback() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("PromptBoard/draft.txt")
        let store = FilePromptBoardDraftStore(storageURL: fileURL)
        let text = "旧草稿文本 @/tmp/报告.md"
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try text.write(to: fileURL, atomically: true, encoding: .utf8)

        // 1. sidecar 缺失 → 文本照常读取、附件为空
        #expect(!FileManager.default.fileExists(atPath: store.sidecarURL.path))
        #expect(store.load() == PromptBoardDraft(text: text, attachments: []))

        // 2. sidecar JSON 损坏
        try Data("{ not valid json".utf8).write(to: store.sidecarURL)
        #expect(store.load() == PromptBoardDraft(text: text, attachments: []))

        // 3. sidecar 字段非法：路径穿越文件名
        let traversalRef = AttachmentReference(
            id: "item-x",
            fileName: "../evil.png",
            format: .png
        )
        try JSONEncoder().encode([traversalRef]).write(to: store.sidecarURL)
        #expect(store.load() == PromptBoardDraft(text: text, attachments: []))

        // 4. sidecar 字段非法：文件名扩展名与 format 不一致
        let mismatchRef = AttachmentReference(
            id: "item-y",
            fileName: "img-0123456789abcdef.png",
            format: .jpeg
        )
        try JSONEncoder().encode([mismatchRef]).write(to: store.sidecarURL)
        #expect(store.load() == PromptBoardDraft(text: text, attachments: []))

        // 5. sidecar 字段非法：像素尺寸非正
        let badPixelRef = AttachmentReference(
            id: "item-z",
            fileName: "img-0123456789abcdef.png",
            format: .png,
            pixelWidth: 0,
            pixelHeight: 100
        )
        try JSONEncoder().encode([badPixelRef]).write(to: store.sidecarURL)
        #expect(store.load() == PromptBoardDraft(text: text, attachments: []))

        // 6. 合法 sidecar 可恢复
        let validRef = AttachmentReference(
            id: "item-ok",
            fileName: "img-0123456789abcdef.png",
            format: .png
        )
        try JSONEncoder().encode([validRef]).write(to: store.sidecarURL)
        #expect(store.load() == PromptBoardDraft(text: text, attachments: [validRef]))
    }

    @Test("PromptBoardDraft 旧 JSON 缺 attachments 字段时解码为空数组")
    func testPromptBoardDraftDecodesLegacyJSON() throws {
        let legacyJSON = Data(#"{"text":"旧草稿"}"#.utf8)
        let decoded = try JSONDecoder().decode(PromptBoardDraft.self, from: legacyJSON)
        #expect(decoded == PromptBoardDraft(text: "旧草稿", attachments: []))
    }

    // MARK: - MarkdownImageSyntax

    @Test("imageLine 干净路径不加包裹，含空白 / 括号 / 尖括号路径加 <...> 包裹")
    func testImageLineWrapping() {
        let cleanPath = "/Users/x/notes/assets/img-0123456789abcdef.png"
        #expect(MarkdownImageSyntax.imageLine(path: cleanPath) == "![](\(cleanPath))")
        #expect(MarkdownImageSyntax.imageLine(path: cleanPath, alt: "图表") == "![图表](\(cleanPath))")

        let spacePath = "/Users/x/My Notes/assets/img-0123456789abcdef.png"
        #expect(MarkdownImageSyntax.imageLine(path: spacePath) == "![](<\(spacePath)>)")

        let parenPath = "/Users/x/notes (v2)/assets/img-0123456789abcdef.png"
        #expect(MarkdownImageSyntax.imageLine(path: parenPath) == "![](<\(parenPath)>)")

        #expect(MarkdownImageSyntax.imageLine(path: "/tmp/a(1).png") == "![](</tmp/a(1).png>)")
        #expect(MarkdownImageSyntax.imageLine(path: "/tmp/a)b.png") == "![](</tmp/a)b.png>)")
        #expect(MarkdownImageSyntax.imageLine(path: "/tmp/a<b.png") == "![](</tmp/a<b.png>)")
        #expect(MarkdownImageSyntax.imageLine(path: "/tmp/a>b.png") == "![](</tmp/a>b.png>)")
        #expect(MarkdownImageSyntax.imageLine(path: "/tmp/中文路径.png") == "![](/tmp/中文路径.png)")

        // 相对 assets 路径恒为 ASCII 干净，不加包裹
        #expect(
            MarkdownImageSyntax.imageLine(path: "assets/img-0123456789abcdef.png")
                == "![](assets/img-0123456789abcdef.png)"
        )
    }

    @Test("parseLocalImagePaths 解析本地引用并跳过 http(s) / data: / base64（REQ-408 / AC-413）")
    func testParseLocalImagePaths() {
        let base64Payload = String(repeating: "iVBORw0KGgoAAAANSUhEUg", count: 4)
        let markdown = """
        正文
        ![](assets/img-0123456789abcdef.png)
        ![图](</Users/x/My Notes/img-0123456789abcdef-2.png>)
        ![](/abs/plain.png)
        ![](https://example.com/remote.png)
        ![](http://example.com/remote2.png)
        ![](data:image/png;base64,AAAA)
        ![](\(base64Payload))
        """

        let paths = MarkdownImageSyntax.parseLocalImagePaths(in: markdown)
        #expect(paths == [
            "assets/img-0123456789abcdef.png",
            "/Users/x/My Notes/img-0123456789abcdef-2.png",
            "/abs/plain.png"
        ])
    }

    @Test("rewritingRelativeAssetPaths 仅改写 assets/<合规文件名> 相对引用，其余逐字不变")
    func testRewritingRelativeAssetPaths() {
        let baseDirectory = URL(fileURLWithPath: "/Users/x/笔记 目录", isDirectory: true)
        let markdown = """
        手写段落保持不变：![](assets/other.png) 与 assets/img-0123456789abcdef.png 纯文本
        ![](assets/img-0123456789abcdef.png)
        ![图](assets/img-0123456789abcdef-2.jpg)
        ![](assets/../evil.png)
        ![](assets/img-0123456789ABCDEF.png)
        ![](https://example.com/assets/img-0123456789abcdef.png)
        ![](/abs/already.png)
        ![](<assets/img-0123456789abcdef.gif>)
        结尾
        """

        let rewritten = MarkdownImageSyntax.rewritingRelativeAssetPaths(
            in: markdown,
            baseDirectory: baseDirectory
        )
        let base = "/Users/x/笔记 目录/assets"
        let expected = """
        手写段落保持不变：![](assets/other.png) 与 assets/img-0123456789abcdef.png 纯文本
        ![](<\(base)/img-0123456789abcdef.png>)
        ![图](<\(base)/img-0123456789abcdef-2.jpg>)
        ![](assets/../evil.png)
        ![](assets/img-0123456789ABCDEF.png)
        ![](https://example.com/assets/img-0123456789abcdef.png)
        ![](/abs/already.png)
        ![](<\(base)/img-0123456789abcdef.gif>)
        结尾
        """
        #expect(rewritten == expected)

        // 无空格目录下不加包裹
        let plainBase = URL(fileURLWithPath: "/Users/x/notes", isDirectory: true)
        let plain = MarkdownImageSyntax.rewritingRelativeAssetPaths(
            in: "![](assets/img-0123456789abcdef.png)",
            baseDirectory: plainBase
        )
        #expect(plain == "![](/Users/x/notes/assets/img-0123456789abcdef.png)")

        // 无图片引用时逐字返回
        let noImage = "普通正文没有图片，也没有 assets 引用"
        #expect(
            MarkdownImageSyntax.rewritingRelativeAssetPaths(in: noImage, baseDirectory: plainBase) == noImage
        )
    }

    // MARK: - PromptRenderer 扩展与回归

    @Test("无附件时 PromptRenderer.render 输出与现状逐字节一致（REQ-410 / NG-06 / AC-417）")
    func testRenderNoAttachmentsByteIdenticalRegression() {
        let draft = "请分析 @/Users/foo/报告.md#架构选型 与普通正文"
        let loginLoader: (String) throws -> String = { _ in "# 报告\n## 架构选型\n章节正文" }

        func legacyRender(
            _ text: String,
            mode: PromptCopyMode,
            template: String?,
            fileLoader: (String) throws -> String
        ) -> String {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
            let body: String
            switch mode {
            case .reference: body = text
            case .expand:
                if let range = text.range(of: "@/Users/foo/报告.md#架构选型") {
                    var expanded = text
                    expanded.replaceSubrange(range, with: "## 架构选型\n章节正文")
                    body = expanded
                } else {
                    body = text
                }
            }
            guard let rawTemplate = template?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawTemplate.isEmpty else { return body }
            if rawTemplate.contains("{{prompt}}") {
                return rawTemplate.replacingOccurrences(of: "{{prompt}}", with: body)
            }
            if rawTemplate.contains("{{content}}") {
                return rawTemplate.replacingOccurrences(of: "{{content}}", with: body)
            }
            return "\(rawTemplate)\n\n\(body)"
        }

        let cases: [(String, PromptCopyMode, String?)] = [
            (draft, .reference, nil),
            (draft, .expand, nil),
            (draft, .reference, "你是架构师。\n---\n{{prompt}}\n---"),
            (draft, .expand, "内容:\n{{content}}"),
            (draft, .reference, "请简洁回答："),
            ("   \n\t ", .reference, "前置模板：\n{{prompt}}")
        ]

        for (text, mode, template) in cases {
            let current = PromptRenderer.render(
                text,
                mode: mode,
                template: template,
                attachments: [],
                fileLoader: loginLoader
            )
            let legacy = legacyRender(text, mode: mode, template: template, fileLoader: loginLoader)
            #expect(current == legacy)

            let defaulted = PromptRenderer.render(
                text,
                mode: mode,
                template: template,
                fileLoader: loginLoader
            )
            #expect(defaulted == legacy)
        }

        let empty = PromptRenderer.render("   ", mode: .reference, template: nil, attachments: []) { _ in "" }
        #expect(empty == "")
    }

    @Test("PromptRenderer.render 追加图片行在正文末尾再套模板，展开不影响图片引用")
    func testRenderWithAttachments() {
        let draft = "请分析 @/Users/foo/报告.md#架构选型"
        let loader: (String) throws -> String = { _ in "# 报告\n## 架构选型\n章节正文" }
        let cleanImage = "/Users/foo/FloatJot/PromptBoard/assets/img-0123456789abcdef.png"
        let spacedImage = "/Users/foo/My Notes/assets/img-0123456789abcdef-2.png"

        // 引用模式：正文不变 + 空行 + 图片行
        let reference = PromptRenderer.render(
            draft,
            mode: .reference,
            template: nil,
            attachments: [cleanImage, spacedImage],
            fileLoader: loader
        )
        let expectedReference = draft
            + "\n\n![](\(cleanImage))\n![](<\(spacedImage)>)"
        #expect(reference == expectedReference)

        // 展开模式：只展开 draftText，图片行原样
        let expand = PromptRenderer.render(
            draft,
            mode: .expand,
            template: nil,
            attachments: [cleanImage],
            fileLoader: loader
        )
        #expect(expand == "请分析 ## 架构选型\n章节正文\n\n![](\(cleanImage))")
        #expect(expand.contains("![](\(cleanImage))"))
        #expect(expand.contains("![](\(cleanImage))"))

        // 模板包裹：图片行在正文末尾、一起进入模板
        let templated = PromptRenderer.render(
            draft,
            mode: .reference,
            template: "前缀\n{{prompt}}\n后缀",
            attachments: [cleanImage],
            fileLoader: loader
        )
        #expect(templated == "前缀\n\(draft)\n\n![](\(cleanImage))\n后缀")

        // 仅图片无文字也可渲染
        let imageOnly = PromptRenderer.render(
            "",
            mode: .reference,
            template: nil,
            attachments: [cleanImage],
            fileLoader: loader
        )
        #expect(imageOnly == "![](\(cleanImage))")
    }

    // MARK: - PromptAssembler / NonReadingPromptAssembler 扩展与回归

    @Test("PromptAssembler：baseDirectory 为空逐字节不变，非空时改写 notes 中 assets 相对引用")
    func testReadingPromptAssemblerBaseDirectoryRewriting() {
        let assembler = PromptAssembler()
        let fm = BookFrontmatter(book: "原则", author: "瑞·达利欧", sourceURL: "https://weread.qq.com/web/reader/p")
        let imageEntry = QuickNoteEntry(
            id: "id-img",
            quote: "原文引述",
            thought: "想法正文\n\n![](assets/img-0123456789abcdef.png)",
            status: .raw
        )
        let plainEntry = QuickNoteEntry(id: "id-plain", thought: "纯文字想法", status: .raw)
        let doc = BookNoteDocument(
            frontmatter: fm,
            entries: [imageEntry, plainEntry],
            fileURL: URL(fileURLWithPath: "/Users/x/notes/原则.md")
        )

        // 无图片条目：baseDirectory 为 nil 与传入目录均与 4 参旧接口逐字节一致
        let plainDoc = BookNoteDocument(frontmatter: fm, entries: [plainEntry], fileURL: doc.fileURL)
        let legacyPlain = assembler.assemble(
            document: plainDoc,
            mode: .allUnorganized,
            currentEntryID: "id-plain",
            template: ""
        )
        let nilBasePlain = assembler.assemble(
            document: plainDoc,
            mode: .allUnorganized,
            currentEntryID: "id-plain",
            template: "",
            baseDirectory: nil
        )
        let withBasePlain = assembler.assemble(
            document: plainDoc,
            mode: .allUnorganized,
            currentEntryID: "id-plain",
            template: "",
            baseDirectory: URL(fileURLWithPath: "/Users/x/我的 笔记", isDirectory: true)
        )
        #expect(nilBasePlain == legacyPlain)
        #expect(withBasePlain == legacyPlain)

        // 含图片条目：nil 与旧接口逐字节一致
        let legacyImage = assembler.assemble(
            document: doc,
            mode: .allUnorganized,
            currentEntryID: "id-img",
            template: ""
        )
        let nilBaseImage = assembler.assemble(
            document: doc,
            mode: .allUnorganized,
            currentEntryID: "id-img",
            template: "",
            baseDirectory: nil
        )
        #expect(nilBaseImage == legacyImage)
        #expect(legacyImage.contains("![](assets/img-0123456789abcdef.png)"))

        // 非空 baseDirectory：相对引用改写为绝对路径（含空格 → <...> 包裹）
        let rewritten = assembler.assemble(
            document: doc,
            mode: .allUnorganized,
            currentEntryID: "id-img",
            template: "",
            baseDirectory: URL(fileURLWithPath: "/Users/x/我的 笔记", isDirectory: true)
        )
        #expect(rewritten.contains("![](</Users/x/我的 笔记/assets/img-0123456789abcdef.png>)"))
        #expect(!rewritten.contains("![](assets/img-0123456789abcdef.png)"))

        // 无空格目录不加包裹
        let plainBase = assembler.assemble(
            document: doc,
            mode: .currentEntryOnly,
            currentEntryID: "id-img",
            template: "",
            baseDirectory: URL(fileURLWithPath: "/Users/x/notes", isDirectory: true)
        )
        #expect(plainBase.contains("![](/Users/x/notes/assets/img-0123456789abcdef.png)"))
    }

    @Test("NonReadingPromptAssembler：baseDirectory 为空逐字节不变，非空时改写 notes 中 assets 相对引用")
    func testNonReadingPromptAssemblerBaseDirectoryRewriting() {
        let assembler = NonReadingPromptAssembler()
        let imageEntry = QuickNoteEntry(
            id: "nr-img",
            thought: "闪念正文\n\n![](assets/img-0123456789abcdef.gif)",
            status: .raw,
            source: .flash
        )
        let plainEntry = QuickNoteEntry(
            id: "nr-plain",
            thought: "纯文字闪念",
            status: .raw,
            source: .flash
        )

        let plainLegacy = assembler.assemble(
            entries: [plainEntry],
            mode: .allUnorganized,
            currentEntryID: "nr-plain",
            template: ""
        )
        let plainNil = assembler.assemble(
            entries: [plainEntry],
            mode: .allUnorganized,
            currentEntryID: "nr-plain",
            template: "",
            baseDirectory: nil
        )
        let plainBase = assembler.assemble(
            entries: [plainEntry],
            mode: .allUnorganized,
            currentEntryID: "nr-plain",
            template: "",
            baseDirectory: URL(fileURLWithPath: "/Users/x/notes", isDirectory: true)
        )
        #expect(plainNil == plainLegacy)
        #expect(plainBase == plainLegacy)

        let imageLegacy = assembler.assemble(
            entries: [imageEntry],
            mode: .allUnorganized,
            currentEntryID: "nr-img",
            template: ""
        )
        let imageNil = assembler.assemble(
            entries: [imageEntry],
            mode: .allUnorganized,
            currentEntryID: "nr-img",
            template: "",
            baseDirectory: nil
        )
        #expect(imageNil == imageLegacy)

        let rewritten = assembler.assemble(
            entries: [imageEntry],
            mode: .allUnorganized,
            currentEntryID: "nr-img",
            template: "",
            baseDirectory: URL(fileURLWithPath: "/Users/x/notes", isDirectory: true)
        )
        #expect(rewritten.contains("![](/Users/x/notes/assets/img-0123456789abcdef.gif)"))
        #expect(!rewritten.contains("![](assets/img-0123456789abcdef.gif)"))
    }
}
