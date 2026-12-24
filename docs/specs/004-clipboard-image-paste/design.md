# [004-clipboard-image-paste] 模块架构设计（Design）

- 状态：已冻结（2026-12-24）
- 上游需求：见 [proposal.md](./proposal.md)
- 全局架构约束：见 [docs/architecture.md](../../architecture.md)
- 技术探针：见 [004-clipboard-image-paste-probe.md](../../research/004-clipboard-image-paste-probe.md)

## 1. 模块内部结构与流程
### 1.1 组件拆分（新增 / 改动文件）

| 层 | 组件（文件） | 职责 | 改动性质 |
|---|---|---|---|
| `NoteCore` | `Attachments/ImageAttachmentModels.swift` | `AttachmentFormat`、`AttachmentReference` 引用模型 | 新增 |
| `NoteCore` | `Attachments/AttachmentFileNamePolicy.swift` | 内容寻址文件名 `img-<sha256前16位>.<ext>` 生成、合法性校验与重名消解（`-2`…） | 新增 |
| `NoteCore` | `Attachments/NoteAttachmentStore.swift` | 向目标 `assets/` 幂等落盘（同字节复用、异字节追加后缀、`NSFileCoordinator` 原子写）、按文件名定位、定向删除 | 新增 |
| `NoteCore` | `Attachments/MarkdownImageSyntax.swift` | Markdown 图片行序列化（含 `<...>` 包裹规则）、本地图片引用解析、`assets/` 相对引用 → 绝对路径改写 | 新增 |
| `NoteCore` | `Models/PromptBoardModels.swift` | `PromptBoardDraft` 增加 `attachments: [AttachmentReference]`（默认 `[]`，向后兼容） | 扩展 |
| `NoteCore` | `Storage/PromptBoardDraftStore.swift` | 保持 `draft.txt` 纯文本不变，新增 sidecar `draft-attachments.json` 读写（`load/save/reset` 一并承载，协议签名不变） | 扩展 |
| `NoteCore` | `Prompt/PromptRenderer.swift` | `render` 增加可选 `attachments` 参数：引用展开只作用于 `draftText`，图片 Markdown 行（绝对路径）追加在正文末尾 | 扩展 |
| `NoteCore` | `Prompt/PromptAssembler.swift`、`Prompt/NonReadingPromptAssembler.swift` | 复制产物中把条目正文里的 `assets/` 相对引用按笔记文件所在目录改写为绝对路径（无图片时输出逐字节不变） | 扩展 |
| App `Infrastructure` | `ClipboardImageReader.swift` | `ClipboardImageReading` 协议 + `SystemClipboardImageReader`（`NSPasteboard` 按优先级取 `Data` 快照，仅 `public.file-url` / 纯文本返回 `nil`） | 新增 |
| App `Infrastructure` | `ImageFormatNormalizer.swift` | PNG/JPEG/GIF 原样返回、TIFF → PNG（ImageIO）归一化、`CGImageSourceCreateThumbnailAtIndex` 生成缩略图 | 新增 |
| App `Infrastructure` | `DraftAttachmentStaging.swift` | 暂存目录解析（`PromptBoard/assets/`、`QuickNote/assets/`）与启动清理 | 新增 |
| App `FloatUI` | `DraftAttachmentList.swift`（模型 + 视图） | 草稿附件项状态机（占位 → 就绪 / 失败）与轻量缩略图条（含 × 移除按钮） | 新增 |
| App `FloatUI` | `NativeTextView.swift` | `NativeTextView` / `KeyRoutingTextView` 增加 `onPasteCommand: (() -> Bool)?`；`Cmd+V` 分支先询问回调，返回 `false` 才走既有 `pasteAsPlainText` | 扩展 |
| App `FloatUI` | `QuickNoteViewModel.swift`、`PromptBoardViewModel.swift` | 粘贴入口、附件列表、移除、归档落盘 / 草稿 sidecar 保存 / 复制交付 / 会话结束清理 | 扩展 |

### 1.2 组件依赖（局部）

