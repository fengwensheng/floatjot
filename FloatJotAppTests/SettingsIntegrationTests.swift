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
