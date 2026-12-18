import Foundation

enum DateCoding {
    static var displayMinute: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }

    static func formatISO8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func parseISO8601(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = formatter.date(from: string) {
            return d
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }
}

/// 单书 Markdown 文档的无损解析与局部写回编解码器。
public struct BookMarkdownCodec: Sendable {
    public enum Segment: Equatable, Sendable {
        case entry(QuickNoteEntry)
        case opaque(String)
    }

    public struct ParsedFile: Equatable, Sendable {
        public var frontmatter: BookFrontmatter
        public var extraFrontmatterLines: [String]
        public var segments: [Segment]

        public var entries: [QuickNoteEntry] {
            segments.compactMap {
                if case let .entry(entry) = $0 { return entry }
                return nil
            }
        }
    }

    public init() {}

    public func parse(_ markdown: String, fallbackTitle: String) -> ParsedFile {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var bodyStartIndex = 0
        var frontmatter = BookFrontmatter(book: fallbackTitle)
        var extraLines: [String] = []

        if lines.first == "---" {
            if let closingIndex = lines.dropFirst().firstIndex(of: "---") {
                let yamlLines = Array(lines[1..<closingIndex])
                let parsedFM = parseFrontmatter(yamlLines, fallbackTitle: fallbackTitle)
                frontmatter = parsedFM.frontmatter
                extraLines = parsedFM.extraLines
                bodyStartIndex = closingIndex + 1
                while bodyStartIndex < lines.count && lines[bodyStartIndex].trimmingCharacters(in: .whitespaces).isEmpty {
                    bodyStartIndex += 1
                }
            }
        }

        let bodyLines = Array(lines[bodyStartIndex...])
        let segments = parseBodySegments(bodyLines)

        return ParsedFile(
            frontmatter: frontmatter,
            extraFrontmatterLines: extraLines,
            segments: segments
        )
    }

    public func upsert(_ entry: QuickNoteEntry, into parsed: ParsedFile, context: ReadingContext, now: Date = Date()) -> ParsedFile {
        var updated = parsed
        updated.frontmatter.updatedAt = now
        if updated.frontmatter.book.isEmpty {
            updated.frontmatter.book = context.bookTitle
        }
        if (updated.frontmatter.author ?? "").isEmpty, let author = context.author, !author.isEmpty {
            updated.frontmatter.author = author
        }
        if (updated.frontmatter.sourceURL ?? "").isEmpty, let url = context.sourceURL {
            updated.frontmatter.sourceURL = url
        }

        if let existingIndex = updated.segments.firstIndex(where: {
            if case let .entry(item) = $0 { return item.id == entry.id }
            return false
        }) {
            updated.segments[existingIndex] = .entry(entry)
        } else {
            updated.segments.append(.entry(entry))
        }

        return updated
    }

    /// 非读书归档的无损 upsert：仅更新 `updatedAt` / 空 `book`，不写入 author / sourceURL。
    public func upsert(
        _ entry: QuickNoteEntry,
        into parsed: ParsedFile,
        archiveName: String,
        now: Date = Date()
    ) -> ParsedFile {
        var updated = parsed
        updated.frontmatter.updatedAt = now
        if updated.frontmatter.book.isEmpty {
            updated.frontmatter.book = archiveName
        }

        if let existingIndex = updated.segments.firstIndex(where: {
            if case let .entry(item) = $0 { return item.id == entry.id }
            return false
        }) {
            updated.segments[existingIndex] = .entry(entry)
        } else {
            updated.segments.append(.entry(entry))
        }

        return updated
    }

    public func serialize(_ parsed: ParsedFile) -> String {
        var parts: [String] = []
        parts.append(renderFrontmatter(parsed.frontmatter, extraLines: parsed.extraFrontmatterLines))

        let renderedSegments: [String] = parsed.segments.compactMap { segment in
            switch segment {
            case let .entry(entry):
                return renderEntry(entry)
            case let .opaque(raw):
                let trimmed = raw.trimmingCharacters(in: .newlines)
                return trimmed.isEmpty ? nil : trimmed
            }
        }

        if !renderedSegments.isEmpty {
            parts.append(renderedSegments.joined(separator: "\n\n"))
        }

        return parts.joined(separator: "\n\n") + "\n"
    }

    // MARK: - Frontmatter

    private func parseFrontmatter(_ lines: [String], fallbackTitle: String) -> (frontmatter: BookFrontmatter, extraLines: [String]) {
        var book = fallbackTitle
        var author: String?
        var sourceURL: String?
        var createdAt = Date()
        var updatedAt = Date()
        var extraLines: [String] = []

        for line in lines {
            guard let colonIndex = line.firstIndex(of: ":") else {
                if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                    extraLines.append(line)
                }
                continue
            }
            let key = String(line[..<colonIndex]).trimmingCharacters(in: .whitespaces)
            let rawValue = String(line[line.index(after: colonIndex)...]).trimmingCharacters(in: .whitespaces)
            let value = unquoteYAML(rawValue)

            switch key {
            case "book":
                if !value.isEmpty { book = value }
            case "author":
                author = value.isEmpty ? nil : value
            case "source_url":
                sourceURL = value.isEmpty ? nil : value
            case "created_at":
                if let date = DateCoding.parseISO8601(value) { createdAt = date }
            case "updated_at":
                if let date = DateCoding.parseISO8601(value) { updatedAt = date }
            default:
                extraLines.append(line)
            }
        }

