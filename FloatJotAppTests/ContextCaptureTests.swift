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

/// 记录 AX 窗口读取调用次数的测试替身：验证非阅读应用不会读取 AX 窗口标题（AC-203 / REQ-202）。
private final class SpyAXWindowContextReader: AXWindowContextReading, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedPIDs: [pid_t] = []
    private let context: AXWindowContext

    init(context: AXWindowContext) {
        self.context = context
    }

    var callCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return recordedPIDs.count
    }

    func readWindowContext(
        pid: pid_t,
        preferredTitleKeyword: String?,
        preferredURLHost: String?,
        extractWeReadHeading: Bool
    ) -> AXWindowContext {
        lock.lock()
        recordedPIDs.append(pid)
        lock.unlock()
        return context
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

    // MARK: - 003-non-reading-capture: 前台上下文降级判定

    @Test("微信读书 / Typora 前台返回 .reading 且 bookTitle 与既有一致")
    func testResolveForegroundContextReading() async {
        // 1. 微信读书（Chrome 标签页路径）
        let weReadRunner = MockAppleScriptRunner { _ in
            AppleScriptOutput(value: "三体 - 第五章 - 微信读书\u{1F}https://weread.qq.com/web/reader/1")
        }
        let weReadService = ContextCaptureService(
            frontmostProvider: MockFrontmostProvider(
                info: FrontmostAppInfo(name: "Google Chrome", bundleIdentifier: "com.google.Chrome")
            ),
            browserReader: BrowserTabReader(scriptRunner: weReadRunner, timeout: .milliseconds(200))
        )
        let weReadResolved = await weReadService.resolveForegroundContext()
        guard case let .reading(weReadCtx) = weReadResolved else {
            Issue.record("微信读书应返回 .reading，实际为 \(weReadResolved)")
            return
        }
        #expect(weReadCtx.bookTitle == "三体")
        #expect(weReadCtx.chapter == "第五章")
        // 与既有 captureActiveReadingContext() 结果完全一致
        let legacyWeReadCtx = await weReadService.captureActiveReadingContext()
        #expect(weReadCtx == legacyWeReadCtx)

        // 2. Typora（非浏览器 AX 窗口兜底路径）
        let typoraService = ContextCaptureService(
            frontmostProvider: MockFrontmostProvider(
                info: FrontmostAppInfo(name: "Typora", bundleIdentifier: "abnerworks.Typora", pid: 4321)
            ),
            browserReader: BrowserTabReader(scriptRunner: MockAppleScriptRunner { _ in AppleScriptOutput() }),
            axWindowReader: MockAXWindowContextReader(
                context: AXWindowContext(windowTitle: "调研 报告.md")
            )
        )
        let typoraResolved = await typoraService.resolveForegroundContext()
        guard case let .reading(typoraCtx) = typoraResolved else {
            Issue.record("Typora 应返回 .reading，实际为 \(typoraResolved)")
            return
        }
        #expect(typoraCtx.bookTitle == "调研 报告.md")
        #expect(typoraCtx.sourceApp == "Typora")
        #expect(!typoraCtx.isFallbackUnclassified)
        let legacyTyporaCtx = await typoraService.captureActiveReadingContext()
        #expect(typoraCtx == legacyTyporaCtx)
    }

    @Test("Claude / ChatGPT 等非阅读应用降级为 .nonReading 且丢弃窗口标题")
    func testResolveForegroundContextNonReading() async {
        // 1. Claude：无浏览器标签、AX 读不到窗口（兜底未归类）
        let claudeService = ContextCaptureService(
            frontmostProvider: MockFrontmostProvider(
                info: FrontmostAppInfo(
                    name: "Claude",
                    bundleIdentifier: "com.anthropic.claudefordesktop",
                    pid: 9001
                )
            ),
            browserReader: BrowserTabReader(scriptRunner: MockAppleScriptRunner { _ in AppleScriptOutput() }),
            axWindowReader: MockAXWindowContextReader(context: AXWindowContext())
        )
        let claudeResolved = await claudeService.resolveForegroundContext()
        #expect(claudeResolved == .nonReading(appName: "Claude", bundleIdentifier: "com.anthropic.claudefordesktop"))
        // 既有 captureActiveReadingContext() 仍为未归类兜底，行为未变
        let claudeLegacy = await claudeService.captureActiveReadingContext()
        #expect(claudeLegacy.isFallbackUnclassified)
        #expect(claudeLegacy.bookTitle == "未归类")

        // 2. ChatGPT：AX 能读到窗口标题（拆出空书名 → 兜底未归类）时，标题必须被丢弃
        let chatGPTService = ContextCaptureService(
            frontmostProvider: MockFrontmostProvider(
                info: FrontmostAppInfo(name: "ChatGPT", bundleIdentifier: "com.openai.chat", pid: 9002)
            ),
            browserReader: BrowserTabReader(scriptRunner: MockAppleScriptRunner { _ in AppleScriptOutput() }),
            axWindowReader: MockAXWindowContextReader(
                context: AXWindowContext(windowTitle: "微信读书")
            )
        )
        let chatGPTResolved = await chatGPTService.resolveForegroundContext()
        #expect(chatGPTResolved == .nonReading(appName: "ChatGPT", bundleIdentifier: "com.openai.chat"))
        if case let .nonReading(appName, bundleID) = chatGPTResolved {
            #expect(!appName.contains("微信读书"))
            #expect(!(bundleID ?? "").contains("微信读书"))
        }

        // 3. 浏览器自动化权限拒绝(-1743)且 AX 兜底失败：降级为来源应用名，仍不写书名
        let deniedService = ContextCaptureService(
            frontmostProvider: MockFrontmostProvider(
                info: FrontmostAppInfo(name: "Google Chrome", bundleIdentifier: "com.google.Chrome", pid: 9003)
            ),
            browserReader: BrowserTabReader(
                scriptRunner: MockAppleScriptRunner { _ in AppleScriptOutput(value: nil, errorNumber: -1743) }
            ),
            axWindowReader: MockAXWindowContextReader(context: AXWindowContext()),
            permissionChecker: PermissionChecker(accessibilityProvider: { true })
        )
        let deniedResolved = await deniedService.resolveForegroundContext()
        #expect(deniedResolved == .nonReading(appName: "Google Chrome", bundleIdentifier: "com.google.Chrome"))
    }

    @Test("AC-203 防护：非阅读应用带非空 AX 窗口标题时仍降级 .nonReading、不读取 AX 且不含窗口标题")
    func testResolveForegroundContextNonReadingWithNonEmptyAXWindowTitle() async {
        let cases: [(name: String, bundleID: String, windowTitle: String)] = [
            ("Claude", "com.anthropic.claudefordesktop", "修复登录超时 bug — Claude"),
            ("ChatGPT", "com.openai.chat", "ChatGPT"),
            ("Finder", "com.apple.finder", "Downloads"),
            ("Antigravity", "com.google.antigravity", "Floatjot Specflow 验证 - Antigravity")
        ]

        for item in cases {
            let axSpy = SpyAXWindowContextReader(
                context: AXWindowContext(windowTitle: item.windowTitle)
            )
            let service = ContextCaptureService(
                frontmostProvider: MockFrontmostProvider(
                    info: FrontmostAppInfo(
                        name: item.name,
                        bundleIdentifier: item.bundleID,
                        pid: 9100
                    )
                ),
                browserReader: BrowserTabReader(
                    scriptRunner: MockAppleScriptRunner { _ in AppleScriptOutput() }
                ),
                axWindowReader: axSpy
            )

            let resolved = await service.resolveForegroundContext()
            #expect(resolved == .nonReading(appName: item.name, bundleIdentifier: item.bundleID))
            if case let .nonReading(appName, bundleID) = resolved {
                // 来源应用名必须严格等于应用名本身（窗口标题与应用名同名的场景如 "ChatGPT" 除外）
                #expect(appName == item.name)
                if item.windowTitle != item.name {
                    #expect(!appName.contains(item.windowTitle))
                }
                #expect(!(bundleID ?? "").contains(item.windowTitle))
            } else {
                Issue.record("\(item.name) 应降级为 .nonReading，实际为 \(resolved)")
            }

            // 非阅读应用不得读取 AX 窗口标题，也不得把窗口标题当书名
            #expect(axSpy.callCount == 0)
            let legacy = await service.captureActiveReadingContext()
            #expect(legacy.isFallbackUnclassified)
            #expect(legacy.bookTitle == "未归类")
            #expect(legacy.bookTitle != item.windowTitle)
        }
    }

    @Test("取不到前台应用时返回 .none")
    func testResolveForegroundContextNone() async {
        let emptyProvider = ContextCaptureService(
            frontmostProvider: MockFrontmostProvider(info: nil),
            browserReader: BrowserTabReader(scriptRunner: MockAppleScriptRunner { _ in AppleScriptOutput() })
        )
        let resolved = await emptyProvider.resolveForegroundContext()
        #expect(resolved == .none)

        // 前台应用存在但无 bundle id 时仍降级为 .nonReading（带应用名，bundle id 为空）
        let noBundleIDService = ContextCaptureService(
            frontmostProvider: MockFrontmostProvider(
                info: FrontmostAppInfo(name: "Claude", bundleIdentifier: nil, pid: 9004)
            ),
            browserReader: BrowserTabReader(scriptRunner: MockAppleScriptRunner { _ in AppleScriptOutput() })
        )
        let noBundleIDResolved = await noBundleIDService.resolveForegroundContext()
        #expect(noBundleIDResolved == .nonReading(appName: "Claude", bundleIdentifier: nil))
    }

    // MARK: - 002-prompt-board: TyporaContextCapturer

    @Test("Typora AX 读全路径 + 选中文本直读闭环")
    func testTyporaAXFullPathAndSelection() async throws {
        struct MockAXDocReader: AXDocumentReading {
            let path: String?
            let title: String?
            func readDocumentPath(pid: pid_t) -> String? { path }
            func readWindowTitle(pid: pid_t) -> String? { title }
        }

        let typoraApp = FrontmostAppInfo(
            name: "Typora",
            bundleIdentifier: TyporaContextCapturer.typoraBundleID,
            pid: 4321
        )
        let capturer = TyporaContextCapturer(
            frontmostProvider: MockFrontmostProvider(info: typoraApp),
            axDocumentReader: MockAXDocReader(path: "/Users/foo/调研 报告.md", title: "调研 报告.md"),
            selectionCapturer: SelectionCapturer(
                axReader: MockAXReader(text: "竞品 A 偏重知识库"),
                pasteboard: MockPasteboardSnapshotter(),
                keyPoster: MockCopyKeyPoster { false },
                isAccessibilityGranted: { true }
            ),
            scriptRunner: MockAppleScriptRunner { _ in AppleScriptOutput() },
            permissionChecker: PermissionChecker(accessibilityProvider: { true })
        )

        let ctx = try await capturer.currentMarkdownDocument()
        #expect(ctx.isSupportedMarkdownEditor)
        #expect(!ctx.isAccessibilityDenied)
        #expect(ctx.filePath == "/Users/foo/调研 报告.md")
        #expect(ctx.fileName == "调研 报告.md")
        #expect(ctx.selectedText == "竞品 A 偏重知识库")
    }

    @Test("Typora 缺失 AX 权限或路径时降级 AppleScript 文件名，非 Markdown 编辑器返回空上下文")
    func testTyporaFallbackAndNonMarkdownEditor() async throws {
        struct EmptyAXDocReader: AXDocumentReading {
            func readDocumentPath(pid: pid_t) -> String? { nil }
            func readWindowTitle(pid: pid_t) -> String? { nil }
        }

        // 1. 无 AX 权限：降级拿 AppleScript 文件名，标记 isAccessibilityDenied
        let typoraApp = FrontmostAppInfo(
            name: "Typora",
            bundleIdentifier: TyporaContextCapturer.typoraBundleID,
            pid: 4321
        )
        let noPermCapturer = TyporaContextCapturer(
            frontmostProvider: MockFrontmostProvider(info: typoraApp),
            axDocumentReader: EmptyAXDocReader(),
            selectionCapturer: SelectionCapturer(
                axReader: MockAXReader(text: nil),
                pasteboard: MockPasteboardSnapshotter(),
                keyPoster: MockCopyKeyPoster { false },
                isAccessibilityGranted: { false }
            ),
            scriptRunner: MockAppleScriptRunner { _ in AppleScriptOutput(value: "langgraph.md") },
            permissionChecker: PermissionChecker(accessibilityProvider: { false })
        )
        let ctx1 = try await noPermCapturer.currentMarkdownDocument()
        #expect(ctx1.isSupportedMarkdownEditor)
        #expect(ctx1.isAccessibilityDenied)
        #expect(ctx1.filePath == nil)
        #expect(ctx1.fileName == "langgraph.md")
        #expect(ctx1.selectedText == nil)

        // 2. 非 Markdown 编辑器前台：返回空上下文、不崩溃
        let nonMdCapturer = TyporaContextCapturer(
            frontmostProvider: MockFrontmostProvider(
                info: FrontmostAppInfo(name: "Finder", bundleIdentifier: "com.apple.finder", pid: 100)
            ),
            axDocumentReader: EmptyAXDocReader(),
            selectionCapturer: SelectionCapturer(
                axReader: MockAXReader(text: nil),
                pasteboard: MockPasteboardSnapshotter(),
                keyPoster: MockCopyKeyPoster { false },
                isAccessibilityGranted: { true }
            ),
            scriptRunner: MockAppleScriptRunner { _ in AppleScriptOutput() },
            permissionChecker: PermissionChecker(accessibilityProvider: { true })
        )
        let ctx2 = try await nonMdCapturer.currentMarkdownDocument()
        #expect(!ctx2.isSupportedMarkdownEditor)
        #expect(ctx2.filePath == nil)
        #expect(ctx2.fileName == nil)
        #expect(ctx2.selectedText == nil)

        // 3. file:// URL 含中文百分比编码正确解码
        let decoded = SystemAXDocumentReader.normalizeDocumentAttributeString(
            "file:///Users/foo/Library/Mobile%20Documents/%E8%B0%83%E7%A0%94.md"
        )
        #expect(decoded == "/Users/foo/Library/Mobile Documents/调研.md")
    }

    @Test("浮窗自身持有焦点时点击插入引用：先按目标 PID 直读 AX，失败则先切焦 Typora 再 Cmd+C")
    func testTyporaSelectionWhenSelfPanelIsKey() async throws {
        struct PIDSelectedAXReader: AXDocumentReading {
            let pidSelected: String?
            func readDocumentPath(pid: pid_t) -> String? { "/Users/foo/报告.md" }
            func readWindowTitle(pid: pid_t) -> String? { "报告.md" }
            func readSelectedText(pid: pid_t) -> String? { pidSelected }
        }

        final class ActivationTracker: @unchecked Sendable {
            var events: [String] = []
        }

        let typoraApp = FrontmostAppInfo(
            name: "Typora",
            bundleIdentifier: TyporaContextCapturer.typoraBundleID,
            pid: 7777
        )

        // 路径 A：按目标 PID 直读 AX 选区命中，无需切换焦点
        let trackerA = ActivationTracker()
        let capturerA = TyporaContextCapturer(
            frontmostProvider: MockFrontmostProvider(info: typoraApp),
            axDocumentReader: PIDSelectedAXReader(pidSelected: "按 PID 直读的选区"),
            selectionCapturer: SelectionCapturer(
                axReader: MockAXReader(text: nil),
                pasteboard: MockPasteboardSnapshotter(),
                keyPoster: MockCopyKeyPoster { false },
                isAccessibilityGranted: { true }
            ),
            scriptRunner: MockAppleScriptRunner { _ in AppleScriptOutput() },
            permissionChecker: PermissionChecker(accessibilityProvider: { true }),
            isSelfKeyWindow: { true },
            activateTargetApp: { pid in
                trackerA.events.append("activate:\(pid)")
                return true
            },
            focusSettleDelay: .milliseconds(1)
        )
        let ctxA = try await capturerA.currentMarkdownDocument()
        #expect(ctxA.selectedText == "按 PID 直读的选区")
        #expect(trackerA.events.isEmpty)

        // 路径 B：PID 直读为空且自身持有焦点 → 先激活 Typora，再触发 Cmd+C 降级
        let trackerB = ActivationTracker()
        let pb = MockPasteboardSnapshotter()
        let capturerB = TyporaContextCapturer(
            frontmostProvider: MockFrontmostProvider(info: typoraApp),
            axDocumentReader: PIDSelectedAXReader(pidSelected: nil),
            selectionCapturer: SelectionCapturer(
                axReader: MockAXReader(text: nil),
                pasteboard: pb,
                keyPoster: MockCopyKeyPoster {
                    trackerB.events.append("cmdC")
                    pb.simulateCopyResult("切焦后复制到的 Typora 选区")
                    return true
                },
                isAccessibilityGranted: { true },
                maxWait: .milliseconds(100),
                pollInterval: .milliseconds(5)
            ),
            scriptRunner: MockAppleScriptRunner { _ in AppleScriptOutput() },
            permissionChecker: PermissionChecker(accessibilityProvider: { true }),
            isSelfKeyWindow: { true },
            activateTargetApp: { pid in
                trackerB.events.append("activate:\(pid)")
                return true
            },
            focusSettleDelay: .milliseconds(1)
        )
        let ctxB = try await capturerB.currentMarkdownDocument()
        #expect(ctxB.selectedText == "切焦后复制到的 Typora 选区")
        #expect(trackerB.events == ["activate:7777", "cmdC"])
        #expect(pb.stringValue == "用户原剪贴板文本")
    }
}