```mermaid
flowchart LR
    TV["KeyRoutingTextView / NativeTextView"]
    QVM["QuickNoteViewModel"]
    PVM["PromptBoardViewModel"]
    DL["DraftAttachmentList"]
    CR["ClipboardImageReader（NSPasteboard）"]
    NF["ImageFormatNormalizer（ImageIO）"]
    ST["DraftAttachmentStaging"]
    NAS["NoteAttachmentStore + FileNamePolicy"]
    MIS["MarkdownImageSyntax"]
    PDS["PromptBoardDraftStore（txt + sidecar）"]
    PR["PromptRenderer / PromptAssembler"]
    TV -->|onPasteCommand| QVM
    TV -->|onPasteCommand| PVM
    QVM --> DL
    PVM --> DL
    QVM --> CR
    PVM --> CR
    QVM --> NF
    PVM --> NF
    QVM --> ST
    PVM --> ST
    QVM --> NAS
    PVM --> PDS
    QVM --> PR
    PVM --> PR
    NAS --> MIS
```

### 1.3 核心流程：粘贴 → 暂存 → 交付 / 归档

```mermaid
sequenceDiagram
    participant TV as KeyRoutingTextView
    participant VM as ViewModel
    participant CR as ClipboardImageReader
    participant BG as 后台 Task（Normalizer + Staging）
    participant Core as NoteCore
    participant FS as 磁盘（暂存区 / 笔记目录）
    Note over TV: 用户按 Cmd+V
    TV->>VM: onPasteCommand()
    VM->>CR: snapshotImage()（主线程，仅取 Data 快照）
    alt 剪贴板无图片
        CR-->>VM: nil
        VM-->>TV: false（回退 pasteAsPlainText）
    else 剪贴板有图片
        CR-->>VM: ClipboardImageSnapshot(data, sourceFormat)
        VM->>VM: 追加占位附件项（preparing）
        VM-->>TV: true（不插入任何文本）
        VM->>BG: Task（归一化 + 落暂存 + 缩略图）
        BG->>Core: NoteAttachmentStore.materialize(..., into: 暂存 assets/)
        Core->>FS: 内容寻址原子写
        Core-->>BG: AttachmentReference(fileName…)
        BG-->>VM: MainActor 更新为 ready（缩略图 + 引用）
    end
    Note over VM: 速记：防抖 / 收起归档 → 素材复制到笔记同级 assets/ + 正文追加 ![](assets/…)<br/>白板：防抖写 sidecar；复制时按暂存区绝对路径交付
```

## 2. 接口契约与对外集成

### 2.1 数据模型
#### 2.1.1 附件引用与格式（`NoteCore`）

```swift
/// 落盘图片格式（决定扩展名；与 App 层解码格式一一对应）。
public enum AttachmentFormat: String, Codable, Equatable, Sendable {
    case png, jpeg, gif

    /// png → "png"，jpeg → "jpg"，gif → "gif"
    public var fileExtension: String { ... }
}

/// 草稿 / 归档共用的图片附件引用（纯数据，不含任何图像类型）。
public struct AttachmentReference: Identifiable, Equatable, Codable, Sendable {
    public let id: String            // 草稿项稳定 ID（UUID 字符串），与文件名无关
    public let fileName: String      // 落盘文件名：img-<sha256 前 16 位 hex>.<ext>（碰撞时 -2/-3…）
    public let format: AttachmentFormat
    public let pixelWidth: Int?
    public let pixelHeight: Int?
}
```

- 文件名规则：`img-<sha256(图片字节) 前 16 位小写 hex>.<ext>`；合法文件名白名单正则 `^img-[0-9a-f]{16}(-\d+)?\.(png|jpg|gif)$`（sidecar 读取与引用解析时的路径穿越防线）。
- 同一内容（哈希相同且字节相同）→ 复用既有文件；哈希相同但字节不同 → 追加 `-2`、`-3`… 直至找到空位或同字节文件，**不覆盖**已有文件（ADR-010 决定 1）。

#### 2.1.2 白板草稿模型扩展（`NoteCore`）

```swift
public struct PromptBoardDraft: Equatable, Codable, Sendable {
    public var text: String
    public var attachments: [AttachmentReference] = []   // 旧草稿无此字段 → 空数组
}
```

