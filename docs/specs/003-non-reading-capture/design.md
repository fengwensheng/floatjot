# [003-non-reading-capture] 模块架构设计（Design）

- 状态：已冻结（2026-12-18）
- 上游需求：见 [proposal.md](./proposal.md)
- 全局架构约束：见 [docs/architecture.md](../../architecture.md)

## 1. 模块内部结构与流程
本规格沿用 `docs/architecture.md` 的四模块单向依赖，只做增量扩展，不改动 v1 读书速记与 v1.5 Prompt 白板的既有路径。

- **`NoteCore`（纯逻辑，`swift test` 覆盖）**
  - `Models/NoteModels.swift`（改）：`QuickNoteEntry` 追加可选 `source: QuickNoteSource`（缺省 `.reading`，v1 条目解析结果不变）；新增 `QuickNoteSource` 与 `ContextMode`。
  - `Models/NonReadingModels.swift`（新）：`NonReadingArchiveTarget`（`.flash` / `.agentConversation(topic:)`）与归档文档包装。
  - `Parsing/BookMarkdownCodec.swift`（改）：元数据注释解析支持可选 `source=` / `app=` 键；`renderEntry` 按来源输出对应键；无 `source` 的旧注释与 `readfloat:` 前缀行为保持原样。
  - `Storage/NonReadingNoteRepository.swift`（新）：实现 `NonReadingNoteStoring`，复用 `BookMarkdownCodec` + `FilenameSanitizer` + `NSFileCoordinator` 原子写入，落点为 `闪念.md` 或 `<主题>.md`。
  - `Prompt/NonReadingPromptAssembler.swift`（新）：实现 `NonReadingPromptAssembling`，产出「来源 + 时间 + 正文」的纯 Markdown 复制文本。

- **`ContextCapture`（系统层，协议可 Mock）**
  - `ContextCaptureProtocols.swift`（改）：新增 `ResolvedContext` 与 `ForegroundContextResolving`。
  - `ContextCaptureService.swift`（改）：实现 `resolveForegroundContext()`——先走既有 `captureActiveReadingContext()`；结果为 `isFallbackUnclassified`（不构成受支持的阅读上下文）时**丢弃窗口标题**，返回 `.nonReading(appName:bundleIdentifier:)`。不新增 AX / AppleScript 调用或权限类型。

- **`FloatUI`（界面与编排）**
  - `QuickNoteViewModel.swift`（改）：新增 `contextMode`、`agentTopic`、`resolvedContext` 状态；`refreshReadingContextAndEntries()` 按模式分支（闪念模式直接跳过 `contextCapturer`，零 AX / AppleScript 调用）；落盘、未整理列表与复制按当前归档目标路由。
  - `QuickNotePanelView.swift`（改）：元数据条新增「跟随应用 / 闪念」分段开关；非阅读降级时把「书名」输入替换为「会话主题」输入并显示来源标签。

- **`Infrastructure`（偏好）**
  - `UserDefaultsPreferencesStore.swift`（改）：`AppPreferences` 追加 `contextMode`、`agentTopicDraft`，用 `decodeIfPresent` 兜底默认值，旧偏好数据无损解码。

呼出 → 归档数据流：

```mermaid
flowchart TD
    A[快捷键呼出浮窗] --> B{contextMode}
    B -- 闪念 --> C[不调用 ContextCapture<br/>target = .flash]
    B -- 跟随应用 --> D[ContextCaptureService<br/>resolveForegroundContext]
    D -- .reading --> E[既有 v1/v1.5 路径<br/>BookNoteRepository]
    D -- .nonReading --> F[target = .agentConversation<br/>topic = 应用名 或用户改写]
    D -- .none --> G[来源记为 Agent 对话<br/>不猜窗口标题]
    C --> H[QuickNoteViewModel 防抖落盘]
    F --> H
    G --> H
    E --> I[BookMarkdownCodec 序列化]
    H --> J[NonReadingNoteRepository<br/>闪念.md 或 主题.md 原子写入]
    I --> K[既有按书归档]
```

## 2. 接口契约与对外集成

