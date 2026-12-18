# [003-non-reading-capture] 人工 / 独立代理验收操作与反馈清单（Verification）

- 状态：已冻结（2026-12-18）
- 关联规格：[proposal.md](./proposal.md) · [design.md](./design.md) · [tasks.md](./tasks.md)
- 使用方式：聚焦 **5 条** 自动化测试无法覆盖或易共谋的高杠杆实机验证项（重点实测未授权辅助功能时闪念零权限落盘、Claude Code / ChatGPT 前台非阅读降级与元数据条交互、会话主题改写落盘、历史 `未归类.md` 只读兼容以及全量自动化/架构红线）。执行后在对应条目勾选 `- [x]` 并填写反馈，最后在文末勾选「整体验收结论」并通知 AI 读取处理。
- 关键设计约束：
  - 本机以个人 `Apple Development` 签名构建（Team `Y5T82YNDZT`，`CODE_SIGN_STYLE = Automatic`，非沙盒），**不要改为 Ad-hoc 签名**，否则「辅助功能」TCC 权限无法跨重编译继承（见 `docs/pitfalls.md`）。
  - 打开系统设置权限页只通过 `NSWorkspace.shared.open(url)` 跳转，**不要**同时调用 `AXIsProcessTrustedWithOptions(prompt: true)`，否则会弹系统原生日志窗干扰验收（见 `docs/pitfalls.md`）。
  - `xcodebuild` 输出中的 `DVTPlugInLoading` / `CoreDevice` / `CoreSimulator is out of date` 属本机 Xcode 环境告警，与测试结果无关；以 `** TEST SUCCEEDED **` 与 `Test run with N tests in M suites passed` 为准。

---

## 准备工作

```bash
cd /Users/vincentfeng/Dev/ai/demo/floatjot

# 1. 确认已退出旧版 FloatJot（菜单栏图标 → 退出），避免旧进程占用快捷键与浮窗

# 2. 构建 Debug 版（沿用个人 Apple Development 签名）
xcodebuild -project FloatJot.xcodeproj -scheme FloatJot \
  -configuration Debug -derivedDataPath .build-xcode \
  -scmProvider system build

# 3. 准备一个独立的临时笔记目录（避免污染真实笔记库）
rm -rf /tmp/floatjot-003-verify && mkdir -p /tmp/floatjot-003-verify

# 4. 写入一份历史「未归类.md」用于 AC-206 只读兼容验证
cat > /tmp/floatjot-003-verify/未归类.md <<'EOF'
---
book: 未归类
---

## 2026-11-01 09:00 · 旧章节
<!-- readfloat: id=legacy-1 status=raw -->

> 历史引用

历史兜底想法（不应被 003 改写）
EOF

# 5. 启动应用
open .build-xcode/Build/Products/Debug/FloatJot.app
```

启动后先打开「偏好设置（齿轮图标）」，把「笔记目录」临时改为 `/tmp/floatjot-003-verify`（验收结束后再改回真实目录）。

> 如需模拟「首次未授权辅助功能」，可在终端执行 `tccutil reset Accessibility com.vincentfeng.FloatJot` 后重启 App（会清除本机已授予的辅助功能权限；验收完按需重新授权）。

---

