import AppKit
import Foundation
import Testing
@testable import FloatJot

@Suite("Task 2: Infrastructure 剪贴板读取、格式归一化与暂存区")
struct ClipboardImageInfrastructureTests {

    // MARK: - SystemClipboardImageReader：读取优先级与格式识别

    @Test("读取优先级：PNG 优先于 TIFF（同时含文本与图片时返回图片）")
    func testReaderPrefersPNGOverTIFF() {
        let (name, pasteboard) = AttachmentTestImages.makeNamedPasteboard()
        let pngData = AttachmentTestImages.png()
        let tiffData = AttachmentTestImages.tiff()

        pasteboard.clearContents()
        pasteboard.setData(tiffData, forType: .tiff)
        pasteboard.setData(pngData, forType: .png)
        pasteboard.setString("同时存在的文本", forType: .string)

        let reader = SystemClipboardImageReader(pasteboardProvider: { NSPasteboard(name: name) })
        let snapshot = reader.snapshotImage()

        #expect(snapshot?.sourceFormat == .png)
        #expect(snapshot?.data == pngData)
    }

    @Test("读取优先级矩阵（注入类型数据）：png > tiff > jpeg > gif")
    func testReaderPriorityMatrixWithInjectedTypeData() {
        let pngData = AttachmentTestImages.png()
        let tiffData = AttachmentTestImages.tiff()
        let jpegData = AttachmentTestImages.jpeg()
        let gifData = AttachmentTestImages.gif()
        let jpegType = NSPasteboard.PasteboardType("public.jpeg")
        let gifType = NSPasteboard.PasteboardType("com.compuserve.gif")

        let pngWins = SystemClipboardImageReader(typeData: [.png: pngData, .tiff: tiffData])
        #expect(pngWins.snapshotImage()?.sourceFormat == .png)
        #expect(pngWins.snapshotImage()?.data == pngData)

        let tiffWins = SystemClipboardImageReader(typeData: [.tiff: tiffData, jpegType: jpegData])
        #expect(tiffWins.snapshotImage()?.sourceFormat == .tiff)
        #expect(tiffWins.snapshotImage()?.data == tiffData)

        let jpegWins = SystemClipboardImageReader(typeData: [jpegType: jpegData, gifType: gifData])
        #expect(jpegWins.snapshotImage()?.sourceFormat == .jpeg)
        #expect(jpegWins.snapshotImage()?.data == jpegData)

        let textAndImage = SystemClipboardImageReader(typeData: [
            .string: Data("文本".utf8),
            .png: pngData,
        ])
        #expect(textAndImage.snapshotImage()?.sourceFormat == .png)

        let textOnly = SystemClipboardImageReader(typeData: [.string: Data("纯文本".utf8)])
        #expect(textOnly.snapshotImage() == nil)
    }

    @Test("TIFF-only 命中 .tiff 且字节原样")
    func testReaderReadsTIFFOnly() {
        let (name, pasteboard) = AttachmentTestImages.makeNamedPasteboard()
        let tiffData = AttachmentTestImages.tiff()

        pasteboard.clearContents()
        pasteboard.setData(tiffData, forType: .tiff)

        let reader = SystemClipboardImageReader(pasteboardProvider: { NSPasteboard(name: name) })
        let snapshot = reader.snapshotImage()

        #expect(snapshot?.sourceFormat == .tiff)
        #expect(snapshot?.data == tiffData)
    }

    // 说明：真实 `NSPasteboard` 会自动把 JPEG / GIF 数据补一份 `public.tiff` 派生类型，
    // 按固定优先级 `tiff > jpeg > gif` 会命中 TIFF 分支（归一化为 PNG，符合 REQ-407）；
    // 仅含 JPEG / GIF 类型的剪贴板用注入类型数据验证优先级阶梯。
    @Test("JPEG-only 命中 .jpeg 且字节原样")
    func testReaderReadsJPEG() {
        let jpegData = AttachmentTestImages.jpeg()
        let reader = SystemClipboardImageReader(typeData: [
            NSPasteboard.PasteboardType("public.jpeg"): jpegData,
        ])
        let snapshot = reader.snapshotImage()

        #expect(snapshot?.sourceFormat == .jpeg)
        #expect(snapshot?.data == jpegData)
    }

