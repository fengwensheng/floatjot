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

    public init(
        notesDirectoryPath: String = AppPreferences.defaultNotesDirectoryPath(),
        edgeHandleEnabled: Bool = true,
        edgeHandleSide: EdgeSide = .right,
        promptTemplate: String = PromptAssembler.defaultTemplate,
        panelFrame: CGRect? = nil
    ) {
        self.notesDirectoryPath = notesDirectoryPath
        self.edgeHandleEnabled = edgeHandleEnabled
        self.edgeHandleSide = edgeHandleSide
        self.promptTemplate = promptTemplate
        self.panelFrame = panelFrame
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