- `draft.txt` 仍只存 `text`（纯文本，零变化）；`attachments` 存入同目录 sidecar `draft-attachments.json`（JSON 数组，原子写）。
- sidecar 缺失、损坏或字段非法 → 视为空附件列表，`draft.txt` 文本照常读取（不阻塞白板恢复）。

#### 2.1.3 App 层草稿附件状态模型

| 类型 | 位置 | 字段 / 语义 |
|---|---|---|
| `ClipboardImageSnapshot` | App `Infrastructure` | `data: Data`、`sourceFormat: ClipboardSourceFormat`（`.png/.tiff/.jpeg/.gif`）——主线程从 `NSPasteboard` 取出的原始字节快照 |
| `NormalizedImage` | App `Infrastructure` | `data: Data`（PNG/JPEG/GIF 原样字节，或 TIFF→PNG 归一化字节）、`format: AttachmentFormat`、`pixelWidth/pixelHeight: Int` |
| `DraftAttachmentItem` | App `FloatUI` | 视图状态项：`id: String`、`reference: AttachmentReference?`（`nil` = 占位中）、`thumbnail: NSImage?`、`failureMessage: String?` |
| `PreparedAttachment` | App `FloatUI` | 后台 → 主线程回传结果：`reference: AttachmentReference`、`thumbnail: NSImage?`、`stagedFileURL: URL` |

`AttachmentReference` 是跨层唯一共享模型（`NoteCore` 纯数据）；`NSImage` 只出现在 App 层 `DraftAttachmentItem` / `PreparedAttachment`。

### 2.2 对外接口与相邻模块对接
#### 2.2.1 `NoteCore` 新增 / 扩展 API

| API | 输入 → 输出 / 错误语义 |
|---|---|
| `AttachmentFileNamePolicy.fileName(for data: Data, format: AttachmentFormat, existingIn assetsDirectory: URL?) -> String` | 计算内容寻址文件名并消解冲突（纯计算 + 目录只读探测；SHA-256 使用 `CryptoKit`） |
| `NoteAttachmentStore.materialize(data: Data, format: AttachmentFormat, pixelWidth: Int?, pixelHeight: Int?, into assetsDirectory: URL) throws(NoteStorageError) -> AttachmentReference` | 确保 `assets/` 存在（按需创建）→ 同字节幂等复用 / 异字节追加 `-2`… → `NSFileCoordinator` 协调 + 原子写入；目录不可建 / 只读 → `.directoryUnavailable` / `.writeFailed` |
| `NoteAttachmentStore.fileURL(for fileName: String, in assetsDirectory: URL) -> URL?` | 先过文件名白名单校验，非法名返回 `nil`（路径穿越防线） |
| `NoteAttachmentStore.removeFile(named fileName: String, in assetsDirectory: URL)` | 定向删除单个附件文件（移除缩略图回滚用），不存在或非法名则无操作 |
| `MarkdownImageSyntax.imageLine(path: String, alt: String = "") -> String` | 生成 `![](path)`；当 `path` 含空白、`(`、`)`、`<`、`>` 时改为 `![](<path>)`（笔记归档相对路径恒为 ASCII 干净，不加包裹） |
| `MarkdownImageSyntax.parseLocalImagePaths(in markdown: String) -> [String]` | 提取本地图片引用目标（跳过 `http(s)://`、`data:`、base64），自动去 `<...>` 包裹 |
| `MarkdownImageSyntax.rewritingRelativeAssetPaths(in markdown: String, baseDirectory: URL) -> String` | 把 `assets/<合规文件名>` 相对引用改写为 `<baseDirectory>/assets/<文件名>` 绝对路径，其余文本逐字不变 |
| `PromptBoardDraftStore.load() / save(_:) / reset()` | 协议签名不变：`save` 同时原子写 `draft.txt` 与 `draft-attachments.json`（附件为空时删除 sidecar）；`reset` 删除两者；`load` 合并两者 |
| `PromptRenderer.render(_:mode:template:fileLoader:attachments: /* default [] */)` | `attachments` 为已解析的绝对路径列表；展开模式只处理 `draftText`，图片 Markdown 行追加在正文末尾后再套模板；`attachments` 为空时输出与现状逐字节一致 |
| `PromptAssembling.assemble(...)` / `NonReadingPromptAssembling.assemble(...)` | 新增可选 `baseDirectory: URL?`（默认 `nil`）；非空时对 `notes` 块执行 `rewritingRelativeAssetPaths`；空/无图时输出逐字节不变 |

