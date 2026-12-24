import Foundation

/// Prompt 白板草稿持久化协议（默认存于 `Application Support/FloatJot/PromptBoard/draft.txt`）。
public protocol PromptBoardDraftStoring: Sendable {
    var storageURL: URL { get }
    func load() -> PromptBoardDraft
    func save(_ draft: PromptBoardDraft) throws
    func reset() throws
}

/// 基于本地文件的白板草稿原子存储实现（零 UI/系统依赖）。
///
/// - `draft.txt` 保持纯文本格式不变（只存 `text`）；
/// - 附件列表存于同目录 sidecar `draft-attachments.json`（JSON 数组，原子写）；
/// - sidecar 缺失 / 损坏 / 字段非法 → 视为空附件列表，`draft.txt` 文本照常读取。
public struct FilePromptBoardDraftStore: PromptBoardDraftStoring, Sendable {
    public let storageURL: URL

    public init(storageURL: URL = FilePromptBoardDraftStore.defaultStorageURL()) {
        self.storageURL = storageURL
    }

    /// 同目录附件 sidecar 路径（`draft-attachments.json`）。
    public var sidecarURL: URL {
        storageURL
            .deletingLastPathComponent()
            .appendingPathComponent("draft-attachments.json", isDirectory: false)
    }

    public static func defaultStorageURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("FloatJot", isDirectory: true)
            .appendingPathComponent("PromptBoard", isDirectory: true)
            .appendingPathComponent("draft.txt", isDirectory: false)
    }

    public func load() -> PromptBoardDraft {
        var text = ""
        if FileManager.default.fileExists(atPath: storageURL.path),
           let content = try? String(contentsOf: storageURL, encoding: .utf8) {
            text = content
        }
        return PromptBoardDraft(text: text, attachments: loadAttachments())
    }

    public func save(_ draft: PromptBoardDraft) throws {
        let parentDir = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        try draft.text.write(to: storageURL, atomically: true, encoding: .utf8)

        if draft.attachments.isEmpty {
            if FileManager.default.fileExists(atPath: sidecarURL.path) {
                try FileManager.default.removeItem(at: sidecarURL)
            }
            return
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(draft.attachments)
        try data.write(to: sidecarURL, options: .atomic)
    }

    public func reset() throws {
        for url in [storageURL, sidecarURL] where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Private Helpers

    private func loadAttachments() -> [AttachmentReference] {
        guard FileManager.default.fileExists(atPath: sidecarURL.path),
              let data = try? Data(contentsOf: sidecarURL),
              let decoded = try? JSONDecoder().decode([AttachmentReference].self, from: data) else {
            return []
        }
        guard decoded.allSatisfy(isValidAttachment) else {
            return []
        }
        return decoded
    }

    private func isValidAttachment(_ reference: AttachmentReference) -> Bool {
        guard !reference.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        guard let format = AttachmentFileNamePolicy.format(forValidFileName: reference.fileName),
              format == reference.format else {
            return false
        }
        if let pixelWidth = reference.pixelWidth, pixelWidth <= 0 { return false }
        if let pixelHeight = reference.pixelHeight, pixelHeight <= 0 { return false }
        return true
    }
}