    @Test("GIF-only 命中 .gif 且字节原样")
    func testReaderReadsGIF() {
        let gifData = AttachmentTestImages.gif()
        let reader = SystemClipboardImageReader(typeData: [
            NSPasteboard.PasteboardType("com.compuserve.gif"): gifData,
        ])
        let snapshot = reader.snapshotImage()

        #expect(snapshot?.sourceFormat == .gif)
        #expect(snapshot?.data == gifData)
    }

    @Test("兜底路径：非四类图片类型走 NSImage(pasteboard:)，sourceFormat == .tiff 且 data == 原 tiffRepresentation")
    func testReaderFallbackUsesTiffRepresentation() {
        let pasteboard = AttachmentTestImages.makePDFPasteboard()
        // 确认该剪贴板不在四类显式类型中（否则测不到兜底分支）。
        #expect(pasteboard.data(forType: .png) == nil)
        #expect(pasteboard.data(forType: .tiff) == nil)

        let expectedImage = NSImage(pasteboard: pasteboard)
        let expectedTIFF = expectedImage?.tiffRepresentation
        #expect(expectedTIFF != nil)

        let pdfName = pasteboard.name
        let reader = SystemClipboardImageReader(pasteboardProvider: { NSPasteboard(name: pdfName) })
        let snapshot = reader.snapshotImage()

        #expect(snapshot?.sourceFormat == .tiff)
        #expect(snapshot?.data == expectedTIFF)
    }

    // MARK: - SystemClipboardImageReader：非图片与异常剪贴板

    @Test("public.file-url 剪贴板返回 nil（不读取文件）")
    func testReaderRejectsFileURLPasteboard() {
        let (name, pasteboard) = AttachmentTestImages.makeNamedPasteboard()
        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("floatjot-\(UUID().uuidString).png")
        try? AttachmentTestImages.png().write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        pasteboard.clearContents()
        pasteboard.setData(tempFile.absoluteString.data(using: .utf8), forType: .fileURL)

        let reader = SystemClipboardImageReader(pasteboardProvider: { NSPasteboard(name: name) })
        #expect(reader.snapshotImage() == nil)
    }

    @Test("纯文本剪贴板返回 nil")
    func testReaderRejectsPlainTextPasteboard() {
        let (name, pasteboard) = AttachmentTestImages.makeNamedPasteboard()
        pasteboard.clearContents()
        pasteboard.setString("纯文本内容", forType: .string)

        let reader = SystemClipboardImageReader(pasteboardProvider: { NSPasteboard(name: name) })
        #expect(reader.snapshotImage() == nil)
    }

    @Test("空剪贴板返回 nil")
    func testReaderRejectsEmptyPasteboard() {
        let (name, pasteboard) = AttachmentTestImages.makeNamedPasteboard()
        pasteboard.clearContents()

        let reader = SystemClipboardImageReader(pasteboardProvider: { NSPasteboard(name: name) })
        #expect(reader.snapshotImage() == nil)
    }