#### 2.2.2 App 层协议与 ViewModel 契约
| 组件 | 接口（示意签名） | 说明 |
|---|---|---|
| `ClipboardImageReading`（`Infrastructure`） | `func snapshotImage() -> ClipboardImageSnapshot?` | 主线程同步调用；读取优先级 `public.png` → `public.tiff` → `public.jpeg` → `com.compuserve.gif` → `NSImage(pasteboard:)` 兜底；仅 `public.file-url` / 纯文本 / 空剪贴板 / 无法解码 → `nil`；同时含文本与图片 → 返回图片；兜底路径取 `NSImage(pasteboard:)` 的 `tiffRepresentation` 作为 `data` 并标记 `sourceFormat = .tiff`（与 TIFF 分支共用 TIFF→PNG 归一化），保证 `sourceFormat` 始终落在 `.png/.tiff/.jpeg/.gif` 四值内 |
| `ImageFormatNormalizing`（`Infrastructure`） | `func normalize(_ snapshot: ClipboardImageSnapshot) -> NormalizedImage?`；`func thumbnail(for imageData: Data, maxPixel: Int) -> NSImage?` | png/jpeg/gif 原样字节返回；tiff 走 ImageIO 转 PNG（不压缩 / 缩放 / 重采样）；解码失败返回 `nil`；全部在后台调用 |
| `DraftAttachmentStaging`（`Infrastructure`） | `promptBoardAssetsDirectory: URL`、`quickNoteAssetsDirectory: URL`、`cleanupPromptBoardOrphans(referenced: Set<String>)`、`resetQuickNoteStaging()` | 目录位于 `Application Support/FloatJot/` 下（`PromptBoard/assets/`、`QuickNote/assets/`）；启动时清理未被白板 sidecar 引用的暂存文件并清空速记暂存目录 |
| `NativeTextView`（`FloatUI`） | 新增 `onPasteCommand: (() -> Bool)?` | `KeyRoutingTextView.performKeyEquivalent` 的 `Cmd+V` 分支：回调返回 `true` → 已处理（图片）；`false` / 未设置 → 原有 `pasteAsPlainText(nil)`；不影响 `Cmd+C/A/X/Z` 与中文 IME 组合态判断 |
| `QuickNoteViewModel`（`FloatUI`） | `public var attachments: [DraftAttachmentItem]`；`public func handlePasteCommand() -> Bool`；`public func removeAttachment(id: String)`；`public var hasDraftContent: Bool` | 归档时（`persistCurrentEntrySync`）把 `currentEntry.thought` 末尾追加 `![](assets/<fileName>)` 行并落盘到笔记同级 `assets/`；`currentEntry` 自身不写入 Markdown 文本（编辑区仍是用户纯文本）；归档失败保留附件与暂存；会话结束（收起浮窗 / 新建条目 / 切换上下文模式 / 切换条目）→ `flushPendingSave` 后清空附件项并删除不再被引用的暂存文件 |
| `PromptBoardViewModel`（`FloatUI`） | `public var attachments: [DraftAttachmentItem]`；`public func handlePasteCommand() -> Bool`；`public func removeAttachment(id: String)` | `init` 从 `draftStore.load()` 恢复附件并校验暂存文件存在；`persistDraftSync` 写 `draft.txt` + sidecar；`copyToPasteboard` 把附件解析为暂存区绝对路径传给 `PromptRenderer.render`；`resetDraft` 清空 sidecar 与暂存图片文件 |

