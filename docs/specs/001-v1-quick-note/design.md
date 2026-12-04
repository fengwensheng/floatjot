# [001-v1-quick-note] 模块架构设计（Design）

- 状态：已冻结（2026-12-04）
- 上游需求：见 [proposal.md](./proposal.md)
- 全局架构约束：见 [docs/architecture.md](../../architecture.md)

## 1. 模块内部结构与流程
遵循 `docs/architecture.md` 定义的 `FloatingShell`、`ContextCapture`、`NoteCore`、`FloatUI` 四模块单向依赖与轻量 MVVM 规范，v1 内部组件拆分如下：

- **`Packages/NoteCore/`（本地 Swift Package，零 AppKit/SwiftUI/第三方依赖）**
  - `Models/`：`ReadingContext`、`NoteStatus`、`QuickNoteEntry`、`BookFrontmatter`、`BookNoteDocument`、`CopyMode`
  - `Parsing/`：`BookTitleParser`（微信读书网页版书名/章节解析 + 普通网页回退）、`FilenameSanitizer`（路径字符清洗与长度截断）、`BookMarkdownCodec`（Frontmatter 与条目无损解析/局部写回）
  - `Storage/`：`BookNoteRepository`（按书 `.md` 读取、按 `entry.id` 原地更新与追加、`NSFileCoordinator` 保护的原子写入）
  - `Prompt/`：`PromptAssembler`（过滤未整理条目并渲染提示词模板）
- **`ReadFloatApp/FloatingShell/`（AppKit 系统壳层）**
  - `FloatingPanel`（自定义 `NSPanel`：`nonactivatingPanel`、`canJoinAllSpaces`、`fullScreenAuxiliary`、`.floating`、`canBecomeKey = true`、重写 `cancelOperation(_:)` 响应 `Esc` 收起）与 `FloatingPanelController`（预创建复用、多屏/位置记忆、唤出聚焦与收起触发 flush）
  - `EdgeHandleWindow` / `EdgeHandleController`（贴边低干扰 `NSPanel`，`NSTrackingArea` 180ms 防误触悬停显露与点击唤出，支持开关与左右侧切换）
  - `GlobalHotkeyManager`（封装 `KeyboardShortcuts` 注册开关浮窗与一键摘录双全局热键）
  - `MenuBarController`（`NSStatusItem` 常驻菜单入口，`LSUIElement = YES`）
- **`ReadFloatApp/ContextCapture/`（macOS 系统服务层）**
  - `ContextCaptureService`（组合 `BrowserTabReader`、`SelectionCapturer`、`PermissionChecker`）：Safari 与 Chrome/Arc/Edge 等 Chromium 浏览器通过 `NSAppleScript` 采集标签页标题与 URL；选中文本优先 `AXUIElement` 直读，读空则自动降级为「剪贴板快照备份 → `CGEvent` 模拟 `Cmd+C` → 还原原剪贴板」。
- **`ReadFloatApp/FloatUI/`（SwiftUI + `NSTextView` 桥接）**
  - `QuickNoteViewModel`（`@Observable`，依赖协议驱动上下文采集、500ms 输入防抖自动落盘、收起前同步 flush、未整理条目切换与复制给 AI）
  - `QuickNotePanelView`（可编辑书名/章节条、权限提示条、原文引用区、`NativeTextView` 想法编辑区、本书未整理条目切换栏、一键复制主按钮及单条复制菜单）
  - `NativeTextView`（`NSViewRepresentable` 桥接 AppKit `NSTextView`，保障 `nonactivatingPanel` 下中文 IME 候选框与 `Cmd+C/V/A/Z` 快捷键可靠）
  - `SettingsView`（归档目录选择、`KeyboardShortcuts.Recorder` 录制、边缘把手配置、自定义提示词模板与权限跳转）
- **`ReadFloatApp/Infrastructure/`（系统薄适配层）**
  - `SystemClipboardAdapter`（写 `NSPasteboard`）与 `UserDefaultsPreferencesStore`（应用偏好、浮窗坐标、提示词模板持久化于本机应用目录）

