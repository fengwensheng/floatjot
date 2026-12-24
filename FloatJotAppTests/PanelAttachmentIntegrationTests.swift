import AppKit
import Foundation
import NoteCore
import SwiftUI
import Testing
@testable import FloatJot

// MARK: - 面板集成测试替身

private final class PanelContextCapturer: ContextCapturing, @unchecked Sendable {
    var permissionsToReturn = PermissionSnapshot(accessibilityGranted: true)

    func captureActiveReadingContext() async -> ReadingContext { .unclassified() }
    func captureSelectedText() async -> SelectionCaptureResult { .empty }
    func checkPermissions() -> PermissionSnapshot { permissionsToReturn }
    func openSystemPermissionSettings(_ kind: PermissionKind) {}
}

private struct PanelForegroundResolver: ForegroundContextResolving {
    let resolved: ResolvedContext
    func resolveForegroundContext() async -> ResolvedContext { resolved }
}

private final class PanelClipboardWriter: ClipboardWriting, @unchecked Sendable {
    var writtenTexts: [String] = []
    var lastWritten: String? { writtenTexts.last }

    func writePlainText(_ text: String) {
        writtenTexts.append(text)
    }
}

private struct PanelMarkdownProvider: MarkdownEditorContextProviding {
    func currentMarkdownDocument() async throws -> MarkdownDocumentContext {
        MarkdownDocumentContext()
    }
}

// MARK: - 面板集成测试辅助

private func panelTempDir(_ prefix: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func panelPreferences(suiteName: String, notesDir: URL) -> UserDefaultsPreferencesStore {
    let defaults = UserDefaults(suiteName: suiteName)!
    let prefs = UserDefaultsPreferencesStore(userDefaults: defaults)
    prefs.update { $0.notesDirectoryPath = notesDir.path }
    return prefs
}

private func panelStagedFiles(in directory: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
}

@MainActor
private func panelWaitUntil(
    timeout: TimeInterval = 8,
    _ condition: () -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// 递归查找 SwiftUI 桥接的 `KeyRoutingTextView`（可能包在 NSScrollView 的 documentView 中）。
@MainActor
private func findKeyRoutingTextView(in view: NSView) -> KeyRoutingTextView? {
    if let textView = view as? KeyRoutingTextView { return textView }
    if let scrollView = view as? NSScrollView, let documentView = scrollView.documentView {
        if let found = findKeyRoutingTextView(in: documentView) { return found }
    }
    for subview in view.subviews {
        if let found = findKeyRoutingTextView(in: subview) { return found }
    }
    return nil
}

@MainActor
private func makePanelWindow<V: View>(rootView: V, size: NSSize = NSSize(width: 440, height: 420)) -> (NSWindow, NSHostingView<V>) {
    let hosting = NSHostingView(rootView: rootView)
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.titled, .resizable],
        backing: .buffered,
        defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = hosting
    window.layoutIfNeeded()
    return (window, hosting)
}

@MainActor
private func closePanelWindow(_ window: NSWindow) {
    window.orderOut(nil)
    window.contentView = nil
}

/// 构造 Cmd+V 键盘事件（`KeyRoutingTextView.performKeyEquivalent` 识别该组合）。
private func makeCmdVEvent(for window: NSWindow) -> NSEvent? {
    NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: .command,
        timestamp: 0,
        windowNumber: window.windowNumber,
        context: nil,
        characters: "v",
        charactersIgnoringModifiers: "v",
        isARepeat: false,
        keyCode: 9
    )
}

// MARK: - 测试套件

@Suite("Task 5: 面板缩略图条与端到端集成验收")
struct PanelAttachmentIntegrationTests {

    @MainActor
    private struct QuickNoteHarness {
        let vm: QuickNoteViewModel
        let clipboard: PanelClipboardWriter
        let staging: DraftAttachmentStaging
        let notesDir: URL
        let suiteName: String

        @MainActor
        func cleanup() {
            UserDefaults().removePersistentDomain(forName: suiteName)
        }
    }