        return (
            BookFrontmatter(
                book: book,
                author: author,
                sourceURL: sourceURL,
                createdAt: createdAt,
                updatedAt: updatedAt
            ),
            extraLines
        )
    }

    private func renderFrontmatter(_ fm: BookFrontmatter, extraLines: [String]) -> String {
        var lines: [String] = ["---"]
        lines.append("book: \(quoteYAML(fm.book))")
        lines.append("author: \(quoteYAML(fm.author ?? ""))")
        lines.append("source_url: \(quoteYAML(fm.sourceURL ?? ""))")
        lines.append("created_at: \(DateCoding.formatISO8601(fm.createdAt))")
        lines.append("updated_at: \(DateCoding.formatISO8601(fm.updatedAt))")
        lines.append(contentsOf: extraLines)
        lines.append("---")
        return lines.joined(separator: "\n")
    }

    private func quoteYAML(_ value: String) -> String {
        if value.isEmpty { return "\"\"" }
        if value.contains(":") || value.contains("#") || value.contains("\"") || value.hasPrefix(" ") || value.hasSuffix(" ") {
            let escaped = value.replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }
        return value
    }

    private func unquoteYAML(_ raw: String) -> String {
        if raw.count >= 2 && ((raw.hasPrefix("\"") && raw.hasSuffix("\"")) || (raw.hasPrefix("'") && raw.hasSuffix("'"))) {
            let inner = String(raw.dropFirst().dropLast())
            return inner.replacingOccurrences(of: "\\\"", with: "\"")
        }
        return raw
    }

    // MARK: - Body Segments

    private func parseBodySegments(_ lines: [String]) -> [Segment] {
        var segments: [Segment] = []
        var opaqueBuffer: [String] = []
        var index = 0

        func flushOpaque() {
            let text = opaqueBuffer.joined(separator: "\n")
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                segments.append(.opaque(text))
            }
            opaqueBuffer.removeAll()
        }

        while index < lines.count {
            let line = lines[index]
            if line.hasPrefix("## "), let metaMatch = findEntryMetadata(startingAt: index + 1, in: lines) {
                flushOpaque()

                let headingText = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                let (createdAt, chapter) = parseHeading(headingText)

                var blockEnd = metaMatch.lineIndex + 1
                while blockEnd < lines.count {
                    let candidate = lines[blockEnd]
                    if candidate.hasPrefix("## ") || candidate.hasPrefix("# ") {
                        break
                    }
                    blockEnd += 1
                }

                let contentLines = Array(lines[(metaMatch.lineIndex + 1)..<blockEnd])
                let parsedContent = parseEntryContent(contentLines, baseStatus: metaMatch.status)

                let entry = QuickNoteEntry(
                    id: metaMatch.id,
                    createdAt: createdAt ?? Date(),
                    chapter: chapter,
                    quote: parsedContent.quote,
                    thought: parsedContent.thought,
                    status: parsedContent.status,
                    source: metaMatch.source
                )
                segments.append(.entry(entry))
                index = blockEnd
            } else {
                opaqueBuffer.append(line)
                index += 1
            }
        }

        flushOpaque()
        return segments
    }

    private struct MetadataMatch {
        let lineIndex: Int
        let id: String
        let status: NoteStatus
        let source: QuickNoteSource
    }

    private func findEntryMetadata(startingAt start: Int, in lines: [String]) -> MetadataMatch? {
        guard start < lines.count else { return nil }
        let searchLimit = min(lines.count - 1, start + 1)
        for idx in start...searchLimit {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if let parsed = parseMetadataComment(trimmed) {
                return MetadataMatch(
                    lineIndex: idx,
                    id: parsed.id,
                    status: parsed.status,
                    source: parsed.source
                )
            }
            return nil
        }
        return nil
    }

    private func parseMetadataComment(_ line: String) -> (id: String, status: NoteStatus, source: QuickNoteSource)? {
        let pattern = #"^<!--\s*(?:floatjot|readfloat):\s*id=([A-Za-z0-9\-_]+)(?:\s+status=([a-zA-Z]+))?(?:\s+source=([a-zA-Z]+)(?:\s+app=([^\s]+))?)?\s*-->$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let idRange = Range(match.range(at: 1), in: line) else {
            return nil
        }
        let id = String(line[idRange])
        var status: NoteStatus = .raw
        if let statusRange = Range(match.range(at: 2), in: line) {
            let statusStr = String(line[statusRange]).lowercased()
            status = NoteStatus(rawValue: statusStr) ?? .raw
        }

        // 无 `source=` 键的旧注释一律按读书条目解析（ADR-009）。
        var source: QuickNoteSource = .reading
        if let sourceRange = Range(match.range(at: 3), in: line) {
            let sourceRaw = String(line[sourceRange]).lowercased()
            switch sourceRaw {
            case "flash":
                source = .flash
            case "agent":
                var appName = ""
                if let appRange = Range(match.range(at: 4), in: line) {
                    let encoded = String(line[appRange])
                    appName = encoded.removingPercentEncoding ?? encoded
                }
                source = .agentConversation(appName: appName)
            default:
                source = .reading
            }
        }
        return (id, status, source)
    }

    private func parseHeading(_ heading: String) -> (Date?, String?) {
        let parts = heading.components(separatedBy: " · ")
        let dateStr = parts[0].trimmingCharacters(in: .whitespaces)
        let parsedDate = DateCoding.displayMinute.date(from: dateStr)
        let chapter: String?
        if parts.count >= 2 {
            let joined = parts.dropFirst().joined(separator: " · ").trimmingCharacters(in: .whitespaces)
            chapter = joined.isEmpty ? nil : joined
        } else {
            chapter = nil
        }
        return (parsedDate, chapter)
    }

    private func parseEntryContent(_ lines: [String], baseStatus: NoteStatus) -> (quote: String?, thought: String, status: NoteStatus) {
        var status = baseStatus
        var trimmedLines = lines

        while let first = trimmedLines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            trimmedLines.removeFirst()
        }
        while let last = trimmedLines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            trimmedLines.removeLast()
        }

        // 检查条目内是否手写 status: organized
        for line in trimmedLines {
            if line.range(of: #"(?i)\bstatus\s*:\s*organized\b"#, options: .regularExpression) != nil {
                status = .organized
                break
            }
        }

        var quoteLines: [String] = []
        var thoughtStartIndex = 0
        var readingQuote = false

        for (idx, line) in trimmedLines.enumerated() {
            if line.hasPrefix(">") {
                readingQuote = true
                var content = String(line.dropFirst())
                if content.hasPrefix(" ") {
                    content.removeFirst()
                }
                quoteLines.append(content)
                thoughtStartIndex = idx + 1
            } else if readingQuote && line.trimmingCharacters(in: .whitespaces).isEmpty {
                thoughtStartIndex = idx + 1
                break
            } else {
                thoughtStartIndex = idx
                break
            }
        }

        let quote: String? = quoteLines.isEmpty ? nil : quoteLines.joined(separator: "\n")
        let thoughtSlice = thoughtStartIndex < trimmedLines.count ? Array(trimmedLines[thoughtStartIndex...]) : []
        let thought = thoughtSlice
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return (quote, thought, status)
    }

    private func renderEntry(_ entry: QuickNoteEntry) -> String {
        var lines: [String] = []
        let timeStr = DateCoding.displayMinute.string(from: entry.createdAt)
        // 非读书条目的二级小标题不写章节（ADR-009）。
        if entry.source == .reading,
           let chapter = entry.chapter?.trimmingCharacters(in: .whitespacesAndNewlines),
           !chapter.isEmpty {
            lines.append("## \(timeStr) · \(chapter)")
        } else {
            lines.append("## \(timeStr)")
        }

        lines.append(renderMetadataComment(for: entry))

        let cleanQuote = entry.quote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanThought = entry.thought.trimmingCharacters(in: .whitespacesAndNewlines)

        if !cleanQuote.isEmpty {
            lines.append("")
            let quoted = cleanQuote
                .components(separatedBy: .newlines)
                .map { $0.isEmpty ? ">" : "> \($0)" }
            lines.append(contentsOf: quoted)
        }

        if !cleanThought.isEmpty {
            lines.append("")
            lines.append(cleanThought)
        }

        return lines.joined(separator: "\n")
    }

    private func renderMetadataComment(for entry: QuickNoteEntry) -> String {
        var parts = ["id=\(entry.id)", "status=\(entry.status.rawValue)"]
        switch entry.source {
        case .reading:
            // 读书条目保持与 v1 / v1.5 完全一致的注释，不追加 source 键。
            break
        case .flash:
            parts.append("source=flash")
        case .agentConversation(let appName):
            parts.append("source=agent")
            let trimmed = appName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                parts.append("app=\(Self.encodeAppName(trimmed))")
            }
        }
        return "<!-- floatjot: \(parts.joined(separator: " ")) -->"
    }

    /// 仅保留 RFC 3986 unreserved ASCII 字符，其余全部百分号编码，保证元数据注释内无空白与 `-->` 风险。
    private static let appNameAllowedCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private static func encodeAppName(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: appNameAllowedCharacters) ?? raw
    }
}
