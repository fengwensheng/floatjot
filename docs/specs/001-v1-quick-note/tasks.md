# [001-v1-quick-note] 任务拆分与编排（Tasks）

- 状态：已冻结（2026-12-04）
- 关联规范：[proposal.md](./proposal.md) · [design.md](./design.md)

## 1. 总览与编排
- **任务总数**：6
- **执行顺序**：
  - 批次 1（基础内核，独立可测）：Task 1
  - 批次 2（依赖批次 1，搭建非沙盒 App 壳与全屏面板）：Task 2
  - 批次 3（依赖批次 2，可并行）：Task 3、Task 4
  - 批次 4（依赖批次 3，串通速记与复制主闭环）：Task 5
  - 批次 5（依赖批次 4，补齐设置页、全量接线与实机集成收口）：Task 6

## 2. 任务清单
### Task 1：纯领域内核 NoteCore 独立包（单书无损归档与 Prompt 组装交付物）
- **描述**：创建本地 Swift Package `Packages/NoteCore`（严禁引入 `AppKit` / `SwiftUI` 及第三方包），交付完整领域模型、`BookTitleParser`（微信读书网页版书名/章节拆分 + 普通网页回退 + 未归类兜底）、`FilenameSanitizer`（非法字符与路径穿越清洗 + 80 字符截断）、`BookMarkdownCodec`（Frontmatter + 隐形 `readfloat:` 注释 + 按 `id` 局部无损写回 + 保留用户手写章节 + 兼容 `status=organized` / `status: organized`）、`BookNoteRepository`（`NSFileCoordinator` 原子写入 + 空条目保护）及 `PromptAssembler`（默认未整理汇总 / 仅当前条 + 默认/自定义模板）。
- **输入**：`proposal.md`（`REQ-03`、`REQ-05`、`REQ-06`、`AC-03`、`AC-05`、`AC-10`、`AC-12`）、`design.md` 第 2 节与 ADR 006。
- **输出（交付物）**：`Packages/NoteCore/Package.swift`、`Packages/NoteCore/Sources/NoteCore/**` 及测试套件 `Packages/NoteCore/Tests/NoteCoreTests/**`。
- **前置依赖**：无
- **验收标准（含单元测试）**：
  - [ ] 终端执行 `cd Packages/NoteCore && swift test` 全部通过（退出码 0），且 `Sources/NoteCore` 内零 `import AppKit` / `import SwiftUI` 与零外部包依赖。
  - [ ] 单元测试覆盖 `IT-01`（连续创建、同 `id` 多次原地防抖更新、追加条目、外部插入手写章节及标记 `status=organized` / `status: organized` 后再追加仍 100% 保留原文且正确过滤未整理条目）。
  - [ ] 单元测试覆盖 `IT-02`（微信读书多种标题格式、普通网页、空上下文降级「未归类」、`/ \ : * ? ..` 路径穿越清洗、超长标题截断及空条目不落盘）。
  - [ ] 单元测试覆盖 `PromptAssembler` 默认未整理汇总、仅当前单条复制、全已整理空结果及自定义占位符模板渲染。

### Task 2：非沙盒 macOS 菜单栏与全屏 NSPanel 浮窗底座（可运行 App 壳交付物）
- **描述**：搭建非沙盒 Xcode App 工程（`ReadFloat.xcodeproj` 与 `ReadFloatApp/`，最低部署 macOS 14.0，挂载本地 `Packages/NoteCore` 与 App 壳层唯一外部 SwiftPM 依赖 `KeyboardShortcuts`），交付可运行的菜单栏常驻 App（`LSUIElement = YES`、`Info.plist` 含 `NSAppleEventsUsageDescription`、非沙盒 Entitlements）、预创建复用的全屏非激活浮窗 `FloatingPanel` / `FloatingPanelController`（`canJoinAllSpaces` + `fullScreenAuxiliary` + `.floating` + `nonactivatingPanel` + `Esc` 收起 + 位置记忆）、`NativeTextView`（`NSTextView` 桥接保障中文 IME 与 `Cmd+C/V/A/Z`）、`GlobalHotkeyManager`、`MenuBarController` 以及 `Infrastructure`（`SystemClipboardAdapter`、`UserDefaultsPreferencesStore`）。
- **输入**：`proposal.md`（`REQ-01`、`REQ-02`、`AC-01`、`AC-07`、`AC-08`）、`design.md` 第 1、2、4 节及 ADR 005、ADR 006。
- **输出（交付物）**：可编译运行的 `ReadFloat.xcodeproj`、`ReadFloatApp/FloatingShell/**`（不含边缘把手）、`ReadFloatApp/FloatUI/NativeTextView.swift`、`ReadFloatApp/Infrastructure/**` 与测试 Target `ReadFloatAppTests`。
- **前置依赖**：Task 1
- **验收标准（含单元测试）**：
  - [ ] 终端执行 `xcodebuild -project ReadFloat.xcodeproj -scheme ReadFloat build` 与 `test` 均通过（退出码 0），`Info.plist` 含 `LSUIElement = YES` 且 Entitlements 未启用 `com.apple.security.app-sandbox`。
  - [ ] 单元测试覆盖 `FloatingPanel` 样式掩码/集合行为配置断言、`UserDefaultsPreferencesStore` 读写与默认值恢复、`SystemClipboardAdapter` 纯文本写入断言。
  - [ ] 启动 `ReadFloat.app` 后程序坞无图标、菜单栏图标出现，按全局快捷键可在全屏应用上方弹出浮窗不切桌面，`NativeTextView` 支持中文输入与 `Esc` 收起。