    @MainActor
    private func makeQuickNoteHarness(
        rootDir: URL,
        notesDir: URL? = nil,
        stagingBase: URL? = nil,
        reader: any ClipboardImageReading,
        normalizer: any ImageFormatNormalizing,
        contextMode: ContextMode = .flash,
        resolved: ResolvedContext = .none
    ) -> QuickNoteHarness {
        let suite = "PanelIntegrationTests.\(UUID().uuidString)"
        let resolvedNotesDir = notesDir ?? rootDir.appendingPathComponent("notes", isDirectory: true)
        try? FileManager.default.createDirectory(at: resolvedNotesDir, withIntermediateDirectories: true)
        let prefs = panelPreferences(suiteName: suite, notesDir: resolvedNotesDir)
        prefs.update { $0.contextMode = contextMode }

        let clipboard = PanelClipboardWriter()
        let staging = DraftAttachmentStaging(
            baseDirectory: stagingBase ?? rootDir.appendingPathComponent("staging", isDirectory: true)
        )
        let vm = QuickNoteViewModel(
            contextCapturer: PanelContextCapturer(),
            noteStore: BookNoteRepository(),
            promptAssembler: PromptAssembler(),
            clipboard: clipboard,
            preferencesStore: prefs,
            nonReadingStore: NonReadingNoteRepository(),
            nonReadingAssembler: NonReadingPromptAssembler(),
            foregroundContextResolver: PanelForegroundResolver(resolved: resolved),
            debounceDuration: .milliseconds(30),
            clipboardImageReader: reader,
            imageNormalizer: normalizer,
            attachmentStaging: staging
        )
        return QuickNoteHarness(
            vm: vm,
            clipboard: clipboard,
            staging: staging,
            notesDir: resolvedNotesDir,
            suiteName: suite
        )
    }

    @MainActor
    private struct PromptBoardHarness {
        let vm: PromptBoardViewModel
        let clipboard: PanelClipboardWriter
        let staging: DraftAttachmentStaging
        let notesDir: URL
        let suiteName: String

        @MainActor
        func cleanup() {
            UserDefaults().removePersistentDomain(forName: suiteName)
        }
    }

    @MainActor
    private func makePromptBoardHarness(
        rootDir: URL,
        stagingBase: URL? = nil,
        reader: any ClipboardImageReading,
        normalizer: any ImageFormatNormalizing
    ) -> PromptBoardHarness {
        let suite = "PanelBoardIntegrationTests.\(UUID().uuidString)"
        let notesDir = rootDir.appendingPathComponent("notes", isDirectory: true)
        try? FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        let prefs = panelPreferences(suiteName: suite, notesDir: notesDir)
        let clipboard = PanelClipboardWriter()
        let staging = DraftAttachmentStaging(
            baseDirectory: stagingBase ?? rootDir.appendingPathComponent("staging", isDirectory: true)
        )
        let vm = PromptBoardViewModel(
            markdownContextProvider: PanelMarkdownProvider(),
            draftStore: FilePromptBoardDraftStore(
                storageURL: rootDir.appendingPathComponent("PromptBoard/draft.txt")
            ),
            clipboard: clipboard,
            preferencesStore: prefs,
            contextCapturer: PanelContextCapturer(),
            clipboardImageReader: reader,
            imageNormalizer: normalizer,
            attachmentStaging: staging,
            debounceDuration: .milliseconds(30)
        )
        return PromptBoardHarness(
            vm: vm,
            clipboard: clipboard,
            staging: staging,
            notesDir: notesDir,
            suiteName: suite
        )
    }

    // MARK: - 验收项 1 / 2 / 3 / 4 / 9 / 10：速记端到端（真实读取 + 归一化 + 缩略图条 + 归档 + 复制）

