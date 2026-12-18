# [003-non-reading-capture] 任务拆分与编排（Tasks）

- 状态：已冻结（2026-12-18）
- 关联规范：[proposal.md](./proposal.md) · [design.md](./design.md)

## 1. 总览与编排
- **任务总数**：5
- **执行顺序**：
  - 批次 1（可并行）：Task 1（`NoteCore` 内核）、Task 2（`ContextCapture` 前台判定）
  - 批次 2（依赖批次 1）：Task 3（`Infrastructure` 偏好与组合根注入）
  - 批次 3（依赖批次 2）：Task 4（`FloatUI` ViewModel 模式编排）
  - 批次 4（依赖批次 3）：Task 5（浮窗元数据条交互 + 端到端集成与实机验收）
- **分层红线**：Task 1 只动 `NoteCore`（零 UI / 系统依赖，`swift test` 覆盖）；Task 2 只动 `ContextCapture`；Task 3 动 `Infrastructure` 与 `AppDelegate`；Task 4 / 5 只动 `FloatUI` 与测试。

## 2. 任务清单
### Task 1：NoteCore 非读书条目模型与归档内核
- **描述**：在 `NoteCore` 落地非读书条目纯逻辑：`QuickNoteEntry` 追加可选 `source: QuickNoteSource`（缺省 `.reading`）、新增 `ContextMode` 与 `NonReadingArchiveTarget`；`BookMarkdownCodec` 元数据注释支持可选 `source=` / `app=` 键（无 `source` 的旧注释与 `readfloat:` 前缀保持兼容）；新增 `NonReadingNoteRepository`（落点 `闪念.md` / `<主题>.md`，复用 `FilenameSanitizer`、`NSFileCoordinator` 原子写入、目录前缀校验、无损追加、永不写 `未归类.md`）与 `NonReadingPromptAssembler`（来源 + 时间 + 正文纯 Markdown）。
- **输入**：`design.md` 2.1 / 2.2；[ADR-009](../../decisions/009-non-reading-entry-source-and-archive.md)；`proposal.md` REQ-204 / REQ-205 / REQ-206 / REQ-207。
- **输出（交付物）**：`Models/NoteModels.swift` 扩展、`Models/NonReadingModels.swift`、`Parsing/BookMarkdownCodec.swift` 扩展、`Storage/NonReadingNoteRepository.swift`、`Prompt/NonReadingPromptAssembler.swift` 及对应 `NoteCoreTests`。
- **前置依赖**：无（承接已冻结 v1 / v1.5 `NoteCore`）。
- **验收标准（含单元测试）**：
  - [ ] `Packages/NoteCore && swift test` 全绿，新增用例覆盖：无章节无引用条目读写、`source=flash` / `source=agent app=<URL 编码>` 序列化与解析往返、旧注释（无 `source`）解析为 `.reading`、`readfloat:` 前缀兼容。
  - [ ] `闪念.md` 与 `<主题>.md` 无损追加：外部手改段落保留（AC-211）、主题含中文/空格/非法字符经 `FilenameSanitizer` 清洗后可再次读取（AC-209）、空白条目不建文件（AC-210）、路径不得越出笔记目录。
  - [ ] `NonReadingPromptAssembler` 输出含来源 / 时间 / 正文的纯 Markdown，支持 `全部未整理` 与 `当前条目` 两种模式（AC-205）。
  - [ ] `grep -rnE "import (AppKit|SwiftUI|Cocoa|KeyboardShortcuts|ApplicationServices)" Packages/NoteCore/Sources` 无命中（保持零 UI / 系统依赖红线）。

### Task 2：ContextCapture 前台上下文降级判定
- **描述**：新增 `ResolvedContext`（`.reading` / `.nonReading(appName:bundleIdentifier:)` / `.none`）与 `ForegroundContextResolving` 协议；在 `ContextCaptureService` 实现 `resolveForegroundContext()`：先调用既有 `captureActiveReadingContext()`，非兜底结果返回 `.reading`；结果为 `isFallbackUnclassified` 时**丢弃窗口标题**返回 `.nonReading`；取不到前台应用返回 `.none`。不新增 AX / AppleScript 调用或权限类型。
- **输入**：`design.md` 2.1 / 2.2；`proposal.md` REQ-202 / REQ-203。
- **输出（交付物）**：`ContextCaptureProtocols.swift` 协议与枚举、`ContextCaptureService.swift` 实现、`FloatJotAppTests` 新增用例（注入 `FrontmostAppProviding` Mock）。
- **前置依赖**：无。
- **验收标准（含单元测试）**：
  - [ ] 微信读书 / Typora Mock 下返回 `.reading(...)`，`ReadingContext.bookTitle` 与既有一致（AC-213）。
  - [ ] Claude / ChatGPT 等非阅读应用 Mock 下返回 `.nonReading(appName:bundleIdentifier:)`，且不含任何窗口标题（AC-203）；前台缺失返回 `.none`。
  - [ ] 既有 `captureActiveReadingContext()` / `captureSelectedText()` 行为与调用点不变，不新增权限探测（REQ-203）。

