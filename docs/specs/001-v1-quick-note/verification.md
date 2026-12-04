# [001-v1-quick-note] 人工 / 独立代理验收操作与反馈清单（Verification）

- 状态：已冻结（2026-12-04）
- 关联规格：[proposal.md](./proposal.md) · [design.md](./design.md) · [tasks.md](./tasks.md)
- 使用方式：仅放 **5 条** 自动化测试易共谋、或涉及真实全屏环境/UI/红线的高杠杆验证项；写操作隔离在 `/tmp/readfloat-verify/` 沙盒。执行后在对应条目勾选 `- [x]` 并填写反馈或贴出截图/日志路径，最后在文末勾选「整体验收结论」并通知 AI 读取处理。

---

## 准备工作

```bash
cd /Users/vincentfeng/Dev/ai/demo/readfloat
mkdir -p /tmp/readfloat-verify
open /Users/vincentfeng/Dev/ai/demo/readfloat/.build-xcode/Build/Products/Debug/ReadFloat.app
```
> 启动后请先在菜单栏右上角打开「偏好设置…」，将**笔记归档目录**临时指向 `/tmp/readfloat-verify`，并按引导授予 ReadFloat「辅助功能」权限。

---

## 验收项 1：全屏微信读书浮窗唤出 + 中文输入法 + Esc 收起不切桌面（`AC-01`、`AC-07`）
- **执行方式**：`[人工]`
- **防共谋目标**：验证真实全屏空间下 `NSPanel(.nonactivatingPanel)` 不触发 macOS 桌面切换、中文 IME 候选框与 `Cmd+C/V/A/Z` 正常，单测无法覆盖真实窗口服务器与 IME 行为。
- **关键代码 / 入口**：[FloatingPanel.swift](../../../ReadFloatApp/FloatingShell/FloatingPanel.swift) · [NativeTextView.swift](../../../ReadFloatApp/FloatUI/NativeTextView.swift)
- **操作步骤**：
  1. 在 Safari 或 Chrome 打开微信读书网页版任意书籍并进入 **macOS 全屏模式**。
  2. 按下全局快捷键 `⌥⇧N` 唤出 ReadFloat 浮窗，观察是否停留在当前全屏空间。
  3. 使用系统中文输入法连续输入几句中文（含选词、退格、`Cmd+A`、`Cmd+C`、`Cmd+V`、`Cmd+Z`）。
  4. 按 `Esc` 收起浮窗。
- **通过标准**：程序坞无 ReadFloat 图标；按下快捷键后 ≤ 150ms 浮现且**未切换桌面**；中文候选框位置正常、快捷键不失效；按 `Esc` 立刻回到全屏阅读。
- **验收结果**：
  - [x] 通过
  - [ ] 存在问题

> 反馈 / 原始输出或截图路径：如果不输入内容，直接esc，会出现并不会回到全屏阅读的情况，只有输入后才可以。顶部另外提示辅助功能的授权但授权后回来，不会刷新，此时应去除提示。
> **修复说明（2026-12-04）**：已重写 `FloatingPanel.performKeyEquivalent` 与 `showAndFocus`（`makeKeyAndOrderFront`）确保无输入时按 `Esc` 直接收起；并在面板显示与 App 切换回来时从零重算权限状态自动清除已授权提示条。

---

## 验收项 2：一键摘录多行中文 + 原剪贴板恢复 + 自动归档（`AC-02`、`AC-03`、`AC-11`）
- **执行方式**：`[人工]`
- **防共谋目标**：验证真实浏览器下「先抓选区再弹出浮窗」防焦点竞争时序、自动识别微信读书书名/章节、以及降级模拟 `Cmd+C` 后恢复用户原有剪贴板文本。
- **关键代码 / 入口**：[SelectionCapturer.swift](../../../ReadFloatApp/ContextCapture/SelectionCapturer.swift) · [QuickNoteViewModel.swift](../../../ReadFloatApp/FloatUI/QuickNoteViewModel.swift)
- **操作步骤**：
  1. 先在任意位置复制一句测试文本 `ORIGINAL_CLIPBOARD_KEEP` 到系统剪贴板。
  2. 在全屏微信读书网页中用鼠标选中一段多行中文正文，按下 `⌥⇧E`（一键摘录）。
  3. 观察浮窗是否自动填入该摘录且光标直接停在下方想法区；输入一条想法后按 `Esc` 收起。
  4. 在别处按 `Cmd+V` 检查系统剪贴板是否恢复为 `ORIGINAL_CLIPBOARD_KEEP`，并在终端查看归档文件：
