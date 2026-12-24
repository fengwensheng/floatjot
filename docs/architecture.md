# 全局架构地图

<!--
项目级全局骨架（很少改，改动前须先写 docs/decisions/ ADR）。
这里只写全局模块地图、技术栈与统一开发架构规范；单个模块的详细设计放进 docs/specs/NNN-<slug>/design.md。
单模块小项目用不到时，可直接删掉本文件并从 docs/README.md 移除。
-->

## 技术栈与运行形态
- **核心语言 / 框架**：Swift 6，最低部署目标 **macOS 14.0+**（当前开发环境 macOS 27.2 / Xcode 27.2 / Swift 6.4）；界面层采用 **SwiftUI**，窗口与系统集成采用 **AppKit**（`NSPanel`、`NSStatusItem`、`NSTextView` 桥接）。
- **工程组织形态**：Xcode App 工程（系统壳层 + SwiftUI 界面）+ 本地 Swift Package 拆出纯领域内核 `NoteCore`（零 UI/AppKit 依赖，支持终端 `swift test` 快速单测，见 [decisions/005](decisions/005-非沙盒独立分发与本地SwiftPackage拆出NoteCore.md)）。
- **运行与分发形态**：菜单栏常驻工具（`LSUIElement = YES`，不占程序坞 Dock 图标）；**非沙盒（Non-Sandboxed）独立分发**（自用 / GitHub Release / 公证 DMG），通过系统「辅助功能（Accessibility）」与「自动化（Automation）」授权完成跨应用上下文采集与摘录。
- **数据存储边界**：
  - **正式笔记（含非读书条目）**：标准纯 Markdown（`.md`），按书归档（`<书名>.md`，含 v1.5 Prompt 白板与 003 非读书归档落点 `闪念.md` / `<主题>.md`，见 [decisions/009](decisions/009-non-reading-entry-source-and-archive.md)）写入用户配置的本地 / iCloud 笔记目录（路径可配置，不硬编码）；v1 历史兜底文件 `未归类.md` 只读兼容，不再写入新条目。
  - **图片附件**：笔记归档引用的图片以本地文件落在笔记文件同级 `assets/`（内容寻址文件名，标准 Markdown 相对引用 `![](assets/<文件名>)`，禁止 base64 内嵌，见 [decisions/010](decisions/010-image-attachment-storage-and-markdown-reference.md)）；只增不减地写入新文件，不重写 / 删除既有笔记与既有 `assets/` 文件。
  - **草稿与应用状态**：偏好设置（含上下文模式与 Agent 会话主题草稿）、浮窗位置、v1.5 未发送的 Prompt 白板草稿，以及 004 未归档草稿图片暂存区（`Application Support/FloatJot/PromptBoard/assets/`、`QuickNote/assets/`）存放在 macOS 本机应用数据目录（`UserDefaults` / `Application Support/FloatJot/`），不污染用户的 Markdown 笔记库。

## 模块划分与职责

| 模块 | 所属层 | 核心职责（单一职责） | 明确不做什么 |
|---|---|---|---|
| `FloatingShell` | macOS 系统壳层（AppKit） | 管理全屏浮窗 `NSPanel` 显隐与层级（`canJoinAllSpaces` + `fullScreenAuxiliary` + `nonactivatingPanel`）、边缘把手、全局快捷键注册、菜单栏常驻入口（`NSStatusItem`） | 不解析 Markdown、不直接读写笔记文件、不承载业务状态 |
| `ContextCapture` | macOS 系统服务层（AppKit / AppleScript / AX） | 采集当前前台阅读上下文（浏览器标签页书名/章节/URL、通过 `AXUIElement` 读取 Typora 文档路径）与非阅读前台应用信息（降级为「Agent 对话 · <应用名>」，不把窗口标题当书名）与一键摘录选中文本，对外输出统一只读上下文模型；封装系统权限状态检测 | 不拼装 Markdown 或提示词、不直接操作 UI 或磁盘笔记 |
| `NoteCore` | 纯核心领域与存储内核（本地 Swift Package） | Markdown 笔记模型（Frontmatter 元数据、`status: organized` 标记、引用块与想法块、非读书条目的来源键 `source=` / `app=`）、按书归档与 `闪念.md` / `<主题>.md` 非读书归档读写（含原子写入/文件协调与无损追加）、Prompt 模板渲染与复制文本组装（含 v1.5 `@文件#章节` 引用解析与展开）、图片附件引用模型与内容寻址文件名 / 重名消解、`assets/` 路径解析与 Markdown 图片语法序列化 / 解析 / 相对→绝对改写 | 严禁引入 `AppKit` / `SwiftUI` / 剪贴板 / 全局快捷键等界面或系统采集依赖（也不做图片编解码与缩略图渲染） |
| `FloatUI` | 界面呈现层（SwiftUI + `NSTextView` 桥接） | 浮窗主视图（速记编辑、上下文模式与元数据条、一键复制；速记与 Prompt 白板标签切换）、轻量附件缩略图条与粘贴失败提示、偏好设置页、权限引导提示与轻量 ViewModel 编排 | 不直接调 AppleScript / `AXUIElement` / `CGEvent`，不手写底层文件格式拼装 |

