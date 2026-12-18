import Foundation
import NoteCore
import Testing
@testable import FloatJot

@Suite("Task 6: 设置持久化与 EdgeHandle 实时联动测试")
struct SettingsIntegrationTests {
    @Test("修改偏好设置后实时同步 EdgeHandleController，并在重建 Store 后完整保留")
    @MainActor
    func testSettingsSyncAndPersistence() async {
        let suiteName = "SettingsIntegrationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = UserDefaultsPreferencesStore(userDefaults: defaults)
        let edgeController = EdgeHandleController(preferencesStore: store) {}

        #expect(edgeController.isEnabled == true)
        #expect(edgeController.currentSide == .right)

        store.update { prefs in
            prefs.notesDirectoryPath = "/tmp/floatjot-verify/notes"
            prefs.edgeHandleEnabled = false
            prefs.edgeHandleSide = .left
            prefs.promptTemplate = "新模板: {{book}} -> {{notes}}"
        }

        try? await Task.sleep(for: .milliseconds(25))
        #expect(edgeController.isEnabled == false)
        #expect(edgeController.currentSide == .left)

        // 模拟重启 App：重新构造 UserDefaultsPreferencesStore
        let restartedStore = UserDefaultsPreferencesStore(userDefaults: defaults)
        #expect(restartedStore.current.notesDirectoryPath == "/tmp/floatjot-verify/notes")
        #expect(restartedStore.current.edgeHandleEnabled == false)
        #expect(restartedStore.current.edgeHandleSide == .left)
        #expect(restartedStore.current.promptTemplate == "新模板: {{book}} -> {{notes}}")

        // 恢复默认模板
        restartedStore.update { $0.promptTemplate = PromptAssembler.defaultTemplate }
        #expect(restartedStore.current.promptTemplate == PromptAssembler.defaultTemplate)
    }
}

@Suite("Task 3 (003): 偏好新增字段与旧数据兼容测试")
struct NonReadingPreferencesTests {
    /// 旧持久化键（UserDefaultsPreferencesStore.storageKey）。
    private static let legacyStorageKey = "FloatJot.AppPreferences.v1"

    /// 构造一份「旧版偏好 JSON」：已包含 v1 / v1.5 全部旧字段，但不包含 contextMode / agentTopicDraft。
    private func makeLegacyPayload() -> Data {
        let legacy = AppPreferences(
            notesDirectoryPath: "/tmp/floatjot-legacy-notes",
            edgeHandleEnabled: false,
            edgeHandleSide: .left,
            promptTemplate: "旧模板 {{notes}}",
            panelFrame: nil,
            promptBoardCopyMode: .reference,
            promptBoardTemplate: "旧白板模板"
        )
        let encoded = try! JSONEncoder().encode(legacy)
        var object = try! JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        object.removeValue(forKey: "contextMode")
        object.removeValue(forKey: "agentTopicDraft")
        return try! JSONSerialization.data(withJSONObject: object)
    }

    @Test("旧偏好 JSON（无新字段）解码成功并落到 followFrontmost / 空串默认值")
    func testLegacyPreferencesDecodeFallback() throws {
        let suiteName = "NonReadingPrefsLegacy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // 1）直接解码旧 JSON：无新字段时不报错。
        let legacyData = makeLegacyPayload()
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: legacyData)
        #expect(decoded.contextMode == .followFrontmost)
        #expect(decoded.agentTopicDraft == "")
        // 既有键语义不变。
        #expect(decoded.notesDirectoryPath == "/tmp/floatjot-legacy-notes")
        #expect(decoded.edgeHandleEnabled == false)
        #expect(decoded.edgeHandleSide == .left)
        #expect(decoded.promptTemplate == "旧模板 {{notes}}")
        #expect(decoded.promptBoardCopyMode == .reference)
        #expect(decoded.promptBoardTemplate == "旧白板模板")

        // 2）模拟从旧版 App 升级：UserDefaults 里存着旧 JSON。
        defaults.set(legacyData, forKey: Self.legacyStorageKey)
        let store = UserDefaultsPreferencesStore(userDefaults: defaults)
        #expect(store.current.contextMode == .followFrontmost)
        #expect(store.current.agentTopicDraft == "")
        #expect(store.current.notesDirectoryPath == "/tmp/floatjot-legacy-notes")
        #expect(store.current.edgeHandleSide == .left)
    }

    @Test("新字段 contextMode / agentTopicDraft 写入后可读回，既有键不受影响")
    func testNewPreferenceFieldsRoundTrip() {
        let suiteName = "NonReadingPrefsRoundTrip.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = UserDefaultsPreferencesStore(userDefaults: defaults)
        #expect(store.current.contextMode == .followFrontmost)
        #expect(store.current.agentTopicDraft == "")

        store.update { prefs in
            prefs.notesDirectoryPath = "/tmp/floatjot-roundtrip-notes"
            prefs.contextMode = .flash
            prefs.agentTopicDraft = "Claude Code 重构讨论"
        }

        let reloaded = UserDefaultsPreferencesStore(userDefaults: defaults)
        #expect(reloaded.current.contextMode == .flash)
        #expect(reloaded.current.agentTopicDraft == "Claude Code 重构讨论")
        #expect(reloaded.current.notesDirectoryPath == "/tmp/floatjot-roundtrip-notes")

        // 切回跟随应用后同样能读回（AC-201 状态记忆）。
        reloaded.update { $0.contextMode = .followFrontmost }
        let again = UserDefaultsPreferencesStore(userDefaults: defaults)
        #expect(again.current.contextMode == .followFrontmost)
        #expect(again.current.agentTopicDraft == "Claude Code 重构讨论")
    }

    @Test("模式与主题草稿只写 UserDefaults，不落入用户 Markdown 笔记库（REQ-208）")
    func testPreferencesNeverTouchNotesDirectory() throws {
        let suiteName = "NonReadingPrefsIsolation.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let notesDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("floatjot-prefs-notes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: notesDir) }

        let store = UserDefaultsPreferencesStore(userDefaults: defaults)
        store.update { prefs in
            prefs.notesDirectoryPath = notesDir.path
            prefs.contextMode = .flash
            prefs.agentTopicDraft = "闪念主题草稿"
        }

        // 笔记目录不应因偏好写入而产生任何文件（尤其不得出现 .md）。
        let contents = try FileManager.default.contentsOfDirectory(atPath: notesDir.path)
        #expect(contents.isEmpty)

        // 偏好确实落在 UserDefaults 中（不在任何 .md 笔记里）。
        let data = try #require(defaults.data(forKey: Self.legacyStorageKey))
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains("\"contextMode\""))
        #expect(json.contains("\"flash\""))
        #expect(json.contains("\"agentTopicDraft\""))
    }

    @Test("组合根组件满足注入协议（NonReadingNoteStoring / NonReadingPromptAssembling / ForegroundContextResolving）")
    func testCompositionRootConformances() {
        let store: any NonReadingNoteStoring = NonReadingNoteRepository()
        let assembler: any NonReadingPromptAssembling = NonReadingPromptAssembler()
        let resolver: any ForegroundContextResolving = ContextCaptureService()
        _ = store
        _ = assembler
        _ = resolver
    }
}