## 验收项 1：未授予辅助功能权限下的闪念模式零权限落盘与模式记忆（`AC-201`、`AC-202`、`AC-206`）
- **执行方式**：`[人工]` + `[终端命令]`
- **防共谋目标**：验证「闪念」模式在**确实没有辅助功能 / 自动化权限**的前提下完成记录与落盘，全程无权限提示条、无 AX / AppleScript 调用，且切到闪念后收起再唤出仍保持闪念；同时拦截「仍偷偷写入历史 `未归类.md`」的假绿。
- **关键代码 / 入口**：[QuickNotePanelView.swift](../../../FloatJotApp/FloatUI/QuickNotePanelView.swift)（`contextModeSwitch` / `headerContextFields`） · [QuickNoteViewModel.swift](../../../FloatJotApp/FloatUI/QuickNoteViewModel.swift)（`switchContextMode` / `metadataBarState` / `applyFlashModeState`） · [NonReadingNoteRepository.swift](../../../Packages/NoteCore/Sources/NoteCore/Storage/NonReadingNoteRepository.swift)
- **操作步骤**：
  1. 前置：在「系统设置 → 隐私与安全性 → 辅助功能」中确认 FloatJot **未勾选**（或先执行 `tccutil reset Accessibility com.vincentfeng.FloatJot` 并重启 App）；在「自动化」中也不授予 FloatJot 任何控制权限。
  2. 按 `⌥⇧N` 唤出浮窗：确认默认处于「跟随应用」，此时可能看到顶部权限提示条（说明确实未授权）；退出辅助功能提示条或直接进行下一步。
  3. 点击元数据条上的「**闪念**」分段按钮：
     - 确认无需任何确认弹窗或额外输入；
     - 确认顶部权限提示条立即消失；
     - 确认元数据条不再重复展示「闪念」字样，而是显示轻量提示「不读取前台应用」（读屏标签仍为「闪念模式：闪念，不读取前台应用」），**书名、章节、会话主题输入框全部隐藏**。
  4. 输入两条想法（如 `闪念一：周一复盘`、`闪念二：通勤听书清单`），每条输入后等待约 0.5 秒或点「＋」新建一条使其落盘，然后按 `Esc` 收起浮窗。
  5. 再次按 `⌥⇧N` 唤出浮窗：确认仍处于「**闪念**」模式（分段开关高亮闪念、无书名/章节/主题输入）。
  6. 终端核查落盘位置与内容：
     ```bash
     ls -la /tmp/floatjot-003-verify
     cat /tmp/floatjot-003-verify/闪念.md
     cat /tmp/floatjot-003-verify/未归类.md
     ```
- **通过标准**：
  - 第 3 步：点选「闪念」即生效，无额外弹窗 / 输入步骤；权限提示条消失；元数据条仅显示闪念模式提示「不读取前台应用」（不再重复显示「闪念」字样），无书名、章节与主题输入；
  - 第 5 步：收起再唤出仍保持「闪念」模式（偏好已落 `UserDefaults`，不写入用户 Markdown 笔记库）；
  - 第 6 步：`/tmp/floatjot-003-verify/闪念.md` 已生成且包含两条想法（含 `<!-- floatjot: ... status=raw -->` 元数据注释，无原文引用块）；按 ADR-009，frontmatter 的 `book` 键承载归档名（即 `book: 闪念`），不是前台书名/窗口标题；条目级元数据只含 `source=flash`（不含 `app=`）；`未归类.md` 内容与准备阶段写入的历史内容逐字节一致（未被追加/重写）；目录下不出现新的 `未归类.md` 写入或其它书名文件；
  - 全程无「需要辅助功能权限」类提示条，且 App 未触发系统权限弹窗。
- **验收结果**：
  - [x] 通过
  - [ ] 存在问题

> 反馈 / 原始输出或截图路径：

---

## 验收项 2：Claude Code / ChatGPT 前台的非阅读降级、元数据条来源标签与会话主题改写（`AC-203`、`AC-209`、`AC-206`）
- **执行方式**：`[人工]` + `[终端命令]`
- **防共谋目标**：验证「跟随应用」模式下真实前台 Agent 应用（Claude Code / ChatGPT）会被降级为「Agent 对话 · <应用名>」而不是把窗口标题当书名、不落 `未归类.md`；并验证元数据条「书名 → 会话主题」输入替换、主题改写即切换归档目标、中文/空格/非法字符主题经 `FilenameSanitizer` 清洗后可落盘。
- **关键代码 / 入口**：[QuickNotePanelView.swift](../../../FloatJotApp/FloatUI/QuickNotePanelView.swift)（`nonReadingContextFields` / `sourceBadgeView`） · [QuickNoteViewModel.swift](../../../FloatJotApp/FloatUI/QuickNoteViewModel.swift)（`metadataBarState` / `updateAgentTopic` / `nonReadingArchiveTarget`） · [NonReadingModels.swift](../../../Packages/NoteCore/Sources/NoteCore/Models/NonReadingModels.swift)（`sanitizedFileName`）
- **操作步骤**：
  1. 浮窗切回「**跟随应用**」（若当前在闪念）。将 **Claude Code**（或 ChatGPT 桌面版）切到前台，保持其窗口标题为任意会话名（例如 `修复登录超时 bug — Claude`）。
  2. 按 `⌥⇧N` 唤出浮窗：观察元数据条：
     - 应显示来源标签「**Agent 对话 · Claude**」（ChatGPT 则为「Agent 对话 · ChatGPT」）；
     - 「书名」输入框应被替换为「**会话主题（默认 Claude）**」输入框，且**不出现**窗口标题文本；
     - 章节输入框隐藏。
  3. 不填主题，直接输入想法 `默认主题下的会话想法`，等待落盘；终端确认生成 `Claude.md`（或 `ChatGPT.md`）且不含窗口标题、不含 `未归类.md` 写入。
  4. 在「会话主题」输入框改写为 `我的 会话/主题:第一版*?<>|`，再输入想法 `改写主题后的想法`，等待落盘或点「＋」新建使其落盘。
  5. 终端核查：
     ```bash
     ls -la /tmp/floatjot-003-verify
     cat "/tmp/floatjot-003-verify/Claude.md" 2>/dev/null || cat "/tmp/floatjot-003-verify/ChatGPT.md"
     cat "/tmp/floatjot-003-verify/我的 会话 主题 第一版.md"
     cat /tmp/floatjot-003-verify/未归类.md
     ```
  6. 退出 Claude Code / ChatGPT，将前台切到 Finder，再按 `⌥⇧N` 唤出浮窗：确认来源标签退化为「Agent 对话」（无应用名）且不把 Finder 窗口标题当书名，同一「跟随应用」模式下会落到既有主题草稿对应文件或回退文件名。
  7. 将「会话主题」清空为纯空白并输入一条想法，确认回退落盘到来源应用名文件（如 `Claude.md`），不生成空文件名 `.md`。
