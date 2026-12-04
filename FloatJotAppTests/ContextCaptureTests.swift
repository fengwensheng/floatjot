import Foundation
import NoteCore
import Testing
@testable import FloatJot

private struct MockAppleScriptRunner: AppleScriptRunning {
    let handler: @Sendable (String) -> AppleScriptOutput
    func run(script: String) -> AppleScriptOutput { handler(script) }
}

private struct MockFrontmostProvider: FrontmostAppProviding {
    let info: FrontmostAppInfo?
    func frontmostApp() -> FrontmostAppInfo? { info }
}

private struct MockAXWindowContextReader: AXWindowContextReading {
    let context: AXWindowContext
    func readWindowContext(
        pid: pid_t,
        preferredTitleKeyword: String?,
        preferredURLHost: String?,
        extractWeReadHeading: Bool
    ) -> AXWindowContext {
        context
    }
}

private struct MockAXReader: AXSelectionReading {
    let text: String?
    func readSelectedText() -> String? { text }
}

private final class MockPasteboardSnapshotter: PasteboardSnapshotting, @unchecked Sendable {
    var changeCount: Int = 10
    var stringValue: String? = "用户原剪贴板文本"
    var restoredItems: [PasteboardItemSnapshot]?

    func currentString() -> String? { stringValue }

    func snapshotItems() -> [PasteboardItemSnapshot] {
        guard let str = stringValue, let data = str.data(using: .utf8) else { return [] }
        return [PasteboardItemSnapshot(typesAndData: [("public.utf8-plain-text", data)])]
    }

    func restoreItems(_ items: [PasteboardItemSnapshot]) {
        restoredItems = items
        if let data = items.first?.typesAndData.first?.data,
           let text = String(data: data, encoding: .utf8) {
            stringValue = text
        }
        changeCount += 1
    }

    func simulateCopyResult(_ newText: String) {
        stringValue = newText
        changeCount += 1
    }
}

private struct MockCopyKeyPoster: CopyKeyPosting {
    let onPost: @Sendable () -> Bool
    func postCmdC() -> Bool { onPost() }
}

@Suite("Task 3: ContextCapture 上下文与摘录测试")
struct ContextCaptureTests {
    @Test("5 款浏览器白名单路由与微信读书解析")
    func testSupportedBrowsersRouting() async {
        for bundleID in BrowserTabReader.supportedBundleIDs {
            let runner = MockAppleScriptRunner { _ in
                AppleScriptOutput(value: "三体 - 第五章 - 微信读书\u{1F}https://weread.qq.com/web/reader/1")
            }
            let service = ContextCaptureService(
                frontmostProvider: MockFrontmostProvider(info: FrontmostAppInfo(name: "Browser", bundleIdentifier: bundleID)),
                browserReader: BrowserTabReader(scriptRunner: runner, timeout: .milliseconds(200))
            )

            let ctx = await service.captureActiveReadingContext()
            #expect(ctx.bookTitle == "三体")
            #expect(ctx.chapter == "第五章")
            #expect(!ctx.isFallbackUnclassified)
        }
    }

    @Test("非浏览器、自动化权限拒绝(-1743)与超时降级为未归类")
    func testFallbackAndPermissionDenied() async {
        // 1. 非浏览器
        let nonBrowserService = ContextCaptureService(
            frontmostProvider: MockFrontmostProvider(info: FrontmostAppInfo(name: "Preview", bundleIdentifier: "com.apple.Preview")),
            browserReader: BrowserTabReader(scriptRunner: MockAppleScriptRunner { _ in AppleScriptOutput() })
        )
        let ctx1 = await nonBrowserService.captureActiveReadingContext()
        #expect(ctx1.bookTitle == "未归类")
        #expect(ctx1.isFallbackUnclassified)

        // 2. 自动化权限拒绝 (-1743)
        let deniedRunner = MockAppleScriptRunner { _ in AppleScriptOutput(value: nil, errorNumber: -1743) }
        let permChecker = PermissionChecker(accessibilityProvider: { true })
        let deniedService = ContextCaptureService(
            frontmostProvider: MockFrontmostProvider(info: FrontmostAppInfo(name: "Safari", bundleIdentifier: "com.apple.Safari")),
            browserReader: BrowserTabReader(scriptRunner: deniedRunner),
            permissionChecker: permChecker
        )
        let ctx2 = await deniedService.captureActiveReadingContext()
        #expect(ctx2.bookTitle == "未归类")
        #expect(deniedService.checkPermissions().automationDeniedBrowsers.contains("com.apple.Safari"))

        // 3. 脚本超时降级
        let slowRunner = MockAppleScriptRunner { _ in
            Thread.sleep(forTimeInterval: 0.25)
            return AppleScriptOutput(value: "慢标题\u{1F}https://example.com")
        }
        let timeoutReader = BrowserTabReader(scriptRunner: slowRunner, timeout: .milliseconds(50))
        let res = await timeoutReader.readActiveTab(bundleIdentifier: "com.apple.Safari")
        #expect(res == .unavailable)
    }

