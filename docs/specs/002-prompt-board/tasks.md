# [002-prompt-board] 任务拆分与编排（Tasks）

- 状态：已冻结（2026-12-11）
- 关联规范：[proposal.md](./proposal.md) · [design.md](./design.md)

## 1. 总览与编排
- **任务总数**：5
- **执行顺序**：
  - 批次 1（可并行）：Task 1、Task 2
  - 批次 2（依赖批次 1，可并行）：Task 3、Task 4
  - 批次 3（依赖批次 2）：Task 5

## 2. 任务清单
### Task 1：NoteCore 白板内核（引用解析/展开 + 章节定位 + 草稿模型）
- **描述**：在 `NoteCore` 实现白板全部纯逻辑：引用标记模型、复制模式、引用解析与渲染、Markdown 章节定位、草稿持久化协议，零 UI/系统依赖。
- **输入**：`design.md` 2.1 / 2.2 的数据模型与接口签名；`proposal.md` REQ-105 / REQ-106 / REQ-107。
- **输出（交付物）**：`ReferenceMark`、`PromptCopyMode`、`PromptBoardDraft` 模型；`PromptRenderer`（`parseReferences` + `render`，含 `template` 参数与 `fileLoader` 注入）；`MarkdownHeadingLocator`（`chapterTitle` + `sectionBody`）；`PromptBoardDraftStoring` 协议。
- **前置依赖**：无（承接已冻结 v1 `NoteCore`）。
- **验收标准（含单元测试）**：
  - [ ] `swift test` 全绿，新增用例覆盖：`@绝对路径#章节标题` 解析、无章节 `@路径`、多引用、引用/展开两种渲染、章节定位正常/章节缺失/文件缺失、中文路径与特殊字符。
  - [ ] 不引入 `AppKit`/`SwiftUI`/剪贴板/快捷键依赖（保持 `NoteCore` 红线）。

### Task 2：ContextCapture Typora 上下文采集
- **描述**：新增 `MarkdownDocumentContext` 模型与 `MarkdownEditorContextProviding` 协议；实现 `TyporaContextCapturer`：AX `kAXDocumentAttribute` 读完整路径 + AppleScript `name of window` 读文件名兜底 + 复用 v1 `SelectionCapturer` 读选中文本；封装权限状态检测。
- **输入**：`design.md` 2.1 / 2.2 的上下文模型与协议；[探针结论](../../research/002-prompt-board-typora-ax-probe.md)。
- **输出（交付物）**：`TyporaContextCapturer` 实现，产出 `MarkdownDocumentContext { filePath, fileName, selectedText }`。
- **前置依赖**：无（复用 v1 `SelectionCapturer` 与权限封装）。
- **验收标准（含单元测试）**：
  - [ ] 在 `FloatJot.app` 内实测 AX `kAXDocumentAttribute` 是否返回 Typora 文档路径（探针待验证项）；不可用时降级为 AppleScript 文件名。
  - [ ] 权限缺失/非 Typora 前台时返回空上下文、不崩溃。
  - [ ] 选中文本走 AX 直读 + `Cmd+C` 降级（复用 v1 逻辑）。

### Task 3：FloatUI 白板 UI 与 ViewModel
- **描述**：实现 `PromptBoardViewModel`（`draftText` / `copyMode` / `templateText` / `insertReference` / `copyToPasteboard` / `autosaveIfNeeded` / `resetDraft`）；浮窗新增「速记 / 白板」标签切换；白板编辑区用 `NSTextView` 桥接保证中文 IME 稳定；复制按钮 + 引用/展开模式切换。
- **输入**：`design.md` 1 / 2.2 / 2.3；Task 1 的 `NoteCore` 接口；Task 2 的采集协议。
- **输出（交付物）**：白板标签页可用，草稿自动保存，插入引用，两种复制模式。
- **前置依赖**：Task 1、Task 2。
- **验收标准（含单元测试）**：
  - [ ] 切标签不丢内容；输入防抖自动保存到 `Application Support/FloatJot/PromptBoard/draft.txt`，重启原样恢复。
  - [ ] 插入引用闭环：Typora 选中文本 + 快捷键 → 白板插入 `@绝对路径#章节标题`，不粘贴原文。
  - [ ] 引用模式/展开模式复制结果正确；`NSTextView` 中文输入正常。

### Task 4：偏好设置扩展
- **描述**：偏好设置页新增「默认复制模式（引用/展开）」「白板草稿保存位置展示/重置」「白板自定义模板文本」；补齐读取 Typora 路径所需的「辅助功能」权限缺失提示与系统设置跳转。
- **输入**：`design.md` 2.3；`proposal.md` REQ-108。
- **输出（交付物）**：偏好设置页三项白板设置 + 权限引导。
- **前置依赖**：Task 3（ViewModel 提供 `resetDraft` / `templateText` / `copyMode`）。
- **验收标准（含单元测试）**：
  - [ ] 修改默认复制模式 / 模板 / 重置草稿即时生效并持久化。
  - [ ] 权限缺失提示 + 系统设置跳转入口可用。

### Task 5：FloatingShell 快捷键复用 + 端到端集成
- **描述**：在白板态复用摘录快捷键触发「插入引用」；完成 `design.md` 第 5 节集成验证点与 `proposal.md` E2E 验收。
- **输入**：`design.md` 第 5 节；Task 3、Task 4。
- **输出（交付物）**：快捷键在速记/白板两态各司其职；集成测试通过。
- **前置依赖**：Task 3、Task 4。
- **验收标准（含单元测试）**：
  - [ ] 完成 `design.md` 第 5 节 7 条集成验证点（AC-101~106、AC-109~112）。
  - [ ] 完成 `proposal.md` E2E 验收（AC-101~112，含性能 AC-107/108）。

## 3. 阶段收尾检查
- [ ] 完成 `design.md` 中的集成测试验证
- [ ] 完成 `proposal.md` 中的 E2E 端到端验收
- [ ] 产出 `verification.md` 并完成人工 / 独立验证代理证据签收（防共谋抽查）
- [ ] 若本模块调整了全局模块边界或接口，已同步更新 `docs/architecture.md` 与 `docs/decisions/`（无变更可跳过）
- [ ] 标记本模块 `proposal.md`、`design.md`、`tasks.md`、`verification.md` 为「已冻结」，并同步 `docs/status.md`
