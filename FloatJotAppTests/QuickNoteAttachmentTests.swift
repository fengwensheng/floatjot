import AppKit
import Foundation
import NoteCore
import Testing
@testable import FloatJot

// MARK: - 速记附件测试替身

private final class StubContextCapturer: ContextCapturing, @unchecked Sendable {
    var contextToReturn: ReadingContext = .unclassified()
    var permissionsToReturn = PermissionSnapshot(accessibilityGranted: true)

    func captureActiveReadingContext() async -> ReadingContext { contextToReturn }
    func captureSelectedText() async -> SelectionCaptureResult { .empty }
    func checkPermissions() -> PermissionSnapshot { permissionsToReturn }
    func openSystemPermissionSettings(_ kind: PermissionKind) {}
}

private struct StubForegroundResolver: ForegroundContextResolving {
    let resolved: ResolvedContext
    func resolveForegroundContext() async -> ResolvedContext { resolved }
}

private final class StubClipboardWriter: ClipboardWriting, @unchecked Sendable {
    var lastWritten: String?
    func writePlainText(_ text: String) {
        lastWritten = text
    }
}

/// 可控归一化器：记录归一化 / 缩略图发生在哪个线程、调用次数、maxPixel，并支持用信号量卡住后台任务模拟「占位中」。
private final class ProbeImageNormalizer: ImageFormatNormalizing, @unchecked Sendable {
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

    init(pngData: Data = AttachmentTestImages.png()) {
        let image = NormalizedImage(data: pngData, format: .png, pixelWidth: 64, pixelHeight: 40)
        normalizedImage = image
        thumbnailImage = NSImage(data: pngData)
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

private func isErrorState(_ state: QuickNoteViewModel.SaveState) -> Bool {
    if case .error = state { return true }
    return false
}

@MainActor
private func waitUntil(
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

private func stagedFiles(in directory: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
}

private func assetFiles(inNotesDirectory dir: URL) -> [String] {
    stagedFiles(in: dir.appendingPathComponent("assets", isDirectory: true))
}

private func expectedAbsoluteImageLine(notesDir: URL, fileName: String) -> String {
    let absolutePath = notesDir.standardizedFileURL
        .appendingPathComponent("assets", isDirectory: true)
        .appendingPathComponent(fileName, isDirectory: false)
        .standardizedFileURL
        .path
    return MarkdownImageSyntax.imageLine(path: absolutePath)
}

// MARK: - 测试套件

@Suite("Task 3: 速记图片粘贴 / 归档落盘 / 回滚集成测试")
struct QuickNoteAttachmentTests {
    @MainActor
    private struct Harness {
        let vm: QuickNoteViewModel
        let reader: MockClipboardImageReader
        let normalizer: ProbeImageNormalizer
        let clipboard: StubClipboardWriter
        let prefs: UserDefaultsPreferencesStore
        let staging: DraftAttachmentStaging
        let notesDir: URL
        let cleanup: () -> Void
    }

    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    private func makeHarness(
        notesDir: URL,
        stagingBase: URL? = nil,
        contextMode: ContextMode = .followFrontmost,
        agentTopic: String = "",
        resolved: ResolvedContext = .none,
        normalizer: ProbeImageNormalizer? = nil,
        debounceDuration: Duration = .milliseconds(30)
    ) -> Harness {
        let suiteName = "AttachmentTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let prefs = UserDefaultsPreferencesStore(userDefaults: defaults)
        prefs.update {
            $0.notesDirectoryPath = notesDir.path
            $0.contextMode = contextMode
            $0.agentTopicDraft = agentTopic
        }

        let reader = MockClipboardImageReader()
        let probe = normalizer ?? ProbeImageNormalizer()
        let clipboard = StubClipboardWriter()
        let staging = DraftAttachmentStaging(
            baseDirectory: stagingBase ?? notesDir.appendingPathComponent("staging-base", isDirectory: true)
        )

        let vm = QuickNoteViewModel(
            contextCapturer: StubContextCapturer(),
            noteStore: BookNoteRepository(),
            promptAssembler: PromptAssembler(),
            clipboard: clipboard,
            preferencesStore: prefs,
            nonReadingStore: NonReadingNoteRepository(),
            nonReadingAssembler: NonReadingPromptAssembler(),
            foregroundContextResolver: StubForegroundResolver(resolved: resolved),
            debounceDuration: debounceDuration,
            clipboardImageReader: reader,
            imageNormalizer: probe,
            attachmentStaging: staging
        )

        return Harness(
            vm: vm,
            reader: reader,
            normalizer: probe,
            clipboard: clipboard,
            prefs: prefs,
            staging: staging,
            notesDir: notesDir,
            cleanup: { defaults.removePersistentDomain(forName: suiteName) }
        )
    }

    private func pngSnapshot() -> ClipboardImageSnapshot {
        ClipboardImageSnapshot(data: AttachmentTestImages.png(), sourceFormat: .png)
    }

    /// 粘贴一张图片并等待其变为就绪项。
    @MainActor
    private func pasteAndWait(_ h: Harness) async -> String? {
        h.reader.snapshotToReturn = pngSnapshot()
        let consumed = h.vm.handlePasteCommand()
        #expect(consumed)
        guard let itemID = h.vm.attachments.last?.id else { return nil }
        let ready = await waitUntil {
            h.vm.attachments.first(where: { $0.id == itemID })?.reference != nil
        }
        #expect(ready)
        return itemID
    }

    // MARK: - AC-402 / NG-06：Cmd+V 拦截与纯文本回退

    @Test("Cmd+V 图片拦截：图片剪贴板消费事件且文本不变；纯文本回退返回 false")
    @MainActor
    func testHandlePasteCommandInterceptsImageAndFallsBackForPlainText() async throws {
        let notesDir = try makeTempDir("notes")
        defer { try? FileManager.default.removeItem(at: notesDir) }
        let h = makeHarness(notesDir: notesDir)
        defer { h.cleanup() }

        h.vm.updateThought("已有想法")

        // 纯文本 / 空剪贴板：返回 false，走既有 pasteAsPlainText，不产生附件项
        h.reader.snapshotToReturn = nil
        #expect(h.vm.handlePasteCommand() == false)
        #expect(h.vm.attachments.isEmpty)
        #expect(h.vm.currentEntry.thought == "已有想法")

        // 图片剪贴板：返回 true，文本不变，仅追加占位项（主线程不做归一化）
        h.reader.snapshotToReturn = pngSnapshot()
        #expect(h.vm.handlePasteCommand() == true)
        #expect(h.vm.currentEntry.thought == "已有想法")
        #expect(h.vm.attachments.count == 1)
        #expect(h.vm.attachments[0].reference == nil)
        #expect(h.reader.snapshotCallCount == 2)

        let ready = await waitUntil { h.vm.attachments.first?.reference != nil }
        #expect(ready)
        #expect(h.vm.currentEntry.thought == "已有想法")
    }

    @Test("KeyRoutingTextView：Cmd+V 先问 onPasteCommand，返回 true 时不插入文本，false 回退纯文本粘贴")
    @MainActor
    func testKeyRoutingTextViewCmdVConsultsCallback() throws {
        let textView = KeyRoutingTextView(frame: NSRect(x: 0, y: 0, width: 240, height: 120))
        textView.string = "原文"

        func makeCmdVEvent() throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: .command,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                characters: "v",
                charactersIgnoringModifiers: "v",
                isARepeat: false,
                keyCode: 9
            ))
        }

        var callbackCount = 0
        textView.onPasteCommand = {
            callbackCount += 1
            return true
        }
        let consumed = textView.performKeyEquivalent(with: try makeCmdVEvent())
        #expect(consumed)
        #expect(callbackCount == 1)
        #expect(textView.string == "原文")

        let pasteboard = NSPasteboard.general
        let saved = pasteboard.string(forType: .string)
        pasteboard.clearContents()
        pasteboard.setString("回退文本", forType: .string)
        defer {
            pasteboard.clearContents()
            if let saved { pasteboard.setString(saved, forType: .string) }
        }

        textView.onPasteCommand = {
            callbackCount += 1
            return false
        }
        let consumedFallback = textView.performKeyEquivalent(with: try makeCmdVEvent())
        #expect(consumedFallback)
        #expect(callbackCount == 2)
        #expect(textView.string.contains("回退文本"))
    }

