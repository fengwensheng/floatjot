import Foundation

/// Prompt 白板引用标记：`@绝对路径#章节标题`（章节可缺省）。
public struct ReferenceMark: Equatable, Hashable, Sendable {
    public let filePath: String
    public let chapterTitle: String?

    public init(filePath: String, chapterTitle: String? = nil) {
        self.filePath = filePath
        if let chapterTitle {
            let trimmed = chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            self.chapterTitle = trimmed.isEmpty ? nil : trimmed
        } else {
            self.chapterTitle = nil
        }
    }

    /// 序列化为标准内联标记文本。
    public var formatted: String {
        if let chapterTitle, !chapterTitle.isEmpty {
            return "@\(filePath)#\(chapterTitle)"
        }
        return "@\(filePath)"
    }
}

/// Prompt 白板复制模式。
public enum PromptCopyMode: String, Codable, Equatable, CaseIterable, Sendable {
    /// 引用模式：保留 `@路径#章节` 原样，供能读本地文件的 Agent 使用。
    case reference
    /// 展开模式：把引用标记替换为对应章节原文，供不能读本地文件的网页版 AI 使用。
    case expand
}

/// Prompt 白板草稿（纯文本，含内联引用标记；附件引用存于 sidecar `draft-attachments.json`）。
public struct PromptBoardDraft: Equatable, Codable, Sendable {
    public var text: String
    public var attachments: [AttachmentReference]

    public init(text: String = "", attachments: [AttachmentReference] = []) {
        self.text = text
        self.attachments = attachments
    }

    public var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private enum CodingKeys: String, CodingKey {
        case text
        case attachments
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        self.attachments = try container.decodeIfPresent([AttachmentReference].self, forKey: .attachments) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(text, forKey: .text)
        try container.encode(attachments, forKey: .attachments)
    }
}
