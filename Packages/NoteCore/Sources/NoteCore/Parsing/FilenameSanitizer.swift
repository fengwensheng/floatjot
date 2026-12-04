import Foundation

/// 书名转安全文件名工具，防止路径穿越与非法字符。
public enum FilenameSanitizer {
    private static let invalidCharacters = CharacterSet(charactersIn: "/\\:*?\"<>|")
        .union(.controlCharacters)
        .union(.newlines)

    /// 清洗书名为合法单文件名（不含 `.md` 后缀），最大 80 字符；空值回退「未归类」。
    public static func sanitize(_ rawTitle: String, maxLength: Int = 80) -> String {
        let components = rawTitle.unicodeScalars.map { scalar -> Character in
            invalidCharacters.contains(scalar) ? " " : Character(scalar)
        }
        var cleaned = String(components)

        // 剥离路径穿越段 `..`
        while cleaned.contains("..") {
            cleaned = cleaned.replacingOccurrences(of: "..", with: " ")
        }

        // 折叠连续空白
        cleaned = cleaned
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        // 去除首尾空白与点号
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: " .-"))

        if cleaned.count > maxLength {
            cleaned = String(cleaned.prefix(maxLength))
                .trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        }

        return cleaned.isEmpty ? "未归类" : cleaned
    }
}