    // MARK: - REQ-404 / AC-408：异步非阻塞

    @Test("粘贴后立即出现占位项；归一化 / 暂存写盘 / 缩略图均在后台线程完成")
    @MainActor
    func testPastePreparesAttachmentOffMainThread() async throws {
        let notesDir = try makeTempDir("notes")
        defer { try? FileManager.default.removeItem(at: notesDir) }
        let h = makeHarness(notesDir: notesDir)
        defer { h.cleanup() }

        h.reader.snapshotToReturn = pngSnapshot()
        #expect(h.vm.handlePasteCommand())

        // handlePasteCommand 同步返回时：占位项已出现，后台尚未开始归一化
        #expect(h.vm.attachments.count == 1)
        #expect(h.vm.attachments[0].reference == nil)
        #expect(h.vm.attachments[0].thumbnail == nil)
        #expect(h.normalizer.normalizeCallCount == 0)
        #expect(h.normalizer.thumbnailCallCount == 0)

        let ready = await waitUntil { h.vm.attachments.first?.reference != nil }
        #expect(ready)
        let item = try #require(h.vm.attachments.first)
        #expect(item.isReady)
        #expect(item.thumbnail != nil)
        #expect(h.normalizer.normalizeCallCount == 1)
        #expect(h.normalizer.thumbnailCallCount == 1)
        #expect(h.normalizer.normalizeOnMainThread == false)
        #expect(h.normalizer.thumbnailOnMainThread == false)
        #expect(h.normalizer.lastThumbnailMaxPixel == 256)

        let fileName = try #require(item.reference?.fileName)
        #expect(fileName.hasPrefix("img-"))
        #expect(fileName.hasSuffix(".png"))
        #expect(stagedFiles(in: h.staging.quickNoteAssetsDirectory).contains(fileName))
    }

    // MARK: - REQ-411 / AC-403：三类落点归档