### Task 3：阅读上下文采集与一键摘录服务（ContextCapture 交付物）
- **描述**：实现 `ContextCapture` 模块，交付 `BrowserTabReader`（基于 `NSAppleScript` 读取 Safari、Chrome、Arc、Microsoft Edge、Brave 活动标签页标题与 URL，带 300ms 硬超时异步返回）、`SelectionCapturer`（`AXUIElement` 优先直读，读空时自动降级走 `ClipboardSnapshot` 备份 → `CGEvent` 模拟 `Cmd+C` → 150ms 轮询上限 → 附加 `org.nspasteboard.TransientType` 还原原剪贴板）以及 `PermissionChecker`（检测辅助功能与浏览器自动化状态并直达系统设置页）。
- **输入**：`proposal.md`（`REQ-03`、`REQ-04`、`AC-02`、`AC-09`、`AC-11`）、`design.md` 第 2.2、4 节与 ADR 006。
- **输出（交付物）**：`ReadFloatApp/ContextCapture/**`（`ContextCaptureService`、`BrowserTabReader`、`SelectionCapturer`、`PermissionChecker`）及对应单元测试。
- **前置依赖**：Task 2
- **验收标准（含单元测试）**：
  - [ ] `xcodebuild test` 中 `ContextCaptureTests` 全部通过：覆盖 5 款浏览器白名单路由、非浏览器与超时/拒绝权限降级为「未归类」且不崩溃、AX 直读命中不触碰剪贴板、AX 为空降级模拟复制并验证原剪贴板快照恢复逻辑（覆盖 `AC-09`、`AC-11`）。
  - [ ] 实机冒烟验证（`IT-06`）：在 Safari / Chrome 网页读取到真实标题与 URL；在选中文本后触发摘录采集返回正确选区且原剪贴板文本完整恢复。

### Task 4：屏幕边缘隐形把手（EdgeHandle 独立入口交付物）
- **描述**：在 `FloatingShell` 中实现贴边低干扰触发窗口 `EdgeHandleWindow` 与 `EdgeHandleController`（宽度 4–6pt 近透明停靠 `NSPanel`，`canJoinAllSpaces` + `fullScreenAuxiliary`），基于原生 `NSTrackingArea` 实现 180ms 悬停防误触微显与点击唤出浮窗，并响应 `PreferencesStoring` 实时切换开关状态与左/右侧停靠位置。
- **输入**：`proposal.md`（`REQ-02`、`AC-01`、`AC-06`、`AC-08`）与 `design.md` 第 1、4 节。
- **输出（交付物）**：`ReadFloatApp/FloatingShell/EdgeHandleWindow.swift`、`EdgeHandleController.swift` 及对应单元测试。
- **前置依赖**：Task 2
- **验收标准（含单元测试）**：
  - [ ] `xcodebuild test` 中 `EdgeHandleTests` 全部通过：覆盖左/右侧停靠几何位置计算、配置开关显隐切换，以及鼠标悬停不足 180ms 移出取消触发的防误触状态机验证。
  - [ ] 实机全屏浏览器下鼠标贴近设定侧边可稳定唤出浮窗且常规移动不误触发，零高频定时轮询（覆盖 `AC-01`、`AC-06`、`AC-08`）。

