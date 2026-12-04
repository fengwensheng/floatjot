# 006 v1 局部选型：单书 Markdown 条目协议、全局热键与一键摘录策略
- 日期：2026-12-03
- 状态：已采纳

## 背景
进入 `001-v1-quick-note` 的模块架构设计（`design.md`）阶段，需为三项直接影响核心体验与长期文件兼容性的局部技术方案定型：单书 `.md` 条目元数据编码方式、全局快捷键实现方案、以及浏览器选中文本一键摘录的底层采集机制。

## 决定
1. **单书 `.md` 条目协议**：每条速记采用「可读二级小标题（`## 时间 · 章节`）+ 紧跟一行隐形 HTML 元数据注释（记录 `id` 与 `status`）+ `>` 原文引用块 + 想法正文」格式；自动落盘按 `id` 原地增量更新，并完整保留文件中非 ReadFloat 条目的用户手写区域。
2. **全局快捷键**：主 App 壳层（`FloatingShell` / `FloatUI`）引入成熟轻量单功能 SwiftPM 包 `KeyboardShortcuts`（底层基于 Carbon `RegisterEventHotKey`，无需「输入监控」高危权限，自带 SwiftUI 快捷键录制控件）；纯领域包 `NoteCore` 继续保持零第三方依赖。
3. **一键摘录采集策略**：采用「`AXUIElement`（`kAXSelectedTextAttribute`）优先无痕直读 + 读取为空时自动降级模拟 `Cmd+C`（附原剪贴板快照恢复与 `org.nspasteboard.TransientType` 标记）」双路径策略。

## 理由
- HTML 注释在 Typora / Obsidian / GitHub 预览视图中完全隐藏，不破坏笔记阅读观感，同时提供机器稳定的条目 `id` 与 `status=raw/organized` 定位点，满足「纯 Markdown 单文件真相源」与外部手改无损兼容要求（优于可见机械字段或独立 `.json` 伴生文件）。
- `KeyboardShortcuts` 久经验证且体量极小，避免重复手写虚拟键码映射与录制器 UI；将其限制在 App 壳层不破坏 `NoteCore` 的纯净边界。
- 微信读书网页版等前端重渲染阅读器经常导致 `AXUIElement` 无法直接读取选区；优先直读 + 降级模拟 `Cmd+C` 兼顾了日常无痕体验与复杂网页的高成功率。

## 影响
- `NoteCore` 的 `BookMarkdownCodec` 需实现按条目 `id` 定位的局部无损写回，并同时兼容识别元数据行 `status=organized` 与用户手写 `status: organized`。
- Xcode 主工程增加唯一外部 SwiftPM 依赖 `KeyboardShortcuts`。
- `ContextCapture` 的 `SelectionCapturer` 需设置合理的剪贴板轮询超时上限（如 150ms）并尽量完整还原原 `NSPasteboardItem`。
