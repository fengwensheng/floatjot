import AppKit
import Foundation
import SwiftUI
import Testing
@testable import FloatJot

@Suite("Task 2: FloatingPanel 与基础设施测试")
struct FloatingShellTests {
    @Test("FloatingPanel 全屏与非激活配置断言及空输入 Esc 事件收起")
    @MainActor
    func testFloatingPanelConfiguration() {
        let panel = FloatingPanel(contentRect: NSRect(x: 100, y: 100, width: 420, height: 380))
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(panel.level == .floating)
        #expect(panel.canBecomeKey)
        #expect(!panel.canBecomeMain)
        #expect(!panel.hidesOnDeactivate)

        var escapeCount = 0
        panel.onEscapePressed = { escapeCount += 1 }
        panel.cancelOperation(nil)
        #expect(escapeCount == 1)

        if let escEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: panel.windowNumber,
            context: nil,
            characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false,
            keyCode: 53
        ) {
            let handled = panel.performKeyEquivalent(with: escEvent)
            #expect(handled)
            #expect(escapeCount == 2)
        }
    }

    @Test("FloatingPanelLayout 左右停靠与切换停靠侧时面板自动跟随移动")
    @MainActor
    func testPanelDockingFollowsEdgeSide() async {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let leftFrame = FloatingPanelLayout.dockedFrame(size: CGSize(width: 440, height: 420), in: screen, side: .left)
        let rightFrame = FloatingPanelLayout.dockedFrame(size: CGSize(width: 440, height: 420), in: screen, side: .right)
        #expect(leftFrame.minX < 100)
        #expect(rightFrame.maxX > 1300)

        let suiteName = "PanelDockTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = UserDefaultsPreferencesStore(userDefaults: defaults)
        let controller = FloatingPanelController(preferencesStore: store, rootView: EmptyView())
        let initialX = controller.panel.frame.minX

        store.update { $0.edgeHandleSide = .left }
        try? await Task.sleep(for: .milliseconds(40))
        #expect(controller.panel.frame.minX < initialX)
    }

    @Test("UserDefaultsPreferencesStore 读写与默认值持久化")
    func testPreferencesStorePersistence() {
        let suiteName = "FloatJotTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = UserDefaultsPreferencesStore(userDefaults: defaults)
        #expect(store.current.edgeHandleEnabled == true)
        #expect(store.current.edgeHandleSide == .right)

        store.update { prefs in
            prefs.notesDirectoryPath = "/tmp/custom-notes"
            prefs.edgeHandleEnabled = false
            prefs.edgeHandleSide = .left
            prefs.promptTemplate = "自定义 {{book}}"
        }

        let reloaded = UserDefaultsPreferencesStore(userDefaults: defaults)
        #expect(reloaded.current.notesDirectoryPath == "/tmp/custom-notes")
        #expect(reloaded.current.edgeHandleEnabled == false)
        #expect(reloaded.current.edgeHandleSide == .left)
        #expect(reloaded.current.promptTemplate == "自定义 {{book}}")
    }

    @Test("SystemClipboardAdapter 纯文本写入（命名剪贴板隔离）")
    func testClipboardAdapterIsolation() {
        let pbName = NSPasteboard.Name("FloatJotTestPB.\(UUID().uuidString)")
        let pb = NSPasteboard(name: pbName)
        defer { pb.releaseGlobally() }

        let adapter = SystemClipboardAdapter { NSPasteboard(name: pbName) }
        adapter.writePlainText("测试 Prompt 内容")
        #expect(pb.string(forType: .string) == "测试 Prompt 内容")
    }
}