### Task 5：速记浮窗主流程与一键复制给 AI（FloatUI 端到端闭环交付物）
- **描述**：实现 `@Observable` 的 `QuickNoteViewModel` 与 `QuickNotePanelView`，串通 v1 完整阅读速记闭环：一键摘录严格执行「先采集选区 → 再弹出浮窗注入引用区并聚焦想法区」防焦点竞争时序；异步回填书名/章节/URL 并支持顶部手改；500ms 后台串行防抖自动落盘与 `onPanelWillHide` 同步 flush；浮窗内查看与切换本书未整理条目；提供默认「复制给 AI（本书全部未整理速记 + 元数据 + 模板）」与「仅复制当前一条」按钮及轻量反馈，并在权限缺失或目录不可写时展示非阻塞提示条。
- **输入**：`proposal.md`（`REQ-03`–`REQ-06`、`AC-02`–`AC-05`、`AC-09`、`AC-11`、`AC-12`）与 `design.md` 第 1、2、5 节（`IT-03`、`IT-04`）。
- **输出（交付物）**：`ReadFloatApp/FloatUI/QuickNoteViewModel.swift`、`QuickNotePanelView.swift` 及基于协议 Mock 的集成测试套件。
- **前置依赖**：Task 3、Task 4
- **验收标准（含单元测试）**：
  - [ ] `xcodebuild test` 通过 `IT-03` 全部 5 条编排用例（有选区一键摘录、无选区触发摘录不插空引用、权限缺失降级并手改书名、同书多条未整理回看编辑、空内容直接收起不落盘）。
  - [ ] `xcodebuild test` 通过 `IT-04` 全部复制用例（默认未整理汇总排除 `organized`、仅当前单条复制、自定义模板渲染写入剪贴板）。
  - [ ] 验证防抖未到期直接触发 `onPanelWillHide()` 时立即取消计时并同步落盘，且目录不可写时保留内存内容并给出可见错误提示。

### Task 6：偏好设置页、权限引导与全链路 E2E 集成收口（v1 完整可交付应用）
- **描述**：实现 `SettingsView`（归档目录选择弹窗、两套 `KeyboardShortcuts.Recorder` 快捷键录制、边缘把手开关与左/右侧选择、自定义提示词模板编辑与恢复默认、辅助功能与浏览器自动化权限实时状态及系统设置直达按钮），完成 `ReadFloatApp.swift` 全模块接线与实时配置生效，并补齐 `docs/workflow.md` 构建/测试/运行操作指引。
- **输入**：`proposal.md`（`REQ-07`、`AC-01`–`AC-12`）与 `design.md` 第 4、5 节（`IT-05`、`IT-06`）。
- **输出（交付物）**：`ReadFloatApp/FloatUI/SettingsView.swift`、`ReadFloatApp/ReadFloatApp.swift`、更新后的 `docs/workflow.md` 及完整可运行的 `ReadFloat.app`。
- **前置依赖**：Task 5
- **验收标准（含单元测试）**：
  - [ ] 单元测试覆盖设置项修改后实时同步至 `EdgeHandleController`、模板恢复默认、以及配置重启持久化断言。
  - [ ] 终端依次运行 `cd Packages/NoteCore && swift test` 与 `xcodebuild -project ReadFloat.xcodeproj -scheme ReadFloat test` 全部通过（退出码 0）。
  - [ ] 实机运行 `ReadFloat.app` 完成 `IT-05`、`IT-06` 与 `AC-01`–`AC-12` 全链路冒烟，重启后目录/快捷键/边缘把手/模板设置完整保持，具备产出 `verification.md` 人工验收单的就绪条件。

## 3. 阶段收尾检查
- [ ] 完成 `design.md` 中 `IT-01` 至 `IT-06` 集成测试验证（`swift test` + `xcodebuild test` 全绿）
- [ ] 完成 `proposal.md` 中 `AC-01` 至 `AC-12` 端到端验收
- [ ] 产出 `verification.md`（3–6 条高杠杆防共谋实机抽查项）并完成人工 / 独立验证代理证据签收
- [ ] 若施工中调整了全局模块边界或接口，已同步更新 `docs/architecture.md` 与 `docs/decisions/`（无变更可跳过）
- [ ] 获签收后调用 `specflow_freeze_spec` 统一冻结 `proposal.md`、`design.md`、`tasks.md` 与 `verification.md`，并同步更新 `docs/status.md` 与 `IDEA-005`