    @Test("三类落点（书名 / 闪念 / 会话主题）归档到同级 assets/，正文追加相对引用且无 base64")
    @MainActor
    func testArchiveToReadingFlashAndAgentTopicTargets() async throws {
        // 1. 读书：<书名>.md
        do {
            let notesDir = try makeTempDir("notes-reading")
            defer { try? FileManager.default.removeItem(at: notesDir) }
            let h = makeHarness(
                notesDir: notesDir,
                resolved: .reading(ReadingContext(
                    sourceApp: "Safari",
                    bundleIdentifier: "com.apple.Safari",
                    bookTitle: "测试书",
                    chapter: "第一章",
                    sourceURL: "https://example.com/book"
                ))
            )
            defer { h.cleanup() }

            await h.vm.refreshReadingContextAndEntries()
            #expect(h.vm.nonReadingArchiveTarget == nil)
            h.vm.updateThought("读书想法")
            let itemID = try #require(await pasteAndWait(h))
            let fileName = try #require(h.vm.attachments.first(where: { $0.id == itemID })?.reference?.fileName)

            h.vm.flushPendingSave()

            let noteURL = notesDir.appendingPathComponent("测试书.md")
            let content = try String(contentsOf: noteURL, encoding: .utf8)
            #expect(content.contains("读书想法"))
            #expect(content.contains("![](assets/\(fileName))"))
            #expect(content.contains("读书想法\n\n![](assets/\(fileName))"))
            #expect(!content.contains("data:image"))
            #expect(!content.contains("base64"))

            let assetData = try Data(contentsOf: notesDir.appendingPathComponent("assets/\(fileName)"))
            #expect(Array(assetData.prefix(8)) == AttachmentTestImages.pngMagic)
        }

        // 2. 闪念：闪念.md（仅图片无文字也视为非空条目）
        do {
            let notesDir = try makeTempDir("notes-flash")
            defer { try? FileManager.default.removeItem(at: notesDir) }
            let h = makeHarness(notesDir: notesDir, contextMode: .flash)
            defer { h.cleanup() }

            #expect(h.vm.nonReadingArchiveTarget == .flash)
            let itemID = try #require(await pasteAndWait(h))
            let fileName = try #require(h.vm.attachments.first(where: { $0.id == itemID })?.reference?.fileName)

            h.vm.flushPendingSave()

            let noteURL = notesDir.appendingPathComponent("闪念.md")
            let content = try String(contentsOf: noteURL, encoding: .utf8)
            #expect(content.contains("![](assets/\(fileName))"))
            #expect(!content.contains("data:image"))
            #expect(assetFiles(inNotesDirectory: notesDir).contains(fileName))
            #expect(stagedFiles(in: h.staging.quickNoteAssetsDirectory).contains(fileName))
        }

        // 3. 非读书 Agent 对话：<主题>.md
        do {
            let notesDir = try makeTempDir("notes-agent")
            defer { try? FileManager.default.removeItem(at: notesDir) }
            let h = makeHarness(
                notesDir: notesDir,
                contextMode: .followFrontmost,
                agentTopic: "测试主题",
                resolved: .nonReading(appName: "ChatGPT", bundleIdentifier: "com.openai.chat")
            )
            defer { h.cleanup() }

            await h.vm.refreshReadingContextAndEntries()
            #expect(h.vm.nonReadingArchiveTarget == .agentConversation(topic: "测试主题"))
            h.vm.updateThought("对话想法")
            let itemID = try #require(await pasteAndWait(h))
            let fileName = try #require(h.vm.attachments.first(where: { $0.id == itemID })?.reference?.fileName)

            h.vm.flushPendingSave()

            let noteURL = notesDir.appendingPathComponent("测试主题.md")
            let content = try String(contentsOf: noteURL, encoding: .utf8)
            #expect(content.contains("对话想法"))
            #expect(content.contains("![](assets/\(fileName))"))
            #expect(!content.contains("data:image"))
            #expect(assetFiles(inNotesDirectory: notesDir).contains(fileName))
        }
    }

    // MARK: - REQ-414 / ADR-010 决定 5：移除即回滚

    @Test("移除附件后重新归档：引用消失，笔记全文不再引用时删除 assets 文件；仍被其它条目引用时不删")
    @MainActor
    func testRemovalRollbackDeletesUnreferencedAssetFileOnly() async throws {
        let notesDir = try makeTempDir("notes")
        defer { try? FileManager.default.removeItem(at: notesDir) }
        let h = makeHarness(notesDir: notesDir)
        defer { h.cleanup() }

        h.vm.updateBookTitle("回滚测试")
        h.vm.updateThought("带图想法")
        let firstID = try #require(await pasteAndWait(h))
        let fileName = try #require(h.vm.attachments.first(where: { $0.id == firstID })?.reference?.fileName)
        h.vm.flushPendingSave()

        let noteURL = notesDir.appendingPathComponent("回滚测试.md")
        let assetURL = notesDir.appendingPathComponent("assets/\(fileName)")
        #expect(FileManager.default.fileExists(atPath: assetURL.path))
        let initialContent = try String(contentsOf: noteURL, encoding: .utf8)
        #expect(initialContent.contains(fileName))

        // 移除唯一附件 → 重新归档：引用消失且 assets 文件被删除
        h.vm.removeAttachment(id: firstID)
        h.vm.flushPendingSave()

        let afterRemoval = try String(contentsOf: noteURL, encoding: .utf8)
        #expect(!afterRemoval.contains(fileName))
        #expect(afterRemoval.contains("带图想法"))
        #expect(!FileManager.default.fileExists(atPath: assetURL.path))

        // 同图仍被笔记内其它条目引用时不删：先归档一条引用该图的条目，再归档第二条后移除第二条
        h.vm.updateThought("条目一")
        _ = try #require(await pasteAndWait(h))
        h.vm.flushPendingSave()
        #expect(FileManager.default.fileExists(atPath: assetURL.path))

        h.vm.startNewEntry()
        #expect(h.vm.attachments.isEmpty)
        h.vm.updateThought("条目二")
        let secondID = try #require(await pasteAndWait(h))
        h.vm.flushPendingSave()
        let twoReferences = try String(contentsOf: noteURL, encoding: .utf8)
        #expect(twoReferences.components(separatedBy: fileName).count - 1 == 2)

        h.vm.removeAttachment(id: secondID)
        h.vm.flushPendingSave()

        let afterSecondRemoval = try String(contentsOf: noteURL, encoding: .utf8)
        #expect(afterSecondRemoval.components(separatedBy: fileName).count - 1 == 1)
        #expect(afterSecondRemoval.contains("条目一"))
        #expect(FileManager.default.fileExists(atPath: assetURL.path))
    }