### 2.1 数据模型
```swift
// NoteCore/Models/NoteModels.swift（扩展）
public enum QuickNoteSource: Equatable, Sendable {
    case reading                              // v1 / v1.5 单书条目（缺省）
    case flash                                // 闪念
    case agentConversation(appName: String)   // 非阅读应用降级
}

public enum ContextMode: String, Codable, Equatable, Sendable {
    case followFrontmost = "follow_frontmost"
    case flash = "flash"
}

public struct QuickNoteEntry {
    // 既有字段保持不变：id / createdAt / chapter / quote / thought / status
    public var source: QuickNoteSource = .reading   // 新增
}

// NoteCore/Models/NonReadingModels.swift（新增）
public enum NonReadingArchiveTarget: Equatable, Sendable {
    case flash                                     // → 闪念.md
    case agentConversation(topic: String)          // → <FilenameSanitizer(topic)>.md
}
```

元数据注释扩展（沿用二级小标题 + 隐形 HTML 元数据注释 + 正文结构）：

| 条目来源 | 二级小标题 | 元数据注释键值 | 落点 |
|---|---|---|---|
| 读书（缺省） | `## 时间 · 章节` | `id=… status=…`（与现状完全一致） | 按书 `.md` |
| 闪念 | `## 时间` | `id=… status=… source=flash` | `闪念.md` |
| Agent 对话 | `## 时间` | `id=… status=… source=agent app=<URL 编码应用名>` | `<主题>.md` |

- 无 `source=` 的旧条目一律按 `.reading` 解析，`readfloat:` 前缀注释继续兼容（ADR-007）。
- 非读书条目无原文引用（`quote` 为 nil），序列化时不输出引用块；二级小标题不写章节。
- Frontmatter 复用现有结构：`book` 键承载**归档名**（`闪念` 或会话主题），不新增键，保证 `BookMarkdownCodec` 无损解析与 `extraFrontmatterLines` 保留能力零改动。
- **两个 `book` 不要混淆**：REQ-202 所说「不写入 `book` 字段」指的是前台采集上下文模型 `ReadingContext.bookTitle`（书名）保持为空、绝不填窗口标题；而归档文件 frontmatter 的 `book` 键写的是归档名（`闪念` / 会话主题）。两者位于不同层，互不冲突。

### 2.2 对外接口与相邻模块对接
```swift
// NoteCore：非读书归档读写（零 UI / 系统依赖）
public protocol NonReadingNoteStoring: Sendable {
    func loadDocument(target: NonReadingArchiveTarget, in directory: URL) throws(NoteStorageError) -> BookNoteDocument?
    func upsertEntry(_ entry: QuickNoteEntry, target: NonReadingArchiveTarget, in directory: URL) throws(NoteStorageError) -> BookNoteDocument
    func unorganizedEntries(target: NonReadingArchiveTarget, in directory: URL) throws(NoteStorageError) -> [QuickNoteEntry]
}

// NoteCore：非读书条目复制文本组装
public protocol NonReadingPromptAssembling: Sendable {
    func assemble(entries: [QuickNoteEntry], mode: CopyMode, currentEntryID: String?, template: String) -> String
}

// ContextCapture：前台上下文判定
public enum ResolvedContext: Equatable, Sendable {
    case reading(ReadingContext)
    case nonReading(appName: String, bundleIdentifier: String?)
    case none
}

public protocol ForegroundContextResolving: Sendable {
    func resolveForegroundContext() async -> ResolvedContext
}
```

对接与错误语义：