#### 2.2.3 关键行为契约
- **粘贴优先级**：`Cmd+V` 时先问 `onPasteCommand()`；剪贴板含图片 → 消费事件、不插入任何文本/乱码；无图片 → 原 `pasteAsPlainText` 行为不变（REQ-401 / REQ-402 / NG-06）。
- **异步与非阻塞**：主线程只做 `snapshotImage()`（`Data` 拷贝）与占位项插入；归一化、暂存写盘、缩略图生成都在后台 `Task`，完成后回主线程更新（REQ-404 / AC-408）。
- **超大图与多图口径（对齐 AC-415）**：不设图片尺寸 / 像素 / 体积 / 图片张数上限；超大尺寸截图与同条目多图均按正常路径落盘与生成缩略图（文件名经内容寻址天然干净、缩略图固定 256px 下采样保证预览正常，且 NG-02 禁止缩放/压缩，故不做体积裁剪）；仅解码失败（`normalize` 返回 `nil`）或磁盘写入失败才进入失败提示。
- **速记归档合成规则**：写入 `.md` 的条目正文 = 用户 `thought` +（若有附件）空行 + 每条 `![](assets/<fileName>)` 一行；每次归档都从 `thought` + 当前附件列表重新合成，同一附件重复归档不重复追加引用，移除后重新归档即从文件消失（REQ-414 / AC-401）。仅图片无文字的速记视为非空条目，可正常归档。
- **速记归档回滚**：移除附件后下一次归档成功时，若该笔记文件全文（`BookMarkdownCodec` 读出的原文）不再包含该 `fileName` 引用，则调用 `removeFile` 删除该 `assets/` 文件（ADR-010 决定 5）。
- **暂存文件删除口径（引用计数保护）**：移除附件项、白板清空草稿或会话结束清理时，**仅当当前草稿 / 会话内再无其它附件项引用该 `fileName` 时才删除暂存文件**（白板按 sidecar 剩余引用集合判断，速记按当前附件项判断）；因内容寻址幂等复用会让同草稿内多张附件项共享同一 `fileName`，未清空引用前不得删除暂存文件（白板与速记同规则）。启动孤儿清理与白板重开加载同样按 sidecar 引用集合判存。
- **速记与白板草稿恢复口径（REQ-405）**：白板草稿（`draft.txt` 文本 + sidecar 附件）跨收起浮窗、切换窗口与 App 重启恢复，暂存文件缺失的附件静默丢弃；速记草稿文本本身不跨重启（沿用 v1 契约），归档前不丢图由「防抖自动归档 + 收起即归档」保证，归档后图片以 `![](assets/...)` 落在笔记文件中可长期恢复，因此速记暂存目录不承担跨重启恢复、启动时清空（ADR-010 决定 3）。
- **白板复制交付**：`copyToPasteboard` 先按 `copyMode` 渲染 `draftText`（展开模式只展开 `@` 引用），再把附件按暂存区绝对路径渲染为 Markdown 图片行追加在正文末尾，同一 `fileName` 去重只发一行；输出为纯 Markdown、无 base64（REQ-408 / REQ-413 / AC-404）。仅图片无文字的白板视为非空可复制。
- **读写兼容**：无图片时 `BookMarkdownCodec` / `PromptRenderer` / `PromptAssembler` / `NonReadingPromptAssembler` 输出与 v1/v1.5/003 逐字节一致（REQ-410 / NG-06 / AC-417）。

### 2.3 用户操作路径与交互契约（仅前端/GUI/交互模块填写，纯后端可删）
#### 2.3.1 界面形态
- 缩略图条位于输入框下方、底部状态/操作栏上方，横向排列小尺寸缩略图（不超过编辑区一行的两倍高），每张右上角带 × 移除按钮；占位态为同尺寸半透明块 + 进度指示。
- **正式界面只保留轻量缩略图条**：仅展示缩略图与右上角 × 移除按钮，不展示文件名 / 尺寸 / 体积 / Markdown 引用行，也不提供 Prompt 预览面板或演示控制；定稿原型中出现的卡片信息、Prompt 预览、演示控制（场景按钮 / `⌘⇧V` / Toast）与 `assets/` 列表**仅属原型演示壳，不进入正式 App 界面**。正式界面依据以本小节与 §2.3.2 为准，原型本体按此修订后重新定稿（原型摘要变更需重新核对确认）。
- 不新增「选择图片 / 上传 / 管理附件」按钮或面板，粘贴即生效（守住 REQ-403、原则 1 零打断）；无附件时附件条不占位、不改变现有布局。
- 布局约束（避免重踩 `docs/pitfalls.md` #4）：缩略图条使用固定高度（缩略图固定边长常量）+ 横向 `ScrollView`，占位块与就绪缩略图尺寸一致以免粘贴完成后重排；不使用 `minWidth` + `maxWidth` 弹性框组合或 `.layoutPriority`，防止 `NSHostingView` minSize 计算触发 Auto Layout 约束循环崩溃；以真机启动测试兜底。
- 不写死配色、字号与间距：沿用现有面板的材质、圆角与语义色（`secondary` / `accentColor` 等）。