#### 组件边界与单向依赖图
```mermaid
flowchart LR
  subgraph Shell["FloatingShell (AppKit)"]
    Hotkey["GlobalHotkeyManager"]
    Edge["EdgeHandleController"]
    Menu["MenuBarController"]
    Panel["FloatingPanelController"]
  end

  subgraph UI["FloatUI (SwiftUI + NSTextView)"]
    VM["QuickNoteViewModel"]
    Views["QuickNotePanelView / SettingsView"]
  end

  subgraph Capture["ContextCapture (macOS Services)"]
    Browser["BrowserTabReader"]
    Sel["SelectionCapturer"]
    Perm["PermissionChecker"]
  end

  subgraph Core["NoteCore (Local Swift Package · 零UI依赖)"]
    Parser["BookTitleParser & Codec"]
    Repo["BookNoteRepository"]
    Prompt["PromptAssembler"]
  end

  subgraph Infra["Infrastructure"]
    Clip["SystemClipboardAdapter"]
    Pref["UserDefaultsPreferencesStore"]
  end

  Hotkey --> Panel
  Edge --> Panel
  Menu --> Panel
  Panel --> VM
  Views --> VM
  VM --> Browser
  VM --> Sel
  VM --> Perm
  VM --> Parser
  VM --> Repo
  VM --> Prompt
  VM --> Clip
  VM --> Pref
```

#### 核心时序：一键摘录 → 自动防抖落盘 → 一键复制给 AI
```mermaid
sequenceDiagram
  actor User as 阅读者
  participant Shell as FloatingShell
  participant Cap as ContextCapture
  participant VM as QuickNoteViewModel
  participant Core as NoteCore
  participant Clip as ClipboardAdapter

  User->>Shell: 选中网页文字并按摘录热键
  Shell->>Cap: 1. 先采集前台选中文本(AX优先/降级Cmd+C并还原)
  Cap-->>Shell: 返回摘录文本
  Shell->>VM: 2. 注入摘录并唤出非激活NSPanel聚焦想法区
  Shell->>Cap: 3. 异步采集浏览器标签页标题与URL(300ms超时)
  Cap-->>VM: 回填ReadingContext并加载本书未整理条目
  User->>VM: 中文输入想法(无Markdown语法)
  VM->>Core: 停顿500ms防抖或收起前flush(upsertEntry)
  Core-->>VM: 按entry.id原子写回书名.md
  User->>VM: 点击「复制给AI」(默认未整理汇总/或仅当前条)
  VM->>Core: assemble(过滤organized+元数据+模板)
  Core-->>VM: 返回完整Prompt字符串
  VM->>Clip: writePlainText并显示轻量已复制反馈
```

## 2. 接口契约与对外集成

### 2.1 数据模型
#### 核心领域模型（`NoteCore`）
```swift
public struct ReadingContext: Equatable, Sendable {
    public var sourceApp: String
    public var bundleIdentifier: String?
    public var bookTitle: String
    public var chapter: String?
    public var sourceURL: String?
    public var isFallbackUnclassified: Bool
}

public enum NoteStatus: String, Codable, Equatable, Sendable {
    case raw
    case organized
}

public struct QuickNoteEntry: Identifiable, Equatable, Sendable {
    public let id: String           // 格式: yyyyMMdd-HHmmss-<4位hex>
    public var createdAt: Date
    public var chapter: String?
    public var quote: String?       // 原文摘录（纯文本，落盘自动转为引用块）
    public var thought: String      // 个人想法（纯文本正文）
    public var status: NoteStatus

    public var isEmpty: Bool {
        let q = (quote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let t = thought.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty && t.isEmpty
    }
}

public struct BookFrontmatter: Equatable, Sendable {
    public var book: String
    public var author: String?
    public var sourceURL: String?
    public var createdAt: Date
    public var updatedAt: Date
}

public struct BookNoteDocument: Equatable, Sendable {
    public var frontmatter: BookFrontmatter
    public var entries: [QuickNoteEntry]
    public var fileURL: URL
}

public enum CopyMode: Equatable, Sendable {
    case allUnorganized
    case currentEntryOnly
}
```

