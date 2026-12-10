# 002-prompt-board 技术探针：Typora 文档路径 / 章节引用采集可行性

- 日期：2026-12-10
- 关联规格：`docs/specs/002-prompt-board/proposal.md`（REQ-103 / REQ-104）
- 探针性质：只读、有界（约 10–15 分钟），不写业务代码。

## 调研问题

v1.5 Prompt 白板要从前台 Typora 读取「当前文档路径 + 章节」，并支持「选中文本 → 插入引用标记」。要确认三件事：

1. Typora 是原生还是 Electron/Chromium（决定 AX 树形态）。
2. 能否拿到**完整文件路径**（引用标记的命根子），还是只能拿到文件名。
3. 「章节定位」是系统层能力（AX 直接暴露），还是纯逻辑（读 `.md` 文件自己算）。

## 结论（TL;DR）

- Typora 是**原生 Cocoa + WebKit 渲染**（非 Electron），文档型应用。
- **文件名可靠可得**：AppleScript `name of window` 稳定返回 `未归类.md` 这类文件名（Automation 权限 v1 已授，shell 实测即可取到）。
- **完整路径拿不到现成方案**：Typora 的 `document.path` AppleScript 属性残缺（报 -1728），只能寄望 AX `kAXDocumentAttribute`（**需在 App 内实测**，shell 进程无辅助功能权限）。
- **章节定位是纯逻辑，不是系统能力**：Typora 编辑器是 WebKit 渲染，AX 不暴露「当前章节」；正确做法是「全路径 + 选中文本 → 在 `.md` 里向前搜索最近的标题」。

## 详细发现

### 1. 应用形态
- `/Applications/Typora.app`，版本 1.14.18（`abnerworks.Typora`）。
- `file`：Mach-O universal binary（x86_64 + arm64）→ 原生，非 Electron。
- `otool -L`：链接 `WebKit.framework` + `AppKit` + `QuartzCore` 等；`Frameworks/` 仅 `Sparkle.framework`（自动更新），无 `Electron` / `asar`。
- `Info.plist`：`NSPrincipalClass=TyApplication`（自定义 NSApplication 子类）、`NSDocumentClass=Document`（文档型）、`NSAppleScriptEnabled=1`（可脚本化）、`Resources/TypeMark`（自研 Markdown 渲染引擎）。
- 结论：编辑区是 WebKit/自定义渲染，AX 树形态介于原生窗口与 web 区域之间，需实测选区读取。

### 2. AppleScript（Automation 权限）
Typora 的 `sdef` 声明了 `document.path`（`type text`，描述「The document's path」）与 `window.name`。实测：

| 调用 | 结果 |
|---|---|
| `name of front window` / `name of every window` | ✅ 稳定返回文件名（如 `未归类.md`、`langgraph.md`、`verification.md`） |
| `id of front window` | ✅ 返回窗口 id（如 `42380`） |
| `path of front document` / `path of document 1` | ❌ `-1728`（Can't get path） |
| `document of front window` / `name/path of document of front window` | ❌ 空 / `-1728` |
| `count documents` | ⚠️ 返回 `1`，与 13 个窗口不符（`document` 脚本对象残缺） |
| `selection of front document` | ❌ `-1728`（无 selection 属性） |

结论：**AppleScript 只能稳定拿到「文件名」，拿不到「路径」和「选区」**。

### 3. AX（辅助功能权限）
- shell 探针进程 `AXIsProcessTrusted: false` → **无法从 shell 枚举 Typora 的 AX 树**（`AXWindows` 等全为 nil）。
- 但 `FloatJot.app` 本机已授「辅助功能」权限（v1 已实测摘录浏览器），故下列关键属性**必须在 App 内实测**，本探针无法在 shell 侧定论：
  - `kAXDocumentAttribute`：NSDocument 窗口的标准属性，通常返回文件 URL（全路径的最可能来源）。
  - `kAXSelectedTextAttribute`：Typora 编辑区（WebKit）选区读取（v1 `SelectionCapturer` 已有 AX 直读 + `Cmd+C` 降级经验，可直接复用）。
  - `kAXTitleAttribute`：窗口标题（预期等价于 AppleScript 的 `name of window`，仅文件名）。

### 4. 章节定位
Typora 的编辑器是 WebKit/自定义渲染，AX **不会**直接暴露「光标所在章节」。因此章节定位应下沉为纯逻辑（`NoteCore` 可 `swift test` 单测）：
- 输入：完整文件路径 + 选中文本（或光标锚文本）。
- 算法：读 `.md` 原文 → 定位选中文本在文中的位置 → 向前搜索最近的 `#`/`##` 标题行 → 得到章节标题文本。

## 对设计的影响（将在 design.md 落实）

1. **引用标记的「章节编号」假设要修正**（对应审计 SEM-002）：Markdown 标题未必自带编号（`## 竞品对比` 而非 `## 3.2 竞品对比`）。引用标记应改为「**文件路径 + 章节标题文本**」（如 `@调研报告.md#竞品对比`），标题若自带编号则原样保留；不再依赖「3.2」这种编号。
2. **全路径获取是最大风险点**：首选 AX `kAXDocumentAttribute`；若 App 内实测拿不到，则 AppleScript 只剩文件名，无法可靠还原目录 → 回退到 AC-106 / AC-110 的「手动填写/粘贴完整路径」。
3. **文件名可用 AppleScript 兜底**：成本低、权限已具备，可用于窗口标题展示与「已读取文件」的降级提示。
4. **选中文本复用 v1 能力**：`ContextCapture.SelectionCapturer`（AX 直读 + `Cmd+C` 降级）直接复用到 Typora，不另造轮子。

## 待验证项（App 内，进 design 前需在 FloatJot 里跑通）

- [ ] `kAXDocumentAttribute` 是否返回 Typora 当前窗口的文件 URL（决定全路径方案是否成立）。
- [ ] `kAXSelectedTextAttribute` 在 Typora WebKit 编辑区的可读性（决定是否总走 `Cmd+C` 降级）。
- [ ] `kAXTitleAttribute` 是否与 AppleScript `name of window` 一致（仅文件名、无路径）。
