import Foundation
import CryptoKit

/// 内容寻址附件文件名策略（纯计算 + 目录只读探测，零 UI / 系统依赖）。
public enum AttachmentFileNamePolicy {
    /// 合法文件名白名单正则（sidecar 读取与引用解析时的路径穿越防线）。
    public static let fileNamePattern = "^img-[0-9a-f]{16}(-[0-9]+)?\\.(png|jpg|gif)$"

    /// `sha256(data)` 的前 16 位小写 hex。
    public static func contentHashPrefix(for data: Data) -> String {
        let digest = SHA256.hash(data: data)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(16))
    }

    /// 不考虑冲突时的基础内容寻址文件名：`img-<sha256 前 16 位 hex>.<ext>`。
    public static func baseFileName(for data: Data, format: AttachmentFormat) -> String {
        "img-\(contentHashPrefix(for: data)).\(format.fileExtension)"
    }

    /// 校验文件名是否落在白名单正则内（纯 ASCII、无路径分隔符）。
    public static func isValidFileName(_ fileName: String) -> Bool {
        guard !fileName.contains("/"),
              !fileName.contains("\\"),
              !fileName.contains("\0") else {
            return false
        }
        guard let matchRange = fileName.range(of: fileNamePattern, options: [.regularExpression]) else {
            return false
        }
        return matchRange == fileName.startIndex..<fileName.endIndex
    }

    /// 合法文件名对应的落盘格式（扩展名与格式一一对应），非法名返回 `nil`。
    public static func format(forValidFileName fileName: String) -> AttachmentFormat? {
        guard isValidFileName(fileName) else { return nil }
        if fileName.hasSuffix(".png") { return .png }
        if fileName.hasSuffix(".jpg") { return .jpeg }
        if fileName.hasSuffix(".gif") { return .gif }
        return nil
    }

    /// 计算内容寻址文件名并消解冲突。
    ///
    /// - 同字节已存在 → 复用既有文件名（幂等去重）；
    /// - 同名但字节不同（哈希前缀碰撞）→ 依次追加 `-2`、`-3`…，绝不覆盖既有文件；
    /// - `assetsDirectory == nil` 时仅返回基础文件名不做目录探测。
    public static func fileName(
        for data: Data,
        format: AttachmentFormat,
        existingIn assetsDirectory: URL?
    ) -> String {
        let base = baseFileName(for: data, format: format)
        guard let assetsDirectory else { return base }
        return resolvedFileName(for: data, baseFileName: base, existingIn: assetsDirectory)
    }

    // MARK: - Private Helpers

    private static func resolvedFileName(
        for data: Data,
        baseFileName base: String,
        existingIn directory: URL
    ) -> String {
        var sequence = 1
        while true {
            let candidate = sequence == 1 ? base : suffixed(base, sequence: sequence)
            let candidateURL = directory.appendingPathComponent(candidate, isDirectory: false)

            if !FileManager.default.fileExists(atPath: candidateURL.path) {
                return candidate
            }
            if let existingData = try? Data(contentsOf: candidateURL), existingData == data {
                return candidate
            }
            sequence += 1
        }
    }

    private static func suffixed(_ base: String, sequence: Int) -> String {
        let ext = (base as NSString).pathExtension
        let stem = (base as NSString).deletingPathExtension
        return "\(stem)-\(sequence).\(ext)"
    }
}