    @Test("速记端到端：网页图文剪贴板 + TIFF 截图经面板 Cmd+V 入条，缩略图条不撑宽窗口，归档无 base64，复制改写绝对路径，移除回滚")
    @MainActor
    func testQuickNotePanelEndToEndFlow() async throws {
        let root = try panelTempDir("quicknote-e2e")
        defer { try? FileManager.default.removeItem(at: root) }
        let notesDir = root.appendingPathComponent("笔记 库", isDirectory: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)

        let (pasteboardName, pasteboard) = AttachmentTestImages.makeNamedPasteboard()
        let pngData = AttachmentTestImages.png(width: 80, height: 60)
        pasteboard.clearContents()
        pasteboard.setData(pngData, forType: .png)
        pasteboard.setString("网页选中的说明文字", forType: .string)

        let reader = SystemClipboardImageReader(pasteboardProvider: { NSPasteboard(name: pasteboardName) })
        let normalizer = DefaultImageFormatNormalizer()
        let h = makeQuickNoteHarness(
            rootDir: root,
            notesDir: notesDir,
            stagingBase: root.appendingPathComponent("staging base", isDirectory: true),
            reader: reader,
            normalizer: normalizer
        )
        defer { h.cleanup() }
        let vm = h.vm

        let originalThought = "残差连接让梯度直接回传。\n\n存疑：Eq.(3) 的缩放因子"
        vm.updateThought(originalThought)

        let (window, hosting) = makePanelWindow(rootView: QuickNotePanelView(
            viewModel: vm,
            onOpenSettings: {},
            onClosePanel: {}
        ))
        defer { closePanelWindow(window) }

        let textView = try #require(findKeyRoutingTextView(in: hosting))
        #expect(textView.string == originalThought)
        #expect(textView.onPasteCommand != nil)

        // 1) Cmd+V 拦截且图文剪贴板按图片优先：文本不被改动、产生 1 个缩略图项
        let cmdV = try #require(makeCmdVEvent(for: window))
        #expect(textView.performKeyEquivalent(with: cmdV) == true)
        #expect(vm.attachments.count == 1)
        #expect(vm.currentEntry.thought == originalThought)

        let firstID = vm.attachments[0].id
        #expect(await panelWaitUntil { vm.attachments.first(where: { $0.id == firstID })?.reference != nil })
        let firstItem = try #require(vm.attachments.first(where: { $0.id == firstID }))
        let firstRef = try #require(firstItem.reference)
        #expect(firstRef.format == .png)
        #expect(firstItem.thumbnail != nil)

        // PNG 原样字节落盘暂存区（格式与字节保真）
        let firstStagedURL = h.staging.quickNoteAssetsDirectory.appendingPathComponent(firstRef.fileName)
        #expect(try Data(contentsOf: firstStagedURL) == pngData)

        // 2) 系统截图形态（TIFF-only）：转 PNG 落盘、缩略图就绪
        let tiffData = AttachmentTestImages.tiff(width: 100, height: 70)
        pasteboard.clearContents()
        pasteboard.setData(tiffData, forType: .tiff)
        #expect(textView.performKeyEquivalent(with: cmdV) == true)
        #expect(vm.attachments.count == 2)

        let secondID = vm.attachments[1].id
        #expect(await panelWaitUntil { vm.attachments.first(where: { $0.id == secondID })?.reference != nil })
        let secondItem = try #require(vm.attachments.first(where: { $0.id == secondID }))
        let secondRef = try #require(secondItem.reference)
        #expect(secondRef.format == .png)
        #expect(secondRef.fileName.hasSuffix(".png"))
        #expect(secondItem.thumbnail != nil)
        #expect(vm.currentEntry.thought == originalThought)

        let secondStagedURL = h.staging.quickNoteAssetsDirectory.appendingPathComponent(secondRef.fileName)
        let secondBytes = try Data(contentsOf: secondStagedURL)
        #expect(Array(secondBytes.prefix(8)) == AttachmentTestImages.pngMagic)
        let secondSize = try #require(AttachmentTestImages.pixelSize(of: secondBytes))
        #expect(secondSize.width == 100)
        #expect(secondSize.height == 70)

        // 3) 两张缩略图条出现后不撑宽面板窗口、不触发约束循环崩溃
        window.layoutIfNeeded()
        #expect(window.frame.width == 440)
        #expect(hosting.fittingSize.width <= 520)
        #expect(hosting.fittingSize.height.isFinite)

        // 4) 归档：闪念.md 追加相对引用、无 base64、assets 仅两份按序文件
        vm.flushPendingSave()
        let noteURL = notesDir.appendingPathComponent("闪念.md")
        let noteContent = try String(contentsOf: noteURL, encoding: .utf8)
        #expect(noteContent.contains("![](assets/\(firstRef.fileName))"))
        #expect(noteContent.contains("![](assets/\(secondRef.fileName))"))
        #expect(!noteContent.contains("base64"))
        #expect(!noteContent.contains("data:image"))

        let assetsDir = notesDir.appendingPathComponent("assets")
        let assetFiles = panelStagedFiles(in: assetsDir)
        #expect(assetFiles == [firstRef.fileName, secondRef.fileName].sorted())
        let firstAssetURL = assetsDir.appendingPathComponent(firstRef.fileName)
        let secondAssetURL = assetsDir.appendingPathComponent(secondRef.fileName)
        #expect(try Data(contentsOf: firstAssetURL) == pngData)
        #expect(Array(try Data(contentsOf: secondAssetURL).prefix(8)) == AttachmentTestImages.pngMagic)

        // 6) 速记复制交付：相对引用改写为绝对路径（含空格用 <...> 包裹），目标文件可读
        vm.copyForAI(mode: .currentEntryOnly)
        let copied = try #require(h.clipboard.lastWritten)
        #expect(copied.contains(MarkdownImageSyntax.imageLine(path: firstAssetURL.standardizedFileURL.path)))
        #expect(copied.contains(MarkdownImageSyntax.imageLine(path: secondAssetURL.standardizedFileURL.path)))
        #expect(!copied.contains("![](assets/"))
        #expect(!copied.contains("data:image"))
        let copiedPaths = MarkdownImageSyntax.parseLocalImagePaths(in: copied)
        #expect(copiedPaths.contains(firstAssetURL.standardizedFileURL.path))
        #expect(FileManager.default.fileExists(atPath: firstAssetURL.path))

        // 7) 移除第一张缩略图 → 重新归档：引用消失、删除未被引用的 assets 文件，第二张保留
        vm.removeAttachment(id: firstID)
        vm.flushPendingSave()
        let afterRemoval = try String(contentsOf: noteURL, encoding: .utf8)
        #expect(!afterRemoval.contains(firstRef.fileName))
        #expect(afterRemoval.contains("![](assets/\(secondRef.fileName))"))
        #expect(!FileManager.default.fileExists(atPath: firstAssetURL.path))
        #expect(FileManager.default.fileExists(atPath: secondAssetURL.path))
    }

