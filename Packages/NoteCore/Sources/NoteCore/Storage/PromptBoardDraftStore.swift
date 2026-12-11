import Foundation

/// Prompt 白板草稿持久化协议（默认存于 `Application Support/FloatJot/PromptBoard/draft.txt`）。
public protocol PromptBoardDraftStoring: Sendable {
    var storageURL: URL { get }
    func load() -> PromptBoardDraft
    func save(_ draft: PromptBoardDraft) throws
    func reset() throws
}

/// 基于本地文件的白板草稿原子存储实现（零 UI/系统依赖）。
public struct FilePromptBoardDraftStore: PromptBoardDraftStoring, Sendable {
    public let storageURL: URL

    public init(storageURL: URL = FilePromptBoardDraftStore.defaultStorageURL()) {
        self.storageURL = storageURL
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
        guard FileManager.default.fileExists(atPath: storageURL.path),
              let content = try? String(contentsOf: storageURL, encoding: .utf8) else {
            return PromptBoardDraft(text: "")
        }
        return PromptBoardDraft(text: content)
    }

    public func save(_ draft: PromptBoardDraft) throws {
        let parentDir = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        try draft.text.write(to: storageURL, atomically: true, encoding: .utf8)
    }

    public func reset() throws {
        if FileManager.default.fileExists(atPath: storageURL.path) {
            try FileManager.default.removeItem(at: storageURL)
        }
    }
}