- **通过标准**：
  - 第 2 步：来源标签为「Agent 对话 · Claude」/「Agent 对话 · ChatGPT」；会话主题输入框可见、占位为「会话主题（默认 <应用名>）」；书名与章节输入框均不可见；窗口标题未出现在任何输入框或落盘 `book` 字段中；
  - 第 3～4 步：未填主题时条目落到 `<应用名>.md`；改写主题后条目落到清洗后的 `我的 会话 主题 第一版.md`（中文、空格保留，`/\:*?<>|` 等非法字符被清掉），文件再次读取正常；`未归类.md` 内容保持不变；
  - 第 6 步：无前台应用时不崩溃、不猜窗口标题；
  - 第 7 步：空白主题回退为来源应用名落盘，不生成 `.md` 空文件名。
- **验收结果**：
  - [x] 通过
  - [ ] 存在问题

> 反馈 / 原始输出或截图路径：

---

## 验收项 3：读书场景回归——微信读书 / Typora 跟随应用头部与 Prompt 白板不受影响（`AC-213`、`AC-207`）
- **执行方式**：`[人工]`
- **防共谋目标**：验证 003 新增的分段开关与头部布局未破坏 v1 读书识别与 v1.5 Prompt 白板；「跟随应用」下读书前台仍展示 v1 的书名 + 章节输入、不出现来源标签，读书落盘仍走按书文件（`<书名>.md`），且呼出与输入保持流畅不卡顿。
- **关键代码 / 入口**：[QuickNotePanelView.swift](../../../FloatJotApp/FloatUI/QuickNotePanelView.swift)（`headerBar` / `readingContextFields`） · [QuickNoteViewModel.swift](../../../FloatJotApp/FloatUI/QuickNoteViewModel.swift)（`metadataBarState` / `refreshReadingContextAndEntries`）
- **操作步骤**：
  1. 确认浮窗处于「**跟随应用**」模式且辅助功能已授权（读书场景沿用 v1/v1.5 权限要求）。
  2. 在浏览器打开微信读书网页版并进入任意一本书的阅读页；按 `⌥⇧N` 唤出浮窗，观察元数据条：
     - 应显示 v1 的「书名 + 章节」输入框（不显示来源标签、不显示会话主题输入）；
     - 按 `⌥⇧E` 摘录一段选中文本，确认原文引用块正常插入并落盘到 `/tmp/floatjot-003-verify/<书名>.md`。
  3. 切到 Typora 打开任意 `.md` 文档，回到 FloatJot 浮窗（或再按 `⌥⇧N`）：确认文件名仍被识别为书名，可正常记录速记。
  4. 唤出浮窗点击顶部切换到「Prompt 白板」标签页，确认分段开关与头部图标不挤压白板编辑区，白板原有输入、复制功能正常；切回「速记」确认内容未丢失。
  5. 观察唤出浮窗与输入中文的响应：无明显卡顿或额外等待（呼出延迟与 v1/v1.5 持平）。