    // MARK: - 验收项 5 / 6 / 9：白板端到端（面板 Cmd+V + 绝对路径复制交付 + 零写入笔记目录）

    @Test("白板端到端：面板 Cmd+V 接入缩略图条，复制交付输出暂存区纯 Markdown 绝对路径，不写入笔记目录")
    @MainActor
    func testPromptBoardPanelEndToEndFlow() async throws {
        let root = try panelTempDir("board-e2e")
        defer { try? FileManager.default.removeItem(at: root) }

        let (pasteboardName, pasteboard) = AttachmentTestImages.makeNamedPasteboard()
        let pngData = AttachmentTestImages.png(width: 72, height: 48)
        pasteboard.clearContents()
        pasteboard.setData(pngData, forType: .png)
        pasteboard.setString("随图文本不应被粘贴", forType: .string)

        let reader = SystemClipboardImageReader(pasteboardProvider: { NSPasteboard(name: pasteboardName) })
        let normalizer = DefaultImageFormatNormalizer()
        let h = makePromptBoardHarness(
            rootDir: root,
            stagingBase: root.appendingPathComponent("staging base (004)", isDirectory: true),
            reader: reader,
            normalizer: normalizer
        )
        defer { h.cleanup() }
        let vm = h.vm

        let draftText = "请分析这张图的配色与留白。"
        vm.updateDraftText(draftText)

        let (window, hosting) = makePanelWindow(rootView: PromptBoardPanelView(viewModel: vm))
        defer { closePanelWindow(window) }

        let textView = try #require(findKeyRoutingTextView(in: hosting))
        #expect(textView.string == draftText)
        #expect(textView.onPasteCommand != nil)

        let cmdV = try #require(makeCmdVEvent(for: window))
        #expect(textView.performKeyEquivalent(with: cmdV) == true)
        #expect(vm.attachments.count == 1)
        #expect(vm.draftText == draftText)

        let itemID = vm.attachments[0].id
        #expect(await panelWaitUntil { vm.attachments.first(where: { $0.id == itemID })?.reference != nil })
        let item = try #require(vm.attachments.first(where: { $0.id == itemID }))
        let ref = try #require(item.reference)
        #expect(item.thumbnail != nil)
        #expect(ref.format == .png)

        let stagedURL = h.staging.promptBoardAssetsDirectory.appendingPathComponent(ref.fileName)
        #expect(try Data(contentsOf: stagedURL) == pngData)

        window.layoutIfNeeded()
        #expect(window.frame.width == 440)
        #expect(hosting.fittingSize.width <= 520)

        vm.copyToPasteboard()
        let copied = try #require(h.clipboard.lastWritten)
        let expectedPath = stagedURL.standardizedFileURL.path
        #expect(MarkdownImageSyntax.needsAngleWrapping(expectedPath))
        #expect(copied.contains("请分析这张图的配色与留白。"))
        #expect(copied.contains(MarkdownImageSyntax.imageLine(path: expectedPath)))
        #expect(MarkdownImageSyntax.parseLocalImagePaths(in: copied) == [expectedPath])
        #expect(!copied.contains("base64"))
        #expect(!copied.contains("data:image"))
        #expect(FileManager.default.fileExists(atPath: expectedPath))

        // 白板附件只落暂存区，不写入笔记目录
        let notesAssets = h.notesDir.appendingPathComponent("assets")
        #expect(!FileManager.default.fileExists(atPath: notesAssets.path))
    }

