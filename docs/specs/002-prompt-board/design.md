# [002-prompt-board] 模块架构设计（Design）

- 状态：已冻结（2026-12-11）
- 上游需求：见 [proposal.md](./proposal.md)
- 全局架构约束：见 [docs/architecture.md](../../architecture.md)

## 1. 模块内部结构与流程
本设计横跨四模块，在既有骨架上新增「Prompt 白板」能力，不改变 v1 速记标签页。组件与数据流如下：

```mermaid
flowchart LR
  subgraph FS["FloatingShell 系统壳层"]
    HotKey["全局快捷键<br/>复用摘录热键"]
  end
  subgraph FUI["FloatUI 界面层"]
    Tabs["标签页切换<br/>速记 / 白板"]
    Editor["白板编辑区<br/>NSTextView 桥接"]
    VM["PromptBoardViewModel<br/>@Observable"]
    Copy["复制 / 模式切换"]
  end
  subgraph CC["ContextCapture 系统服务层"]
    Typora["TyporaContextCapturer<br/>AX + AppleScript"]
    Sel["SelectionCapturer<br/>复用 v1"]
  end
  subgraph NC["NoteCore 纯内核"]
    Ref["ReferenceParser<br/>解析 / 展开"]
    Loc["MarkdownHeadingLocator<br/>章节定位"]
    Draft["PromptBoardDraftStore<br/>草稿持久化"]
  end
  HotKey --> Tabs
  Tabs --> Editor
  Editor --> VM
  Copy --> VM
  VM --> Typora
  VM --> Sel
  VM --> Ref
  VM --> Loc
  VM --> Draft
```

核心流程「选中章节 → 插入引用」：

```mermaid
sequenceDiagram
  participant U as 用户(Typora)
  participant FS as FloatingShell
  participant VM as PromptBoardViewModel
  participant CC as TyporaContextCapturer
  participant NC as NoteCore
  U->>FS: 选中文本 + 摘录快捷键
  FS->>VM: 触发插入引用
  VM->>CC: currentMarkdownDocument()
  CC->>CC: AX 读 kAXDocumentAttribute 路径
  CC->>CC: 读选中文本(AX / Cmd+C 降级)
  CC-->>VM: {filePath, selectedText}
  VM->>NC: chapterTitle(selection, in: fileText)
  NC-->>VM: 章节标题
  VM->>VM: 拼 @绝对路径#章节 插入光标
  VM->>NC: DraftStore.save(防抖)
```

- 依赖方向严格遵循 `FloatingShell → FloatUI → ContextCapture & NoteCore`，无循环依赖。
- 章节定位、引用解析/展开、草稿持久化全部在 `NoteCore`（零 UI/系统依赖，可 `swift test`）；系统侧只负责「读路径 + 读选区」。
- 全路径与选区读取的系统策略详见 [探针结论](../../research/002-prompt-board-typora-ax-probe.md)。

## 2. 接口契约与对外集成

### 2.1 数据模型
`NoteCore` 核心数据结构（Swift）：

```swift
/// 引用标记：@绝对路径#章节标题（章节可缺省）
struct ReferenceMark: Equatable {
    let filePath: String        // @ 与 # 之间的绝对路径
    let chapterTitle: String?   // # 之后的章节标题文本；nil=未指定章节
}

/// 复制模式
enum PromptCopyMode: Equatable {
    case reference   // 引用模式：保留 @路径#章节 原样
    case expand      // 展开模式：把引用替换为章节原文
}

/// 白板草稿（纯文本，含内联引用标记）
struct PromptBoardDraft: Equatable {
    var text: String
}
```

`ContextCapture` 对外只读上下文模型：

```swift
/// Typora 采集结果
struct MarkdownDocumentContext: Equatable {
    var filePath: String?       // AX kAXDocumentAttribute 优先；缺失走手动兜底
    var fileName: String?       // AppleScript name of window（仅文件名，降级展示用）
    var selectedText: String?   // 选中文本（AX / Cmd+C 降级）
}
```

实体关系（简版类图）：