#### 2.3.2 关键操作路径
| 功能点 | 触发入口 | 操作流 / 界面反应 | 成功态 | 失败 / 边界态 |
|---|---|---|---|---|
| 速记粘贴图片 | 速记想法输入框 `Cmd+V`（剪贴板含图片） | 附件条立即出现占位缩略图 → 后台归一化 + 写暂存 + 生成缩略图 → 占位替换为真实缩略图 | 缩略图显示；编辑区文本不变、无乱码；超大尺寸截图与同条目多图均正常落盘并生成缩略图；防抖自动归档把图片落盘到笔记同级 `assets/` 并在条目正文追加相对引用 | 剪贴板无图片 → 回退原纯文本粘贴；二进制无法解码 → 移除占位并提示「无法读取剪贴板图片」；暂存/笔记目录不可写 → 错误条可读提示，草稿与图片保留，下次保存重试 |
| 白板粘贴图片 | Prompt 白板编辑区 `Cmd+V`（剪贴板含图片） | 同上，缩略图条出现在编辑区下方 | 缩略图显示；超大尺寸截图与多图均正常落盘；草稿 sidecar 随防抖自动保存；笔记目录不产生任何文件 | 同上；草稿尚未归属笔记文件，不触碰用户笔记目录 |
| 移除缩略图 | 缩略图右上角 × | 立即移除该项（占位中则取消后台任务）→ 触发一次保存 | 归档 / 复制产物无该引用；仅当当前草稿 / 会话内无其它项引用该 `fileName` 时删除暂存文件；速记若已归档且笔记不再引用则撤回删除 `assets/` 文件 | 文件不存在 / 删除失败 → 静默忽略，不阻断编辑 |
| 速记归档（含图） | 防抖自动归档 / 收起浮窗 / 切换条目或模式 | 图片落盘到 `<书名>.md` / `闪念.md` / `<主题>.md` 同级 `assets/`（不存在则创建）→ 条目正文追加空行 + `![](assets/img-xxx.png)` | 底部「已自动归档」；Typora / Obsidian / GitHub 可渲染；无 base64 | 未配置笔记目录 / 只读 / `assets/` 创建失败 → 顶部错误条（可读提示），内存草稿与暂存图片不丢 |
| 白板复制给 AI | 底部「复制给 AI」 | 引用模式：`@路径#章节` 保留 + 正文末尾追加绝对路径图片行；展开模式：展开章节原文 + 正文末尾追加绝对路径图片行 | 剪贴板为纯 Markdown，含 `![](</abs/path/…>)`（含空格路径用 `<...>` 包裹），Agent 可直接读图；无 base64；沿用既有「已复制」反馈 | 仅图片无文字也可复制；完全为空 → 保持现有「白板为空，未复制」提示 |
| 重开浮窗 / 重启 App 恢复 | 选中白板标签页或重新启动 App | 读 `draft.txt` + `draft-attachments.json` → 按暂存目录解析文件 → 生成缩略图 | 文本与缩略图均恢复 | sidecar 损坏按空附件处理；暂存文件缺失的附件静默丢弃，不崩溃 |
| 清空白板草稿 | 工具栏垃圾桶 → 确认弹窗 | 清空文本 + 删除 sidecar + 删除引用的暂存图片文件 | 白板恢复空态 | 删除失败仅提示，不崩溃 |
| 收起速记后重新唤出 | 速记标签页再次打开 | 已归档条目的图片以 `![](assets/…)` 纯文本引用留在条目正文里（普通 Markdown 文本），缩略图条只代表当前未结束编辑会话中新增的图片 | 条目文本完整、历史图片仍可被下游 AI 按笔记目录定位 | 无附件时与现状完全一致 |

#### 2.3.3 边界说明（易被误判为缺陷的行为）