- **通过标准**：
  - 微信读书 / Typora 前台时元数据条为 v1 的「书名 + 章节」形态，无「Agent 对话」来源标签、无会话主题输入；
  - 摘录引用、按书归档、Prompt 白板双标签切换与复制全部与 v1/v1.5 行为一致，无回归；
  - 模式切换与输入过程无肉眼可见卡顿，无主线程阻塞。
- **验收结果**：
  - [x] 通过
  - [ ] 存在问题

> 反馈 / 原始输出或截图路径：

---

## 验收项 4：外部手改文件后追加无损、历史 `未归类.md` 只读兼容与复制给 AI 产物（`AC-205`、`AC-206`、`AC-211`）
- **执行方式**：`[人工]` + `[终端命令]`
- **防共谋目标**：验证在真实编辑器中手改 `闪念.md` / 主题文件（新增手写段落、调整条目）后，FloatJot 再次追加仍完整保留手写内容；验证历史 `未归类.md` 全程未被重写；并通过 `pbpaste` 真实检查复制给 AI 的纯 Markdown 产物包含来源、时间与正文。
- **关键代码 / 入口**：[NonReadingNoteRepository.swift](../../../Packages/NoteCore/Sources/NoteCore/Storage/NonReadingNoteRepository.swift) · [NonReadingPromptAssembler.swift](../../../Packages/NoteCore/Sources/NoteCore/Prompt/NonReadingPromptAssembler.swift) · [QuickNoteViewModel.swift](../../../FloatJotApp/FloatUI/QuickNoteViewModel.swift)（`copyNonReadingForAI`）
- **操作步骤**：
  1. 用 Typora 打开 `/tmp/floatjot-003-verify/闪念.md`，在文件末尾手动追加一段手写内容（例如 `## 我的手动复盘\n\n这里是手写备注，不应被覆盖。`）并保存；同时可手动修改某条已有条目的 `status: raw` 为 `status: organized` 并保存。
  2. 回到 FloatJot，确认处于「闪念」模式，新输入一条想法 `外部手改后的追加条目` 并等待落盘。
  3. 终端核查：
     ```bash
     cat /tmp/floatjot-003-verify/闪念.md
     cat /tmp/floatjot-003-verify/未归类.md
     ```
  4. 在浮窗中将「闪念」条目（或切到「跟随应用」+ Agent 主题条目）点击「复制给 AI」/ 使用复制快捷键（沿用 v1 复制交互，必要时在偏好中确认复制模式），终端执行 `pbpaste` 检查剪贴板产物。
  5. 终端运行架构红线检查：
     ```bash
     ! grep -rnE "import (AppKit|SwiftUI|Cocoa|KeyboardShortcuts|ApplicationServices)" /Users/vincentfeng/Dev/ai/demo/floatjot/Packages/NoteCore/Sources
     ```
- **通过标准**：
  - 第 3 步：`闪念.md` 中手写段落原样保留，FloatJot 仅追加新条目，已有条目顺序与手改 `status: organized` 未被破坏；`未归类.md` 与准备阶段写入内容逐字节一致；
  - 第 4 步：`pbpaste` 输出为纯 Markdown，明确包含来源（`闪念` 或 `Agent 对话 · <应用名>`）、时间与想法正文，不含 UI 装饰或乱码；
  - 第 5 步：架构红线 grep 无命中（退出码为 1 取反后为 0）。
- **验收结果**：
  - [x] 通过
  - [ ] 存在问题

> 反馈 / 原始输出或截图路径：

---

## 验收项 5：全量自动化测试、Debug 构建与 `design.md` 第 5 节集成验证点核查（`AC-201`～`AC-213`）
- **执行方式**：`[终端命令]`
- **防共谋目标**：确保 `NoteCore` 零 UI / 系统依赖红线、`NoteCore` 与 `FloatJotAppTests` 全量测试 100% 通过、Debug `FloatJot.app` 构建成功，并逐条落地 `design.md` 第 5 节的 8 条集成验证点（防「只写断言未覆盖真实分支」）。
- **关键代码 / 入口**：
  - [NonReadingCoreTests.swift](../../../Packages/NoteCore/Tests/NoteCoreTests/NonReadingCoreTests.swift)
  - [QuickNoteViewModelTests.swift](../../../FloatJotAppTests/QuickNoteViewModelTests.swift)（`Task 4 (003)` 与 `Task 5 (003)` 套件）
  - [ContextCaptureTests.swift](../../../FloatJotAppTests/ContextCaptureTests.swift)（微信读书 / Typora `.reading` 与 Claude / ChatGPT `.nonReading`）
  - [SettingsIntegrationTests.swift](../../../FloatJotAppTests/SettingsIntegrationTests.swift)（偏好新旧兼容与组合根注入）
  - [QuickNotePanelView.swift](../../../FloatJotApp/FloatUI/QuickNotePanelView.swift)（`QuickNoteMetadataBarState` 值类型 + `headerBar` 渲染）