```bash
ls -la /tmp/readfloat-verify && cat /tmp/readfloat-verify/*.md
```
- **通过标准**：首次触发浏览器自动化允许后，浮窗顶部自动带出书名与章节、引用块展示选中文本、想法正常写入 `/tmp/readfloat-verify/<书名>.md`（含 Frontmatter 与 `<!-- readfloat: id=... status=raw -->`），且原剪贴板 `ORIGINAL_CLIPBOARD_KEEP` 已恢复。
- **验收结果**：
  - [x] 通过
  - [ ] 存在问题

> 反馈 / 原始输出或截图路径：目前书名和章节都无法实别出来。![image-20261204102141049](/Users/vincentfeng/Library/Application Support/typora-user-images/image-20261204102141049.png)
> **修复说明（2026-12-04）**：新增 `AXBrowserContextReader`（当未授浏览器自动化权限时通过已授权的辅助功能 `AXUIElement` 兜底读取窗口标题、`AXWebArea` URL 与 `AXHeading` 章节)，并扩充 `BookTitleParser` 支持中文数字章节与多种连字符格式。
>
> 还是无法识别出书名和章节。
> **第二轮根因修复（2026-12-04）**：实机排查定位微信读书实际运行在 **Chrome PWA 应用**（`com.google.Chrome.app.magamgmomalmppfcmkgppgboggkfiphd`）中，其真实标签页托管在宿主 `com.google.Chrome` 窗口内，且标签标题为四段式 `<书名> - <章节> - <作者> - 微信读书`。现已支持读取 PWA `Info.plist` 的 `CrAppModeShortcutURL` 自动路由至宿主 Chrome 匹配对应窗口（AppleScript 与 AX 双路径），并支持四段式标题精准拆出书名、章节与作者。

---

## 验收项 3：外部手改与 `status: organized` 无损兼容 & 复制给 AI 汇总（`AC-04`、`AC-05`、`AC-12`）
- **执行方式**：`[人工]` + `[终端命令]`
- **防共谋目标**：验证同一本书手改添加章节与 `status: organized` 后，ReadFloat 再次追加新速记不会破坏手写内容，且「复制给 AI」精准排除已整理条目。
- **关键代码 / 入口**：[BookMarkdownCodec.swift](../../../Packages/NoteCore/Sources/NoteCore/Parsing/BookMarkdownCodec.swift) · [PromptAssembler.swift](../../../Packages/NoteCore/Sources/NoteCore/Prompt/PromptAssembler.swift)
- **操作步骤**：
  1. 用编辑器（或终端）打开 `/tmp/readfloat-verify/<书名>.md`，在第一条想法末尾追加一行 `status: organized`，并在文件末尾手写一段 `## 外部手写段落\n不可丢失`。
  2. 回到微信读书同一本书再按 `⌥⇧N` 记第 2 条速记，观察浮窗上方未整理计数是否排除了第 1 条。
  3. 点击「复制给 AI」，再点击「仅当前条」，分别在终端 `pbpaste` 检查输出。
- **通过标准**：第 2 条落盘后「外部手写段落」完整保留；点击「复制给 AI」时剪贴板包含第 2 条且不包含已标 `status: organized` 的第 1 条；点击「仅当前条」只含当前条目。
- **验收结果**：
  - [x] 通过
  - [ ] 存在问题

> 反馈 / 原始输出或截图路径：如果当前条有手记内容，则正常。如果输入框为空，则出现引用所有笔记的情况。
> **修复说明（2026-12-04）**：`copyForAI(.currentEntryOnly)` 现严格校验 `currentEntry.isEmpty`（空条目禁用按钮且绝不写入剪贴板），且非空时仅构造单条文档组装 Prompt，彻底杜绝混入历史条目。

