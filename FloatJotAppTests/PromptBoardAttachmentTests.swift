import AppKit
import Foundation
import NoteCore
import Testing
@testable import FloatJot

// MARK: - 白板附件测试替身

private final class BoardContextCapturer: ContextCapturing, @unchecked Sendable {
    var permissionsToReturn = PermissionSnapshot(accessibilityGranted: true)

    func captureActiveReadingContext() async -> ReadingContext { .unclassified() }
    func captureSelectedText() async -> SelectionCaptureResult { .empty }
    func checkPermissions() -> PermissionSnapshot { permissionsToReturn }
    func openSystemPermissionSettings(_ kind: PermissionKind) {}
}

private struct BoardMarkdownProvider: MarkdownEditorContextProviding {
    func currentMarkdownDocument() async throws -> MarkdownDocumentContext {
        MarkdownDocumentContext()
    }
}

private final class BoardClipboardWriter: ClipboardWriting, @unchecked Sendable {
    var writtenTexts: [String] = []
    var lastWritten: String? { writtenTexts.last }

    func writePlainText(_ text: String) {
        writtenTexts.append(text)
    }
}

/// 可控归一化器：记录调用线程 / 次数 / maxPixel，并可用信号量卡住后台任务模拟「占位中」。
private final class BoardProbeNormalizer: ImageFormatNormalizing, @unchecked Sendable {
    private let lock = NSLock()
    private var normalizedImage: NormalizedImage?
    private var thumbnailImage: NSImage?
    private var gate: DispatchSemaphore?

    private var _normalizeCallCount = 0
    private var _thumbnailCallCount = 0
    private var _didEnterNormalize = false
    private var _normalizeFinished = false
    private var _normalizeOnMainThread = false
    private var _thumbnailOnMainThread = false
    private var _lastThumbnailMaxPixel: Int?

    init(
        normalizedImage: NormalizedImage? = BoardProbeNormalizer.defaultNormalized(),
        thumbnailImage: NSImage? = NSImage(data: AttachmentTestImages.png())
    ) {
        self.normalizedImage = normalizedImage
        self.thumbnailImage = thumbnailImage
    }

    static func defaultNormalized(width: Int = 64, height: Int = 40) -> NormalizedImage {
        NormalizedImage(
            data: AttachmentTestImages.png(width: width, height: height),
            format: .png,
            pixelWidth: width,
            pixelHeight: height
        )
    }

    var normalizeCallCount: Int {
        lock.lock(); defer { lock.unlock() }
        return _normalizeCallCount
    }

    var thumbnailCallCount: Int {
        lock.lock(); defer { lock.unlock() }
        return _thumbnailCallCount
    }

    var didEnterNormalize: Bool {
        lock.lock(); defer { lock.unlock() }
        return _didEnterNormalize
    }

    var normalizeFinished: Bool {
        lock.lock(); defer { lock.unlock() }
        return _normalizeFinished
    }

    var normalizeOnMainThread: Bool {
        lock.lock(); defer { lock.unlock() }
        return _normalizeOnMainThread
    }

    var thumbnailOnMainThread: Bool {
        lock.lock(); defer { lock.unlock() }
        return _thumbnailOnMainThread
    }

    var lastThumbnailMaxPixel: Int? {
        lock.lock(); defer { lock.unlock() }
        return _lastThumbnailMaxPixel
    }

    func setGate(_ semaphore: DispatchSemaphore?) {
        lock.lock(); defer { lock.unlock() }
        gate = semaphore
    }

    func setNormalizedImage(_ image: NormalizedImage?) {
        lock.lock(); defer { lock.unlock() }
        normalizedImage = image
    }

    func normalize(_ snapshot: ClipboardImageSnapshot) -> NormalizedImage? {
        lock.lock()
        _normalizeCallCount += 1
        _normalizeOnMainThread = Thread.isMainThread
        _didEnterNormalize = true
        let localGate = gate
        lock.unlock()

        if let localGate {
            localGate.wait()
        }

        lock.lock()
        _normalizeFinished = true
        let result = normalizedImage
        lock.unlock()
        return result
    }

    func thumbnail(for imageData: Data, maxPixel: Int) -> NSImage? {
        lock.lock()
        _thumbnailCallCount += 1
        _thumbnailOnMainThread = Thread.isMainThread
        _lastThumbnailMaxPixel = maxPixel
        let result = thumbnailImage
        lock.unlock()
        return result
    }
}

