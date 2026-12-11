# [002-prompt-board] 人工 / 独立代理验收操作与反馈清单（Verification）

- 状态：已冻结（2026-12-11）
- 关联规格：[proposal.md](./proposal.md) · [design.md](./design.md) · [tasks.md](./tasks.md)
- 使用方式：聚焦 **5 条** 自动化测试无法覆盖或易共谋的高杠杆实机验证项（重点实测 Typora `kAXDocumentAttribute` 全路径读取、真实中文 IME、双复制模式与权限/边界降级）。执行后在对应条目勾选 `- [x]` 并填写反馈，最后在文末勾选「整体验收结论」并通知 AI 读取处理。

---

## 准备工作

```bash
cd /Users/vincentfeng/Dev/ai/demo/floatjot
open /Users/vincentfeng/Dev/ai/demo/floatjot/.build-xcode/Build/Products/Debug/FloatJot.app
```

> 启动前请先退出旧版正在运行的 FloatJot（如菜单栏图标 → 退出）。由于使用同一个人 `Apple Development` 证书与 Bundle ID（`com.vincentfeng.FloatJot`），已授「辅助功能」权限可直接继承；若首次运行请在偏好设置页确认「辅助功能：已授权」。

---

## 验收项 1：Typora 实机 `kAXDocumentAttribute` 全路径采集 + 快捷键插入章节引用（`AC-102`、`AC-112`）
- **执行方式**：`[人工]`
- **防共谋目标**：本项直接验证技术探针遗留的最大未知项——`FloatJot.app` 拥有「辅助功能」权限后，AX `kAXDocumentAttribute` 能否真实返回 Typora 当前文档的完整路径（含中文/空格路径），以及 `kAXSelectedTextAttribute` / `Cmd+C` 降级能否稳定拿到选区并定位所属章节。
- **关键代码 / 入口**：[TyporaContextCapturer.swift](../../../FloatJotApp/ContextCapture/TyporaContextCapturer.swift) · [MarkdownHeadingLocator.swift](../../../Packages/NoteCore/Sources/NoteCore/Parsing/MarkdownHeadingLocator.swift) · [PromptBoardViewModel.swift](../../../FloatJotApp/FloatUI/PromptBoardViewModel.swift)
- **操作步骤**：
  1. 按 `⌥⇧N` 唤出 FloatJot 浮窗，点击顶部切换到「**Prompt 白板**」标签页，输入几句中文引导语（如 `请帮我审视以下两个章节：`）后按 `Esc` 收起浮窗。
  2. 在 **Typora** 中打开一篇包含多级标题（`#` / `##` / `###`）的本地 `.md` 文档（推荐路径含中文或空格，如 iCloud 笔记目录里的调研报告）。
  3. 用鼠标在某个二级/三级章节正文中选中一小段文字，按下 `⌥⇧E`（一键摘录快捷键，在白板态复用为「插入引用」）。
  4. 观察浮窗是否弹出并停留在「Prompt 白板」页，光标处是否插入了形如 `@/完整路径/文档.md#章节标题` 的引用标记（**不粘贴原文**）。
- **通过标准**：
  - 若 `kAXDocumentAttribute` 返回全路径：白板直接插入 `@<完整路径>#<所在章节标题>`，中文/空格路径无乱码，未粘贴章节原文；
  - 若 Typora 未暴露 `kAXDocumentAttribute`：自动弹出「手动路径」兜底条并提示当前窗口文件名，不崩溃（请在下方反馈如实记录实际走的是全路径还是降级路径）。
- **验收结果**：
  - [x] 通过
  - [ ] 存在问题

> 反馈 / 原始输出或截图路径：

---

## 验收项 2：引用模式 vs 展开模式复制与自定义模板（`AC-103`、`AC-104`、`AC-107`、`AC-109`）
- **执行方式**：`[人工]` + `[终端命令]`
- **防共谋目标**：验证真实本地 `.md` 文件读取、两种复制模式切换的剪贴板真实产物、大文件展开响应流畅度，以及引用目标章节/文件被删除改名时的占位保护。
- **关键代码 / 入口**：[PromptRenderer.swift](../../../Packages/NoteCore/Sources/NoteCore/Prompt/PromptRenderer.swift) · [PromptBoardPanelView.swift](../../../FloatJotApp/FloatUI/PromptBoardPanelView.swift)
- **操作步骤**：
  1. 在白板中保持至少 1 条真实存在的 `@路径#章节` 引用，再手动多写一行指向不存在章节的引用（如 `@/tmp/不存在的文件.md#幽灵章节`）。
  2. 底部模式切到「**引用**」，点「**复制给 AI**」，终端运行 `pbpaste` 检查输出。
  3. 底部模式切到「**展开**」，点「**复制给 AI**」，终端运行 `pbpaste` 检查输出。
  4. 在「偏好设置 → Prompt 白板」中填入一句自定义模板（如 `请以资深架构师视角回答：\n{{prompt}}`），回到白板再点「复制给 AI」检查包裹效果；随后清空模板恢复默认。
