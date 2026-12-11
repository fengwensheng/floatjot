import Foundation

/// Markdown 章节定位与正文截取（纯逻辑，零 UI/系统依赖）。
public enum MarkdownHeadingLocator {
    private struct HeadingEntry {
        let level: Int
        let title: String
        let lineIndex: Int
    }

    /// 在 Markdown 原文中定位 `selection` 所属的最近标题（返回标题文本）。
    /// - Note: 若选区本身命中某标题行，返回该标题；否则返回选区之前最近的 ATX 标题。找不到返回 `nil`。
    public static func chapterTitle(for selection: String, in markdown: String) -> String? {
        let trimmedSelection = normalizeNewlines(selection)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSelection.isEmpty else { return nil }

        let normalizedDoc = normalizeNewlines(markdown)
        let lines = normalizedDoc.components(separatedBy: "\n")
        let headings = parseHeadings(in: lines)
        guard !headings.isEmpty else { return nil }

        // 1. 优先精确子串匹配（保留多行上下文）
        if let matchRange = normalizedDoc.range(of: trimmedSelection) {
            let matchLine = lineIndex(of: matchRange.lowerBound, in: normalizedDoc)
            return nearestHeading(atOrBefore: matchLine, in: headings)?.title
        }

        // 2. 降级：匹配选区首行（Typora WebKit 选区可能不含 Markdown 内联语法标记）
        let firstSelectionLine = trimmedSelection
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? trimmedSelection

        let strippedTarget = stripInlineMarkdown(firstSelectionLine)
        guard !strippedTarget.isEmpty else { return nil }

        for (idx, line) in lines.enumerated() {
            let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedLine.isEmpty { continue }
            if trimmedLine.contains(firstSelectionLine) {
                return nearestHeading(atOrBefore: idx, in: headings)?.title
            }
            let strippedLine = stripInlineMarkdown(trimmedLine)
            if strippedLine.contains(strippedTarget) {
                return nearestHeading(atOrBefore: idx, in: headings)?.title
            }
        }

        return nil
    }

    /// 按章节标题截取该章节正文（含该标题行，直到下一个同级或更高级标题为止）；找不到返回 `nil`。
    public static func sectionBody(for chapterTitle: String, in markdown: String) -> String? {
        let target = chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }

        let normalizedDoc = normalizeNewlines(markdown)
        let lines = normalizedDoc.components(separatedBy: "\n")
        let headings = parseHeadings(in: lines)
        guard !headings.isEmpty else { return nil }

        let matchedIndex = headings.firstIndex(where: { $0.title == target })
            ?? headings.firstIndex(where: { $0.title.caseInsensitiveCompare(target) == .orderedSame })
            ?? headings.firstIndex(where: { stripInlineMarkdown($0.title) == stripInlineMarkdown(target) })