- **操作步骤**：
```bash
cd /Users/vincentfeng/Dev/ai/demo/floatjot/Packages/NoteCore && swift test

cd /Users/vincentfeng/Dev/ai/demo/floatjot
! grep -rnE "import (AppKit|SwiftUI|Cocoa|KeyboardShortcuts|ApplicationServices)" Packages/NoteCore/Sources

xcodebuild -project FloatJot.xcodeproj -scheme FloatJot \
  -destination 'platform=macOS' -derivedDataPath .build-xcode \
  -scmProvider system test

xcodebuild -project FloatJot.xcodeproj -scheme FloatJot \
  -configuration Debug -derivedDataPath .build-xcode \
  -scmProvider system build
```
- **通过标准**：四条命令均以退出码 `0` 结束；`NoteCore` `swift test` 24 tests / 3 suites 全绿；`FloatJotAppTests` `xcodebuild test` 43 tests / 9 suites 全绿；Debug `FloatJot.app` 构建成功（`** BUILD SUCCEEDED **`）。
- **`design.md` 第 5 节 8 条集成验证点 → 自动化用例映射**：

| # | design.md §5 集成验证点 | 对应自动化用例 | 状态 |
|---|---|---|---|
| 1 | 模式记忆（AC-201） | `Task 5 (003)` → `IT-5.1 / AC-201: 分段开关点选即写入偏好、收起再唤出沿用闪念…`；`Task 4 (003)` → `AC-202 / AC-201: 闪念模式零 ContextCapture 调用…且模式持久化` | 自动化已覆盖 |
| 2 | 闪念零权限（AC-202） | `Task 4 (003)` → `AC-202 / AC-201: 闪念模式零 ContextCapture 调用、无权限提示、落盘闪念.md…`；`Task 5 (003)` → `IT-5.1 / AC-201`（重建后 `captureActiveReadingContext` / `captureSelectedText` / `checkPermissions` 均 0 次、无 `permissionBannerMessage`） | 自动化已覆盖 |
| 3 | 非阅读降级（AC-203） | `Task 3: ContextCapture` → `Claude / ChatGPT 等非阅读应用降级为 .nonReading 且丢弃窗口标题`、`AC-203 防护：非阅读应用带非空 AX 窗口标题时仍降级 .nonReading、不读取 AX 且不含窗口标题`、`取不到前台应用时返回 .none`；`Task 4 (003)` → `AC-203 / AC-209: 跟随应用 + 非阅读降级落 <主题>.md，bookTitle 为空…`；`Task 5 (003)` → `IT-5.1 / AC-201 / AC-213: 元数据条三分支展示状态` | 自动化已覆盖 |
| 4 | NoteCore 单测（AC-204 / AC-205 / AC-209 / AC-211） | `NoteCore` `NoteCore 非读书条目模型与归档内核测试` 8 条（来源默认与编解码、`source/app` 往返、`readfloat:` 兼容、主题清洗与再读、路径防越界与不写 `未归类.md`、无损追加保留手写段落、空白条目不建文件、历史兼容、目录不可用、`NonReadingPromptAssembler` 两种模式） | 自动化已覆盖 |
| 5 | 空白与目录不可用（AC-210 / AC-212） | `Task 4 (003)` → `AC-212 / AC-210: 目录不可写落为 saveState == .error 且保留输入；空白条目不落盘不建文件`；`NoteCore` → `空白条目不建文件…`、`目录不可用…抛出 directoryUnavailable` | 自动化已覆盖 |
| 6 | 读书回归（AC-213） | `Task 3: ContextCapture` → `微信读书 / Typora 前台返回 .reading 且 bookTitle 与既有一致`；`003` 前的 v1 / v1.5 套件（`IT-03` / `IT-04` / `002-prompt-board 端到端集成测试` / `EdgeHandle` / `FloatingPanel` / `Settings`）全绿；`Task 5 (003)` → 读书元数据条仍为 `reading(bookTitle:chapter:)` | 自动化已覆盖 |
| 7 | 历史文件只读兼容（AC-206） | `NoteCore` → `历史未归类.md 只读兼容：可解析且新写入不改写该文件`；`Task 5 (003)` → `IT-5.7 / AC-206: 目录中存在历史未归类.md 时可被解析、ViewModel 新写入不改动其字节` | 自动化已覆盖 |
| 8 | 实机验收（AC-201 / AC-202 / AC-203 / AC-206） | 本文件验收项 1～4（人工 / 独立代理执行） | 待人工签收 |

