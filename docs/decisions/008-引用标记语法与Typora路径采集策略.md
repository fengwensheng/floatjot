# 008 引用标记语法与 Typora 路径采集策略
- 日期：2026-12-10
- 状态：已采纳

## 背景
在 `002-prompt-board`（v1.5 Prompt 白板）架构设计阶段，通过只读技术探针（见 [002-prompt-board-typora-ax-probe.md](../research/002-prompt-board-typora-ax-probe.md)）对 Typora 的应用形态与系统采集能力进行了验证，发现两项需明确拍板的关键局部选型：引用标记的章节匹配语法，以及 Typora 文档完整路径的采集与降级策略。

## 决定
1. **引用标记语法采用 `@绝对路径#章节标题文本`**：
   - 引用标记由 `@` + 本地 `.md` 文件绝对路径 + 可选的 `#章节标题文本` 组成（如 `@/Users/foo/调研报告.md#竞品对比`）；
   - 章节通过 Markdown 标题文本匹配（若标题本身带有 `3.2` 等编号则原样保留），**不依赖编号解析**，修正 `proposal.md` REQ-104 样例中 `#3.2 竞品对比` 的编号假设。
2. **Typora 全路径采集采用「AX `kAXDocumentAttribute` 优先 + AppleScript 文件名兜底 + 手动补路径」**：
   - 首选通过 `AXUIElement` 读取前台 Typora 窗口的 `kAXDocumentAttribute`（`NSDocument` 窗口标准属性，返回文件 URL 并转为本地路径）；
   - 若权限缺失或 `kAXDocumentAttribute` 不可用（需在 `FloatJot.app` 实机环境下验证），自动降级使用 AppleScript `name of window` 获取文件名作为提示展示，并引导用户手动填写/粘贴完整路径（对应 AC-106 / AC-110）；
   - 选中文本采集直接复用 v1 `ContextCapture.SelectionCapturer`（AX `kAXSelectedTextAttribute` 直读 + `Cmd+C` 剪贴板快照降级），不另造轮子。

## 理由
- Markdown 调研报告的标题往往不带数字编号（如 `## 竞品对比`），基于标题文本本身定位既通用又简单，且 `MarkdownHeadingLocator` 纯逻辑下沉至 `NoteCore` 后可完全通过 `swift test` 覆盖。
- 探针实测表明 Typora 是原生 Cocoa + WebKit 文档型应用，但其 AppleScript 的 `document.path` 属性残缺（返回 `-1728`），仅 `name of window` 可稳定拿到文件名；而编辑区由 WebKit 渲染，AX 不会直接暴露「当前章节」。因此「AX 取路径 + 选区文本 → `NoteCore` 在 `.md` 原文中向前查找最近标题」是侵入最小且可测试的路径。

## 影响
- `NoteCore` 新增 `ReferenceMark`、`PromptRenderer`、`MarkdownHeadingLocator`、`PromptBoardDraft` 与 `PromptBoardDraftStoring`，保持零 UI / 系统依赖红线。
- `ContextCapture` 新增 `TyporaContextCapturer`（遵循 `MarkdownEditorContextProviding` 协议），与 `FloatUI` 之间通过协议解耦，便于单元测试 Mock。
- 实机验收（`verification.md`）需重点验证 `FloatJot.app` 在获得辅助功能权限后，`kAXDocumentAttribute` 对 Typora 窗口路径的真实返回表现。