---

## 验收项 4：屏幕边缘隐形把手防误触唤出与设置重启持久化（`AC-06`、`AC-08`）
- **执行方式**：`[人工]`
- **防共谋目标**：验证真实全屏阅读下 `EdgeHandleWindow` 180ms 悬停防误触手感，以及退出重启 App 后偏好设置完整保留。
- **关键代码 / 入口**：[EdgeHandleController.swift](../../../ReadFloatApp/FloatingShell/EdgeHandleController.swift) · [SettingsView.swift](../../../ReadFloatApp/FloatUI/SettingsView.swift)
- **操作步骤**：
  1. 在「偏好设置…」确认开启边缘把手并设停靠侧为右侧；在全屏模式下将鼠标快速划过屏幕右边缘并立即移开，再将鼠标贴靠右边缘停留超过 0.2s 并点击。
  2. 修改「AI 提示词模板」或切换停靠侧为左侧，退出 ReadFloat 后重新 `open` 启动，再打开「偏好设置…」核对。
- **通过标准**：快速划过不触发误弹出；停留微显后点击可唤出浮窗；重启 App 后目录、快捷键、边缘把手与模板设置完整保留。
- **验收结果**：
  - [x] 通过
  - [ ] 存在问题

> 反馈 / 原始输出或截图路径：停靠改为侧为左侧后，窗体显示时，还是在右侧，应对应调整到左侧。
> **修复说明（2026-12-04）**：`FloatingPanelController` 现已订阅 `edgeHandleSide` 变更，切换为左侧/右侧时自动将浮窗停靠位置同步移至对应侧。

---

## 验收项 5：架构红线与自动化测试终端核查
- **执行方式**：`[终端命令]`
- **防共谋目标**：确保 `NoteCore` 未偷偷引入 UI/系统依赖、App 未开启沙盒、且两端测试套件 100% 通过。
- **关键代码 / 入口**：[Package.swift](../../../Packages/NoteCore/Package.swift) · [Info.plist](../../../ReadFloatApp/Info.plist) · [ReadFloat.entitlements](../../../ReadFloatApp/ReadFloat.entitlements)
- **操作步骤**：
```bash
cd /Users/vincentfeng/Dev/ai/demo/readfloat/Packages/NoteCore && swift test
! grep -rnE "import (AppKit|SwiftUI|Cocoa|KeyboardShortcuts)" /Users/vincentfeng/Dev/ai/demo/readfloat/Packages/NoteCore/Sources
xcodebuild -project /Users/vincentfeng/Dev/ai/demo/readfloat/ReadFloat.xcodeproj -scheme ReadFloat -destination 'platform=macOS' -derivedDataPath /Users/vincentfeng/Dev/ai/demo/readfloat/.build-xcode -scmProvider system test
```
- **通过标准**：三条命令均以退出码 `0` 结束，无任何失败或跳过用例。
- **验收结果**：
  - [x] 通过
  - [ ] 存在问题

> 反馈 / 原始输出或截图路径：已于 2026-12-04 复验通过：`NoteCore` `swift test` 5/5 通过；`Sources/NoteCore` 零 `AppKit`/`SwiftUI`/`Cocoa`/`KeyboardShortcuts` 依赖；`xcodebuild test` 18/18 通过（含 Chrome PWA 宿主路由与四段式标题、浮窗轻量权限轮询回归测试）；`codesign -dv` 确认使用个人 `Apple Development` 证书（Team ID `Y5T82YNDZT`）签名。

---

## 清理临时沙盒

```bash
rm -rf /tmp/readfloat-verify
```
> 验收完成后别忘了在「偏好设置…」把归档目录改回你的正式笔记目录。

---

## 整体验收结论（供 AI 读取执行下一步）

- [x] 全部通过，同意冻结 `001-v1-quick-note`（`proposal.md` / `design.md` / `tasks.md` / `verification.md`）并同步 `docs/status.md`
- [ ] 存在待修复项，请按上方各项反馈修复后重新验收

> 整体补充意见：