    @Test("损坏二进制：normalize 返回 nil，不崩溃且不产生文件")
    func testCorruptedBinaryNormalizeReturnsNil() {
        let normalizer = DefaultImageFormatNormalizer()
        let garbage = Data([0x00, 0x01, 0x02, 0xFF, 0xFE, 0x42, 0x13, 0x37])
        let scratchDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("floatjot-staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratchDirectory) }

        for format in [ClipboardSourceFormat.png, .tiff, .jpeg, .gif] {
            let snapshot = ClipboardImageSnapshot(data: garbage, sourceFormat: format)
            #expect(normalizer.normalize(snapshot) == nil)
            #expect(normalizer.thumbnail(for: snapshot.data, maxPixel: 256) == nil)
        }
        #expect(!FileManager.default.fileExists(atPath: scratchDirectory.path))
    }

    // MARK: - ImageFormatNormalizer：原样字节与 TIFF 归一化

    @Test("PNG 经 normalize 后输出字节逐字节相等并带正确像素尺寸")
    func testNormalizePNGPassthrough() {
        let pngData = AttachmentTestImages.png(width: 72, height: 48)
        let normalizer = DefaultImageFormatNormalizer()

        let normalized = normalizer.normalize(
            ClipboardImageSnapshot(data: pngData, sourceFormat: .png)
        )

        #expect(normalized != nil)
        #expect(normalized?.data == pngData)
        #expect(normalized?.format == .png)
        #expect(normalized?.pixelWidth == 72)
        #expect(normalized?.pixelHeight == 48)
    }

    @Test("JPEG 经 normalize 后输出字节逐字节相等")
    func testNormalizeJPEGPassthrough() {
        let jpegData = AttachmentTestImages.jpeg(width: 72, height: 48)
        let normalizer = DefaultImageFormatNormalizer()

        let normalized = normalizer.normalize(
            ClipboardImageSnapshot(data: jpegData, sourceFormat: .jpeg)
        )

        #expect(normalized != nil)
        #expect(normalized?.data == jpegData)
        #expect(normalized?.format == .jpeg)
        #expect(normalized?.pixelWidth == 72)
        #expect(normalized?.pixelHeight == 48)
    }

    @Test("GIF 经 normalize 后输出字节逐字节相等")
    func testNormalizeGIFPassthrough() {
        let gifData = AttachmentTestImages.gif(width: 72, height: 48)
        let normalizer = DefaultImageFormatNormalizer()

        let normalized = normalizer.normalize(
            ClipboardImageSnapshot(data: gifData, sourceFormat: .gif)
        )

        #expect(normalized != nil)
        #expect(normalized?.data == gifData)
        #expect(normalized?.format == .gif)
        #expect(normalized?.pixelWidth == 72)
        #expect(normalized?.pixelHeight == 48)
    }

    @Test("TIFF → PNG：输出合法 PNG 魔数且像素尺寸与原图一致")
    func testNormalizeTIFFToPNG() {
        let tiffData = AttachmentTestImages.tiff(width: 80, height: 50)
        let normalizer = DefaultImageFormatNormalizer()

        let normalized = normalizer.normalize(
            ClipboardImageSnapshot(data: tiffData, sourceFormat: .tiff)
        )

        let output = normalized?.data
        #expect(output != nil)
        #expect(normalized?.format == .png)
        #expect(normalized?.pixelWidth == 80)
        #expect(normalized?.pixelHeight == 50)
        if let output {
            #expect(Array(output.prefix(8)) == AttachmentTestImages.pngMagic)
            let size = AttachmentTestImages.pixelSize(of: output)
            #expect(size?.width == 80)
            #expect(size?.height == 50)
        }
    }

    // MARK: - ImageFormatNormalizer：缩略图

    @Test("thumbnail 对 4K 图产出最大边 256 的缩略图")
    func testThumbnailFor4KImage() {
        let pngData = AttachmentTestImages.png(width: 3840, height: 2160)
        let normalizer = DefaultImageFormatNormalizer()

        let thumbnail = normalizer.thumbnail(for: pngData, maxPixel: 256)

        #expect(thumbnail != nil)
        if let thumbnail {
            let width = Int(thumbnail.size.width.rounded())
            let height = Int(thumbnail.size.height.rounded())
            #expect(max(width, height) == 256)
            #expect(width == 256)
            #expect(height == 144)
        }
        #expect(normalizer.thumbnail(for: Data(), maxPixel: 256) == nil)
    }

    @Test("thumbnail 支持 TIFF 数据并按最大边下采样")
    func testThumbnailForTIFFData() {
        let tiffData = AttachmentTestImages.tiff(width: 640, height: 480)
        let normalizer = DefaultImageFormatNormalizer()

        let thumbnail = normalizer.thumbnail(for: tiffData, maxPixel: 256)

        #expect(thumbnail != nil)
        if let thumbnail {
            #expect(max(thumbnail.size.width, thumbnail.size.height) == 256)
        }
    }

    // MARK: - DraftAttachmentStaging：目录、孤儿清理与速记暂存清空

    @Test("暂存目录路径映射到 Application Support/FloatJot 下的两类 assets/")
    func testStagingDefaultDirectories() {
        let staging = DraftAttachmentStaging()
        let promptPath = staging.promptBoardAssetsDirectory.path
        let quickNotePath = staging.quickNoteAssetsDirectory.path

        #expect(promptPath.hasSuffix("/FloatJot/PromptBoard/assets"))
        #expect(quickNotePath.hasSuffix("/FloatJot/QuickNote/assets"))
        #expect(promptPath.contains("Application Support"))
    }

    @Test("cleanupPromptBoardOrphans 仅删除未被引用文件，保留引用文件与目录本身")
    func testCleanupPromptBoardOrphans() throws {
        let baseDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("floatjot-staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let staging = DraftAttachmentStaging(baseDirectory: baseDirectory)
        let promptAssets = staging.promptBoardAssetsDirectory
        try FileManager.default.createDirectory(at: promptAssets, withIntermediateDirectories: true)

        let referencedName = "img-0123456789abcdef.png"
        let orphanName = "img-fedcba9876543210.png"
        let unreferencedOther = "stray.tmp"
        for name in [referencedName, orphanName, unreferencedOther] {
            try Data([1, 2, 3]).write(to: promptAssets.appendingPathComponent(name))
        }

        // 速记暂存区文件与 PromptBoard 目录本身不应被此次清理影响。
        let quickAssets = staging.quickNoteAssetsDirectory
        try FileManager.default.createDirectory(at: quickAssets, withIntermediateDirectories: true)
        let quickNoteFile = quickAssets.appendingPathComponent("img-quick.png")
        try Data([9, 9, 9]).write(to: quickNoteFile)

        staging.cleanupPromptBoardOrphans(referenced: [referencedName])

        let remaining = try FileManager.default.contentsOfDirectory(atPath: promptAssets.path)
        #expect(remaining == [referencedName])
        #expect(FileManager.default.fileExists(atPath: promptAssets.path))
        #expect(FileManager.default.fileExists(atPath: quickNoteFile.path))
    }

    @Test("resetQuickNoteStaging 清空速记暂存目录且不触碰 PromptBoard/")
    func testResetQuickNoteStaging() throws {
        let baseDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("floatjot-staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let staging = DraftAttachmentStaging(baseDirectory: baseDirectory)
        let quickAssets = staging.quickNoteAssetsDirectory
        let promptAssets = staging.promptBoardAssetsDirectory
        try FileManager.default.createDirectory(at: quickAssets, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: promptAssets, withIntermediateDirectories: true)

        try Data([1, 2, 3]).write(to: quickAssets.appendingPathComponent("img-aaaaaaaaaaaaaaaa.png"))
        try Data([4, 5, 6]).write(to: quickAssets.appendingPathComponent("img-bbbbbbbbbbbbbbbb.png"))
        let promptFile = promptAssets.appendingPathComponent("img-cccccccccccccccc.png")
        try Data([7, 8, 9]).write(to: promptFile)

        staging.resetQuickNoteStaging()

        let quickRemaining = try FileManager.default.contentsOfDirectory(atPath: quickAssets.path)
        #expect(quickRemaining.isEmpty)
        #expect(FileManager.default.fileExists(atPath: quickAssets.path))
        #expect(FileManager.default.fileExists(atPath: promptFile.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: promptAssets.path) == [promptFile.lastPathComponent])
    }

    @Test("目录不存在时清理 / 清空均为无操作且不创建目录")
    func testCleanupAndResetOnMissingDirectoriesAreNoOps() {
        let baseDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("floatjot-staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: baseDirectory) }

        let staging = DraftAttachmentStaging(baseDirectory: baseDirectory)
        staging.cleanupPromptBoardOrphans(referenced: ["img-0123456789abcdef.png"])
        staging.resetQuickNoteStaging()

        #expect(!FileManager.default.fileExists(atPath: staging.promptBoardAssetsDirectory.path))
        #expect(!FileManager.default.fileExists(atPath: staging.quickNoteAssetsDirectory.path))
    }

    // MARK: - 可注入 Mock 可用性（供 Task 3 / Task 4 复用）

    @Test("Mock 版 ClipboardImageReading / ImageFormatNormalizing 可注入并记录调用")
    func testMocksRecordCalls() {
        let snapshot = ClipboardImageSnapshot(data: Data([1, 2, 3]), sourceFormat: .png)
        let reader = MockClipboardImageReader()
        reader.snapshotToReturn = snapshot
        #expect(reader.snapshotImage() == snapshot)
        #expect(reader.snapshotCallCount == 1)

        let normalizer = MockImageFormatNormalizer()
        let normalized = NormalizedImage(data: Data([4, 5, 6]), format: .png, pixelWidth: 10, pixelHeight: 20)
        normalizer.normalizedImageToReturn = normalized
        #expect(normalizer.normalize(snapshot) == normalized)
        #expect(normalizer.normalizeCallCount == 1)
        #expect(normalizer.lastNormalizedSnapshot == snapshot)
        #expect(normalizer.thumbnail(for: Data([1]), maxPixel: 256) == nil)
        #expect(normalizer.thumbnailCallCount == 1)
        #expect(normalizer.lastThumbnailRequest?.maxPixel == 256)
    }
}