| 调用方 → 被调方 | 约定 | 错误语义 |
|---|---|---|
| `FloatUI.QuickNoteViewModel` → `ForegroundContextResolving` | 仅在「跟随应用」模式调用；「闪念」模式绝不调用 | 不抛错；取不到前台应用返回 `.none`，来源记为「Agent 对话」且不写 `book` 字段 |
| `FloatUI.QuickNoteViewModel` → `NonReadingNoteStoring` | 归档目标由 `contextMode` + `agentTopic` 决定 | 沿用 `NoteStorageError`（`.directoryUnavailable` / `.readFailed` / `.writeFailed`），ViewModel 落为 `saveState = .error` 并保留当前输入 |
| `FloatUI.QuickNoteViewModel` → `NonReadingPromptAssembling` | 仅非读书条目走此路径；读书条目继续用 `PromptAssembling` | 无条目时返回固定提示，与 v1 文案语义一致 |
| `AppDelegate` → `NonReadingNoteRepository` / `NonReadingPromptAssembler` | 与 `BookNoteRepository` / `PromptAssembler` 并列注入 `QuickNoteViewModel` | 无 |
| `FloatUI` ↔ `AppPreferences` | 新增 `contextMode`、`agentTopicDraft`，`decodeIfPresent` 兜底默认（`followFrontmost` / 空串） | 旧偏好 JSON 无损解码，既有键语义不变 |

- `QuickNoteViewModel` 初始化签名追加 `nonReadingStore: NonReadingNoteStoring` 与 `nonReadingAssembler: NonReadingPromptAssembling`，用于测试注入 Mock。
- 历史 `未归类.md`：`BookMarkdownCodec` 仍能解析其内容（只读兼容），但新写入路径永不指向该文件。

### 2.3 用户操作路径与交互契约（仅前端/GUI/交互模块填写，纯后端可删）
| 功能点 | 触发入口 | 操作流 / 页面反应 | 成功态 | 失败 / 边界态 |
|---|---|---|---|---|
| 切换上下文模式 | 元数据条「跟随应用 / 闪念」分段开关 | 点选即切换，立即写入 `AppPreferences.contextMode`，无确认弹窗、无额外输入步骤 | 收起再唤出仍保持上次模式（AC-201）；目标归档随模式即时切换 | 不触碰磁盘笔记库；不增加呼出延迟 |
| 闪念记录 | 「闪念」模式下的浮窗正文区 | 章节与主题输入隐藏，仅保留正文区；输入即防抖落盘 | 条目追加写入 `闪念.md`，全程无权限提示与 AX / AppleScript 调用（AC-202） | 空白输入不落盘、不建空文件（AC-210）；目录不可用给出可读提示且保留输入（AC-212） |
| 非阅读应用降级 | 「跟随应用」模式下唤出（前台为 Claude Code / ChatGPT 等） | 头部「书名」输入替换为「会话主题」（默认取应用名），并显示来源标签「Agent 对话 · <应用名>」 | 条目写入 `<主题>.md`，不出现窗口标题当书名的条目，不写 `未归类.md`（AC-203） | 前台应用名不可得时来源显示「Agent 对话」，不猜窗口标题 |
| 改写会话主题 | 头部「会话主题」输入 | 编辑即更新 `agentTopicDraft` 并切换归档目标 | 后续条目写入新主题文件；文件名经 `FilenameSanitizer` 清洗（AC-209） | 主题空白时回退为来源应用名，不生成空文件名、不建目录 |
| 一键复制 | 底部复制按钮（全部未整理 / 当前条目） | 按当前归档目标调用 `NonReadingPromptAssembling` | 剪贴板为含来源、时间与想法正文的纯 Markdown（AC-205） | 无未整理条目时沿用 v1 语义的提示文案 |
| 读书场景 | 前台为微信读书 / Typora 且「跟随应用」 | 走 v1 / v1.5 既有头部与落盘路径 | 与冻结行为完全一致（AC-213），老用户升级后默认仍是「跟随应用」 | 不出现模式切换导致的权限提示变化 |

## 3. 架构合规检查与局部 ADR
- **架构合规检查**：
  - 依赖方向符合 `docs/architecture.md` 单向依赖：`FloatingShell` → `FloatUI` → `ContextCapture` & `NoteCore`；本设计未新增反向依赖，未让 `NoteCore` 引入任何 UI / AppKit / 剪贴板 / 系统采集依赖。
  - 纯逻辑全部下沉 `NoteCore`（来源字段、无引用条目序列化、`闪念.md` / `<主题>.md` 归档读写、复制文本组装，可 `swift test` 覆盖）；前台应用判定留在 `ContextCapture`；界面状态与持久化留在 `FloatUI` / `Infrastructure`。
  - 未越界修改其他模块内部实现：`BookMarkdownCodec`、`AppPreferences`、`QuickNoteViewModel` 均为向后兼容的增量扩展，v1 单书与 v1.5 白板路径的既有行为保持不变（NG-06）。
