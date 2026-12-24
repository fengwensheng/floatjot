import Foundation

public protocol PromptAssembling: Sendable {
    func assemble(
        document: BookNoteDocument,
        mode: CopyMode,
        currentEntryID: String?,
        template: String
    ) -> String

    /// 新增可选 `baseDirectory`：非空时把 `notes` 块中的 `assets/<合规文件名>` 相对引用改写为该目录的绝对路径。
    func assemble(
        document: BookNoteDocument,
        mode: CopyMode,
        currentEntryID: String?,
        template: String,
        baseDirectory: URL?
    ) -> String
}

public extension PromptAssembling {
    /// 默认兼容实现：未覆盖 5 参版本的旧实现忽略 `baseDirectory`，保证既有 mock / 实现无需改动即可编译。
    func assemble(
        document: BookNoteDocument,
        mode: CopyMode,
        currentEntryID: String?,
        template: String,
        baseDirectory: URL?
    ) -> String {
        assemble(document: document, mode: mode, currentEntryID: currentEntryID, template: template)
    }
}

/// 拼装交给 AI 的提示词文本。
public struct PromptAssembler: PromptAssembling, Sendable {
    public static let defaultTemplate: String = """
    我正在阅读《{{book}}》，以下是我在阅读过程中记录的即时速记。
    其中 `>` 引用块为书上原文，普通段落为我的个人即时想法。
    请你帮我：
    1. 提炼核心观点，区分「书上原话」与「我的想法」；
    2. 梳理想法之间的关联，指出可以深挖或值得质疑之处；
    3. 提出 2–3 个延伸思考问题（请勿篡改原始摘录）。

    来源：{{source_url}}

    ---
    {{notes}}
    """

    public init() {}

    public func assemble(
        document: BookNoteDocument,
        mode: CopyMode,
        currentEntryID: String?,
        template: String
    ) -> String {
        assemble(
            document: document,
            mode: mode,
            currentEntryID: currentEntryID,
            template: template,
            baseDirectory: nil
        )
    }

    public func assemble(
        document: BookNoteDocument,
        mode: CopyMode,
        currentEntryID: String?,
        template: String,
        baseDirectory: URL?
    ) -> String {
        let selectedEntries: [QuickNoteEntry]
        switch mode {
        case .allUnorganized:
            selectedEntries = document.entries.filter { $0.status == .raw }
        case .currentEntryOnly:
            if let currentEntryID {
                selectedEntries = document.entries.filter { $0.id == currentEntryID }
            } else {
                selectedEntries = []
            }
        }

        var notesBlock = renderEntries(selectedEntries)
        if let baseDirectory {
            notesBlock = MarkdownImageSyntax.rewritingRelativeAssetPaths(
                in: notesBlock,
                baseDirectory: baseDirectory
            )
        }
        let activeTemplate = template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? Self.defaultTemplate
            : template

        let author = document.frontmatter.author ?? ""
        let sourceURL = document.frontmatter.sourceURL ?? "（无）"

        return activeTemplate
            .replacingOccurrences(of: "{{book}}", with: document.frontmatter.book)
            .replacingOccurrences(of: "{{author}}", with: author)
            .replacingOccurrences(of: "{{source_url}}", with: sourceURL)
            .replacingOccurrences(of: "{{notes}}", with: notesBlock)
    }

    private func renderEntries(_ entries: [QuickNoteEntry]) -> String {
        guard !entries.isEmpty else {
            return "（暂无未整理速记）"
        }

        return entries.map { entry in
            var lines: [String] = []
            let timeStr = DateCoding.displayMinute.string(from: entry.createdAt)
            if let chapter = entry.chapter, !chapter.isEmpty {
                lines.append("### \(timeStr) · \(chapter)")
            } else {
                lines.append("### \(timeStr)")
            }

            if let quote = entry.quote?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty {
                let quotedLines = quote
                    .components(separatedBy: .newlines)
                    .map { $0.isEmpty ? ">" : "> \($0)" }
                lines.append(contentsOf: quotedLines)
            }

            let thought = entry.thought.trimmingCharacters(in: .whitespacesAndNewlines)
            if !thought.isEmpty {
                if lines.count > 1 {
                    lines.append("")
                }
                lines.append(thought)
            }

            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}
