import AppKit
import Foundation
import ImageIO
import NoteCore

/// 归一化后的图片数据：PNG / JPEG / GIF 为原样字节，TIFF 为转 PNG 后的字节。
public struct NormalizedImage: Equatable, Sendable {
    public let data: Data
    public let format: AttachmentFormat
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(data: Data, format: AttachmentFormat, pixelWidth: Int, pixelHeight: Int) {
        self.data = data
        self.format = format
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

/// 图片格式归一化与缩略图生成协议（供 ViewModel 注入，单测可 Mock）。
public protocol ImageFormatNormalizing: Sendable {
    /// 归一化剪贴板快照。
    ///
    /// - png / jpeg / gif 原样字节返回（逐字节相等）；
    /// - tiff 走 ImageIO `CGImageSource` → `CGImageDestination` 转 PNG（不压缩 / 不缩放 / 不重采样）；
    /// - 解码失败返回 `nil`。
    ///
    /// - Important: 编解码耗时，**必须在后台线程 / Task 调用**，不得在主线程执行。
    func normalize(_ snapshot: ClipboardImageSnapshot) -> NormalizedImage?

    /// 按最大边 `maxPixel` 生成缩略图（`CGImageSourceCreateThumbnailAtIndex`）。
    ///
    /// - Important: 解码耗时，**必须在后台线程 / Task 调用**，不得在主线程执行。
    func thumbnail(for imageData: Data, maxPixel: Int) -> NSImage?
}

/// 基于 ImageIO 的默认图片格式归一化实现（无状态，可跨线程使用）。
public struct DefaultImageFormatNormalizer: ImageFormatNormalizing, Sendable {
    public init() {}

    public func normalize(_ snapshot: ClipboardImageSnapshot) -> NormalizedImage? {
        switch snapshot.sourceFormat {
        case .png:
            return passthrough(snapshot.data, format: .png)
        case .jpeg:
            return passthrough(snapshot.data, format: .jpeg)
        case .gif:
            return passthrough(snapshot.data, format: .gif)
        case .tiff:
            return tiffToPNG(snapshot.data)
        }
    }

    public func thumbnail(for imageData: Data, maxPixel: Int) -> NSImage? {
        guard maxPixel > 0, !imageData.isEmpty,
              let source = CGImageSourceCreateWithData(imageData as CFData, nil) else {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(
            cgImage: cgImage,
            size: NSSize(width: cgImage.width, height: cgImage.height)
        )
    }

    // MARK: - Private Helpers

    /// PNG / JPEG / GIF 原样字节返回，只读取像素尺寸做校验（不解码落盘）。
    private func passthrough(_ data: Data, format: AttachmentFormat) -> NormalizedImage? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0,
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else {
            return nil
        }
        return NormalizedImage(data: data, format: format, pixelWidth: width, pixelHeight: height)
    }

    /// TIFF → PNG：ImageIO 一次性格式归一化，不压缩 / 缩放 / 重采样。
    private func tiffToPNG(_ data: Data) -> NormalizedImage? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            "public.png" as CFString,
            1,
            nil
        ) else {
            return nil
        }

        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }

        return NormalizedImage(
            data: output as Data,
            format: .png,
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height
        )
    }
}