- **局部技术决策**：见 [ADR-009](../../decisions/009-non-reading-entry-source-and-archive.md)（非读书条目的来源编码 `source=` / `app=` 可选键、`闪念.md` 与 `<主题>.md` 新落点、复用 `book` 字段承载归档名）。其余沿用既有 ADR-005 / 006 / 007 / 008，无新增决策。

## 4. 非功能性约束
- **安全**：「闪念」模式不发起任何 AX / AppleScript 调用，也不触发权限探测（REQ-203 / AC-202）；不新增权限类型、不新增第三方依赖；主题文件名经 `FilenameSanitizer` 清洗，并复用 `BookNoteRepository.resolvedFileURL` 的目录前缀校验，防止相对路径越出笔记目录。
- **性能**：模式切换只做内存状态 + `UserDefaults` 写入；「跟随应用」判定复用既有 `captureActiveReadingContext()` 单次调用，不新增同步 AX / 磁盘等待；落盘沿用 500ms 防抖与 `NSFileCoordinator` 原子写入；空载不新增定时器或轮询（AC-207 / AC-208）。
- **错误处理策略**：读写失败沿用 `NoteStorageError`，ViewModel 统一落为 `saveState = .error("无法写入笔记目录：…")` 并保留 `currentEntry` 内容；空白条目沿用 `QuickNoteEntry.isEmpty` 提前返回，不创建文件、不追加空条目（AC-210）；历史 `未归类.md` 不迁移、不删除、不重写，仅保证既有解析兼容（AC-206）。

## 5. 集成验证点（对应集成测试）
- [ ] **模式记忆（AC-201）**：`QuickNoteViewModel` 注入测试 suite 的 `UserDefaultsPreferencesStore`，切到「闪念」后重建 ViewModel，`contextMode` 仍为 `.flash` 且呼出流程不调用 `ContextCapturing`。
- [ ] **闪念零权限（AC-202）**：注入 `ContextCapturing` Mock，断言 `captureActiveReadingContext` / `captureSelectedText` 调用次数为 0，条目落盘到 `闪念.md` 且无 `permissionBannerMessage`。
- [ ] **非阅读降级（AC-203）**：注入 `FrontmostAppProviding` Mock 返回 Claude / ChatGPT，`resolveForegroundContext()` 返回 `.nonReading`；`bookTitle` 不出现窗口标题，目标文件不是 `未归类.md`。
- [ ] **NoteCore 单测（AC-204 / AC-205 / AC-209 / AC-211）**：`BookMarkdownCodec` 新旧注释互读（含 `readfloat:` 前缀）、`NonReadingNoteRepository` 无损追加与手写段落保留、`FilenameSanitizer` 对中文/空格/非法字符主题的清洗、`NonReadingPromptAssembler` 输出含来源 / 时间 / 正文的纯 Markdown。
- [ ] **空白与目录不可用（AC-210 / AC-212）**：空条目不上文不建文件；目录只读时 `saveState == .error` 且 `currentEntry.thought` 不被清空。
- [ ] **读书回归（AC-213）**：微信读书 / Typora Mock 下 `resolveForegroundContext()` 返回 `.reading`，既有 v1 / v1.5 测试套件全绿（`NoteCore` `swift test` + `FloatJotAppTests`）。
- [ ] **历史文件只读兼容（AC-206）**：目录中存在历史 `未归类.md` 时可被 `BookMarkdownCodec` 正常解析，写入后内容字节不变。
- [ ] **实机验收**：`FloatJot.app` 在 Claude Code / ChatGPT 前台，以及未授予辅助功能权限的环境下手工过 AC-201 / AC-202 / AC-203 / AC-206。