```mermaid
classDiagram
  class ReferenceMark {
    +String filePath
    +String? chapterTitle
  }
  class PromptBoardDraft {
    +String text
  }
  class MarkdownDocumentContext {
    +String? filePath
    +String? fileName
    +String? selectedText
  }
  class PromptRenderer {
    +parseReferences(text)
    +render(text, mode, loader)
  }
  class MarkdownHeadingLocator {
    +chapterTitle(selection, markdown)
    +sectionBody(title, markdown)
  }
  PromptRenderer --> ReferenceMark
  PromptRenderer --> MarkdownHeadingLocator
```

（`MarkdownDocumentContext` 属 `ContextCapture`，其余属 `NoteCore`；此处仅示概念关联。）

### 2.2 对外接口与相邻模块对接
`NoteCore` 暴露纯逻辑接口（无 UI/系统依赖）：

```swift
/// 引用解析与渲染（复制文本组装）
enum PromptRenderer {
    /// 解析文本内所有 @路径#章节 引用标记
    static func parseReferences(in text: String) -> [(mark: ReferenceMark, range: Range<String.Index>)]
    /// 按模式渲染复制文本；expand 时用 fileLoader 读源文件
    /// template：白板自定义模板文本（可选），非 nil 时包裹白板内容（占位符规则见 tasks）
    static func render(
        _ text: String,
        mode: PromptCopyMode,
        template: String? = nil,
        fileLoader: (String) throws -> String
    ) -> String
}

/// Markdown 章节定位（纯逻辑）
enum MarkdownHeadingLocator {
    /// 在 markdown 原文中定位 selection 所属的最近标题（返回标题文本）
    static func chapterTitle(for selection: String, in markdown: String) -> String?
    /// 按章节标题截取该章节正文（到同级/更高级标题为止）；找不到返回 nil
    static func sectionBody(for chapterTitle: String, in markdown: String) -> String?
}

/// 白板草稿持久化（Application Support/FloatJot/PromptBoard/draft.txt）
protocol PromptBoardDraftStoring {
    func load() -> PromptBoardDraft
    func save(_ draft: PromptBoardDraft) throws
    func reset() throws   // 清空白板草稿（对应偏好设置「重置」）
}
```

`ContextCapture` 暴露系统采集协议（`FloatUI` 通过协议注入 Mock 测试）：

```swift
protocol MarkdownEditorContextProviding {
    func currentMarkdownDocument() async throws -> MarkdownDocumentContext
}
```

`FloatUI` 的 `PromptBoardViewModel`（`@Observable`）负责编排，不直接调 `AXUIElement`/`AppleScript`：

```swift
@Observable
final class PromptBoardViewModel {
    var draftText: String
    var copyMode: PromptCopyMode
    var templateText: String?       // 白板自定义模板文本
    var activeTab: PanelTab          // .quickNote | .promptBoard
    func insertReference(at range: NSRange)
    func copyToPasteboard()
    func autosaveIfNeeded()          // 输入防抖后调用
    func resetDraft()                // 清空并落盘
}
```

- 剪贴板写入仍由系统侧薄封装（`NSPasteboard`）执行，`NoteCore` 只产出纯字符串。
- `fileLoader` 注入使展开逻辑可在无真实文件环境下单测。

### 2.3 用户操作路径与交互契约（仅前端/GUI/交互模块填写，纯后端可删）
| 功能点 | 触发入口 | 操作流 / 页面反应 | 成功态 | 失败 / 边界态 |
|---|---|---|---|---|
| 切到白板 | 浮窗内「白板」标签 | 切换到白板编辑区，载入上次草稿 | 白板文本恢复，光标就位 | 草稿文件缺失→空白板，不报错 |
| 插入引用 | Typora 选中文本 + 摘录快捷键（白板态复用） | 读 Typora 路径+选区→算章节→光标处插入 `@路径#章节` | 引用标记插入，不粘原文 | 拿不到路径→弹「手动填/粘贴路径」；无选区→不插空标记 |
| 复制给 AI | 白板「复制」按钮 | 按当前模式渲染写剪贴板（若有自定义模板则包裹） | 引用模式=原文标记；展开模式=章节原文替换 | 展开时章节/文件缺失→该引用替换为占位提示 |
| 切换复制模式 | 复制按钮旁的模式切换 / 偏好设置默认值 | 切换 `引用/展开`，下次复制生效 | 即时生效并持久化默认值 | — |
| 查看/重置草稿 | 偏好设置「白板草稿」区 | 展示草稿保存位置；提供「清空草稿」按钮 | 显示位置 + 一键清空 | 清空前二次确认；磁盘异常提示 |
| 编辑白板模板 | 偏好设置「白板模板」区 | 编辑自定义模板文本（可选） | 复制时模板包裹白板内容 | 留空=不包裹，直接复制白板原文 |
| 手动补路径 | 采集失败提示里的输入框 | 用户粘贴/选择绝对路径 | 用该路径生成引用标记 | 路径非法/不存在→提示，仍可保存草稿 |
| 草稿自动保存 | 输入防抖 / 切标签 / 收起浮窗 / 退出 | 草稿原子写入 Application Support | 重启原样恢复 | 磁盘写失败→仅提示，不丢内存态 |