#### 应用配置模型（`ReadFloatApp`，存于 `UserDefaults`，不写入笔记目录）
| 字段 | 类型 | 说明 |
|---|---|---|
| `notesDirectoryPath` | `String` | 用户配置的 Markdown 归档目录（可指向 iCloud 笔记库子目录） |
| `edgeHandleEnabled` | `Bool` | 是否启用屏幕边缘隐形把手（默认开启） |
| `edgeHandleSide` | `EdgeSide` (`.left` / `.right`) | 边缘把手停靠侧（默认 `.right`） |
| `promptTemplate` | `String` | 可自定义提示词模板，支持 `{{book}}`、`{{author}}`、`{{source_url}}`、`{{notes}}` 占位符 |
| `panelFrame` | `CGRect?` | 上次浮窗位置与尺寸记忆 |

#### 单书 Markdown 落盘协议规范（见 ADR 006）
- **文件命名**：`<清洗后书名>.md`。`FilenameSanitizer` 剥离 `/ \ : * ? " < > |`、`..` 路径穿越段与控制字符，单文件名主体截断上限 80 字符；清洗后为空则回退为 `未归类.md`。
- **单书文件结构样例**（顶部 YAML Frontmatter + 每条「二级小标题 + 紧跟隐形 HTML 元数据注释行 + 引用块 + 正文」）：
```markdown
---
book: 设计心理学
author: ""
source_url: https://weread.qq.com/web/reader/example
created_at: 2026-12-03T19:10:05+08:00
updated_at: 2026-12-03T19:18:22+08:00
---

## 2026-12-03 19:10 · 第三章 设计的本质
<!-- readfloat: id=20261203-191005-a1b2 status=raw -->

> 好的设计是尽可能少的设计。
> 少即是多。

这点跟我们做浮窗的克制原则完全一致。
```
- **无损局部写回与外部手改兼容规则**：
  1. `BookMarkdownCodec` 解析时将文件切分为「Frontmatter」「按 `readfloat:` 标记识别的条目块」与「非 ReadFloat 区块（用户手写章节或历史整理区，原样保留不解析改写）」。
  2. 同一条速记自动保存时仅按 `id` 定位原地替换该条目块，并更新 Frontmatter 的 `updated_at`；新增条目追加至文件末尾，绝不重排或覆盖已有内容。
  3. 整理状态同时识别元数据注释行中的 `status=organized` 与用户手写在条目内的 `status: organized` 标记；标记为已整理的条目在默认汇总复制时排除。

### 2.2 对外接口与相邻模块对接
#### `NoteCore` 对外协议（被 `FloatUI` 调用）
```swift
public protocol BookTitleParsing: Sendable {
    func parse(windowTitle: String?, url: String?, appName: String?, bundleIdentifier: String?) -> ReadingContext
}

public enum NoteStorageError: Error, Equatable, Sendable {
    case directoryUnavailable(URL)
    case readFailed(String)
    case writeFailed(String)
}

public protocol NoteStoring: Sendable {
    func loadDocument(forBookTitle title: String, in directory: URL) throws(NoteStorageError) -> BookNoteDocument?
    func upsertEntry(_ entry: QuickNoteEntry, context: ReadingContext, in directory: URL) throws(NoteStorageError) -> BookNoteDocument
    func unorganizedEntries(forBookTitle title: String, in directory: URL) throws(NoteStorageError) -> [QuickNoteEntry]
}

public protocol PromptAssembling: Sendable {
    func assemble(
        document: BookNoteDocument,
        mode: CopyMode,
        currentEntryID: String?,
        template: String
    ) -> String
}
```
- **空条目保护**：`upsertEntry` 收到 `entry.isEmpty == true` 时不向磁盘创建新文件或追加空条目，直接返回现有文档快照或内存空文档。
- **内置默认模板**：默认模板清晰告知下游 AI「引用块（`>`）为书上原文，普通段落为个人即时想法，请分别提炼要点、建立关联并提出延伸问题，不篡改原始摘录」。