- **验收结果**：
  - [x] 通过
  - [ ] 存在问题

> 反馈 / 原始输出或截图路径：

---

## 清理临时沙盒

```bash
rm -rf /tmp/floatjot-003-verify
```

> 若「偏好设置 → 笔记目录」被临时改为 `/tmp/floatjot-003-verify`，请在清理前改回真实笔记目录，并确认历史 `未归类.md` 与真实笔记库未被验收过程写入。

---

## 本次默认假设与隐式决策披露（L2，供人 30 秒快审）

| # | 隐式决策 / 默认假设 | 本次采用的默认值 | 备选方案 | 影响范围 |
|---|---|---|---|---|
| 1 | 元数据条「跟随应用 / 闪念」开关控件形态 | 自绘双段按钮（`contextModeSwitch`，含 SF Symbol 图标与选中高亮胶囊，`accessibilityIdentifier`：`FloatJot.ContextModeSwitch` / `FloatJot.ContextModeFollowFrontmost` / `FloatJot.ContextModeFlash`） | SwiftUI `Picker(.segmented)` | 浮窗顶部元数据条布局与键盘/读屏可访问性 |
| 2 | 「会话主题」输入框占位文案 | 有应用名时为「会话主题（默认 <应用名>）」，无应用名时为「会话主题」 | 固定文案「会话主题」 | 非阅读降级与前台缺失时的元数据条提示 |
| 3 | 模式切换时尚未落盘的草稿处理 | 先按旧归档目标落盘，再开启新模式干净条目并聚焦；避免同一条目被写入两个落点 | 保留草稿并随新模式改投新落点 / 禁止切换 | 闪念 ↔ 跟随应用切换瞬间的数据一致性 |
| 4 | 元数据条来源标签形态 | 非阅读降级显示「Agent 对话 · <应用名>」胶囊；闪念模式因分段开关已高亮「闪念」，头部改显示「不读取前台应用」轻量提示胶囊（`accessibilityIdentifier` 仍为 `FloatJot.SourceBadge`，读屏标签保留「闪念模式」语义）；读书模式不显示来源标签 | 闪念模式也重复显示「闪念」来源标签 / 纯文本前缀 | 元数据条视觉密度与 v1 读书头部兼容 |
| 5 | 闪念模式对已有原文引用的处理 | 切到「闪念」时清空 `currentEntry.quote`（闪念条目无原文引用块），避免残留阅读摘录 | 保留引用块 | 从读书摘录直接切闪念时的条目内容 |
| 6 | 头部章节输入框宽度调整 | 由 v1 的 `maxWidth: 150` 收窄为 `maxWidth: 110`，为模式分段开关腾出空间 | 保持 `150` 并隐藏/折叠模式开关 | 读书模式元数据条视觉宽度 |
| 7 | 会话主题输入即时生效策略 | 每次键入即更新 `agentTopicDraft` 偏好、重载未整理列表并触发防抖落盘（沿用 ViewModel 既有防抖节流） | 失焦或回车时才提交主题 | 主题改写时的落盘目标切换与偏好写入频次 |

---

## 整体验收结论（供 AI 读取执行下一步）

> 上下文反哺自检（非阻塞）：若本次实机验收暴露了规格漏项或跨期工程坑位，冻结前请确认是否已按需回写规格文档、补加保护性回归测试或沉淀至 `docs/pitfalls.md`。

- [x] 全部通过（且确认以上 L2 默认假设无异议），同意冻结 `003-non-reading-capture`（`proposal.md` / `design.md` / `tasks.md` / `verification.md`）并同步 `docs/status.md`
- [ ] 存在待修复项（或需调整上述某条默认假设），请按上方各项反馈修复后重新验收

> 整体补充意见：
