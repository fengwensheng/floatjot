import AppKit
import Foundation
import ImageIO
import NoteCore
@testable import FloatJot

// MARK: - 可注入 Mock（供后续 Task 3 / Task 4 复用）

/// Mock 剪贴板图片读取器：返回预置快照并统计调用次数。
final class MockClipboardImageReader: ClipboardImageReading, @unchecked Sendable {
    var snapshotToReturn: ClipboardImageSnapshot?
    var snapshotCallCount = 0

    func snapshotImage() -> ClipboardImageSnapshot? {
        snapshotCallCount += 1
        return snapshotToReturn
    }
}

/// Mock 图片格式归一化 / 缩略图生成器：返回预置结果并统计调用次数。
final class MockImageFormatNormalizer: ImageFormatNormalizing, @unchecked Sendable {
    var normalizedImageToReturn: NormalizedImage?
    var thumbnailToReturn: NSImage?
    var normalizeCallCount = 0
    var thumbnailCallCount = 0
    var lastNormalizedSnapshot: ClipboardImageSnapshot?
    var lastThumbnailRequest: (data: Data, maxPixel: Int)?

    func normalize(_ snapshot: ClipboardImageSnapshot) -> NormalizedImage? {
        normalizeCallCount += 1
        lastNormalizedSnapshot = snapshot
        return normalizedImageToReturn
    }

    func thumbnail(for imageData: Data, maxPixel: Int) -> NSImage? {
        thumbnailCallCount += 1
        lastThumbnailRequest = (imageData, maxPixel)
        return thumbnailToReturn
    }
}

// MARK: - 测试图片字节夹具（ImageIO 合成，不依赖外部资源）

enum AttachmentTestImages {
    static let pngMagic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    static func makeCGImage(width: Int, height: Int) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            fatalError("无法创建测试用 CGContext")
        }
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.9, green: 0.3, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: max(1, width / 3), height: max(1, height / 3)))
        guard let image = context.makeImage() else {
            fatalError("无法生成测试用 CGImage")
        }
        return image
    }

    static func encode(_ image: CGImage, type: CFString) -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type, 1, nil) else {
            fatalError("无法创建 CGImageDestination：\(type)")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            fatalError("无法编码测试图片：\(type)")
        }
        return output as Data
    }

    static func png(width: Int = 64, height: Int = 40) -> Data {
        encode(makeCGImage(width: width, height: height), type: "public.png" as CFString)
    }

    static func tiff(width: Int = 64, height: Int = 40) -> Data {
        encode(makeCGImage(width: width, height: height), type: "public.tiff" as CFString)
    }

    static func jpeg(width: Int = 64, height: Int = 40) -> Data {
        encode(makeCGImage(width: width, height: height), type: "public.jpeg" as CFString)
    }

    static func gif(width: Int = 64, height: Int = 40) -> Data {
        encode(makeCGImage(width: width, height: height), type: "com.compuserve.gif" as CFString)
    }

    /// 生成一个仅含 PDF 类型的命名剪贴板（用于命中 `NSImage(pasteboard:)` 兜底路径）。
    static func makePDFPasteboard() -> NSPasteboard {
        let pdfData = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 32, height: 24)
        if let consumer = CGDataConsumer(data: pdfData as CFMutableData),
           let context = CGContext(consumer: consumer, mediaBox: &box, nil) {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(box)
            context.endPDFPage()
            context.closePDF()
        }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("floatjot.test.\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.setData(pdfData as Data, forType: NSPasteboard.PasteboardType("com.adobe.pdf"))
        return pasteboard
    }

    static func makeNamedPasteboard() -> (name: NSPasteboard.Name, pasteboard: NSPasteboard) {
        let name = NSPasteboard.Name("floatjot.test.\(UUID().uuidString)")
        return (name, NSPasteboard(name: name))
    }

    static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else {
            return nil
        }
        return (width, height)
    }
}