#### `ContextCapture` 对外协议（被 `FloatUI` / `FloatingShell` 调用）
```swift
public enum SelectionCaptureResult: Equatable, Sendable {
    case captured(String)
    case empty
    case permissionDenied
}

public enum PermissionKind: Equatable, Sendable {
    case accessibility
    case automation(browserBundleID: String)
}

public struct PermissionSnapshot: Equatable, Sendable {
    public var accessibilityGranted: Bool
    public var automationDeniedBrowsers: Set<String>
}

public protocol ContextCapturing: Sendable {
    func captureActiveReadingContext() async -> ReadingContext
    func captureSelectedText() async -> SelectionCaptureResult
    func checkPermissions() -> PermissionSnapshot
    func openSystemPermissionSettings(_ kind: PermissionKind)
}
```
- **微信读书网页版标题解析规则**：优先识别 URL 域名 `weread.qq.com` 或标题尾缀 `- 微信读书`；对 `书名 - 章节 - 微信读书`、`书名 - 微信读书`、`章节 - 书名 - 微信读书` 等格式按规则拆分书名与章节，无法拆分时将去尾缀后的主标题作为书名；普通网页去除浏览器尾缀后直接取页面标题。
- **支持的浏览器 Bundle ID 白名单**：Safari (`com.apple.Safari`)、Chrome (`com.google.Chrome`)、Arc (`company.thebrowser.Browser`)、Microsoft Edge (`com.microsoft.edgemac`)、Brave (`com.brave.Browser`)。

#### `FloatingShell` ↔ `FloatUI` 与 `Infrastructure` 对接契约
- **`FloatingShell` → `FloatUI` 单向事件**：
  - `onTogglePanelRequested()`：触发显隐切换；弹出前先快照当前前台应用 Bundle ID，弹出同时异步刷新 `ReadingContext`。
  - `onQuickExcerptRequested()`：**关键时序约定**——先在浮窗显示前同步/异步完成 `captureSelectedText()`（确保浏览器选区未因窗口变化丢失），拿到文本后再弹出浮窗注入引用区并调用 `focusThoughtEditor()`。
  - `onPanelWillHide()`：由 `Esc`、再次热键或关闭操作触发，通知 `QuickNoteViewModel` 立即取消防抖计时并执行一次同步 flush 落盘。
- **`Infrastructure` 薄接口**：
  - `ClipboardWriting.writePlainText(_ text: String)`：写入系统 `NSPasteboard.general`。
  - `PreferencesStoring`：读写 `AppPreferences` 并在变更时通知 `EdgeHandleController` 实时生效。

## 3. 架构合规检查与局部 ADR
- **架构合规检查**：
  - 依赖方向严格满足 `FloatingShell` → `FloatUI` → `ContextCapture` & `NoteCore` & `Infrastructure`，零循环依赖；
  - `NoteCore` 位于独立本地 Swift Package，编译期禁止 `import AppKit` / `import SwiftUI` / `KeyboardShortcuts`，支持命令行 `swift test` 秒级测试；
  - 正式 `.md` 笔记仅落盘至用户配置目录，偏好设置、窗口坐标与自定义模板存于 `UserDefaults`，严格遵守数据存储边界；
  - `FloatingShell` 与 `ContextCapture` 保持与 SwiftUI 视图解耦，满足未来若跨 Windows 迁移 Flutter 时复用 macOS 系统能力层的演进约定；
  - 未越界触碰 `proposal.md` 中 `NG-01`–`NG-07` 全部禁区（无 Prompt 白板、无大模型 API、无 App Sandbox）。
- **局部技术决策**：
  - [006 v1 局部选型：单书 Markdown 条目协议、全局热键与一键摘录策略](../../decisions/006-v1局部选型-单书Markdown条目协议与快捷键及摘录策略.md)