    // MARK: - 验收项 12 / pitfalls #4：多图缩略图条布局防回归

    @Test("多图缩略图条：速记与白板各 4 张缩略图时布局收敛、不撑宽窗口、无 Auto Layout 约束循环崩溃")
    @MainActor
    func testMultipleThumbnailStripLayoutDoesNotBlowUpOrLoop() async throws {
        let root = try panelTempDir("strip-layout")
        defer { try? FileManager.default.removeItem(at: root) }

        // 速记面板：空态基线 vs 4 图
        let quickReader = MockClipboardImageReader()
        let quickNormalizer = MockImageFormatNormalizer()
        quickNormalizer.normalizedImageToReturn = NormalizedImage(
            data: AttachmentTestImages.png(width: 64, height: 40),
            format: .png,
            pixelWidth: 64,
            pixelHeight: 40
        )
        quickNormalizer.thumbnailToReturn = NSImage(data: AttachmentTestImages.png(width: 64, height: 40))

        let quick = makeQuickNoteHarness(
            rootDir: root,
            reader: quickReader,
            normalizer: quickNormalizer
        )
        defer { quick.cleanup() }

        let (emptyWindow, emptyHosting) = makePanelWindow(rootView: QuickNotePanelView(
            viewModel: quick.vm,
            onOpenSettings: {},
            onClosePanel: {}
        ))
        emptyWindow.layoutIfNeeded()
        let emptySize = emptyHosting.fittingSize
        #expect(emptySize.width <= 520)
        #expect(emptySize.height.isFinite)
        closePanelWindow(emptyWindow)

        quickReader.snapshotToReturn = ClipboardImageSnapshot(
            data: AttachmentTestImages.png(width: 64, height: 40),
            sourceFormat: .png
        )
        for _ in 0..<4 {
            #expect(quick.vm.handlePasteCommand() == true)
        }
        #expect(await panelWaitUntil { quick.vm.attachments.count == 4 && quick.vm.attachments.allSatisfy { $0.reference != nil } })
        #expect(quick.vm.attachments.allSatisfy { $0.thumbnail != nil })

        let (quickWindow, quickHosting) = makePanelWindow(rootView: QuickNotePanelView(
            viewModel: quick.vm,
            onOpenSettings: {},
            onClosePanel: {}
        ))
        defer { closePanelWindow(quickWindow) }
        quickWindow.layoutIfNeeded()

        // 4 张缩略图时窗口宽度保持 440（仅按内容高度收敛），不出现宽度被撑开或约束循环
        #expect(quickWindow.frame.width == 440)
        #expect(quickWindow.frame.height.isFinite)
        let quickSize = quickHosting.fittingSize
        #expect(quickSize.width <= 520)
        #expect(quickSize.height.isFinite)
        #expect(quickSize.height <= 900)
        // 有附件时缩略图条占据自身固定高度（无附件时不占位）
        #expect(quickSize.height > emptySize.height)

        // 白板面板：4 图同样不撑宽、不触发约束循环
        let boardReader = MockClipboardImageReader()
        let boardNormalizer = MockImageFormatNormalizer()
        boardNormalizer.normalizedImageToReturn = NormalizedImage(
            data: AttachmentTestImages.png(width: 50, height: 30),
            format: .png,
            pixelWidth: 50,
            pixelHeight: 30
        )
        boardNormalizer.thumbnailToReturn = NSImage(data: AttachmentTestImages.png(width: 50, height: 30))
        let board = makePromptBoardHarness(
            rootDir: root,
            reader: boardReader,
            normalizer: boardNormalizer
        )
        defer { board.cleanup() }
        board.vm.updateDraftText("白板多图回归")

        boardReader.snapshotToReturn = ClipboardImageSnapshot(
            data: AttachmentTestImages.png(width: 50, height: 30),
            sourceFormat: .png
        )
        for _ in 0..<4 {
            #expect(board.vm.handlePasteCommand() == true)
        }
        #expect(await panelWaitUntil { board.vm.attachments.count == 4 && board.vm.attachments.allSatisfy { $0.reference != nil } })

        let (boardWindow, boardHosting) = makePanelWindow(rootView: PromptBoardPanelView(viewModel: board.vm))
        defer { closePanelWindow(boardWindow) }
        boardWindow.layoutIfNeeded()

        #expect(boardWindow.frame.width == 440)
        #expect(boardHosting.fittingSize.width <= 520)
        #expect(boardHosting.fittingSize.height.isFinite)
        #expect(boardHosting.fittingSize.height <= 900)
    }

