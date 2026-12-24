import AppKit
import Foundation

/// 剪贴板图片的原始来源格式（仅取 `.png` / `.tiff` / `.jpeg` / `.gif` 四值）。
public enum ClipboardSourceFormat: String, Equatable, Hashable, Sendable {
    case png
    case tiff
    case jpeg
    case gif
}

/// 主线程从 `NSPasteboard` 取出的原始图片字节快照（未做任何解码 / 归一化）。
public struct ClipboardImageSnapshot: Equatable, Sendable {
    public let data: Data
    public let sourceFormat: ClipboardSourceFormat

    public init(data: Data, sourceFormat: ClipboardSourceFormat) {
        self.data = data
        self.sourceFormat = sourceFormat
    }
}

/// 剪贴板图片读取协议（供 ViewModel 注入，单测可 Mock）。
public protocol ClipboardImageReading: Sendable {
    /// 从剪贴板同步取图片字节快照；必须在主线程调用（只做 `Data` 拷贝，不做解码重活）。
    /// - 返回 `nil`：`public.file-url` / 纯文本 / 空剪贴板 / 无法识别为图片。
    func snapshotImage() -> ClipboardImageSnapshot?
}

/// 系统剪贴板图片读取实现。
///
/// 读取优先级固定为：`public.png` → `public.tiff` → `public.jpeg` → `com.compuserve.gif`
/// → `NSImage(pasteboard:)` 兜底；兜底取 `tiffRepresentation` 作 `data` 并标记 `sourceFormat = .tiff`，
/// 与 TIFF 分支共用 TIFF→PNG 归一化，保证 `sourceFormat` 始终落在 `.png/.tiff/.jpeg/.gif` 四值内。
///
/// - 同时含文本与图片 → 返回图片（REQ-402）；
/// - 仅 `public.file-url` / 纯文本 / 空剪贴板 / 无法解码 → `nil`（NG-03 / AC-414）；
/// - 不读取 `public.file-url` 指向的文件。
public final class SystemClipboardImageReader: ClipboardImageReading, @unchecked Sendable {
    private static let jpegType = NSPasteboard.PasteboardType("public.jpeg")
    private static let gifType = NSPasteboard.PasteboardType("com.compuserve.gif")

    private let snapshotProvider: @Sendable () -> ClipboardImageSnapshot?

    public init(pasteboardProvider: @escaping @Sendable () -> NSPasteboard = { .general }) {
        self.snapshotProvider = {
            let pasteboard = pasteboardProvider()
            return Self.readSnapshot(
                dataForType: { type in pasteboard.data(forType: type) },
                hasFileURLType: pasteboard.types?.contains(.fileURL) == true,
                fallbackImage: { NSImage(pasteboard: pasteboard) }
            )
        }
    }

    /// 测试注入：直接给定各类型数据（模拟不含系统自动类型转换的剪贴板）。
    init(typeData: [NSPasteboard.PasteboardType: Data], fallbackImage: NSImage? = nil) {
        let boxedImage = UncheckedSendableBox(value: fallbackImage)
        let hasFileURLType = typeData[.fileURL] != nil
        self.snapshotProvider = {
            Self.readSnapshot(
                dataForType: { type in typeData[type] },
                hasFileURLType: hasFileURLType,
                fallbackImage: { boxedImage.value }
            )
        }
    }

    public func snapshotImage() -> ClipboardImageSnapshot? {
        snapshotProvider()
    }

    // MARK: - Private Helpers

    private static func readSnapshot(
        dataForType: (NSPasteboard.PasteboardType) -> Data?,
        hasFileURLType: Bool,
        fallbackImage: () -> NSImage?
    ) -> ClipboardImageSnapshot? {
        let candidates: [(type: NSPasteboard.PasteboardType, format: ClipboardSourceFormat)] = [
            (.png, .png),
            (.tiff, .tiff),
            (jpegType, .jpeg),
            (gifType, .gif),
        ]

        for candidate in candidates {
            if let data = dataForType(candidate.type), !data.isEmpty {
                return ClipboardImageSnapshot(data: data, sourceFormat: candidate.format)
            }
        }

        // 显式拒绝仅文件 URL 的剪贴板：不读取 public.file-url 指向的文件（NG-03）。
        if hasFileURLType {
            return nil
        }

        // 兜底：任意可被 NSImage 解码的图片类型（如私有别名 / 未知图片类型），统一按 TIFF 归一化。
        guard let image = fallbackImage(),
              let tiffData = image.tiffRepresentation,
              !tiffData.isEmpty else {
            return nil
        }
        return ClipboardImageSnapshot(data: tiffData, sourceFormat: .tiff)
    }
}

/// 仅在测试注入路径使用：把非 Sendable 的 `NSImage?` 安全地装进 `@Sendable` 闭包。
private struct UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
}
