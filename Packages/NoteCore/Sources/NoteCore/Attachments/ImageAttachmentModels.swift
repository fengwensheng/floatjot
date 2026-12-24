import Foundation

/// 落盘图片格式（决定扩展名；与 App 层解码格式一一对应）。
public enum AttachmentFormat: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case png
    case jpeg
    case gif

    /// png → "png"，jpeg → "jpg"，gif → "gif"
    public var fileExtension: String {
        switch self {
        case .png:
            return "png"
        case .jpeg:
            return "jpg"
        case .gif:
            return "gif"
        }
    }
}

/// 草稿 / 归档共用的图片附件引用（纯数据，不含任何图像类型）。
public struct AttachmentReference: Identifiable, Equatable, Hashable, Codable, Sendable {
    /// 草稿项稳定 ID（UUID 字符串），与文件名无关。
    public let id: String
    /// 落盘文件名：`img-<sha256 前 16 位 hex>.<ext>`（碰撞时 `-2` / `-3`…）。
    public let fileName: String
    public let format: AttachmentFormat
    public let pixelWidth: Int?
    public let pixelHeight: Int?

    public init(
        id: String = UUID().uuidString,
        fileName: String,
        format: AttachmentFormat,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil
    ) {
        self.id = id
        self.fileName = fileName
        self.format = format
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}