    // MARK: - 验收项 7 / 8 / 9：中文 / 空格 / iCloud 路径 + 幂等去重 + 冲突不覆盖

    @Test("中文空格 iCloud 路径归档：同图重复粘贴只落一份文件，预置哈希碰撞文件时追加 -2 且既有字节不变")
    @MainActor
    func testArchivePathWithChineseSpacesDedupeAndCollision() async throws {
        let root = try panelTempDir("path-conflict")
        defer { try? FileManager.default.removeItem(at: root) }

        // iCloud 风格的含中文 / 空格路径
        let notesDir = root
            .appendingPathComponent("Mobile Documents/com~apple~CloudDocs", isDirectory: true)
            .appendingPathComponent("读书 笔记", isDirectory: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)

        let pngData = AttachmentTestImages.png(width: 60, height: 44)
        let reader = MockClipboardImageReader()
        reader.snapshotToReturn = ClipboardImageSnapshot(data: pngData, sourceFormat: .png)
        let normalizer = MockImageFormatNormalizer()
        normalizer.normalizedImageToReturn = NormalizedImage(
            data: pngData,
            format: .png,
            pixelWidth: 60,
            pixelHeight: 44
        )
        normalizer.thumbnailToReturn = NSImage(data: pngData)

        let bookTitle = "我的 书·笔记"
        let h = makeQuickNoteHarness(
            rootDir: root,
            notesDir: notesDir,
            stagingBase: root.appendingPathComponent("staging", isDirectory: true),
            reader: reader,
            normalizer: normalizer,
            contextMode: .followFrontmost,
            resolved: .reading(ReadingContext(
                sourceApp: "Typora",
                bundleIdentifier: "abnerworks.Typora",
                bookTitle: bookTitle,
                chapter: "第一章"
            ))
        )
        defer { h.cleanup() }
        let vm = h.vm
        await vm.refreshReadingContextAndEntries()
        #expect(vm.nonReadingArchiveTarget == nil)

        vm.updateThought("同一张图粘贴两次")
        #expect(vm.handlePasteCommand() == true)
        #expect(vm.handlePasteCommand() == true)
        #expect(await panelWaitUntil { vm.attachments.count == 2 && vm.attachments.allSatisfy { $0.reference != nil } })
        let refs = vm.attachments.compactMap(\.reference)
        #expect(refs.count == 2)
        #expect(refs[0].fileName == refs[1].fileName)
        #expect(panelStagedFiles(in: h.staging.quickNoteAssetsDirectory).count == 1)

        vm.flushPendingSave()
        let noteURL = notesDir.appendingPathComponent("\(bookTitle).md")
        let noteContent = try String(contentsOf: noteURL, encoding: .utf8)
        #expect(noteContent.contains("同一张图粘贴两次"))
        let sharedFileName = refs[0].fileName
        #expect(noteContent.components(separatedBy: "![](assets/\(sharedFileName))").count - 1 == 2)

        let assetsDir = notesDir.appendingPathComponent("assets")
        #expect(panelStagedFiles(in: assetsDir) == [sharedFileName])

        // 预置同名不同字节文件（哈希前缀碰撞）→ 新图落 -2，既有文件字节不变
        let collisionData = AttachmentTestImages.png(width: 90, height: 66)
        let collidingName = AttachmentFileNamePolicy.baseFileName(for: collisionData, format: .png)
        let occupiedBytes = Data("预置的既有文件内容".utf8)
        let occupiedURL = assetsDir.appendingPathComponent(collidingName)
        try occupiedBytes.write(to: occupiedURL)

        reader.snapshotToReturn = ClipboardImageSnapshot(data: collisionData, sourceFormat: .png)
        normalizer.normalizedImageToReturn = NormalizedImage(
            data: collisionData,
            format: .png,
            pixelWidth: 90,
            pixelHeight: 66
        )
        normalizer.thumbnailToReturn = NSImage(data: collisionData)

        vm.startNewEntry()
        vm.updateThought("碰撞条目")
        #expect(vm.handlePasteCommand() == true)
        #expect(await panelWaitUntil {
            vm.attachments.count == 1 && vm.attachments.first?.reference != nil
        })
        let collisionRef = try #require(vm.attachments.first?.reference)
        vm.flushPendingSave()

        // 暂存项引用保留暂存区内容寻址名；归档产物按笔记目录冲突消解落到 -2
        #expect(collisionRef.fileName == collidingName)
        let stem = (collidingName as NSString).deletingPathExtension
        let expectedSuffixName = "\(stem)-2.png"
        let suffixedURL = assetsDir.appendingPathComponent(expectedSuffixName)
        #expect(try Data(contentsOf: suffixedURL) == collisionData)
        #expect(try Data(contentsOf: occupiedURL) == occupiedBytes)

        let finalContent = try String(contentsOf: noteURL, encoding: .utf8)
        #expect(finalContent.contains("![](assets/\(expectedSuffixName))"))
        #expect(!finalContent.contains("data:image"))
        #expect(!finalContent.contains("base64"))
    }
}