- 速记自动归档后若用户随后手动删改正文中的 Markdown 图片语法，属于用户对纯文本笔记的正常编辑，应用不解析/不回写（守住原则 2 纯文本主权与 NG-06 无损追加）。
- 白板里的图片路径是 App 暂存区绝对路径，属草稿态引用；只有速记归档后的笔记文件才拥有可移植的相对路径引用。

## 3. 架构合规检查与局部 ADR
- **架构合规检查**：
  - 依赖方向不变：`FloatingShell` → `FloatUI` → `ContextCapture` & `NoteCore`；本次新增能力全部落在 `FloatUI`、`Infrastructure` 与 `NoteCore`，不修改 `FloatingShell` / `ContextCapture` 内部实现。
  - `NoteCore` 红线：新增附件模块只用 `Foundation` + `CryptoKit`（纯计算哈希），不 `import AppKit` / `SwiftUI` / `ImageIO`；`NSPasteboard`、`NSImage`、ImageIO 编解码与缩略图全部隔离在 App 层 `Infrastructure`，并通过 `ClipboardImageReading` / `ImageFormatNormalizing` 协议注入 ViewModel，单元测试可 Mock。
  - 剪贴板写入仍走既有 `ClipboardWriting` 薄封装，`NoteCore` 只产出纯字符串。
  - 不新增第三方依赖、不新增系统权限（无需辅助功能 / 自动化即可读取剪贴板图片）。
- **局部技术决策**：见 [decisions/010 图片附件的本地存储与 Markdown 引用契约](../../decisions/010-image-attachment-storage-and-markdown-reference.md)（`assets/` 同级落盘、内容寻址文件名与幂等去重、TIFF→PNG 归一化、白板暂存与绝对路径交付、速记复制产物绝对路径改写）。
- **技术探针**：见 [004-clipboard-image-paste-probe.md](../../research/004-clipboard-image-paste-probe.md)（本机截图剪贴板类型清单、读取优先级、4K TIFF→PNG 与缩略图耗时）。

## 4. 非功能性约束
- **安全**：
  - 文件名与引用解析一律经白名单正则 `^img-[0-9a-f]{16}(-\d+)?\.(png|jpg|gif)$` 校验，并做目录前缀校验，防止手改 `draft-attachments.json` 或 Markdown 注入 `../` 路径穿越。
  - 只处理剪贴板中可解码的图片字节；不读取 `public.file-url` 指向的文件（NG-03），不发起任何网络请求，不生成 base64。
  - 暂存写入只发生在 `Application Support/FloatJot/` 下的既有应用数据目录内，不修改用户笔记目录里的其他文件。
- **性能**：
  - 主线程只做剪贴板 `Data` 快照与占位项插入；归一化（探针实测 4K TIFF→PNG 约 40ms）、暂存写盘与缩略图（约 22ms）全部在后台 `Task`；缩略图固定按 256px 最大边下采样生成，避免整张大图驻留内存。
  - 启动清理只枚举两个暂存目录与一个 sidecar JSON，无定时器、无监听；不粘贴图片时空载 CPU / 内存与 v1 / v1.5 / 003 持平（AC-410）。
  - 归档按内容寻址幂等命中，重复归档不重写已存在且字节相同的文件；防抖保存沿用既有节奏。
- **错误处理策略**：
  - 粘贴解码失败 / 暂存写入失败：移除占位项，给出可读提示（如「无法读取剪贴板图片」），不影响纯文本粘贴与编辑。
  - 笔记目录未配置、只读或 `assets/` 创建失败：归档中止并进入既有 `saveState = .error` 错误条，内存草稿、附件缩略图与暂存文件全部保留，下一次保存重试（AC-412）。
  - sidecar 损坏 / 字段非法：按空附件列表处理并保留 `draft.txt` 文本；暂存文件缺失的附件在加载时静默丢弃。
  - 所有异常分支不崩溃、不向主线程抛未捕获错误，纯文本链路行为不变。