        guard let idx = matchedIndex else { return nil }
        return extractSection(at: idx, headings: headings, lines: lines)
    }

    /// 当引用标记所在行紧跟正文（如 `@path.md#竞品对比 帮我总结`）导致精确匹配失败时，
    /// 按文档内真实标题做最长前缀匹配，返回命中的标题与对应章节正文。
    public static func matchHeadingPrefix(
        in rawChapter: String,
        markdown: String
    ) -> (matchedTitle: String, body: String)? {
        let trimmed = rawChapter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let normalizedDoc = normalizeNewlines(markdown)
        let lines = normalizedDoc.components(separatedBy: "\n")
        let headings = parseHeadings(in: lines)
        guard !headings.isEmpty else { return nil }

        let sortedIndices = headings.indices.sorted { headings[$0].title.count > headings[$1].title.count }
        for idx in sortedIndices {
            let title = headings[idx].title
            guard trimmed.hasPrefix(title) else { continue }
            let remainder = trimmed.dropFirst(title.count)
            if remainder.isEmpty || isValidPrefixBoundary(remainder.first!) {
                let body = extractSection(at: idx, headings: headings, lines: lines)
                return (title, body)
            }
        }
        return nil
    }

    private static func extractSection(at idx: Int, headings: [HeadingEntry], lines: [String]) -> String {
        let startHeading = headings[idx]
        let endLine: Int
        if let nextBoundary = headings[(idx + 1)...].first(where: { $0.level <= startHeading.level }) {
            endLine = nextBoundary.lineIndex
        } else {
            endLine = lines.count
        }
        let slice = lines[startHeading.lineIndex..<endLine]
        return slice.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    private static func isValidPrefixBoundary(_ ch: Character) -> Bool {
        ch.isWhitespace || "，。；！？、,.;:)]）】」》".contains(ch)
    }

    // MARK: - Private Helpers

    private static func normalizeNewlines(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    private static func parseHeadings(in lines: [String]) -> [HeadingEntry] {
        var result: [HeadingEntry] = []
        var activeFenceChar: Character?
        var activeFenceLength = 0

        for (index, rawLine) in lines.enumerated() {
            let trimmedLeading = rawLine.drop(while: { $0 == " " || $0 == "\t" })

            // 处理围栏代码块（``` 或 ~~~）
            if let fence = parseFencePrefix(trimmedLeading) {
                if let currentChar = activeFenceChar {
                    if fence.char == currentChar && fence.length >= activeFenceLength {
                        activeFenceChar = nil
                        activeFenceLength = 0
                    }
                } else {
                    activeFenceChar = fence.char
                    activeFenceLength = fence.length
                }
                continue
            }

            if activeFenceChar != nil {
                continue
            }

            if let (level, title) = parseATXHeading(String(trimmedLeading)) {
                result.append(HeadingEntry(level: level, title: title, lineIndex: index))
            }
        }

        return result
    }

    private static func parseFencePrefix(_ line: Substring) -> (char: Character, length: Int)? {
        guard let first = line.first, first == "`" || first == "~" else {
            return nil
        }
        let count = line.prefix(while: { $0 == first }).count
        guard count >= 3 else { return nil }
        return (first, count)
    }

    private static func parseATXHeading(_ line: String) -> (level: Int, title: String)? {
        var hashes = 0
        var idx = line.startIndex
        while idx < line.endIndex && line[idx] == "#" {
            hashes += 1
            idx = line.index(after: idx)
        }
        guard (1...6).contains(hashes), idx < line.endIndex else {
            return nil
        }
        guard line[idx] == " " || line[idx] == "\t" else {
            return nil
        }

        var rawTitle = line[idx...].trimmingCharacters(in: .whitespaces)
        // 剥离 ATX 标题末尾可选的闭合 `#`
        while rawTitle.hasSuffix("#") {
            let withoutTrailing = rawTitle.dropLast()
            if withoutTrailing.isEmpty || withoutTrailing.last == " " || withoutTrailing.last == "\t" || withoutTrailing.last == "#" {
                rawTitle = String(withoutTrailing).trimmingCharacters(in: .whitespaces)
            } else {
                break
            }
        }
        guard !rawTitle.isEmpty else { return nil }
        return (hashes, rawTitle)
    }

    private static func lineIndex(of targetIndex: String.Index, in text: String) -> Int {
        var count = 0
        var cursor = text.startIndex
        while cursor < targetIndex {
            if text[cursor] == "\n" {
                count += 1
            }
            cursor = text.index(after: cursor)
        }
        return count
    }

    private static func nearestHeading(atOrBefore lineIndex: Int, in headings: [HeadingEntry]) -> HeadingEntry? {
        headings.last(where: { $0.lineIndex <= lineIndex })
    }

    /// 剥离常见 Markdown 块前缀与内联样式标记，用于纯文本选区降级匹配。
    private static func stripInlineMarkdown(_ line: String) -> String {
        var result = line.trimmingCharacters(in: .whitespacesAndNewlines)

        // 去掉行首标题 / 引用 / 无序列表前缀
        if let range = result.range(of: #"^(?:#{1,6}\s+|>\s*|[-*+]\s+|\d+\.\s+)"#, options: .regularExpression) {
            result.removeSubrange(range)
        }

        // 将 [文本](链接) 替换为 文本
        if let regex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^\)]+\)"#) {
            let ns = result as NSString
            result = regex.stringByReplacingMatches(
                in: result,
                range: NSRange(location: 0, length: ns.length),
                withTemplate: "$1"
            )
        }

        for token in ["**", "__", "~~", "`"] {
            result = result.replacingOccurrences(of: token, with: "")
        }

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
