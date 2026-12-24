import Foundation

/// 非读书条目一键复制文本组装协议（REQ-207 / AC-205）。
public protocol NonReadingPromptAssembling: Sendable {
    func assemble(
        entries: [QuickNoteEntry],
        mode: CopyMode,
        currentEntryID: String?,
        template: String
    ) -> String

    /// 新增可选 `baseDirectory`：非空时把 `notes` 块中的 `assets/<合规文件名>` 相对引用改写为该目录的绝对路径。
    func assemble(
        entries: [QuickNoteEntry],
        mode: CopyMode,
        currentEntryID: String?,
        template: String,
        baseDirectory: URL?
    ) -> String
}

public extension NonReadingPromptAssembling {
    /// 默认兼容实现：未覆盖 5 参版本的旧实现忽略 `baseDirectory`，保证既有 mock / 实现无需改动即可编译。
    func assemble(
        entries: [QuickNoteEntry],
        mode: CopyMode,
        currentEntryID: String?,
        template: String,
        baseDirectory: URL?
    ) -> String {
        assemble(entries: entries, mode: mode, currentEntryID: currentEntryID, template: template)
    }
}

/// 产出「来源 + 时间 + 正文」的纯 Markdown 复制文本，让 AI 一眼区分条目来源与个人想法。
public struct NonReadingPromptAssembler: NonReadingPromptAssembling, Sendable {
    public static let defaultTemplate: String = """
    以下是我在非阅读场景下记录的即时想法，来源可能为「闪念」或「Agent 对话 · 应用名」。
    每条已标注来源与时间，普通段落均为我的个人即时想法（无书上原文引用）。
    请你帮我：
    1. 梳理想法之间的关联，指出可以深挖或值得质疑之处；
    2. 提出 2–3 个延伸思考问题（请勿篡改原始内容）。

    ---
    {{notes}}
    """

    public static let emptyPlaceholder = "（暂无未整理速记）"

    public init() {}

    public func assemble(
        entries: [QuickNoteEntry],
        mode: CopyMode,
        currentEntryID: String?,
        template: String
    ) -> String {
        assemble(
            entries: entries,
            mode: mode,
            currentEntryID: currentEntryID,
            template: template,
            baseDirectory: nil
        )
    }

    public func assemble(
        entries: [QuickNoteEntry],
        mode: CopyMode,
        currentEntryID: String?,
        template: String,
        baseDirectory: URL?
    ) -> String {
        let selectedEntries: [QuickNoteEntry]
        switch mode {
        case .allUnorganized:
            selectedEntries = entries.filter { $0.status == .raw }
        case .currentEntryOnly:
            if let currentEntryID {
                selectedEntries = entries.filter { $0.id == currentEntryID }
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

        return activeTemplate.replacingOccurrences(of: "{{notes}}", with: notesBlock)
    }

    private func renderEntries(_ entries: [QuickNoteEntry]) -> String {
        guard !entries.isEmpty else {
            return Self.emptyPlaceholder
        }

        return entries.map { entry in
            var lines: [String] = []
            let sourceLabel = entry.source.displayName
            let timeStr = DateCoding.displayMinute.string(from: entry.createdAt)

            lines.append("### \(timeStr) · \(sourceLabel)")
            lines.append("")
            lines.append("- 来源：\(sourceLabel)")
            lines.append("- 时间：\(timeStr)")

            let quote = entry.quote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !quote.isEmpty {
                let quoted = quote
                    .components(separatedBy: .newlines)
                    .map { $0.isEmpty ? ">" : "> \($0)" }
                lines.append(contentsOf: quoted)
            }

            let thought = entry.thought.trimmingCharacters(in: .whitespacesAndNewlines)
            if !thought.isEmpty {
                lines.append("")
                lines.append(thought)
            }

            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}