    @Test("AX 直读命中不触碰剪贴板")
    func testAXDirectCaptureSkipsPasteboard() async {
        let pb = MockPasteboardSnapshotter()
        let capturer = SelectionCapturer(
            axReader: MockAXReader(text: "AX 直读摘录"),
            pasteboard: pb,
            keyPoster: MockCopyKeyPoster {
                Issue.record("AX 直读命中时不应发送 Cmd+C")
                return false
            },
            isAccessibilityGranted: { true }
        )

        let result = await capturer.captureSelectedText()
        #expect(result == .captured("AX 直读摘录"))
        #expect(pb.restoredItems == nil)
        #expect(pb.stringValue == "用户原剪贴板文本")
    }

    @Test("AX 为空降级模拟 Cmd+C 并在完成后恢复原剪贴板")
    func testFallbackCmdCRestoresPasteboard() async {
        let pb = MockPasteboardSnapshotter()
        let capturer = SelectionCapturer(
            axReader: MockAXReader(text: nil),
            pasteboard: pb,
            keyPoster: MockCopyKeyPoster {
                pb.simulateCopyResult("网页选中的新摘录")
                return true
            },
            isAccessibilityGranted: { true },
            maxWait: .milliseconds(100),
            pollInterval: .milliseconds(5)
        )

        let result = await capturer.captureSelectedText()
        #expect(result == .captured("网页选中的新摘录"))
        #expect(pb.restoredItems != nil)
        #expect(pb.stringValue == "用户原剪贴板文本")
    }

    @Test("AppleScript 拒绝(-1743)时自动走 AX 窗口标题与章节兜底识别微信读书")
    func testAXWindowFallbackWhenAutomationDenied() async {
        let deniedRunner = MockAppleScriptRunner { _ in AppleScriptOutput(value: nil, errorNumber: -1743) }
        let axWindowReader = MockAXWindowContextReader(
            context: AXWindowContext(
                windowTitle: "渊海子平 - 微信读书",
                pageURL: "https://weread.qq.com/web/reader/xyz",
                headingChapter: "二 干支符号模型"
            )
        )
        let service = ContextCaptureService(
            frontmostProvider: MockFrontmostProvider(
                info: FrontmostAppInfo(name: "Google Chrome", bundleIdentifier: "com.google.Chrome", pid: 12345)
            ),
            browserReader: BrowserTabReader(scriptRunner: deniedRunner),
            axWindowReader: axWindowReader
        )

        let ctx = await service.captureActiveReadingContext()
        #expect(ctx.bookTitle == "渊海子平")
        #expect(ctx.chapter == "二 干支符号模型")
        #expect(ctx.sourceURL == "https://weread.qq.com/web/reader/xyz")
        #expect(!ctx.isFallbackUnclassified)
    }

    @Test("Chrome PWA 微信读书应用路由至宿主 Chrome 窗口并拆出书名/章节/作者")
    func testChromePWAWeReadRouting() async {
        // 路径 A：通过宿主 Chrome AppleScript（带 weread.qq.com 过滤）
        let runner = MockAppleScriptRunner { script in
            #expect(script.contains("com.google.Chrome"))
            #expect(script.contains("weread.qq.com"))
            return AppleScriptOutput(
                value: "命运的求索——中国命理学简史及推演方法 - 二 干支符号模型 - 陆致极 - 微信读书\u{1F}https://weread.qq.com/web/reader/b003"
            )
        }
        let pwaApp = FrontmostAppInfo(
            name: "微信读书",
            bundleIdentifier: "com.google.Chrome.app.magamgmomalmppfcmkgppgboggkfiphd",
            pid: 999,
            shortcutURLHost: "weread.qq.com",
            shortcutName: "微信读书"
        )
        let serviceA = ContextCaptureService(
            frontmostProvider: MockFrontmostProvider(info: pwaApp),
            browserReader: BrowserTabReader(scriptRunner: runner)
        )
        let ctxA = await serviceA.captureActiveReadingContext()
        #expect(ctxA.bookTitle == "命运的求索——中国命理学简史及推演方法")
        #expect(ctxA.chapter == "二 干支符号模型")
        #expect(ctxA.author == "陆致极")

        // 路径 B：宿主 Chrome AppleScript 拒绝(-1743)时，使用宿主 Chrome PID 走 AX 兜底
        let deniedRunner = MockAppleScriptRunner { _ in AppleScriptOutput(value: nil, errorNumber: -1743) }
        let axReader = MockAXWindowContextReader(
            context: AXWindowContext(
                windowTitle: "命运的求索——中国命理学简史及推演方法 - 二 干支符号模型 - 陆致极 - 微信读书 - Google Chrome",
                pageURL: "https://weread.qq.com/web/reader/b003",
                headingChapter: "二 干支符号模型"
            )
        )
        let serviceB = ContextCaptureService(
            frontmostProvider: MockFrontmostProvider(info: pwaApp),
            browserReader: BrowserTabReader(scriptRunner: deniedRunner),
            axWindowReader: axReader,
            hostPIDResolver: { bundleID in
                bundleID == "com.google.Chrome" ? 8888 : nil
            }
        )
        let ctxB = await serviceB.captureActiveReadingContext()
        #expect(ctxB.bookTitle == "命运的求索——中国命理学简史及推演方法")
        #expect(ctxB.chapter == "二 干支符号模型")
        #expect(ctxB.author == "陆致极")
        #expect(!ctxB.isFallbackUnclassified)
    }
}