## 5. 集成验证点（对应集成测试）
- [ ] `Cmd+V` 图片拦截：图片剪贴板时 `onPasteCommand` 返回 `true` 且编辑区文本不变；纯文本剪贴板回退 `pasteAsPlainText` 与现状一致（AC-402 / REQ-401）。
- [ ] 同时含文本与图片的剪贴板（网页右键复制图片形态）以图片为准；`public.file-url` / 空剪贴板 / 损坏二进制不生成图片、不崩溃（AC-402 / AC-414）。
- [ ] 读取优先级与格式：`public.png` 命中时字节原样落盘；TIFF-only 归一化为 PNG 且像素尺寸不变；JPEG / GIF 原样字节（字节级相等断言）（AC-403 / REQ-407）。
- [ ] 速记归档三类落点（`<书名>.md` / `闪念.md` / `<主题>.md`）：同级 `assets/` 生成对应文件、正文追加 `![](assets/img-xxx.png)`、无 base64；移除缩略图后重新归档引用消失，且不再被该笔记引用的 `assets/` 文件被撤回删除（AC-401 / AC-403 / REQ-414）。
- [ ] 白板复制交付：引用 / 展开两种模式输出均为纯 Markdown，图片行为暂存区绝对路径（含空格路径用 `<...>` 包裹），展开模式不破坏图片引用；草稿阶段用户笔记目录 `assets/` 不出现该文件（AC-404 / AC-416）。
- [ ] 白板草稿恢复：关闭浮窗再唤出、退出并重启 App 后 `draft.txt` 文本、sidecar 附件与缩略图恢复；清空白板同时删除 sidecar 与暂存图片文件（AC-406）。
- [ ] 幂等去重与冲突不覆盖：重复粘贴同一图只产生一份文件；预置同名不同字节文件时新图以 `-2` 后缀落盘且既有文件字节不变（AC-411）。
- [ ] 笔记目录不可用 / 只读：错误提示可读、不崩溃、当前草稿与已粘贴图片（含暂存文件）保留（AC-412）。
- [ ] 路径兼容：笔记目录含中文、空格或位于 iCloud Drive 时，相对引用仍为 ASCII 干净的 `assets/...`，复制产物绝对路径可被本地读取（AC-413）。
- [ ] 速记「复制给 AI」产物中条目正文的 `assets/` 相对引用改写为基于该 `.md` 所在目录的绝对路径；无图片条目输出与现状逐字节一致（ADR-010 / AC-417）。
- [ ] `NoteCore` `swift test` 覆盖：`AttachmentReference`、`AttachmentFileNamePolicy`（哈希命名 / `-2` 冲突 / 非法名拒绝）、`NoteAttachmentStore`（幂等 / 冲突 / 定向删除）、`MarkdownImageSyntax`（序列化 / `<...>` 包裹 / 解析 / 相对→绝对改写）、`PromptBoardDraftStore` sidecar 兼容（旧 `draft.txt` 无 sidecar 时正常读取）；`NoteCore` 零 `AppKit` / `NSImage` import（AC-405）。
- [ ] 性能回归：粘贴 4K 截图时主线程无卡顿、继续键入与中文候选框正常；浮窗呼出延迟、归档总耗时与无图场景持平（AC-408 / AC-409 / AC-410）。

## 6. UI 原型定稿
- **定稿原型**：[v2](./prototype/v2.html)（完整布局与交互以该 HTML 为准）
- **设计摘要**：
  - **改动要点**
  - **轻量缩略图条**：`#attList` 改为 `.thumb-strip`，每项 78×58 圆角缩略图（`object-fit: cover`）+ 右上角悬浮圆形 `×`，卡片上的文件名、尺寸、体积、Markdown 引用行全部移除；缩略图条超出高度时内部滚动。
  - **演示壳标注**：右侧顶部新增虚线标签「演示壳，不属正式界面」，两个面板 header 的 badge 同步标注，面板边框改为虚线以弱化视觉权重。
  - **删除超大图拒绝分支**：新增「超大尺寸截图 6000×4000」场景，粘贴后正常落盘并显示缩略图，Toast 提示「已按原尺寸落盘」；新增「二进制解码失败」场景，Toast 红字提示「剪贴板图片解码失败，未插入」，不写入 `assets/`。
  - **保留演示能力**：Prompt 预览（绝对路径高亮）与演示控制（场景切换、`assets/` 落盘列表）仅作为演示壳存在，正式浮窗内不出现文件名与路径信息。