// MARK: - 测试辅助

private func boardStagedFiles(in directory: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
}

@MainActor
private func boardWaitUntil(
    timeout: TimeInterval = 4,
    _ condition: () -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

// MARK: - 测试套件

@Suite("Task 4: 白板图片附件 草稿恢复 / 复制交付 / 清空集成测试")
struct PromptBoardAttachmentTests {
    @MainActor
    private struct Harness {
        let vm: PromptBoardViewModel
        let reader: MockClipboardImageReader
        let normalizer: BoardProbeNormalizer
        let clipboard: BoardClipboardWriter
        let draftStore: FilePromptBoardDraftStore
        let staging: DraftAttachmentStaging
        let prefsSuite: String
    }

    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makePreferences(suiteName: String, notesDir: URL) -> UserDefaultsPreferencesStore {
        let defaults = UserDefaults(suiteName: suiteName)!
        let prefs = UserDefaultsPreferencesStore(userDefaults: defaults)
        prefs.update { $0.notesDirectoryPath = notesDir.path }
        return prefs
    }

    @MainActor
    private func makeHarness(
        rootDir: URL,
        stagingBase: URL? = nil,
        normalizer: BoardProbeNormalizer? = nil,
        draftStore: FilePromptBoardDraftStore? = nil,
        reader: MockClipboardImageReader? = nil,
        suiteName: String? = nil
    ) -> Harness {
        let suite = suiteName ?? "BoardAttachmentTests.\(UUID().uuidString)"
        let notesDir = rootDir.appendingPathComponent("notes", isDirectory: true)
        try? FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        let prefs = makePreferences(suiteName: suite, notesDir: notesDir)

        let readerBox = reader ?? MockClipboardImageReader()
        let probe = normalizer ?? BoardProbeNormalizer()
        let clipboard = BoardClipboardWriter()
        let staging = DraftAttachmentStaging(
            baseDirectory: stagingBase ?? rootDir.appendingPathComponent("staging", isDirectory: true)
        )
        let store = draftStore ?? FilePromptBoardDraftStore(
            storageURL: rootDir.appendingPathComponent("PromptBoard/draft.txt")
        )

        let vm = PromptBoardViewModel(
            markdownContextProvider: BoardMarkdownProvider(),
            draftStore: store,
            clipboard: clipboard,
            preferencesStore: prefs,
            contextCapturer: BoardContextCapturer(),
            clipboardImageReader: readerBox,
            imageNormalizer: probe,
            attachmentStaging: staging,
            debounceDuration: .milliseconds(30)
        )

        return Harness(
            vm: vm,
            reader: readerBox,
            normalizer: probe,
            clipboard: clipboard,
            draftStore: store,
            staging: staging,
            prefsSuite: suite
        )
    }

    private func pngSnapshot(width: Int = 64, height: Int = 40) -> ClipboardImageSnapshot {
        ClipboardImageSnapshot(
            data: AttachmentTestImages.png(width: width, height: height),
            sourceFormat: .png
        )
    }

    /// 粘贴一张图片并等待其变为就绪项。
    @MainActor
    private func pasteAndWait(
        _ h: Harness,
        width: Int = 64,
        height: Int = 40
    ) async -> String? {
        h.reader.snapshotToReturn = pngSnapshot(width: width, height: height)
        let consumed = h.vm.handlePasteCommand()
        #expect(consumed)
        guard let itemID = h.vm.attachments.last?.id else { return nil }
        let ready = await boardWaitUntil {
            h.vm.attachments.first(where: { $0.id == itemID })?.reference != nil
        }
        #expect(ready)
        return itemID
    }

    // MARK: - AC-404 / REQ-413 / ADR-010 决定 4：白板复制交付

    @Test("白板复制交付：引用 / 展开两模式均输出纯 Markdown 绝对路径，含空格括号路径加 <...>，去重一行，仅图片可复制")
    @MainActor
    func testCopyToPasteboardDeliversAbsoluteImagePathsInBothModes() async throws {
        let root = try makeTempDir("board-copy")
        defer { try? FileManager.default.removeItem(at: root) }

        // 暂存目录路径含空格与括号 → 复制产物必须用 `<...>` 包裹
        let stagingBase = root.appendingPathComponent("staging base (004)", isDirectory: true)
        let h = makeHarness(rootDir: root, stagingBase: stagingBase)
        defer { UserDefaults().removePersistentDomain(forName: h.prefsSuite) }

        // 展开模式用的本地 .md
        let mdURL = root.appendingPathComponent("调研 报告.md")
        try """
        # 调研报告

        ## 结论

        结论正文内容：本地优先。

        ## 其它

        其它章节不应出现。
        """.write(to: mdURL, atomically: true, encoding: .utf8)

        h.vm.selectTab(.promptBoard)
        h.vm.updateDraftText("请分析：\n@\(mdURL.path)#结论")

        // 同一张图粘贴两次 → 共享同一 fileName
        let firstID = try #require(await pasteAndWait(h))
        let secondID = try #require(await pasteAndWait(h))
        let firstRef = try #require(h.vm.attachments.first(where: { $0.id == firstID })?.reference)
        let secondRef = try #require(h.vm.attachments.first(where: { $0.id == secondID })?.reference)
        #expect(firstRef.fileName == secondRef.fileName)
        #expect(h.normalizer.normalizeOnMainThread == false)
        #expect(h.normalizer.thumbnailOnMainThread == false)
        #expect(h.normalizer.lastThumbnailMaxPixel == 256)

        let fileName = firstRef.fileName
        let absolutePath = h.staging.promptBoardAssetsDirectory
            .appendingPathComponent(fileName, isDirectory: false)
            .standardizedFileURL
            .path
        #expect(absolutePath.contains(" "))
        #expect(absolutePath.contains("("))
        let expectedLine = MarkdownImageSyntax.imageLine(path: absolutePath)
        #expect(expectedLine.hasPrefix("![](<"))
        #expect(expectedLine.hasSuffix(">)"))

        // 1) 引用模式：保留 `@路径#章节`，末尾追加唯一一行绝对路径图片引用
        h.vm.setCopyMode(.reference)
        h.vm.copyToPasteboard()
        let referenceOutput = try #require(h.clipboard.lastWritten)
        #expect(referenceOutput.hasSuffix("\n\n\(expectedLine)"))
        #expect(referenceOutput.components(separatedBy: expectedLine).count - 1 == 1)
        #expect(referenceOutput.contains("@\(mdURL.path)#结论"))
        #expect(!referenceOutput.contains("data:image"))
        #expect(!referenceOutput.contains("base64"))

        // 2) 展开模式：只展开 `@` 引用，不破坏图片引用，图片行仍在末尾且仅一行
        h.vm.setCopyMode(.expand)
        h.vm.copyToPasteboard()
        let expandOutput = try #require(h.clipboard.lastWritten)
        #expect(expandOutput.contains("结论正文内容：本地优先。"))
        #expect(!expandOutput.contains("其它章节不应出现。"))
        #expect(expandOutput.hasSuffix("\n\n\(expectedLine)"))
        #expect(expandOutput.components(separatedBy: expectedLine).count - 1 == 1)
        #expect(!expandOutput.contains("data:image"))
        #expect(!expandOutput.contains("base64"))

        // 3) 仅图片无文字：白板视为非空可复制
        h.vm.resetDraft()
        h.vm.setCopyMode(.reference)
        _ = try #require(await pasteAndWait(h))
        h.vm.updateDraftText("")
        h.vm.copyToPasteboard()
        let imageOnlyOutput = try #require(h.clipboard.lastWritten)
        #expect(imageOnlyOutput == expectedLine)
        #expect(h.vm.copyFeedbackMessage == "已复制（引用模式）")
    }

    // MARK: - AC-416 / REQ-412：草稿阶段用户笔记目录零写入

    @Test("草稿阶段粘贴并保存后，用户笔记目录与 assets/ 不出现任何文件")
    @MainActor
    func testDraftStageNeverWritesIntoNotesDirectory() async throws {
        let root = try makeTempDir("board-zero-write")
        defer { try? FileManager.default.removeItem(at: root) }

        // 暂存基目录刻意放在笔记目录之外
        let stagingBase = root.appendingPathComponent("staging", isDirectory: true)
        let h = makeHarness(rootDir: root, stagingBase: stagingBase)
        defer { UserDefaults().removePersistentDomain(forName: h.prefsSuite) }

        h.vm.selectTab(.promptBoard)
        h.vm.updateDraftText("白板草稿")
        _ = try #require(await pasteAndWait(h))
        h.vm.flushPendingSave()

        let notesDir = root.appendingPathComponent("notes", isDirectory: true)
        let assetsDir = notesDir.appendingPathComponent("assets", isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: assetsDir.path))
        let notesEntries = (try? FileManager.default.contentsOfDirectory(atPath: notesDir.path)) ?? []
        #expect(notesEntries.isEmpty)

        // 草稿确实已完成保存（draft.txt + sidecar + 暂存区文件都在 App 草稿区）
        let loaded = h.draftStore.load()
        #expect(loaded.text == "白板草稿")
        #expect(loaded.attachments.count == 1)
        #expect(FileManager.default.fileExists(atPath: h.draftStore.sidecarURL.path))
        let fileName = try #require(loaded.attachments.first?.fileName)
        #expect(boardStagedFiles(in: h.staging.promptBoardAssetsDirectory).contains(fileName))
    }

    // MARK: - AC-406 / REQ-405：重启恢复

    @Test("重启恢复：文本 / sidecar 附件 / 缩略图恢复；暂存文件缺失静默丢弃；sidecar 损坏文本仍恢复")
    @MainActor
    func testRestartRestoresDraftAttachmentsAndDegradesGracefully() async throws {
        let root = try makeTempDir("board-restore")
        defer { try? FileManager.default.removeItem(at: root) }

        let suite = "BoardAttachmentRestore.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        let draftStore = FilePromptBoardDraftStore(
            storageURL: root.appendingPathComponent("PromptBoard/draft.txt")
        )
        let stagingBase = root.appendingPathComponent("staging", isDirectory: true)

        let first = makeHarness(
            rootDir: root,
            stagingBase: stagingBase,
            draftStore: draftStore,
            suiteName: suite
        )
        first.vm.selectTab(.promptBoard)
        first.vm.updateDraftText("重启恢复文本")
        first.normalizer.setNormalizedImage(BoardProbeNormalizer.defaultNormalized(width: 64, height: 40))
        let firstID = try #require(await pasteAndWait(first, width: 64, height: 40))
        first.normalizer.setNormalizedImage(BoardProbeNormalizer.defaultNormalized(width: 80, height: 60))
        let secondID = try #require(await pasteAndWait(first, width: 80, height: 60))
        let firstName = try #require(first.vm.attachments.first(where: { $0.id == firstID })?.reference?.fileName)
        let secondName = try #require(first.vm.attachments.first(where: { $0.id == secondID })?.reference?.fileName)
        #expect(firstName != secondName)
        first.vm.flushPendingSave()

        // 1) 重建 ViewModel（模拟退出并重启 App）：文本 + 两项附件 + 缩略图全部恢复
        let restoredProbe = BoardProbeNormalizer()
        let restarted = makeHarness(
            rootDir: root,
            stagingBase: stagingBase,
            normalizer: restoredProbe,
            draftStore: draftStore,
            suiteName: suite
        )
        #expect(restarted.vm.draftText == "重启恢复文本")
        #expect(restarted.vm.attachments.count == 2)
        #expect(Set(restarted.vm.attachments.compactMap { $0.reference?.fileName }) == [firstName, secondName])
        #expect(restarted.vm.attachments.allSatisfy { $0.thumbnail != nil })
        #expect(restoredProbe.thumbnailCallCount == 2)
        #expect(restoredProbe.lastThumbnailMaxPixel == 256)
        #expect(restarted.vm.attachments.allSatisfy { $0.failureMessage == nil })

        // 2) 暂存文件缺失的附件静默丢弃，其它附件与文本照常恢复
        let firstStagedURL = stagingBase
            .appendingPathComponent("PromptBoard/assets", isDirectory: true)
            .appendingPathComponent(firstName, isDirectory: false)
        try FileManager.default.removeItem(at: firstStagedURL)

        let afterMissing = makeHarness(
            rootDir: root,
            stagingBase: stagingBase,
            draftStore: draftStore,
            suiteName: suite
        )
        #expect(afterMissing.vm.draftText == "重启恢复文本")
        #expect(afterMissing.vm.attachments.count == 1)
        #expect(afterMissing.vm.attachments.first?.reference?.fileName == secondName)

        // 3) sidecar 损坏：按空附件处理，draft.txt 文本照常恢复
        try Data("{ not valid json".utf8).write(to: draftStore.sidecarURL, options: .atomic)
        let afterCorrupt = makeHarness(
            rootDir: root,
            stagingBase: stagingBase,
            draftStore: draftStore,
            suiteName: suite
        )
        #expect(afterCorrupt.vm.draftText == "重启恢复文本")
        #expect(afterCorrupt.vm.attachments.isEmpty)
    }

    // MARK: - ADR-010 决定 3：清空白板

    @Test("清空白板：resetDraft 删除 sidecar 与暂存图片文件，sidecar 无残留附件")
    @MainActor
    func testResetDraftDeletesSidecarAndStagedFiles() async throws {
        let root = try makeTempDir("board-reset")
        defer { try? FileManager.default.removeItem(at: root) }
        let h = makeHarness(rootDir: root)
        defer { UserDefaults().removePersistentDomain(forName: h.prefsSuite) }

        h.vm.selectTab(.promptBoard)
        h.vm.updateDraftText("即将清空")
        let itemID = try #require(await pasteAndWait(h))
        let fileName = try #require(h.vm.attachments.first(where: { $0.id == itemID })?.reference?.fileName)
        h.vm.flushPendingSave()

        let stagedURL = h.staging.promptBoardAssetsDirectory.appendingPathComponent(fileName, isDirectory: false)
        #expect(FileManager.default.fileExists(atPath: stagedURL.path))
        #expect(FileManager.default.fileExists(atPath: h.draftStore.sidecarURL.path))

        h.vm.resetDraft()

        #expect(h.vm.draftText.isEmpty)
        #expect(h.vm.attachments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: stagedURL.path))
        #expect(!FileManager.default.fileExists(atPath: h.draftStore.sidecarURL.path))
        #expect(!FileManager.default.fileExists(atPath: h.draftStore.storageURL.path))
        let loaded = h.draftStore.load()
        #expect(loaded.text.isEmpty)
        #expect(loaded.attachments.isEmpty)

        // 清空后复制不再产出任何内容
        h.vm.copyToPasteboard()
        #expect(h.clipboard.writtenTexts.isEmpty)
        #expect(h.vm.copyFeedbackMessage == "白板为空，未复制")
    }

    // MARK: - design.md 2.3.2：占位态移除

    @Test("占位态移除：取消后台 Task，占位消失，暂存目录与 sidecar 均不残留该图")
    @MainActor
    func testRemovingPlaceholderCancelsTaskAndLeavesNoResidue() async throws {
        let root = try makeTempDir("board-placeholder")
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = DispatchSemaphore(value: 0)
        let probe = BoardProbeNormalizer()
        probe.setGate(gate)
        let h = makeHarness(rootDir: root, normalizer: probe)
        defer {
            gate.signal()
            UserDefaults().removePersistentDomain(forName: h.prefsSuite)
        }

        h.vm.selectTab(.promptBoard)
        h.reader.snapshotToReturn = pngSnapshot()
        #expect(h.vm.handlePasteCommand())
        let itemID = try #require(h.vm.attachments.first?.id)
        #expect(h.vm.attachments.first?.reference == nil)

        // 等待后台任务进入 normalize（被 gate 卡住，处于占位中）
        let entered = await boardWaitUntil { probe.didEnterNormalize }
        #expect(entered)

        h.vm.removeAttachment(id: itemID)
        #expect(h.vm.attachments.isEmpty)

        gate.signal()
        let finished = await boardWaitUntil { probe.normalizeFinished }
        #expect(finished)
        // 等待取消结果回到主线程完成清理
        try? await Task.sleep(for: .milliseconds(200))

        #expect(h.vm.attachments.isEmpty)
        #expect(probe.thumbnailCallCount == 0)
        #expect(boardStagedFiles(in: h.staging.promptBoardAssetsDirectory).isEmpty)

        h.vm.flushPendingSave()
        #expect(h.draftStore.load().attachments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: h.draftStore.sidecarURL.path))

        h.vm.copyToPasteboard()
        #expect(h.clipboard.writtenTexts.isEmpty)
    }

    // MARK: - design.md 2.2.3：暂存引用计数保护

    @Test("空引用计数：同图两项共享 fileName，移除其一保留暂存文件，移除最后一项才删除")
    @MainActor
    func testStagedFileReferenceCountingOnRemoval() async throws {
        let root = try makeTempDir("board-refcount")
        defer { try? FileManager.default.removeItem(at: root) }
        let h = makeHarness(rootDir: root)
        defer { UserDefaults().removePersistentDomain(forName: h.prefsSuite) }

        h.vm.selectTab(.promptBoard)
        h.vm.updateDraftText("共享图片")
        let firstID = try #require(await pasteAndWait(h))
        let secondID = try #require(await pasteAndWait(h))
        #expect(h.vm.attachments.count == 2)

        let firstRef = try #require(h.vm.attachments.first(where: { $0.id == firstID })?.reference)
        let secondRef = try #require(h.vm.attachments.first(where: { $0.id == secondID })?.reference)
        #expect(firstRef.fileName == secondRef.fileName)
        let fileName = firstRef.fileName
        let stagedURL = h.staging.promptBoardAssetsDirectory.appendingPathComponent(fileName, isDirectory: false)
        #expect(FileManager.default.fileExists(atPath: stagedURL.path))

        // 移除其中一项：另一项仍引用同一 fileName → 暂存文件保留
        h.vm.removeAttachment(id: firstID)
        #expect(h.vm.attachments.count == 1)
        #expect(FileManager.default.fileExists(atPath: stagedURL.path))

        h.vm.flushPendingSave()
        #expect(h.draftStore.load().attachments.count == 1)

        // 移除最后一项：无引用 → 暂存文件删除，sidecar 无残留
        h.vm.removeAttachment(id: secondID)
        #expect(h.vm.attachments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: stagedURL.path))

        h.vm.flushPendingSave()
        #expect(h.draftStore.load().attachments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: h.draftStore.sidecarURL.path))
    }

    // MARK: - AC-402 / AC-417 / NG-06：纯文本回退与无图片复制回归

    @Test("纯文本剪贴板回退返回 false；无图片场景白板复制输出与现状逐字节一致")
    @MainActor
    func testPlainTextFallbackAndNoImageCopyOutputUnchanged() throws {
        let root = try makeTempDir("board-regression")
        defer { try? FileManager.default.removeItem(at: root) }
        let h = makeHarness(rootDir: root)
        defer { UserDefaults().removePersistentDomain(forName: h.prefsSuite) }

        // 纯文本 / 空剪贴板：不消费事件，不产生附件项，文本不变
        h.vm.selectTab(.promptBoard)
        h.vm.updateDraftText("原始文本")
        h.reader.snapshotToReturn = nil
        #expect(h.vm.handlePasteCommand() == false)
        #expect(h.vm.attachments.isEmpty)
        #expect(h.vm.draftText == "原始文本")

        // 无图片复制：与不传 attachments 的 PromptRenderer 输出逐字节一致
        let mdURL = root.appendingPathComponent("基准.md")
        try "# 文档\n\n## 章节\n\n章节正文。\n".write(to: mdURL, atomically: true, encoding: .utf8)
        let text = "请参考：\n@\(mdURL.path)#章节"
        h.vm.updateDraftText(text)

        h.vm.setCopyMode(.reference)
        h.vm.copyToPasteboard()
        let referenceOutput = try #require(h.clipboard.lastWritten)
        let expectedReference = PromptRenderer.render(text, mode: .reference) { path in
            try String(contentsOfFile: path, encoding: .utf8)
        }
        #expect(referenceOutput == expectedReference)
        #expect(referenceOutput == text)

        h.vm.setCopyMode(.expand)
        h.vm.copyToPasteboard()
        let expandOutput = try #require(h.clipboard.lastWritten)
        let expectedExpand = PromptRenderer.render(text, mode: .expand) { path in
            try String(contentsOfFile: path, encoding: .utf8)
        }
        #expect(expandOutput == expectedExpand)
        #expect(expandOutput.contains("章节正文。"))
        #expect(!expandOutput.contains("@\(mdURL.path)"))
        #expect(!expandOutput.contains("!["))
    }
}
