import Foundation

/// 从当前前台阅读环境采集的只读元数据。
public struct ReadingContext: Equatable, Sendable {
    public var sourceApp: String
    public var bundleIdentifier: String?
    public var bookTitle: String
    public var chapter: String?
    public var author: String?
    public var sourceURL: String?
    public var isFallbackUnclassified: Bool

    public init(
        sourceApp: String,
        bundleIdentifier: String? = nil,
        bookTitle: String,
        chapter: String? = nil,
        author: String? = nil,
        sourceURL: String? = nil,
        isFallbackUnclassified: Bool = false
    ) {
        self.sourceApp = sourceApp
        self.bundleIdentifier = bundleIdentifier
        self.bookTitle = bookTitle
        self.chapter = chapter
        self.author = author
        self.sourceURL = sourceURL
        self.isFallbackUnclassified = isFallbackUnclassified
    }

    public static func unclassified(
        sourceApp: String = "",
        bundleIdentifier: String? = nil,
        sourceURL: String? = nil
    ) -> ReadingContext {
        ReadingContext(
            sourceApp: sourceApp,
            bundleIdentifier: bundleIdentifier,
            bookTitle: "未归类",
            chapter: nil,
            sourceURL: sourceURL,
            isFallbackUnclassified: true
        )
    }
}

/// 速记条目整理状态。
public enum NoteStatus: String, Codable, Equatable, Sendable {
    case raw
    case organized
}

/// 单次阅读速记条目。
public struct QuickNoteEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public var createdAt: Date
    public var chapter: String?
    public var quote: String?
    public var thought: String
    public var status: NoteStatus

    public init(
        id: String = QuickNoteEntry.makeID(),
        createdAt: Date = Date(),
        chapter: String? = nil,
        quote: String? = nil,
        thought: String = "",
        status: NoteStatus = .raw
    ) {
        self.id = id
        self.createdAt = createdAt
        self.chapter = chapter
        self.quote = quote
        self.thought = thought
        self.status = status
    }

    public var isEmpty: Bool {
        let q = (quote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let t = thought.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty && t.isEmpty
    }

    /// 生成 `yyyyMMdd-HHmmss-<4位hex>` 唯一条目 ID。
    public static func makeID(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let prefix = formatter.string(from: date)
        let randomHex = String(format: "%04x", UInt16.random(in: 0...UInt16.max))
        return "\(prefix)-\(randomHex)"
    }
}

/// 单书 Markdown 头部 YAML Frontmatter 元数据。
public struct BookFrontmatter: Equatable, Sendable {
    public var book: String
    public var author: String?
    public var sourceURL: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        book: String,
        author: String? = nil,
        sourceURL: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.book = book
        self.author = author
        self.sourceURL = sourceURL
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// 单书完整归档文档模型。
public struct BookNoteDocument: Equatable, Sendable {
    public var frontmatter: BookFrontmatter
    public var entries: [QuickNoteEntry]
    public var fileURL: URL

    public init(
        frontmatter: BookFrontmatter,
        entries: [QuickNoteEntry],
        fileURL: URL
    ) {
        self.frontmatter = frontmatter
        self.entries = entries
        self.fileURL = fileURL
    }
}

/// 复制给 AI 的组装模式。
public enum CopyMode: Equatable, Sendable {
    case allUnorganized
    case currentEntryOnly
}
