import Foundation

/// Prompt 白板引用解析与渲染（纯逻辑，零 UI/系统依赖）。
public enum PromptRenderer {
    /// 章节标题外围的句子级终止标点（不包含标题内常见的 `、` `：` `！` `？` 及成对括号）。
    private static let chapterStopPunctuation: Set<Character> = [
        "，", "。", "；"
    ]

    private static let pathTerminatorCharacters: Set<Character> = [
        " ", "\t", "\n", "\r",
        "，", "。", "；", "！", "？", "、",
        "）", "】", "」", "》",
        ")", "]", "}", "\"", "'", "”", "’"
    ]

    /// 解析文本内所有 `@绝对路径#章节标题`（或无章节 `@绝对路径`）引用标记。
    public static func parseReferences(in text: String) -> [(mark: ReferenceMark, range: Range<String.Index>)] {
        var results: [(mark: ReferenceMark, range: Range<String.Index>)] = []
        var cursor = text.startIndex

        while cursor < text.endIndex {
            guard text[cursor] == "@" else {
                cursor = text.index(after: cursor)
                continue
            }

            let pathStart = text.index(after: cursor)
            guard pathStart < text.endIndex else { break }

            // 仅识别绝对路径（/ 开头）或家目录路径（~/ 开头），天然排除邮箱地址（如 user@example.com）
            let isAbsolute = text[pathStart] == "/"
            let isTildePath = text[pathStart] == "~"
                && text.index(after: pathStart) < text.endIndex
                && text[text.index(after: pathStart)] == "/"
            guard isAbsolute || isTildePath else {
                cursor = pathStart
                continue
            }

            let lineEnd = text[pathStart...].firstIndex(where: { $0 == "\n" || $0 == "\r" }) ?? text.endIndex
            let lineSlice = text[pathStart..<lineEnd]

            guard let (pathEnd, nextAfterPath) = locatePathEnd(in: lineSlice) else {
                cursor = pathStart
                continue
            }

            let rawPath = String(text[pathStart..<pathEnd])
            guard !rawPath.isEmpty else {
                cursor = pathStart
                continue
            }

            var markEnd = pathEnd
            var chapterTitle: String?

            if nextAfterPath < lineEnd && text[nextAfterPath] == "#" {
                let chapterStart = text.index(after: nextAfterPath)
                let chapterEnd = locateChapterEnd(from: chapterStart, lineEnd: lineEnd, in: text)
                let rawChapter = String(text[chapterStart..<chapterEnd])
                    .trimmingCharacters(in: .whitespaces)
                if !rawChapter.isEmpty {
                    chapterTitle = rawChapter
                    markEnd = trimTrailingSpaces(from: chapterStart, to: chapterEnd, in: text)
                } else {
                    markEnd = nextAfterPath
                }
            }

            let mark = ReferenceMark(filePath: rawPath, chapterTitle: chapterTitle)
            results.append((mark: mark, range: cursor..<markEnd))
            cursor = markEnd
        }

        return results
    }

    /// 按复制模式渲染白板文本；展开模式通过 `fileLoader` 读取本地 `.md` 源文件。
    /// - Parameters:
    ///   - text: 白板当前纯文本。
    ///   - mode: `.reference` 保留引用标记；`.expand` 替换为对应章节原文。
    ///   - template: 可选自定义模板；支持 `{{prompt}}` / `{{content}}` 占位符，若无占位符则作为前缀拼接。
    ///   - attachments: 已解析的图片绝对路径列表（默认空）；引用展开只作用于 `text`，
    ///     图片 Markdown 行追加在正文末尾后再套模板。为空时输出与旧版逐字节一致。
    ///   - fileLoader: 根据文件路径读取文本内容的注入闭包。
    public static func render(
        _ text: String,
        mode: PromptCopyMode,
        template: String? = nil,
        attachments: [String] = [],
        fileLoader: (String) throws -> String
    ) -> String {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let imageLines: [String] = attachments
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { MarkdownImageSyntax.imageLine(path: $0) }

        guard !trimmedText.isEmpty || !imageLines.isEmpty else {
            return ""
        }

        var body: String
        if trimmedText.isEmpty {
            body = ""
        } else {
            switch mode {
            case .reference:
                body = text
            case .expand:
                body = expandReferences(in: text, fileLoader: fileLoader)
            }
        }

        if !imageLines.isEmpty {
            let imageBlock = imageLines.joined(separator: "\n")
            body = body.isEmpty ? imageBlock : body + "\n\n" + imageBlock
        }

        guard let rawTemplate = template?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawTemplate.isEmpty else {
            return body
        }

        if rawTemplate.contains("{{prompt}}") {
            return rawTemplate.replacingOccurrences(of: "{{prompt}}", with: body)
        }
        if rawTemplate.contains("{{content}}") {
            return rawTemplate.replacingOccurrences(of: "{{content}}", with: body)
        }
        return "\(rawTemplate)\n\n\(body)"
    }

    // MARK: - Private Helpers

    private static func expandReferences(
        in text: String,
        fileLoader: (String) throws -> String
    ) -> String {
        let references = parseReferences(in: text)
        guard !references.isEmpty else { return text }

        var output = text
        for item in references.reversed() {
            let replacement = resolveReplacement(for: item.mark, fileLoader: fileLoader)
            output.replaceSubrange(item.range, with: replacement)
        }
        return output
    }

