# 005 非沙盒独立分发与本地 Swift Package 拆出 NoteCore
- 日期：2026-12-03
- 状态：已采纳

## 背景
完成项目骨架初始化后，复盘了是否改用 Flutter 以及 macOS 工程形态、权限分发模型。最终确认继续沿用 003 的 Swift 原生方案（AppKit 壳 + SwiftUI 视图），但需要定下分发权限边界与模块隔离机制，兼顾跨应用采集能力、快速单测以及未来若需支持 Windows（切 Flutter）时的代码复用性。

## 决定
1. **采用非沙盒（Non-Sandboxed）独立分发**：不开启 App Sandbox、不面向 Mac App Store 上架，以自用或独立安装包（DMG / GitHub Release）形态运行，通过 macOS「辅助功能（Accessibility）」与「自动化（Automation）」授权跨应用工作。
2. **采用 Xcode App 工程 + 本地 Swift Package 工程组织**：将纯领域与文本归档内核拆为独立本地 Swift Package `NoteCore`（零 `AppKit`/`SwiftUI` 依赖），Xcode 主 App Target 承载系统壳层（`FloatingShell`、`ContextCapture`）与界面层（`FloatUI`）。
3. **隔离 macOS 系统能力层**：将浮窗、快捷键、浏览器/编辑器上下文采集收口在独立系统模块中，不散落进 SwiftUI 视图。

## 理由
- ReadFloat 的核心场景高度依赖跨应用采集（读取浏览器当前标签页书名与 URL、一键摘录选中文本、v1.5 通过 `AXUIElement` 读取 Typora 当前打开文档的路径）以及向用户指定的本地/iCloud 笔记目录直接写入文件；App Sandbox 会对这些能力施加严格限制，导致体验大幅妥协。
- `NoteCore` 拆为本地 Swift Package 后，编译器强制阻止反向依赖界面或系统 API，改 Markdown 格式与 Prompt 模板时可通过 `swift test` 秒级验证，无需启动桌面 App Host。
- 相比现在直接用 Flutter（需同时维护 Swift 系统壳 + MethodChannel 桥接 + Dart UI，且 `nonactivatingPanel` 叠加中文输入法风险高），先用原生落地 v1 更轻更稳；而清晰隔离系统能力层后，未来若为支持 Windows 迁移 Flutter，`FloatingShell` 与 `ContextCapture` 可直接移入 `macos/Runner/` 复用。

## 影响
- 无法直接上架 Mac App Store，后续对外分发需使用 Apple 公证（Notarization）或源码/Release 分发。
- 首次使用时需引导用户授予「辅助功能」和「自动化」权限，并在权限缺失时提供可读提示与降级体验。
- `docs/architecture.md` 确立四模块单向依赖结构，后续所有 SDD 规格设计须遵守 `NoteCore` 零 UI/系统依赖红线。
