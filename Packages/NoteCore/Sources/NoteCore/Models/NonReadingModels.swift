import Foundation

/// 非读书条目归档落点（ADR-009）。
/// - `flash`：写入笔记目录下的 `闪念.md`（单文件累积）
/// - `agentConversation`：按会话主题写入 `<FilenameSanitizer(topic)>.md`
public enum NonReadingArchiveTarget: Equatable, Sendable {
    case flash
    case agentConversation(topic: String)

    /// 闪念归档文件的固定归档名（同时用作 frontmatter 的 `book` 值）。
    public static let flashArchiveName = "闪念"

    /// 历史兜底文件名，本期只读兼容、永不写入。
    public static let legacyFallbackFileName = "未归类"

    /// 会话主题为空或清洗后非法时的兜底归档名。
    public static let agentFallbackArchiveName = "Agent 对话"

    /// 归档名（未经文件名清洗），写入 frontmatter 的 `book` 键。
    public var archiveName: String {
        switch self {
        case .flash:
            return Self.flashArchiveName
        case .agentConversation(let topic):
            let trimmed = topic.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? Self.agentFallbackArchiveName : trimmed
        }
    }

    /// 清洗后的安全文件名（不含 `.md`），并禁止落到历史 `未归类.md`。
    public var sanitizedFileName: String {
        let candidate = FilenameSanitizer.sanitize(archiveName)
        if candidate.isEmpty || candidate == Self.legacyFallbackFileName {
            return Self.agentFallbackArchiveName
        }
        return candidate
    }
}

/// 非读书归档文档包装：归档落点 + 解析后的文档内容。
public struct NonReadingArchiveDocument: Equatable, Sendable {
    public var target: NonReadingArchiveTarget
    public var document: BookNoteDocument

    public init(target: NonReadingArchiveTarget, document: BookNoteDocument) {
        self.target = target
        self.document = document
    }

    public var frontmatter: BookFrontmatter { document.frontmatter }
    public var entries: [QuickNoteEntry] { document.entries }
    public var fileURL: URL { document.fileURL }

    /// 未整理（`status == .raw`）条目，供复制交付使用。
    public var unorganizedEntries: [QuickNoteEntry] {
        document.entries.filter { $0.status == .raw }
    }
}