## 3. 架构合规检查与局部 ADR
- **架构合规检查**：
  - 依赖方向为 `FloatingShell → FloatUI → ContextCapture & NoteCore`，未出现反向依赖。
  - `NoteCore` 新增组件零 `AppKit`/`SwiftUI`/剪贴板/快捷键依赖，遵守红线；文件读取通过注入的 `fileLoader` 完成，可单测。
  - 复用 v1 `ContextCapture.SelectionCapturer`（AX 直读 + `Cmd+C` 降级），不重复实现。
- **局部技术决策**（关键选型，需确认；确认后将落盘 `docs/decisions/008-引用标记语法与Typora路径采集策略.md`）：
  1. **引用标记语法 `@绝对路径#章节标题文本`**：章节用「标题文本」匹配（如 `@/…/调研报告.md#竞品对比`），**不依赖编号**（Markdown 标题未必自带 `3.2` 这类编号，见 [探针结论](../../research/002-prompt-board-typora-ax-probe.md)）。修正 proposal REQ-104 样例 `#3.2 竞品对比` 的编号假设。
  2. **全路径采集策略**：首选 AX `kAXDocumentAttribute`（NSDocument 窗口标准属性）→ 失败降级「AppleScript `name of window` 仅得文件名 + 手动补全/粘贴路径」（AC-106 / AC-110）。`kAXDocumentAttribute` 尚需在 App 内实测（探针 shell 无辅助功能权限）。

## 4. 非功能性约束
- **安全**：引用展开只读源文件、绝不写回；草稿仅存 `Application Support/FloatJot/`，不污染用户 Markdown 笔记库；剪贴板写入由系统侧薄封装，`NoteCore` 不触碰 `NSPasteboard`。
- **性能**：单次引用展开 ≤ 200ms（本地 `.md` 常规规模）；草稿防抖落盘不阻塞主线程；白板常驻空载 CPU 趋近 0%、内存维持轻量原生水平。
- **错误处理策略**：权限缺失→清晰提示+系统设置跳转，不崩溃；路径/章节/文件缺失→引用展开替换为占位提示，不静默吞掉；空选区→不插入空引用标记；磁盘写失败→提示但保留内存态。

## 5. 集成验证点（对应集成测试）
- [ ] 白板标签切换与草稿持久化：切标签/收起/重启后白板文本与引用标记完整恢复（AC-101）。
- [ ] 插入引用闭环：Typora 选中文本+快捷键 → 白板插入 `@路径#章节`，不粘原文（AC-102）。
- [ ] 引用模式复制：剪贴板含白板文本与原样 `@路径#章节`（AC-103）。
- [ ] 展开模式复制：每个引用被替换为对应章节原文，其余文本不变（AC-104）。
- [ ] 展开内核单测：`NoteCore` 对解析/章节定位/截取覆盖正常、章节缺失、文件缺失分支（AC-105）。
- [ ] 权限缺失与路径降级：无辅助功能权限时手动补路径仍可用，速记标签不受影响（AC-106）。
- [ ] 边界：引用目标不存在→占位；非 Markdown 编辑器前台→手动兜底；空白板/空选区不产生垃圾；中文路径正确（AC-109~112）。