    // MARK: - design.md 2.3.2：占位态移除

    @Test("占位态移除：取消后台 Task，暂存目录与归档产物不残留该图")
    @MainActor
    func testRemovingPlaceholderCancelsTaskAndLeavesNoResidue() async throws {
        let notesDir = try makeTempDir("notes")
        defer { try? FileManager.default.removeItem(at: notesDir) }
        let gate = DispatchSemaphore(value: 0)
        let probe = ProbeImageNormalizer()
        probe.setGate(gate)
        let h = makeHarness(notesDir: notesDir, normalizer: probe)
        defer {
            gate.signal()
            h.cleanup()
        }

        h.vm.updateThought("不应落盘图片")
        h.reader.snapshotToReturn = pngSnapshot()
        #expect(h.vm.handlePasteCommand())
        let itemID = try #require(h.vm.attachments.first?.id)

        // 等待后台任务进入 normalize（被 gate 卡住，处于占位中）
        let entered = await waitUntil { probe.didEnterNormalize }
        #expect(entered)
        #expect(h.vm.attachments.first?.reference == nil)

        h.vm.removeAttachment(id: itemID)
        #expect(h.vm.attachments.isEmpty)

        gate.signal()
        let finished = await waitUntil { probe.normalizeFinished }
        #expect(finished)
        // 等待取消结果回到主线程完成清理
        try? await Task.sleep(for: .milliseconds(200))

        #expect(h.vm.attachments.isEmpty)
        #expect(probe.thumbnailCallCount == 0)
        #expect(stagedFiles(in: h.staging.quickNoteAssetsDirectory).isEmpty)

        h.vm.flushPendingSave()
        let archivedAssets = notesDir.appendingPathComponent("assets", isDirectory: true)
        #expect(stagedFiles(in: archivedAssets).isEmpty)
        let noteURL = notesDir.appendingPathComponent("Agent 对话.md")
        let content = (try? String(contentsOf: noteURL, encoding: .utf8)) ?? ""
        #expect(!content.contains("assets/"))
    }

    // MARK: - AC-413 / AC-417：复制给 AI（4 处调用点）

    @Test("复制给 AI（读书 / 非读书 × 单条 / 整篇）将 assets/ 相对引用改写为绝对路径；无图片输出保持不变")
    @MainActor
    func testCopyForAIRewritesAssetPathsForAllFourCallSites() async throws {
        // 读书路径
        do {
            let notesDir = try makeTempDir("notes-reading-copy")
            defer { try? FileManager.default.removeItem(at: notesDir) }
            let readingContext = ReadingContext(
                sourceApp: "Safari",
                bundleIdentifier: "com.apple.Safari",
                bookTitle: "复制测试",
                chapter: "第二章",
                sourceURL: "https://example.com/copy"
            )
            let h = makeHarness(notesDir: notesDir, resolved: .reading(readingContext))
            defer { h.cleanup() }
            await h.vm.refreshReadingContextAndEntries()

            h.vm.updateThought("复制想法")
            let itemID = try #require(await pasteAndWait(h))
            let fileName = try #require(h.vm.attachments.first(where: { $0.id == itemID })?.reference?.fileName)
            h.vm.flushPendingSave()

            let expectedAbsolute = expectedAbsoluteImageLine(notesDir: notesDir, fileName: fileName)

            h.vm.copyForAI(mode: .currentEntryOnly)
            let single = try #require(h.clipboard.lastWritten)
            #expect(single.contains(expectedAbsolute))
            #expect(!single.contains("](assets/\(fileName))"))

            h.vm.copyForAI(mode: .allUnorganized)
            let whole = try #require(h.clipboard.lastWritten)
            #expect(whole.contains(expectedAbsolute))
            #expect(!whole.contains("](assets/\(fileName))"))
        }

        // 非读书（闪念）路径
        do {
            let notesDir = try makeTempDir("notes-flash-copy")
            defer { try? FileManager.default.removeItem(at: notesDir) }
            let h = makeHarness(notesDir: notesDir, contextMode: .flash)
            defer { h.cleanup() }

            h.vm.updateThought("闪念想法")
            let itemID = try #require(await pasteAndWait(h))
            let fileName = try #require(h.vm.attachments.first(where: { $0.id == itemID })?.reference?.fileName)
            h.vm.flushPendingSave()

            let expectedAbsolute = expectedAbsoluteImageLine(notesDir: notesDir, fileName: fileName)

            h.vm.copyForAI(mode: .currentEntryOnly)
            let single = try #require(h.clipboard.lastWritten)
            #expect(single.contains(expectedAbsolute))
            #expect(!single.contains("](assets/\(fileName))"))

            h.vm.copyForAI(mode: .allUnorganized)
            let whole = try #require(h.clipboard.lastWritten)
            #expect(whole.contains(expectedAbsolute))
            #expect(!whole.contains("](assets/\(fileName))"))
        }

        // 无图片条目：输出与直接调用 NoteCore 组装器（无 baseDirectory）逐字节一致
        do {
            let notesDir = try makeTempDir("notes-plain-copy")
            defer { try? FileManager.default.removeItem(at: notesDir) }
            let h = makeHarness(notesDir: notesDir, contextMode: .flash)
            defer { h.cleanup() }

            h.vm.updateThought("纯文字想法")
            h.vm.flushPendingSave()
            let document = try #require(try NonReadingNoteRepository().loadDocument(target: .flash, in: notesDir))
            let entry = try #require(document.entries.first)
            let expected = NonReadingPromptAssembler().assemble(
                entries: document.entries,
                mode: .currentEntryOnly,
                currentEntryID: entry.id,
                template: ""
            )
            h.vm.copyForAI(mode: .currentEntryOnly)
            #expect(h.clipboard.lastWritten == expected)

            let expectedWhole = NonReadingPromptAssembler().assemble(
                entries: document.entries,
                mode: .allUnorganized,
                currentEntryID: entry.id,
                template: ""
            )
            h.vm.copyForAI(mode: .allUnorganized)
            #expect(h.clipboard.lastWritten == expectedWhole)
        }
    }

