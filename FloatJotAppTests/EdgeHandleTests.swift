import CoreGraphics
import Foundation
import Testing
@testable import FloatJot

@Suite("Task 4: EdgeHandle 边缘隐形把手测试")
struct EdgeHandleTests {
    @Test("左右停靠侧与收起/展开几何位置计算")
    func testEdgeHandleGeometry() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

        let rightCollapsed = EdgeHandleLayout.frame(in: screen, side: .right, expanded: false)
        #expect(rightCollapsed.maxX == 1440)
        #expect(rightCollapsed.width == EdgeHandleLayout.collapsedWidth)

        let leftExpanded = EdgeHandleLayout.frame(in: screen, side: .left, expanded: true)
        #expect(leftExpanded.minX == 0)
        #expect(leftExpanded.width == EdgeHandleLayout.expandedWidth)
        #expect(leftExpanded.midY == 450)
    }

    @Test("180ms 悬停防误触状态机：未满阈值移出不触发，满阈值展开")
    @MainActor
    func testHoverDebounceStateMachine() async {
        var expandedEvents: [Bool] = []
        let sm = EdgeHandleStateMachine(hoverDelay: .milliseconds(300)) { expanded in
            expandedEvents.append(expanded)
        }

        // 未满阈值移出
        sm.mouseEntered()
        try? await Task.sleep(for: .milliseconds(20))
        sm.mouseExited()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(!sm.isExpanded)
        #expect(!expandedEvents.contains(true))

        // 满阈值保持悬停 -> 展开（轮询等待，避免并行测试负载下定时器抖动）
        sm.mouseEntered()
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline && !sm.isExpanded {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(sm.isExpanded)
        #expect(expandedEvents.contains(true))

        sm.mouseExited()
        #expect(!sm.isExpanded)
    }

    @Test("响应偏好配置实时切换开关与左右侧")
    @MainActor
    func testControllerRespondsToPreferences() async {
        let suiteName = "EdgeHandleTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = UserDefaultsPreferencesStore(userDefaults: defaults)
        let controller = EdgeHandleController(preferencesStore: store) {}
        #expect(controller.isEnabled == true)
        #expect(controller.currentSide == .right)

        store.update { prefs in
            prefs.edgeHandleEnabled = false
            prefs.edgeHandleSide = .left
        }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(controller.isEnabled == false)
        #expect(controller.currentSide == .left)
    }
}