## 模块间协作与全局契约
- **单向依赖，严禁循环依赖**：
  `FloatingShell`（触发呼出与快捷键事件）→ `FloatUI`（界面与 ViewModel 状态编排）→ `ContextCapture`（通过协议拉取上下文/摘录）& `NoteCore`（领域模型、Markdown 归档与 Prompt 拼装）。
- **协议解耦与可测性**：`FloatUI` 仅依赖 `ContextCapture` 与 `NoteCore` 暴露的 Swift 协议（`protocol`），可在无真实浏览器或辅助功能权限的环境下注入 Mock 覆盖测试。
- **剪贴板边界**：系统剪贴板读写（`NSPasteboard`）与图片解码 / 格式归一化 / 缩略图生成由 App 侧薄封装（`FloatJotApp/Infrastructure/`）执行，`NoteCore` 仅产出纯字符串与纯路径模型。
- **未来跨端复用边界**：`FloatingShell` + `ContextCapture` 构成独立的 macOS 系统能力层；未来若需支持 Windows 而改用 Flutter，该系统层可直接迁入 `macos/Runner/` 复用，Markdown 归档协议与 Prompt 模板规范保持一致。

## 模块内开发架构规范
- **轻量 MVVM + 单向数据流**：SwiftUI 视图拆分为容器视图（浮窗容器 / 设置页）与纯展示子组件（无副作用）；界面状态集中在原生 `@Observable` ViewModel 中，副作用下沉至 `ContextCapture` / `NoteCore` 服务层；不引入重型第三方状态框架。
- **中文输入法（IME）稳定性约束**：浮窗正文编辑区优先通过 `NSViewRepresentable` 桥接 AppKit 原生 `NSTextView`，确保 `nonactivatingPanel` 模式下中文候选框定位、拼音组合态与基础编辑快捷键（`Cmd+C/V/A/Z`）可靠。

## 关键架构决策（ADR）
- 详见 [docs/decisions/](decisions/README.md)，当前已采纳核心决策：
  - [001 卖点是「AI 能直接读懂的读书笔记」，Markdown 只是载体](decisions/001-卖点是AI能直接读懂的读书笔记.md)
  - [002 「接口」是统一的文件格式 + skill，剪贴板只是触发方式](decisions/002-接口是统一的文件格式加skill.md)
  - [003 用 Swift 原生，不用 Electron 或网页](decisions/003-用Swift原生不用Electron或网页.md)
  - [004 产品定位：阅读时为 AI 准备上下文](decisions/004-产品定位阅读时为AI准备上下文.md)
  - [005 非沙盒独立分发与本地 Swift Package 拆出 NoteCore](decisions/005-非沙盒独立分发与本地SwiftPackage拆出NoteCore.md)
  - [006 v1 局部选型：单书 Markdown 条目协议与快捷键及摘录策略](decisions/006-v1局部选型-单书Markdown条目协议与快捷键及摘录策略.md)
  - [007 项目更名为 FloatJot（浮窗小记）](decisions/007-项目更名为FloatJot浮窗小记.md)
  - [008 引用标记语法与 Typora 路径采集策略](decisions/008-引用标记语法与Typora路径采集策略.md)
  - [009 非读书条目的来源编码与归档落点](decisions/009-non-reading-entry-source-and-archive.md)
  - [010 图片附件的本地存储与 Markdown 引用契约](decisions/010-image-attachment-storage-and-markdown-reference.md)
