# 踩过的坑

只追加。每条写：现象 → 原因 → 解法。能指到代码就写明文件和函数。

## 1
**Ad-hoc 签名导致重新编译后 macOS 辅助功能权限“开关仍蓝但实际无权限”**：重编译启动新版 App（原名 `ReadFloat.app`，现更名为 `FloatJot.app`）后，系统设置（Privacy & Security → Accessibility）里开关仍显示开启（蓝色），但 App 内 `AXIsProcessTrusted()` 返回 `false` 并持续弹出未授权提示。原因是 Ad-hoc 签名（`CODE_SIGN_IDENTITY = "-"`）下 macOS TCC 将权限绑定到二进制 CDHash，每次重编译 CDHash 都会变化，导致系统设置显示旧条目、运行时却不认新二进制。解法：在 `FloatJot.xcodeproj` 将 `FloatJot` 与 `FloatJotAppTests` 切换为个人 `Apple Development` 证书签名（Team ID `Y5T82YNDZT`，`CODE_SIGN_STYLE = Automatic`，保持非沙盒 `ENABLE_APP_SANDBOX = NO`），使 TCC 绑定到稳定的 Designated Requirement；同时在 `QuickNoteViewModel.setPanelVisible(_:)` / `startPermissionWatchIfNeeded()` 与 `SettingsView` 中仅当缺失权限且界面可见时按 1s 轮询 `refreshPermissions()`。注意：`PermissionChecker.openSystemSettings(for: .accessibility)` 只需调用 `NSWorkspace.shared.open(url)` 直接跳转系统设置，切勿同时调用 `AXIsProcessTrustedWithOptions(prompt: true)`，否则会在已打开的系统设置上方叠加多余的跳转弹窗。

## 2
**Prompt 白板中文标题展开报 `[引用章节未找到：...]`**：在 Typora 真实文档中选中含顿号 `、`、全角括号 `（...）`、方括号 `[...]`、问号 `？` 或反引号的 Markdown 标题并插入引用后，展开模式无法匹配对应章节。原因是 `PromptRenderer.locateChapterEnd` 原本把 `、`、`）`、`]`、`？`、`！` 直接列为章节名终止符，导致章节标题被拦腰截断；同时要求 `@/` 前必须有空格/标点，导致紧贴中文书写的引用被漏解析。解法：在 `Packages/NoteCore/Sources/NoteCore/Prompt/PromptRenderer.swift` 放开 `@/` 前置边界限制（仅要求 `@/` 或 `@~/` 已天然排除邮箱），改为按成对括号计数（`()`、`（）`、`[]`、`【】`、`「」`、`《》`、`{}`）且不把 `、`、`？`、`！` 当作终止符；同时在 `MarkdownHeadingLocator.sectionBody` / `matchHeadingPrefix` 增加内联 Markdown 剥离与最长标题前缀匹配兜底。

## 3
**浮窗自身处于 `keyWindow` 态时点击「插入章节引用」提示“未检测到选中文本”**：在 Typora 选中文本后按全局热键 `⌥⇧E` 可正常采集，但在 Prompt 白板编辑态点击面板内「插入章节引用」按钮时却报无选区。原因是此时浮窗 `FloatingPanel` 本身是 `keyWindow`，`SystemAXSelectionReader` 查询 `AXUIElementCreateSystemWide()` 的 `kAXFocusedUIElementAttribute` 读到的是浮窗自己的 `KeyRoutingTextView`，降级模拟的 `Cmd+C` 也发到了浮窗自身而非后台 Typora。解法：在 `FloatJotApp/ContextCapture/TyporaContextCapturer.swift` 中先通过 `SystemAXDocumentReader.readSelectedText(pid:)` 按目标编辑器 `pid` 直读 `AXApplication` 聚焦元素与 `AXWebArea` 选区；若仍为空且 `NSApp.keyWindow != nil`，先短暂切焦回目标编辑器执行 `SelectionCapturer`（`Cmd+C` + 原剪贴板快照还原），采集完成后经 `PromptBoardViewModel.onRestorePanelFocus` 自动恢复浮窗焦点并插入光标处。