    private static func resolveReplacement(
        for mark: ReferenceMark,
        fileLoader: (String) throws -> String
    ) -> String {
        let expandedPath = (mark.filePath as NSString).expandingTildeInPath
        let fileContent: String
        do {
            fileContent = try fileLoader(expandedPath)
        } catch {
            return "[引用文件不存在：\(mark.filePath)]"
        }

        guard let chapter = mark.chapterTitle, !chapter.isEmpty else {
            return fileContent.trimmingCharacters(in: .newlines)
        }

        if let section = MarkdownHeadingLocator.sectionBody(for: chapter, in: fileContent) {
            return section
        }
        // 行内紧跟正文时（如 `@path.md#竞品对比 帮我总结`），按文档内真实标题做最长前缀匹配并保留后续正文
        if let prefixMatch = MarkdownHeadingLocator.matchHeadingPrefix(in: chapter, markdown: fileContent) {
            let trailing = String(chapter.dropFirst(prefixMatch.matchedTitle.count))
            return prefixMatch.body + trailing
        }
        return "[引用章节未找到：\(mark.filePath)#\(chapter)]"
    }

    /// 定位文件路径终点：优先识别 `.md` / `.markdown` 扩展名以兼容含空格路径（如 iCloud Drive）。
    private static func locatePathEnd(in lineSlice: Substring) -> (pathEnd: String.Index, nextIndex: String.Index)? {
        // 先截断到同行下一个引用标记之前，避免跨引用吞路径
        let searchLimit = nextReferenceStart(in: lineSlice) ?? lineSlice.endIndex
        let bounded = lineSlice[lineSlice.startIndex..<searchLimit]

        // 1. 优先匹配 .markdown / .md 扩展名（允许路径中含空格、中文与括号）
        if let mdEnd = findMarkdownExtensionEnd(in: bounded) {
            return (mdEnd, mdEnd)
        }

        // 2. 兜底：无 .md 扩展名时，读至 `#` 或空白/终止标点
        var idx = bounded.startIndex
        while idx < bounded.endIndex {
            let ch = bounded[idx]
            if ch == "#" || pathTerminatorCharacters.contains(ch) {
                break
            }
            idx = bounded.index(after: idx)
        }
        guard idx > bounded.startIndex else { return nil }
        return (idx, idx)
    }

    private static func findMarkdownExtensionEnd(in slice: Substring) -> String.Index? {
        let extensions = [".markdown", ".md"]
        var bestEnd: String.Index?

        for ext in extensions {
            var searchStart = slice.startIndex
            while let range = slice.range(of: ext, options: [.caseInsensitive], range: searchStart..<slice.endIndex) {
                let afterExt = range.upperBound
                let isValidBoundary: Bool
                if afterExt == slice.endIndex {
                    isValidBoundary = true
                } else {
                    let nextChar = slice[afterExt]
                    isValidBoundary = nextChar == "#" || pathTerminatorCharacters.contains(nextChar)
                }

                if isValidBoundary {
                    // 确保路径本身在扩展名之前不含 `#`（避免匹配到章节名里的 `.md`）
                    let prefix = slice[slice.startIndex..<range.lowerBound]
                    if !prefix.contains("#") {
                        if bestEnd == nil || afterExt < bestEnd! {
                            bestEnd = afterExt
                        }
                        break
                    }
                }
                searchStart = range.upperBound
            }
        }
        return bestEnd
    }

    private static func nextReferenceStart(in slice: Substring) -> String.Index? {
        var idx = slice.startIndex
        while idx < slice.endIndex {
            if slice[idx] == "@" {
                let next = slice.index(after: idx)
                if next < slice.endIndex {
                    let isPath = slice[next] == "/"
                        || (slice[next] == "~" && slice.index(after: next) < slice.endIndex && slice[slice.index(after: next)] == "/")
                    if isPath {
                        return idx
                    }
                }
            }
            idx = slice.index(after: idx)
        }
        return nil
    }

    private static func locateChapterEnd(
        from start: String.Index,
        lineEnd: String.Index,
        in text: String
    ) -> String.Index {
        var idx = start
        var openAsciiParen = 0
        var openFullParen = 0
        var openAsciiBracket = 0
        var openFullBracket = 0
        var openCorner = 0
        var openBookTitle = 0
        var openBrace = 0

        while idx < lineEnd {
            let ch = text[idx]
            if ch == "@" {
                let next = text.index(after: idx)
                if next < lineEnd {
                    let isNextRef = text[next] == "/"
                        || (text[next] == "~" && text.index(after: next) < lineEnd && text[text.index(after: next)] == "/")
                    if isNextRef {
                        break
                    }
                }
            }
            switch ch {
            case "(": openAsciiParen += 1
            case ")":
                if openAsciiParen == 0 { return idx }
                openAsciiParen -= 1
            case "（": openFullParen += 1
            case "）":
                if openFullParen == 0 { return idx }
                openFullParen -= 1
            case "[": openAsciiBracket += 1
            case "]":
                if openAsciiBracket == 0 { return idx }
                openAsciiBracket -= 1
            case "【": openFullBracket += 1
            case "】":
                if openFullBracket == 0 { return idx }
                openFullBracket -= 1
            case "「": openCorner += 1
            case "」":
                if openCorner == 0 { return idx }
                openCorner -= 1
            case "《": openBookTitle += 1
            case "》":
                if openBookTitle == 0 { return idx }
                openBookTitle -= 1
            case "{": openBrace += 1
            case "}":
                if openBrace == 0 { return idx }
                openBrace -= 1
            default:
                if chapterStopPunctuation.contains(ch) {
                    return idx
                }
            }
            idx = text.index(after: idx)
        }

        return idx
    }

    private static func trimTrailingSpaces(
        from start: String.Index,
        to end: String.Index,
        in text: String
    ) -> String.Index {
        var cursor = end
        while cursor > start {
            let prev = text.index(before: cursor)
            if text[prev] == " " || text[prev] == "\t" {
                cursor = prev
            } else {
                break
            }
        }
        return cursor
    }
}