    // MARK: - design.md 2.2.3：暂存引用计数与会话结束清理

    @Test("暂存文件引用计数：同图两项共享 fileName，移除其一保留、移除最后一项删除；会话结束清空附件并删暂存")
    @MainActor
    func testStagedFileReferenceCountingAndSessionEndCleanup() async throws {
        let notesDir = try makeTempDir("notes")
        defer { try? FileManager.default.removeItem(at: notesDir) }
        let h = makeHarness(notesDir: notesDir)
        defer { h.cleanup() }

        h.vm.updateThought("共享图片")
        let firstID = try #require(await pasteAndWait(h))
        let secondID = try #require(await pasteAndWait(h))
        #expect(h.vm.attachments.count == 2)

        let firstRef = try #require(h.vm.attachments.first(where: { $0.id == firstID })?.reference)
        let secondRef = try #require(h.vm.attachments.first(where: { $0.id == secondID })?.reference)
        #expect(firstRef.fileName == secondRef.fileName)
        let fileName = firstRef.fileName
        let stagedURL = h.staging.quickNoteAssetsDirectory.appendingPathComponent(fileName)
        #expect(FileManager.default.fileExists(atPath: stagedURL.path))

        // 移除其中一项：另一项仍引用同一 fileName → 暂存文件保留
        h.vm.removeAttachment(id: firstID)
        #expect(h.vm.attachments.count == 1)
        #expect(FileManager.default.fileExists(atPath: stagedURL.path))

        // 移除最后一项：无引用 → 暂存文件删除
        h.vm.removeAttachment(id: secondID)
        #expect(h.vm.attachments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: stagedURL.path))

        // 会话结束（收起浮窗）：flush 归档后清空附件并删暂存，重复 flush 不丢图片行
        h.vm.updateThought("会话结束归档")
        let thirdID = try #require(await pasteAndWait(h))
        let thirdName = try #require(h.vm.attachments.first(where: { $0.id == thirdID })?.reference?.fileName)
        let thirdStaged = h.staging.quickNoteAssetsDirectory.appendingPathComponent(thirdName)
        #expect(FileManager.default.fileExists(atPath: thirdStaged.path))

        h.vm.setPanelVisible(false)
        #expect(h.vm.attachments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: thirdStaged.path))

        let noteURL = notesDir.appendingPathComponent("Agent 对话.md")
        let afterHide = try String(contentsOf: noteURL, encoding: .utf8)
        #expect(afterHide.contains("![](assets/\(thirdName))"))

        // 重复 flush（模拟 onPanelWillHide 再次落盘）仍保留图片行
        h.vm.flushPendingSave()
        let afterSecondFlush = try String(contentsOf: noteURL, encoding: .utf8)
        #expect(afterSecondFlush.contains("![](assets/\(thirdName))"))
    }