- **通过标准**：
  - 「引用」模式：`pbpaste` 原样保留白板文本与 `@路径#章节`；
  - 「展开」模式：真实引用被瞬间（无明显卡顿）替换为对应章节完整原文（到同级/更高级标题为止），不存在的文件/章节替换为明确占位 `[引用文件不存在：...]` / `[引用章节未找到：...]`，不崩溃、不静默吞掉；
  - 填写自定义模板后复制内容正确被模板包裹。
- **验收结果**：
  - [x] 通过
  - [ ] 存在问题

> 反馈 / 原始输出或截图路径：2条均没能替换，只是开头多了一个：“ [引用章节未找到：”
> **修复说明（2026-12-10）**：`PromptRenderer.parseReferences` 放开 `@/` 前置字符限制（天然免疫邮箱），并改为按成对括号计数（`()`、`（）`、`[]`、`【】`、`「」`、`《》`、`{}`），不再把中文标题中常见的顿号 `、`、问号 `？`、感叹号 `！` 或闭合括号误判为章节终止符；同时在 `MarkdownHeadingLocator` 新增内联 Markdown 剥离匹配与行内正文最长标题前缀匹配兜底，避免章节标题被截断或行内紧跟正文时匹配失败。已补回归单测。
> **复验确认（2026-12-11）**：实机 `pbpaste` 验证引用模式、展开模式（含中文顿号/全角括号/反引号标题精准截断 + 不存在文件 `[引用文件不存在：...]` 占位）与自定义模板包裹全部符合预期。

---

## 验收项 3：双标签无感切换、中文 IME 稳定性与草稿跨重启恢复（`AC-101`、`AC-108`）
- **执行方式**：`[人工]` + `[终端命令]`
- **防共谋目标**：验证真实 `NSTextView` 桥接下中文拼音输入法候选框与光标位置追踪不被状态刷新打断，以及「速记 / Prompt 白板」双标签互不干扰、草稿落盘到 `Application Support/FloatJot/PromptBoard/draft.txt` 且不污染用户 Markdown 笔记库。
- **关键代码 / 入口**：[NativeTextView.swift](../../../FloatJotApp/FloatUI/NativeTextView.swift) · [QuickNotePanelView.swift](../../../FloatJotApp/FloatUI/QuickNotePanelView.swift) · [PromptBoardDraftStore.swift](../../../Packages/NoteCore/Sources/NoteCore/Storage/PromptBoardDraftStore.swift)
- **操作步骤**：
  1. 在「Prompt 白板」用中文输入法连续输入两段文字并插入引用，中途切回「速记」标签页写一句速记，再切回「Prompt 白板」确认两边内容均未丢失。
  2. 按 `Esc` 收起浮窗，从菜单栏彻底**退出 FloatJot**，然后重新 `open` 启动 FloatJot。
  3. 终端检查草稿文件落盘位置与内容：
     ```bash
     cat "$HOME/Library/Application Support/FloatJot/PromptBoard/draft.txt"
     ```
  4. 唤出浮窗切到「Prompt 白板」，确认草稿原样恢复；切回「速记」确认 v1 速记功能（快捷键 `⌥⇧E` 在浏览器摘录）完全不受影响。
- **通过标准**：中文 IME 候选框与 `Cmd+A/C/V/Z` 正常；切标签、收起、重启后白板内容完整恢复；草稿仅存于 `Application Support/FloatJot/PromptBoard/draft.txt`，未写入用户笔记目录；v1 速记无回归。
- **验收结果**：
  - [x] 通过
  - [ ] 存在问题

> 反馈 / 原始输出或截图路径：无法插入，提示“未检测到选中文本...”
> **修复说明（2026-12-10）**：根因是浮窗处于 `keyWindow` 态时点击面板内「插入章节引用」，旧逻辑从 `systemWide` 读焦点和发 `Cmd+C` 都落到了 FloatJot 自身输入框。现已改为：① `SystemAXDocumentReader` 按目标编辑器 `pid` 直读 `AXApplication` 聚焦元素与 `AXWebArea` 选区；② 若仍为空且 FloatJot 自身持有焦点，短暂切焦回 Typora 执行 `SelectionCapturer`（`Cmd+C` + 原剪贴板还原）后再自动恢复浮窗焦点并插入光标处。已补回归单测。

---

## 验收项 4：非 Markdown 编辑器降级、手动补路径、偏好设置与清空草稿（`AC-106`、`AC-110`、`AC-111`、`REQ-108`）
- **执行方式**：`[人工]`
- **防共谋目标**：验证非 Typora 前台、空选区、空白板等边界场景不崩溃且不产生垃圾内容，以及偏好设置中「默认复制模式 / 草稿路径展示与清空 / 权限引导」真实可用。
- **关键代码 / 入口**：[SettingsView.swift](../../../FloatJotApp/FloatUI/SettingsView.swift) · [PromptBoardPanelView.swift](../../../FloatJotApp/FloatUI/PromptBoardPanelView.swift)
- **操作步骤**：
  1. 切到 Finder 或任意非 Markdown 应用，在白板态按 `⌥⇧E`（或点击白板顶部「插入章节引用」），观察是否弹出「手动路径」输入栏与清晰降级提示。
  2. 点击「选择…」选取一个本地 `.md` 文件并点「插入」，验证手动引用成功插入。
  3. 打开「偏好设置 → Prompt 白板」：切换默认复制模式、点击「在访达中打开」核对草稿目录、点击「清空草稿」确认有二次弹窗且确认后白板内容与 `draft.txt` 同步清空。
  4. 在空白板状态下确认「复制给 AI」按钮禁用（不往剪贴板写垃圾内容）。
- **通过标准**：非 Markdown 编辑器优雅降级为手动路径；偏好设置三项配置即时生效且重启保留；清空草稿有二次确认；空白板不产生垃圾剪贴板内容。
- **验收结果**：
  - [x] 通过
  - [ ] 存在问题

> 反馈 / 原始输出或截图路径：

---

## 验收项 5：架构红线与自动化测试终端核查（`AC-105`）
- **执行方式**：`[终端命令]`
- **防共谋目标**：确保 `NoteCore` 严守零 UI/系统依赖红线，且 `NoteCore` 与 `FloatJotAppTests` 全量自动化测试与构建 100% 通过。
- **关键代码 / 入口**：[Package.swift](../../../Packages/NoteCore/Package.swift) · [PromptBoardCoreTests.swift](../../../Packages/NoteCore/Tests/NoteCoreTests/PromptBoardCoreTests.swift) · [PromptBoardIntegrationTests.swift](../../../FloatJotAppTests/PromptBoardIntegrationTests.swift)
- **操作步骤**：
```bash
cd /Users/vincentfeng/Dev/ai/demo/floatjot/Packages/NoteCore && swift test
! grep -rnE "import (AppKit|SwiftUI|Cocoa|KeyboardShortcuts|ApplicationServices)" /Users/vincentfeng/Dev/ai/demo/floatjot/Packages/NoteCore/Sources
xcodebuild -project /Users/vincentfeng/Dev/ai/demo/floatjot/FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath /Users/vincentfeng/Dev/ai/demo/floatjot/.build-xcode -scmProvider system test
```
- **通过标准**：三条命令均以退出码 `0` 结束，无任何失败或跳过用例。
- **验收结果**：
  - [x] 通过（已于 2026-12-10 复验全绿：`NoteCore` 14/14 通过、零 UI/系统依赖红线通过、`FloatJotAppTests` 26/26 通过、Debug `FloatJot.app` 构建成功）
  - [ ] 存在问题

> 反馈 / 原始输出或截图路径：2026-12-10 修复后复验全绿：`NoteCore` 14 tests in 2 suites passed (0.014s)；`FloatJotAppTests` 26 tests in 6 suites passed；`xcodebuild build` SUCCEEDED。

---

## 整体验收结论（供 AI 读取执行下一步）

- [x] 全部通过，同意冻结 `002-prompt-board`（`proposal.md` / `design.md` / `tasks.md` / `verification.md`）并同步 `docs/status.md`
- [ ] 存在待修复项，请按上方各项反馈修复后重新验收

> 整体补充意见：