## 4. 非功能性约束
- **安全与隐私**：
  - 全程零网络外联、零大模型 API Key、零行为遥测；仅在用户主动触发热键/边缘把手时按需读取当前前台浏览器标签页，绝不后台轮询记录浏览历史。
  - 一键摘录降级走模拟 `Cmd+C` 时，先快照原 `NSPasteboardItem` 数据并在获取选中文本后立即还原，临时写入时附带 `org.nspasteboard.TransientType` 标记以尽量避免污染第三方剪贴板历史工具。
  - 书名清洗强制过滤 `..`、`/`、`\`、`:` 等路径特殊字符，并在写入前校验目标路径位于用户配置的笔记目录之内，杜绝路径穿越写入。
- **性能**：
  - `FloatingPanel` 预创建并常驻复用（收起时 `orderOut` 而非销毁重建）；浏览器 AppleScript 采集设 300ms 硬超时且异步回填元数据条，不阻塞浮窗立即弹出，保障热键呼出延迟 ≤ 150ms（`AC-07`）。
  - 防抖落盘（500ms）在后台串行队列/Actor 中执行，绝不阻塞主线程中文输入法交互。
  - 边缘把手基于原生 `NSTrackingArea` 事件响应，零高频定时器轮询，隐藏态空载 CPU 趋近 0%、常驻内存目标 ≤ 80 MB（`AC-08`）。
- **错误处理策略**：
  - 权限缺失（「辅助功能」或浏览器「自动化」被拒绝）：不崩溃、不弹窗打断阅读，降级为「未归类」可手改书名模式，并在浮窗顶部展示可关闭的权限提示条与系统设置直达按钮（`AC-09`）。
  - 归档目录不存在或暂时不可写：不存在时自动尝试创建；若磁盘权限/路径彻底失效，保留内存编辑内容并在浮窗内明确报错与提供重选目录入口，绝不静默丢稿。
  - 外部编辑器或 iCloud 同步并发修改同一 `.md`：落盘前通过 `NSFileCoordinator` 重新读取磁盘最新版，按 `entry.id` 局部合并后再通过临时文件原子替换（`AC-12`）。

## 5. 集成验证点（对应集成测试）
- [ ] **IT-01 `NoteCore` 无损写回与外部手改集成**：在临时目录连续创建书籍文件、同 `id` 多次原地防抖更新、追加第 2 条速记，随后模拟外部编辑器在文件中插入手写章节并将第 1 条改为 `status=organized`（及测试 `status: organized` 兼容），再追加第 3 条；验证历史条目与手写章节 100% 无损保留且 `unorganizedEntries` 仅返回未整理条目（覆盖 `AC-03`、`AC-10`、`AC-12`）。
- [ ] **IT-02 `NoteCore` 标题解析与文件名清洗集成**：覆盖微信读书网页版多种标题格式、普通网页、空上下文降级「未归类」、以及含 `/ \ : * ? ..` 路径穿越字符与超长标题场景，验证解析结果与落盘文件名合法安全（覆盖 `AC-03`、`AC-09`、`AC-10`）。
- [ ] **IT-03 `FloatUI`（ViewModel）↔ `ContextCapture`（Mock）↔ `NoteCore` 编排集成**：注入 Mock 服务依次验证「有选区一键摘录」「无选区触发摘录」「权限缺失降级并手动改书名」「同书回看并编辑未整理条目」「空内容直接收起不落盘」5 条状态流（覆盖 `AC-02`、`AC-04`、`AC-09`、`AC-11`、`AC-12`）。
- [ ] **IT-04 `FloatUI`（ViewModel）↔ `PromptAssembler` ↔ `ClipboardWriting`（Mock）复制集成**：构造含 2 条未整理 + 1 条已整理条目的书籍文档，分别验证默认未整理汇总复制、仅当前单条复制、以及修改自定义模板后输出的剪贴板文本均精准匹配预期（覆盖 `AC-05`、`AC-06`）。
- [ ] **IT-05 `FloatingShell` + `FloatUI` 实机全屏浮窗与边缘把手冒烟集成**：验证非沙盒 App 下 `NSPanel` 覆盖全屏浏览器不切桌面、`NativeTextView` 桥接中文 IME 输入与 `Cmd+C/V/A/Z`/`Esc` 正常、边缘把手 180ms 悬停防误触唤出，以及修改设置并重启 App 后配置完整持久化（覆盖 `AC-01`、`AC-06`、`AC-07`）。
- [ ] **IT-06 `ContextCapture` 真实浏览器采集与剪贴板恢复冒烟集成**：在 Safari / Chrome 实测读取标签页标题与 URL；在 AX 直读为空场景下验证降级模拟 `Cmd+C` 拿到选区并在 150ms 内恢复原剪贴板文本（覆盖 `AC-02`、`AC-03`、`AC-11`）。