### Task 3：Infrastructure 偏好字段与组合根注入
- **描述**：`AppPreferences` 追加 `contextMode`、`agentTopicDraft`（`decodeIfPresent` 兜底默认 `followFrontmost` / 空串，既有键语义不变）；在 `AppDelegate` 组合根创建并注入 `NonReadingNoteRepository`、`NonReadingPromptAssembler` 与 `ForegroundContextResolving`。
- **输入**：`design.md` 1 / 2.2；`proposal.md` REQ-208；Task 1、Task 2 交付物。
- **输出（交付物）**：`UserDefaultsPreferencesStore.swift` 扩展、`FloatJotApp.swift` 组合根注入、偏好往返与旧数据解码单测。
- **前置依赖**：Task 1、Task 2。
- **验收标准（含单元测试）**：
  - [ ] 旧偏好 JSON（无新字段）解码成功并落到默认值；新字段写入后可读回（AC-201 状态记忆基础）。
  - [ ] 模式与主题草稿只写 `UserDefaults` / 应用支持目录，不写入用户 Markdown 笔记库（REQ-208）。
  - [ ] `xcodebuild -scheme FloatJot ... build` 通过（组合根注入无缺参）。

### Task 4：FloatUI ViewModel 模式编排（落盘 / 未整理列表 / 复制路由）
- **描述**：`QuickNoteViewModel` 新增 `contextMode`、`agentTopic`、`resolvedContext` 状态；`refreshReadingContextAndEntries()` 按模式分支（闪念模式直接跳过 `contextCapturer`，零 AX / AppleScript 调用）；落盘、未整理列表与复制按当前归档目标路由到 `NonReadingNoteStoring` / `NonReadingPromptAssembling`；主题空白回退来源应用名；读写失败沿用 `NoteStorageError` 落为 `saveState = .error` 并保留当前输入。
- **输入**：`design.md` 1 / 2.2 / 4；Task 1～Task 3 交付物。
- **输出（交付物）**：`QuickNoteViewModel.swift` 扩展（含初始化签名追加 `nonReadingStore` / `nonReadingAssembler` / 前台判定协议）、`FloatJotAppTests` 新增集成用例。
- **前置依赖**：Task 1、Task 2、Task 3。
- **验收标准（含单元测试）**：
  - [ ] 闪念模式：`ContextCapturing` Mock 调用次数为 0、无 `permissionBannerMessage`，条目落盘 `闪念.md`（AC-202）；切换并重建 ViewModel 后 `contextMode` 仍为 `.flash`（AC-201）。
  - [ ] 跟随应用 + 非阅读 Mock：落 `<主题>.md`、不写 `未归类.md`、`bookTitle` 为空（AC-203）；主题空白回退应用名，主题含非法字符清洗后落盘（AC-209）。
  - [ ] 目录不可写时 `saveState == .error` 且 `currentEntry.thought` 不被清空（AC-212）；空白条目不落盘不建文件（AC-210）。
  - [ ] 复制路由：非读书条目走 `NonReadingPromptAssembling`，读书条目仍走 `PromptAssembling`（AC-205 / AC-213）。

### Task 5：浮窗元数据条交互 + 端到端集成与实机验收
- **描述**：`QuickNotePanelView` 元数据条新增「跟随应用 / 闪念」分段开关（点选即写入偏好）；非阅读降级时把「书名」输入替换为「会话主题」输入并显示来源标签「Agent 对话 · <应用名>」；闪念模式隐藏章节与主题输入。补齐 `design.md` 第 5 节集成验证点与 `proposal.md` E2E 验收，产出 `verification.md`。
- **输入**：`design.md` 2.3 / 5；`proposal.md` 第 3 节验收标准；Task 4 交付物。
- **输出（交付物）**：`QuickNotePanelView.swift` 界面改动、`design.md` 第 5 节 8 条集成验证点用例、`docs/specs/003-non-reading-capture/verification.md` 待人工签收清单。
- **前置依赖**：Task 4。
- **验收标准（含单元测试）**：
  - [ ] 完成 `design.md` 第 5 节全部集成验证点（AC-201～AC-213）。
  - [ ] `NoteCore` `swift test`、`FloatJotAppTests` `xcodebuild test` 全绿且 Debug `FloatJot.app` 构建成功。
  - [ ] 实机验收在 Claude Code / ChatGPT 前台与未授予辅助功能权限的环境下通过 AC-201 / AC-202 / AC-203 / AC-206。

## 3. 阶段收尾检查
- [ ] 完成 `design.md` 中的集成测试验证
- [ ] 完成 `proposal.md` 中的 E2E 端到端验收
- [ ] 产出 `verification.md` 并完成人工 / 独立验证代理证据签收（防共谋抽查）
- [ ] 若本模块调整了全局模块边界或接口，已同步更新 `docs/architecture.md` 与 `docs/decisions/`（无变更可跳过）
- [ ] 标记本模块 `proposal.md`、`design.md`、`tasks.md`、`verification.md` 为「已冻结」，并同步 `docs/status.md`
