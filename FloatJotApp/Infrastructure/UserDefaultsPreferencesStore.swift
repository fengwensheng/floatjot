import CoreGraphics
import Foundation
import NoteCore

public enum EdgeSide: String, Codable, CaseIterable, Equatable, Sendable {
    case left
    case right

    public var displayName: String {
        switch self {
        case .left: "屏幕左侧"
        case .right: "屏幕右侧"
        }
    }
}

public struct AppPreferences: Codable, Equatable, Sendable {
    public var notesDirectoryPath: String
    public var edgeHandleEnabled: Bool
    public var edgeHandleSide: EdgeSide
    public var promptTemplate: String
    public var panelFrame: CGRect?
    public var promptBoardCopyMode: PromptCopyMode
    public var promptBoardTemplate: String
    /// 上次上下文模式（跟随前台应用 / 闪念），默认跟随前台应用（REQ-201 / REQ-208）。
    public var contextMode: ContextMode
    /// Agent 对话会话主题草稿，默认空串（空串时由界面回退为来源应用名，REQ-208）。
    public var agentTopicDraft: String

    public init(
        notesDirectoryPath: String = AppPreferences.defaultNotesDirectoryPath(),
        edgeHandleEnabled: Bool = true,
        edgeHandleSide: EdgeSide = .right,
        promptTemplate: String = PromptAssembler.defaultTemplate,
        panelFrame: CGRect? = nil,
        promptBoardCopyMode: PromptCopyMode = .reference,
        promptBoardTemplate: String = "",
        contextMode: ContextMode = .followFrontmost,
        agentTopicDraft: String = ""
    ) {
        self.notesDirectoryPath = notesDirectoryPath
        self.edgeHandleEnabled = edgeHandleEnabled
        self.edgeHandleSide = edgeHandleSide
        self.promptTemplate = promptTemplate
        self.panelFrame = panelFrame
        self.promptBoardCopyMode = promptBoardCopyMode
        self.promptBoardTemplate = promptBoardTemplate
        self.contextMode = contextMode
        self.agentTopicDraft = agentTopicDraft
    }

    private enum CodingKeys: String, CodingKey {
        case notesDirectoryPath
        case edgeHandleEnabled
        case edgeHandleSide
        case promptTemplate
        case panelFrame
        case promptBoardCopyMode
        case promptBoardTemplate
        case contextMode
        case agentTopicDraft
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.notesDirectoryPath = try container.decodeIfPresent(String.self, forKey: .notesDirectoryPath)
            ?? AppPreferences.defaultNotesDirectoryPath()
        self.edgeHandleEnabled = try container.decodeIfPresent(Bool.self, forKey: .edgeHandleEnabled) ?? true
        self.edgeHandleSide = try container.decodeIfPresent(EdgeSide.self, forKey: .edgeHandleSide) ?? .right
        self.promptTemplate = try container.decodeIfPresent(String.self, forKey: .promptTemplate)
            ?? PromptAssembler.defaultTemplate
        self.panelFrame = try container.decodeIfPresent(CGRect.self, forKey: .panelFrame)
        self.promptBoardCopyMode = try container.decodeIfPresent(PromptCopyMode.self, forKey: .promptBoardCopyMode)
            ?? .reference
        self.promptBoardTemplate = try container.decodeIfPresent(String.self, forKey: .promptBoardTemplate) ?? ""
        self.contextMode = try container.decodeIfPresent(ContextMode.self, forKey: .contextMode)
            ?? .followFrontmost
        self.agentTopicDraft = try container.decodeIfPresent(String.self, forKey: .agentTopicDraft) ?? ""
    }

    public static func defaultNotesDirectoryPath() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let iCloudNotes = home
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/notes", isDirectory: true)
        if FileManager.default.fileExists(atPath: iCloudNotes.path) {
            return iCloudNotes.appendingPathComponent("ReadingNotes", isDirectory: true).path
        }
        return home.appendingPathComponent("Documents/FloatJotNotes", isDirectory: true).path
    }

    public var notesDirectoryURL: URL {
        URL(fileURLWithPath: notesDirectoryPath, isDirectory: true)
    }
}

public protocol PreferencesStoring: AnyObject, Sendable {
    var current: AppPreferences { get }
    func update(_ transform: (inout AppPreferences) -> Void)
    func observeChanges(_ handler: @escaping @Sendable (AppPreferences) -> Void) -> UUID
    func removeObserver(_ id: UUID)
}

/// 基于 UserDefaults 的偏好持久化，支持测试注入独立 suite。
public final class UserDefaultsPreferencesStore: PreferencesStoring, @unchecked Sendable {
    private static let storageKey = "FloatJot.AppPreferences.v1"

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var cached: AppPreferences
    private var observers: [UUID: @Sendable (AppPreferences) -> Void] = [:]

    public init(userDefaults: UserDefaults = .standard) {
        self.defaults = userDefaults
        if let data = userDefaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(AppPreferences.self, from: data) {
            self.cached = decoded
        } else {
            self.cached = AppPreferences()
        }
    }

    public var current: AppPreferences {
        lock.lock()
        defer { lock.unlock() }
        return cached
    }

    public func update(_ transform: (inout AppPreferences) -> Void) {
        let updated: AppPreferences
        let currentObservers: [@Sendable (AppPreferences) -> Void]

        lock.lock()
        var copy = cached
        transform(&copy)
        cached = copy
        updated = copy
        if let encoded = try? JSONEncoder().encode(copy) {
            defaults.set(encoded, forKey: Self.storageKey)
        }
        currentObservers = Array(observers.values)
        lock.unlock()

        for observer in currentObservers {
            observer(updated)
        }
    }

    public func observeChanges(_ handler: @escaping @Sendable (AppPreferences) -> Void) -> UUID {
        let id = UUID()
        lock.lock()
        observers[id] = handler
        lock.unlock()
        return id
    }

    public func removeObserver(_ id: UUID) {
        lock.lock()
        observers.removeValue(forKey: id)
        lock.unlock()
    }
}
