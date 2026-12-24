import Foundation

/// Markdown 图片引用语法序列化 / 解析与 `assets/` 相对路径改写（纯逻辑，零 UI / 系统依赖）。
public enum MarkdownImageSyntax {
    /// 生成标准 Markdown 图片行；路径含空白、`(`、`)`、`<`、`>` 时用 `<...>` 包裹目标地址。
    public static func imageLine(path: String, alt: String = "") -> String {
        let target = needsAngleWrapping(path) ? "<\(path)>" : path
        return "![\(alt)](\(target))"
    }

    /// 目标地址是否需要 `<...>` 包裹。
    public static func needsAngleWrapping(_ path: String) -> Bool {
        path.contains { character in
            character.isWhitespace
                || character == "("
                || character == ")"
                || character == "<"
                || character == ">"
        }
    }

    /// 提取文本内的本地图片引用目标：跳过 `http(s)://`、`data:` 与 base64，自动去除 `<...>` 包裹。
    public static func parseLocalImagePaths(in markdown: String) -> [String] {
        imageTargets(in: markdown).compactMap { target in
            let path = target.path
            guard !path.isEmpty, !isNonLocalTarget(path) else { return nil }
            return path
        }
    }

    /// 仅把 `assets/<合规文件名>` 形式的相对图片引用改写为 `<baseDirectory>/assets/<文件名>` 绝对路径；
    /// 其余文本（含非合规引用、外链、普通正文）逐字不变。
    public static func rewritingRelativeAssetPaths(in markdown: String, baseDirectory: URL) -> String {
        let targets = imageTargets(in: markdown)
        guard !targets.isEmpty else { return markdown }

        let baseDirectoryURL = baseDirectory.standardizedFileURL
        let assetsDirectory = baseDirectoryURL.appendingPathComponent(
            NoteAttachmentStore.assetsDirectoryName,
            isDirectory: true
        )

        var output = markdown
        for target in targets.reversed() {
            guard let fileName = relativeAssetFileName(from: target.path) else { continue }
            let absolutePath = assetsDirectory
                .appendingPathComponent(fileName, isDirectory: false)
                .standardizedFileURL
                .path
            let renderedTarget = needsAngleWrapping(absolutePath) ? "<\(absolutePath)>" : absolutePath
            output.replaceSubrange(target.contentRange, with: renderedTarget)
        }
        return output
    }

    // MARK: - Private Helpers

    private struct ParsedImageTarget {
        /// `![alt](` 与闭合 `)` 之间的原文范围（含 `<...>` 与可选 title）。
        let contentRange: Range<String.Index>
        /// 解析出的图片目标路径（已去除 `<...>` 包裹与空白）。
        let path: String
    }

    private static func relativeAssetFileName(from path: String) -> String? {
        let prefix = "\(NoteAttachmentStore.assetsDirectoryName)/"
        guard path.hasPrefix(prefix) else { return nil }
        let fileName = String(path.dropFirst(prefix.count))
        guard AttachmentFileNamePolicy.isValidFileName(fileName) else { return nil }
        return fileName
    }

    private static func isNonLocalTarget(_ path: String) -> Bool {
        let lower = path.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("data:") {
            return true
        }
        if lower.contains(";base64,") || lower.contains("base64,") {
            return true
        }
        // 裸 base64 载荷：超长、无扩展名点号、非绝对/家目录路径且全部落在 base64 字符集内。
        if path.count >= 64,
           !path.hasPrefix("/"),
           !path.hasPrefix("~/"),
           !path.contains("."),
           !path.contains("-"),
           !path.contains("_"),
           !path.contains(" "),
           path.allSatisfy({ isBase64Character($0) }) {
            return true
        }
        return false
    }

    private static func isBase64Character(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else {
            return false
        }
        switch scalar.value {
        case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, 0x2B, 0x2F, 0x3D:
            return true
        default:
            return false
        }
    }

    private static func imageTargets(in markdown: String) -> [ParsedImageTarget] {
        var results: [ParsedImageTarget] = []
        var cursor = markdown.startIndex

        while cursor < markdown.endIndex {
            guard markdown[cursor] == "!" else {
                cursor = markdown.index(after: cursor)
                continue
            }
            let bracketIndex = markdown.index(after: cursor)
            guard bracketIndex < markdown.endIndex, markdown[bracketIndex] == "[" else {
                cursor = bracketIndex
                continue
            }
            guard let closeBracket = markdown[bracketIndex...].firstIndex(of: "]") else {
                break
            }
            let parenIndex = markdown.index(after: closeBracket)
            guard parenIndex < markdown.endIndex, markdown[parenIndex] == "(" else {
                cursor = parenIndex
                continue
            }
            let contentStart = markdown.index(after: parenIndex)
            guard let parsed = parseTarget(in: markdown, from: contentStart) else {
                cursor = contentStart
                continue
            }

            results.append(
                ParsedImageTarget(
                    contentRange: contentStart..<parsed.closeParen,
                    path: parsed.path
                )
            )
            cursor = markdown.index(after: parsed.closeParen)
        }

        return results
    }

    private static func parseTarget(
        in text: String,
        from start: String.Index
    ) -> (path: String, closeParen: String.Index)? {
        var cursor = start
        while cursor < text.endIndex, text[cursor] == " " || text[cursor] == "\t" {
            cursor = text.index(after: cursor)
        }
        guard cursor < text.endIndex else { return nil }

        if text[cursor] == "<" {
            let pathStart = text.index(after: cursor)
            guard let closeAngle = text[pathStart...].firstIndex(of: ">") else { return nil }
            let afterAngle = text.index(after: closeAngle)
            guard let closeParen = text[afterAngle...].firstIndex(of: ")") else { return nil }
            let between = text[afterAngle..<closeParen]
            if between.contains("\n") || between.contains("\r") { return nil }
            return (String(text[pathStart..<closeAngle]), closeParen)
        }

        var pathEnd = cursor
        while pathEnd < text.endIndex {
            let character = text[pathEnd]
            if character == ")"
                || character == "\n"
                || character == "\r"
                || character == " "
                || character == "\t" {
                break
            }
            pathEnd = text.index(after: pathEnd)
        }
        guard pathEnd < text.endIndex,
              let closeParen = text[pathEnd...].firstIndex(of: ")") else {
            return nil
        }
        let titleOrSpace = text[pathEnd..<closeParen]
        if titleOrSpace.contains("\n") || titleOrSpace.contains("\r") { return nil }
        return (String(text[cursor..<pathEnd]), closeParen)
    }
}