    @Test("切换条目 / 新建条目 / 切换上下文模式：flush 后清空附件项与暂存文件")
    @MainActor
    func testEntryTransitionsClearAttachmentsAndStagedFiles() async throws {
        let notesDir = try makeTempDir("notes")
        defer { try? FileManager.default.removeItem(at: notesDir) }
        let h = makeHarness(notesDir: notesDir)
        defer { h.cleanup() }

        // startNewEntry
        h.vm.updateThought("第一条")
        let firstID = try #require(await pasteAndWait(h))
        let firstName = try #require(h.vm.attachments.first(where: { $0.id == firstID })?.reference?.fileName)
        let firstStaged = h.staging.quickNoteAssetsDirectory.appendingPathComponent(firstName)
        h.vm.startNewEntry()
        #expect(h.vm.attachments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: firstStaged.path))
        let archivedFirst = try String(contentsOf: notesDir.appendingPathComponent("Agent 对话.md"), encoding: .utf8)
        #expect(archivedFirst.contains("![](assets/\(firstName))"))

        // switchContextMode
        h.vm.updateThought("第二条")
        let secondID = try #require(await pasteAndWait(h))
        let secondName = try #require(h.vm.attachments.first(where: { $0.id == secondID })?.reference?.fileName)
        let secondStaged = h.staging.quickNoteAssetsDirectory.appendingPathComponent(secondName)
        await h.vm.switchContextMode(.flash)
        #expect(h.vm.attachments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: secondStaged.path))

        // selectEntry（先归档一条带图闪念，再新建 + 粘贴 + 选中旧条目）
        h.vm.updateThought("闪念带图")
        let thirdID = try #require(await pasteAndWait(h))
        let thirdName = try #require(h.vm.attachments.first(where: { $0.id == thirdID })?.reference?.fileName)
        h.vm.flushPendingSave()
        let flashEntries = h.vm.unorganizedEntries
        #expect(!flashEntries.isEmpty)

        h.vm.startNewEntry()
        h.vm.updateThought("待切走")
        let fourthID = try #require(await pasteAndWait(h))
        let fourthName = try #require(h.vm.attachments.first(where: { $0.id == fourthID })?.reference?.fileName)
        let fourthStaged = h.staging.quickNoteAssetsDirectory.appendingPathComponent(fourthName)
        h.vm.selectEntry(try #require(flashEntries.first))
        #expect(!FileManager.default.fileExists(atPath: fourthStaged.path))
        // 选中带图归档条目：解析归档图片引用为缩略图，编辑区不显示路径行
        #expect(h.vm.attachments.count == 1)
        #expect(h.vm.attachments.first?.reference?.fileName == thirdName)
        #expect(h.vm.attachments.first?.thumbnail != nil)
        #expect(h.vm.currentEntry.thought == "闪念带图")
    }

    // MARK: - 切换条目回来：归档条目图片解析与缩略图显示

    @Test("切换条目回来：闪念归档条目的图片路径行解析为缩略图、编辑区不显示路径，重存幂等且移除回滚")
    @MainActor
    func testSelectEntryHydratesFlashEntryAttachments() async throws {
        let notesDir = try makeTempDir("notes-hydrate-flash")
        defer { try? FileManager.default.removeItem(at: notesDir) }
        let h = makeHarness(notesDir: notesDir, contextMode: .flash)
        defer { h.cleanup() }

        h.vm.updateThought("带图闪念")
        let firstID = try #require(await pasteAndWait(h))
        let secondID = try #require(await pasteAndWait(h))
        let fileName = try #require(h.vm.attachments.first(where: { $0.id == firstID })?.reference?.fileName)
        #expect(h.vm.attachments.first(where: { $0.id == secondID })?.reference?.fileName == fileName)
        h.vm.flushPendingSave()

        let noteURL = notesDir.appendingPathComponent("闪念.md")
        let archived = try String(contentsOf: noteURL, encoding: .utf8)
        #expect(archived.contains("![](assets/\(fileName))"))

        // 新建另一条模拟条目切换
        h.vm.startNewEntry()
        h.vm.updateThought("另一条")
        h.vm.flushPendingSave()
        let archivedEntry = try #require(h.vm.unorganizedEntries.first { $0.thought.contains("带图闪念") })

        h.vm.selectEntry(archivedEntry)
        #expect(h.vm.currentEntry.thought == "带图闪念")
        #expect(!h.vm.currentEntry.thought.contains("assets/"))
        #expect(h.vm.attachments.count == 2)
        #expect(h.vm.attachments.allSatisfy { $0.reference?.fileName == fileName })
        #expect(h.vm.attachments.allSatisfy { $0.reference?.format == .png })
        #expect(h.vm.attachments.allSatisfy { $0.thumbnail != nil })

        // 切回后重新归档：不重复、不丢图片行
        h.vm.flushPendingSave()
        let reSaved = try String(contentsOf: noteURL, encoding: .utf8)
        let imageLine = "![](assets/\(fileName))"
        #expect(reSaved.components(separatedBy: imageLine).count - 1 == 2)
        let assetURL = notesDir.appendingPathComponent("assets/\(fileName)")
        #expect(FileManager.default.fileExists(atPath: assetURL.path))

        // 移除其中一张：仍有另一张引用同一文件，assets 保留
        let removeOneID = try #require(h.vm.attachments.first?.id)
        h.vm.removeAttachment(id: removeOneID)
        #expect(h.vm.attachments.count == 1)
        h.vm.flushPendingSave()
        #expect(FileManager.default.fileExists(atPath: assetURL.path))
        let afterOneRemoved = try String(contentsOf: noteURL, encoding: .utf8)
        #expect(afterOneRemoved.components(separatedBy: imageLine).count - 1 == 1)

        // 移除最后一张：全文不再引用，assets 文件被定向删除
        let lastID = try #require(h.vm.attachments.first?.id)
        h.vm.removeAttachment(id: lastID)
        h.vm.flushPendingSave()
        #expect(h.vm.attachments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: assetURL.path))
        let afterAllRemoved = try String(contentsOf: noteURL, encoding: .utf8)
        #expect(!afterAllRemoved.contains(imageLine))
        #expect(afterAllRemoved.contains("带图闪念"))
    }

    @Test("切换条目回来：读书条目图片引用解析为缩略图，复制产物改写绝对路径，缺失文件保留原样文本")
    @MainActor
    func testSelectEntryHydratesReadingEntryAndCopyRewritesAbsolutePaths() async throws {
        let notesDir = try makeTempDir("notes-hydrate-reading")
        defer { try? FileManager.default.removeItem(at: notesDir) }
        let h = makeHarness(
            notesDir: notesDir,
            resolved: .reading(ReadingContext(
                sourceApp: "Safari",
                bundleIdentifier: "com.apple.Safari",
                bookTitle: "图片之书",
                chapter: "第一章"
            ))
        )
        defer { h.cleanup() }
        await h.vm.refreshReadingContextAndEntries()

        h.vm.updateThought("书里想法")
        let itemID = try #require(await pasteAndWait(h))
        let fileName = try #require(h.vm.attachments.first(where: { $0.id == itemID })?.reference?.fileName)
        h.vm.flushPendingSave()
        let noteURL = notesDir.appendingPathComponent("图片之书.md")
        #expect(try String(contentsOf: noteURL, encoding: .utf8).contains("![](assets/\(fileName))"))

        h.vm.startNewEntry()
        h.vm.updateThought("第二条")
        h.vm.flushPendingSave()
        let archivedEntry = try #require(h.vm.unorganizedEntries.first { $0.thought.contains("书里想法") })

        h.vm.selectEntry(archivedEntry)
        #expect(h.vm.currentEntry.thought == "书里想法")
        #expect(h.vm.attachments.count == 1)
        #expect(h.vm.attachments.first?.reference?.fileName == fileName)
        #expect(h.vm.attachments.first?.thumbnail != nil)

        h.vm.copyForAI(mode: .currentEntryOnly)
        let copied = try #require(h.clipboard.lastWritten)
        #expect(copied.contains(expectedAbsoluteImageLine(notesDir: notesDir, fileName: fileName)))
        #expect(!copied.contains("](assets/\(fileName))"))

        // 缺失的归档图片文件：不误删路径行、不凭空生成缩略图
        let missingName = "img-0123456789abcdef.png"
        let entryWithMissing = QuickNoteEntry(
            thought: "缺失图片仍保留文本\n\n![](assets/\(missingName))"
        )
        h.vm.selectEntry(entryWithMissing)
        #expect(h.vm.attachments.isEmpty)
        #expect(h.vm.currentEntry.thought.contains("缺失图片仍保留文本"))
        #expect(h.vm.currentEntry.thought.contains("![](assets/\(missingName))"))
    }

    // MARK: - AC-412 / AC-414：失败态

    @Test("笔记目录不可用：saveState == .error 且保留 thought、attachments 与暂存文件；解码失败移除占位并给出提示")
    @MainActor
    func testFailureStatesKeepDraftAndShowReadableNotice() async throws {
        // 目录被同名文件占用（只读 / 不可写）
        do {
            let root = try makeTempDir("notes-failure")
            defer { try? FileManager.default.removeItem(at: root) }
            let blocked = root.appendingPathComponent("blocked-notes", isDirectory: false)
            try Data("not a directory".utf8).write(to: blocked)

            let stagingBase = root.appendingPathComponent("staging", isDirectory: true)
            let h = makeHarness(notesDir: blocked, stagingBase: stagingBase)
            defer { h.cleanup() }

            h.vm.updateThought("必须保留的想法")
            let itemID = try #require(await pasteAndWait(h))
            let fileName = try #require(h.vm.attachments.first(where: { $0.id == itemID })?.reference?.fileName)
            let stagedURL = h.staging.quickNoteAssetsDirectory.appendingPathComponent(fileName)
            #expect(FileManager.default.fileExists(atPath: stagedURL.path))

            h.vm.flushPendingSave()

            #expect(isErrorState(h.vm.saveState))
            #expect(h.vm.currentEntry.thought == "必须保留的想法")
            #expect(h.vm.attachments.count == 1)
            #expect(h.vm.attachments[0].reference?.fileName == fileName)
            #expect(h.vm.attachments[0].thumbnail != nil)
            #expect(FileManager.default.fileExists(atPath: stagedURL.path))

            // 收起浮窗失败归档也保留附件与暂存文件（下次可重试）
            h.vm.setPanelVisible(false)
            #expect(h.vm.attachments.count == 1)
            #expect(FileManager.default.fileExists(atPath: stagedURL.path))
        }

        // 归一化解码失败
        do {
            let notesDir = try makeTempDir("notes-decode")
            defer { try? FileManager.default.removeItem(at: notesDir) }
            let probe = ProbeImageNormalizer()
            probe.setNormalizedImage(nil)
            let h = makeHarness(notesDir: notesDir, normalizer: probe)
            defer { h.cleanup() }

            h.vm.updateThought("解码失败也要保留文本")
            h.reader.snapshotToReturn = ClipboardImageSnapshot(
                data: Data([0x00, 0x01, 0x02]),
                sourceFormat: .png
            )
            #expect(h.vm.handlePasteCommand())
            #expect(h.vm.attachments.count == 1)

            let removed = await waitUntil { h.vm.attachments.isEmpty }
            #expect(removed)
            #expect(h.vm.attachmentNoticeMessage == "无法读取剪贴板图片")
            #expect(h.vm.copyFeedbackMessage == "无法读取剪贴板图片")
            #expect(h.vm.currentEntry.thought == "解码失败也要保留文本")
            #expect(stagedFiles(in: h.staging.quickNoteAssetsDirectory).isEmpty)
        }
    }

    // MARK: - AC-415 / NG-02：多图与超大截图不设上限

    @Test("同条目多图 + 超大尺寸截图：全部落盘并生成缩略图，不设尺寸 / 张数上限")
    @MainActor
    func testMultipleImagesAndVeryLargeScreenshotHaveNoLimits() async throws {
        let notesDir = try makeTempDir("notes")
        defer { try? FileManager.default.removeItem(at: notesDir) }
        let realNormalizer = DefaultImageFormatNormalizer()
        let adapter = RealNormalizerAdapter(inner: realNormalizer)
        let suiteName = "AttachmentTests.large.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let prefs = UserDefaultsPreferencesStore(userDefaults: defaults)
        prefs.update { $0.notesDirectoryPath = notesDir.path }
        let reader = MultiSnapshotReader()
        let staging = DraftAttachmentStaging(baseDirectory: notesDir.appendingPathComponent("staging", isDirectory: true))
        let vm = QuickNoteViewModel(
            contextCapturer: StubContextCapturer(),
            noteStore: BookNoteRepository(),
            promptAssembler: PromptAssembler(),
            clipboard: StubClipboardWriter(),
            preferencesStore: prefs,
            foregroundContextResolver: StubForegroundResolver(resolved: .none),
            debounceDuration: .milliseconds(30),
            clipboardImageReader: reader,
            imageNormalizer: adapter,
            attachmentStaging: staging
        )
        defer { vm.attachments = [] }

        let largePNG = AttachmentTestImages.png(width: 3200, height: 2000)
        let snapshots: [ClipboardImageSnapshot] = [
            ClipboardImageSnapshot(data: largePNG, sourceFormat: .png),
            ClipboardImageSnapshot(data: AttachmentTestImages.png(width: 80, height: 60), sourceFormat: .png),
            ClipboardImageSnapshot(data: AttachmentTestImages.png(width: 120, height: 90), sourceFormat: .png),
        ]
        reader.snapshots = snapshots

        vm.updateThought("多图想法")
        for _ in 0..<3 {
            #expect(vm.handlePasteCommand())
        }
        #expect(vm.attachments.count == 3)

        let allReady = await waitUntil {
            vm.attachments.count == 3 && vm.attachments.allSatisfy { $0.reference != nil }
        }
        #expect(allReady)
        #expect(adapter.normalizeCallCount == 3)
        #expect(adapter.thumbnailCallCount == 3)

        let thumbnails = vm.attachments.compactMap(\.thumbnail)
        #expect(thumbnails.count == 3)
        for thumbnail in thumbnails {
            let maxEdge = max(thumbnail.size.width, thumbnail.size.height)
            #expect(maxEdge > 0)
            #expect(maxEdge <= 260) // 256px 最大边（允许像素取整误差）
        }

        vm.flushPendingSave()
        let noteURL = notesDir.appendingPathComponent("Agent 对话.md")
        let content = try String(contentsOf: noteURL, encoding: .utf8)
        let fileNames = vm.attachments.compactMap { $0.reference?.fileName }
        #expect(Set(fileNames).count == 3)
        for fileName in fileNames {
            #expect(content.contains("![](assets/\(fileName))"))
            #expect(FileManager.default.fileExists(atPath: notesDir.appendingPathComponent("assets/\(fileName)").path))
        }
        #expect(assetFiles(inNotesDirectory: notesDir).count == 3)
        #expect(!content.contains("data:image"))
    }

    // MARK: - ADR-010 决定 3：启动清理

    @Test("resetQuickNoteStaging 清空速记暂存目录且不触碰 PromptBoard/")
    func testResetQuickNoteStagingLeavesPromptBoardUntouched() throws {
        let base = try makeTempDir("staging-reset")
        defer { try? FileManager.default.removeItem(at: base) }
        let staging = DraftAttachmentStaging(baseDirectory: base)
        let fm = FileManager.default
        try fm.createDirectory(at: staging.quickNoteAssetsDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: staging.promptBoardAssetsDirectory, withIntermediateDirectories: true)
        let quickFile = staging.quickNoteAssetsDirectory.appendingPathComponent("img-0123456789abcdef.png")
        let promptFile = staging.promptBoardAssetsDirectory.appendingPathComponent("img-fedcba9876543210.png")
        try Data([1, 2, 3]).write(to: quickFile)
        try Data([4, 5, 6]).write(to: promptFile)

        staging.resetQuickNoteStaging()

        #expect(!fm.fileExists(atPath: quickFile.path))
        #expect(stagedFiles(in: staging.quickNoteAssetsDirectory).isEmpty)
        #expect(fm.fileExists(atPath: promptFile.path))
        #expect(stagedFiles(in: staging.promptBoardAssetsDirectory) == ["img-fedcba9876543210.png"])
    }
}

// MARK: - 多图 / 真实归一化器测试辅助

private final class MultiSnapshotReader: ClipboardImageReading, @unchecked Sendable {
    var snapshots: [ClipboardImageSnapshot] = []
    private var index = 0

    func snapshotImage() -> ClipboardImageSnapshot? {
        guard index < snapshots.count else { return nil }
        defer { index += 1 }
        return snapshots[index]
    }
}

private final class RealNormalizerAdapter: ImageFormatNormalizing, @unchecked Sendable {
    private let inner: DefaultImageFormatNormalizer
    private let lock = NSLock()
    private var _normalizeCallCount = 0
    private var _thumbnailCallCount = 0

    init(inner: DefaultImageFormatNormalizer) {
        self.inner = inner
    }

    var normalizeCallCount: Int {
        lock.lock(); defer { lock.unlock() }
        return _normalizeCallCount
    }

    var thumbnailCallCount: Int {
        lock.lock(); defer { lock.unlock() }
        return _thumbnailCallCount
    }

    func normalize(_ snapshot: ClipboardImageSnapshot) -> NormalizedImage? {
        lock.lock(); _normalizeCallCount += 1; lock.unlock()
        return inner.normalize(snapshot)
    }

    func thumbnail(for imageData: Data, maxPixel: Int) -> NSImage? {
        lock.lock(); _thumbnailCallCount += 1; lock.unlock()
        return inner.thumbnail(for: imageData, maxPixel: maxPixel)
    }
}
