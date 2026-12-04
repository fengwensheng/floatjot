# FloatJot（浮窗小记）

[![macOS 14.0+](https://img.shields.io/badge/macOS-14.0%2B-000000?style=flat-square&logo=apple)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![Release v0.1.0](https://img.shields.io/badge/Release-v0.1.0-8B3A3A?style=flat-square)](https://github.com/fengwensheng/floatjot/releases/tag/v0.1.0)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)

> 阅读时用快捷键唤出浮窗，速记想法、自动按书归档为 AI 友好的本地 Markdown，并一键复制带上下文的提示词交给任意 AI。
>
> *A native macOS floating quick-note app for uninterrupted fullscreen reading: capture excerpts & thoughts with a global shortcut, archive per-book in AI-ready plain Markdown, and copy structured prompts in one click.*

---

## 项目定位 / Overview

在 macOS 上全屏阅读（例如微信读书网页版、Safari/Chrome 技术文章或长篇文档）时，想记下一段摘录或即时想法，往往需要四指滑切桌面打开备忘录，阅读节奏被彻底打断；而零散记下的摘录与个人批注混在一起，后续交给 AI 整理时也很难分辨「哪些是原文」「哪些是自己的思考」。

**FloatJot（浮窗小记）** 专注解决「阅读采集 → 交给 AI」这一关键链路：

- **阅读零打断**：基于 AppKit `NSPanel(.nonactivatingPanel)` + `.fullScreenAuxiliary`，在任意全屏空间直接浮现，不切换桌面、不抢占程序坞（Dock）位置，`Esc` 一键收起回到阅读。
- **纯文本主权与 AI 可读性**：输入时无需手写任何 Markdown 语法；后台自动按「一本书一个 `.md` 文件」无损归档至你指定的本地 / iCloud 目录，天然区分原文引用（`>`）与个人想法，并兼容外部手写段落与 `status: organized` 标记。
- **本地优先、克制纯粹**：v0.1.0 零后端、零大模型 API Key、零账号同步，所有笔记仅在你主动点击「复制给 AI」时才进入剪贴板离开本机。

---

## 核心特性 / Key Features

- **全屏零打断浮窗 & 屏幕边缘隐形把手**
  - 默认全局快捷键 `⌥⇧N` 秒级唤出 / 隐藏；也可开启屏幕左/右侧边缘隐形把手（悬停 `180ms` 微显，点击唤出，快速划过不误触）。
- **一键摘录 & 跨浏览器上下文自动识别**
  - 默认 `⌥⇧E` 一键抓取前台选中文本（先采集选区再弹窗，杜绝焦点竞争；降级模拟 `⌘C` 后自动恢复用户原有剪贴板文本），光标直接停在想法区。
  - 原生支持 **Safari、Google Chrome、Arc、Microsoft Edge、Brave** 以及 **Chromium PWA 应用**（如 Chrome 安装的微信读书桌面版），自动提取书名、章节（含四段式标题拆分）、作者与来源 URL。
- **纸张文房风格 & 稳定中文输入法（IME）**
  - 自适应浅色宣纸 / 深色暖炭纸外观与暖绛红书签强调色；正文编辑区通过 `NSViewRepresentable` 桥接原生 `NSTextView`，保障中文候选框定位与 `⌘C/V/A/Z` 编辑体验。
- **无损纯文本 Markdown 按书归档**
  - 输入防抖 `500ms` 或收起浮窗时自动原子写入；支持在浮窗内切换查看同一本书尚未整理的速记条目；外部手改文件、新增手写章节或添加 `status: organized` 标记均无损保留。
- **一键「复制给 AI」**
  - 支持「复制给 AI (N条)」（自动过滤 `status: organized` 已整理条目，仅汇总未整理速记）与「仅当前条」两种模式，套用可自定义提示词模板写入系统剪贴板。

---

## 功能展示 / Showcase

> 本章节按里程碑模块化组织，便于后续版本（`v1.5` Prompt 白板 / `v2.0` Skill / `v3.0` MCP）持续追加实机截图。

### v0.1 — 悬浮速记与 AI 归档（Quick Note & AI Archive）

#### 1. 全屏阅读浮窗速记与一键摘录 / Fullscreen Floating Note & One-Key Excerpt

在全屏阅读页面中直接唤出悬浮窗口，不触发桌面切换；上方自动带出书名与章节，支持未整理条目胶囊切换，摘录原文以引用块呈现，下方专注记录个人想法。

![FloatJot v0.1 全屏阅读浮窗速记与一键摘录](docs/assets/showcase/v0.1-01-fullscreen-quick-note.png)

#### 2. 偏好设置与系统权限引导 / Preferences & Permission Guidance

自由指定本地或 iCloud 笔记归档目录、录制全局快捷键、配置屏幕边缘隐形把手与停靠侧、自定义 AI 提示词模板（支持 `{{book}}`、`{{author}}`、`{{source_url}}`、`{{notes}}` 占位符），并实时监测 macOS「辅助功能」与「自动化」授权状态。

![FloatJot v0.1 偏好设置与权限引导](docs/assets/showcase/v0.1-02-settings.png)

#### 3. 单书 Markdown 归档与「复制给 AI」效果 / Per-Book Markdown & Copy-for-AI Output

左栏为自动落盘的 `<书名>.md`：保留 YAML Frontmatter、完整兼容已标 `status: organized` 的旧条目与用户手写的 `## 延伸阅读清单` 章节；右栏为点击「复制给 AI (2条)」生成的剪贴板内容，自动过滤已整理条目，清晰区分原文与思考。

![FloatJot v0.1 Markdown 归档与复制给 AI 效果](docs/assets/showcase/v0.1-03-markdown-and-prompt.png)

<!--
后续版本截图请沿用相同子标题结构与 docs/assets/showcase/vX.Y-NN-slug.png 命名追加：
### v1.5 — Prompt 白板与章节引用（Prompt Board & Section Reference）
### v2.0 — 配套整理工作流（Reading Notes Skill）
### v3.0 — AI 阅读上下文服务（MCP Server）
-->

---

## Markdown 归档协议示例 / Archive Format

每本书对应归档目录下的一个 `.md` 文件，由纯 Swift 内核 [`BookMarkdownCodec`](Packages/NoteCore/Sources/NoteCore/Parsing/BookMarkdownCodec.swift) 进行无损解析与局部写回：

```markdown
---
book: 系统之美
author: 德内拉·梅多斯
source_url: "https://weread.qq.com/web/reader/example"
created_at: 2026-12-04T09:52:00+08:00
updated_at: 2026-12-04T11:52:00+08:00
---

## 2026-12-04 09:52 · 引言
<!-- floatjot: id=note-000 status=organized -->

> 系统思考是一种看到整体、而非只见局部的视角。

先建立整体视角，再拆解具体模块边界，和日常软件架构设计很像。

## 延伸阅读清单

- 对比《复杂》与《控制论》中的反馈回路概念

## 2026-12-04 11:52 · 第一章 系统之基础
<!-- floatjot: id=note-002 status=raw -->

> 如果一个系统的功能或目标发生改变，即使要素和连接完全不变，整个系统的行为也会随之剧变。

产品迭代时也是这样：功能细节没变，但核心目标从「大而全」改成「阅读零打断」，交互取舍会完全不同。
```

---

## 构建、运行与系统权限 / Build & Permissions

### 环境要求 / Requirements

- **macOS 14.0+**（Sonoma 或更高版本）
- **Xcode 16+**（Swift 6，最低部署目标 `MACOSX_DEPLOYMENT_TARGET = 14.0`）

### 构建与测试 / Build & Test

```bash
# 1. 运行纯领域内核 NoteCore 单元测试（零 UI/AppKit 依赖，秒级执行）
cd Packages/NoteCore && swift test

# 2. 运行完整 macOS App 测试套件
xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath .build-xcode -scmProvider system test

# 3. 构建并启动 FloatJot.app
xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -configuration Debug -derivedDataPath .build-xcode -scmProvider system build
open .build-xcode/Build/Products/Debug/FloatJot.app
```

> **签名提示 / Code Signing Note**：
> - 建议在 Xcode 中将 `FloatJot` 与 `FloatJotAppTests` 的 Signing Team 切换为你自己的 `Apple Development` 团队（非沙盒 `ENABLE_APP_SANDBOX = NO`），macOS TCC 会将权限绑定到稳定的 Bundle ID + Team ID，后续重编译无需反复重新勾选权限。
> - 若仅快速本地试跑而暂无签名证书，可在 `xcodebuild` 命令后追加 `CODE_SIGN_IDENTITY="-" DEVELOPMENT_TEAM=""`。

### 首次运行授权与快捷键 / Permissions & Shortcuts

FloatJot 为菜单栏常驻应用（`LSUIElement = YES`，不占用 Dock 图标），启动后可在屏幕右上角菜单栏点击书本图标进入「偏好设置…」。

| 能力 / 快捷键 | 默认值 / 授权位置 | 说明 |
|---|---|---|
| 唤出 / 隐藏浮窗 | `⌥⇧N` | 全局快捷键，可在偏好设置自定义 |
| 一键摘录选中文本 | `⌥⇧E` | 先抓取前台选区，再唤出浮窗聚焦想法区 |
| **辅助功能（Accessibility）** | 系统设置 → 隐私与安全性 → 辅助功能 | 用于跨应用一键摘录选中文本及浏览器 AX 兜底读取 |
| **自动化（Automation）** | 系统设置 → 隐私与安全性 → 自动化 | 首次在 Safari / Chrome / Arc 等浏览器唤出时弹窗授权，用于读取书名、章节与 URL |

---

## 架构概览 / Architecture

FloatJot 采用单向依赖分层设计，将 macOS 系统集成层与纯领域存储内核彻底解耦：

```mermaid
flowchart LR
    Shell["FloatingShell<br/>(NSPanel · EdgeHandle · Hotkey · MenuBar)"] --> UI["FloatUI<br/>(SwiftUI Views · NSTextView · ViewModel)"]
    UI --> Context["ContextCapture<br/>(BrowserTabReader · AX · Selection)"]
    UI --> Core["NoteCore (Swift Package)<br/>(Models · BookMarkdownCodec · PromptAssembler)"]
```

| 模块 | 所在目录 | 核心职责 | 架构边界 |
|---|---|---|---|
| `FloatingShell` | `FloatJotApp/FloatingShell/` | 全屏浮窗 `NSPanel` 显隐与停靠、边缘把手、全局快捷键、菜单栏入口 | 不解析 Markdown、不直接读写笔记文件 |
| `ContextCapture` | `FloatJotApp/ContextCapture/` | 采集浏览器/PWA 标签页书名与章节、一键摘录选区、权限检测 | 不拼装提示词、不操作磁盘笔记 |
| `NoteCore` | `Packages/NoteCore/` | 领域模型、单书 Markdown 无损编解码、原子读写、Prompt 拼装 | **严禁引入** `AppKit` / `SwiftUI` / `Cocoa` |
| `FloatUI` | `FloatJotApp/FloatUI/` | 纸张文房主题、浮窗主视图、`NSTextView` 桥接、偏好设置、ViewModel 编排 | 仅通过协议依赖 `ContextCapture` 与 `NoteCore` |

更多架构设计细节与 ADR 决策记录请参阅 [docs/architecture.md](docs/architecture.md) 与 [docs/decisions/](docs/decisions/README.md)。

---

## 路线图 / Roadmap

- [x] **v0.1.0**：全屏浮窗速记、屏幕边缘隐形把手、浏览器/PWA 上下文识别、一键摘录、按书无损 Markdown 归档、一键「复制给 AI」
- [ ] **v1.5**：Prompt 白板（共用浮窗标签页切换）与 Typora / Markdown 编辑器章节引用（`@文件#章节` 引用模式与原文展开模式）
- [ ] **v2.0**：配套 `reading-notes` Agent Skill，支持短指令驱动本地 AI 直接读写并整理归档文件
- [ ] **v3.0**：本地 MCP 服务，让 Agent 直接查询「最近读了什么、哪些速记尚未整理」

---

## 开源协议 / License

本项目采用 [MIT License](LICENSE) 开源（Copyright © 2026 Vincent Feng）。
