# [004-clipboard-image-paste] 任务拆分与编排（Tasks）

- 状态：已冻结（2026-12-24）
- 关联规范：[proposal.md](./proposal.md) · [design.md](./design.md)

## 1. 总览与编排
- **任务总数**：5
- **执行顺序**：
  - 批次 1（无依赖）：Task 1（`NoteCore` 附件内核与白板草稿 sidecar）
  - 批次 2（依赖 Task 1）：Task 2（`Infrastructure` 剪贴板读取、格式归一化与暂存区）
  - 批次 3（依赖 Task 2）：Task 3（`FloatUI` 速记链路：粘贴入口、缩略图条、归档落盘与回滚）
  - 批次 4（依赖 Task 3）：Task 4（`FloatUI` 白板链路：草稿恢复、复制交付与清空）
  - 批次 5（依赖 Task 3、Task 4）：Task 5（面板视图缩略图条 + 端到端集成与实机验收）
- **分层红线**：Task 1 只动 `Packages/NoteCore`（仅 `Foundation` + `CryptoKit`，零 UI / 系统依赖，`swift test` 覆盖）；Task 2 只动 `FloatJotApp/Infrastructure`；Task 3 / Task 4 只动 `FloatJotApp/FloatUI` 与 `FloatJotApp.swift` 组合根注入；Task 5 只动两个面板视图、测试与 `verification.md`。
- **编排理由**：`NoteCore` 是跨层唯一共享模型（`AttachmentReference` / `AttachmentFormat`）的唯一来源，必须先定型；App 层协议与默认实现（`ClipboardImageReading` / `ImageFormatNormalizing` / `DraftAttachmentStaging`）先于 ViewModel 编排落地以便 Mock 注入；白板链路复用速记链路先建好的 `DraftAttachmentList` 组件与「主线程只取快照 + 后台落盘」范式，故排在速记之后。

## 2. 任务清单
### Task 1：NoteCore 附件内核与白板草稿 sidecar
- **描述**：在 `NoteCore` 落地附件纯逻辑与既有接口扩展：① `Attachments/ImageAttachmentModels.swift`——`AttachmentFormat`（`png` / `jpeg` / `gif`，`fileExtension` 映射 `png` / `jpg` / `gif`）与 `AttachmentReference`（`id` / `fileName` / `format` / `pixelWidth?` / `pixelHeight?`）；② `Attachments/AttachmentFileNamePolicy.swift`——内容寻址文件名 `img-<sha256 前 16 位小写 hex>.<ext>`、同字节幂等复用、哈希前缀碰撞追加 `-2` / `-3`…、合法文件名白名单正则 `^img-[0-9a-f]{16}(-\d+)?\.(png|jpg|gif)$`；③ `Attachments/NoteAttachmentStore.swift`——`materialize(data:format:pixelWidth:pixelHeight:into:)`（按需建 `assets/`、`NSFileCoordinator` 协调 + 原子写、复用既有 `NoteStorageError`）、`fileURL(for:in:)`（白名单 + 目录前缀校验，非法名返回 `nil`）、`removeFile(named:in:)`（定向删除，不存在 / 非法名无操作）；④ `Attachments/MarkdownImageSyntax.swift`——`imageLine(path:alt:)`（路径含空白、`(`、`)`、`<`、`>` 时用 `![](<path>)` 包裹）、`parseLocalImagePaths(in:)`（跳过 `http(s)://`、`data:`、base64，自动去 `<...>`）、`rewritingRelativeAssetPaths(in:baseDirectory:)`（仅改写 `assets/<合规文件名>` 相对引用为绝对路径，其余文本逐字不变）；⑤ `Models/PromptBoardModels.swift`——`PromptBoardDraft` 增加 `attachments: [AttachmentReference] = []`；⑥ `Storage/PromptBoardDraftStore.swift`——`draft.txt` 纯文本格式不变，新增 sidecar `draft-attachments.json`（`load` / `save` / `reset` 一并承载，**协议签名不变**；附件为空时 `save` 不写 / 删除 sidecar；sidecar 缺失、损坏或字段非法视为空附件且不影响 `draft.txt` 读取）；⑦ `Prompt/PromptRenderer.swift`——`render` 增加可选 `attachments: [String] = []`，引用展开只作用于 `draftText`，图片 Markdown 行追加在正文末尾再套模板；⑧ `Prompt/PromptAssembler.swift` 与 `Prompt/NonReadingPromptAssembler.swift`——`assemble` 增加可选 `baseDirectory: URL? = nil`，非空时对 `notes` 块执行 `rewritingRelativeAssetPaths`。
- **输入**：`design.md` 2.1.1 / 2.1.2 / 2.2.1 / 2.2.3 / 3；[ADR-010](../../decisions/010-image-attachment-storage-and-markdown-reference.md)；`proposal.md` REQ-406 / REQ-407 / REQ-408 / REQ-409 / REQ-410 / REQ-413；Task 依赖无。
- **输出（交付物）**：`Packages/NoteCore/Sources/NoteCore/Attachments/` 下 4 个新文件、`Models/PromptBoardModels.swift`、`Storage/PromptBoardDraftStore.swift`、`Prompt/PromptRenderer.swift`、`Prompt/PromptAssembler.swift`、`Prompt/NonReadingPromptAssembler.swift` 的扩展，以及 `Packages/NoteCore/Tests/NoteCoreTests/` 下对应单测。
- **前置依赖**：无（承接已冻结 v1 / v1.5 / 003 `NoteCore`）。
- **验收标准（含单元测试）**：
  - [ ] `cd Packages/NoteCore && swift test` 全绿，新增用例覆盖：内容寻址命名与同字节幂等复用、哈希前缀冲突追加 `-2` / `-3` 且既有文件字节不变（AC-411）、`fileURL` 拒绝 `../` 与非法名、`removeFile` 定向删除与不存在时无操作（REQ-414 / ADR-010 决定 5）。
  - [ ] `PromptBoardDraftStore`：`draft.txt` 字节格式与现状一致，sidecar 往返读写、附件为空时不残留 sidecar、sidecar 缺失 / 损坏 / 字段非法时降级为空附件且文本照常读取（REQ-412 / AC-406）。
  - [ ] `MarkdownImageSyntax`：干净路径不加 `<...>`、含空白 / 括号路径加包裹、`parseLocalImagePaths` 跳过 `http(s)://` / `data:` / base64、`rewritingRelativeAssetPaths` 仅改写 `assets/` 相对引用（REQ-408 / AC-413）。
  - [ ] 无附件时 `PromptRenderer.render` / `PromptAssembling.assemble` / `NonReadingPromptAssembling.assemble` 输出与现状**逐字节相等**（新增 `attachments: []` 与 `baseDirectory: nil` 的回归断言，REQ-410 / NG-06 / AC-417）。
  - [ ] `grep -rnE "import (AppKit|SwiftUI|Cocoa|ImageIO|KeyboardShortcuts|ApplicationServices)" Packages/NoteCore/Sources` 无命中，且新增代码未引入第三方依赖（AC-405）。

### Task 2：Infrastructure 剪贴板读取、格式归一化与暂存区
- **描述**：在 `FloatJotApp/Infrastructure` 落地 App 层能力与模型：① `ClipboardImageReader.swift`——`ClipboardImageReading` 协议 + `SystemClipboardImageReader`，主线程同步 `snapshotImage() -> ClipboardImageSnapshot?`，读取优先级固定 `public.png` → `public.tiff` → `public.jpeg` → `com.compuserve.gif` → `NSImage(pasteboard:)` 兜底（兜底取 `tiffRepresentation` 作 `data` 并标 `sourceFormat = .tiff`，与 TIFF 分支共用归一化，保证 `sourceFormat` 仅取 `.png/.tiff/.jpeg/.gif`）；仅 `public.file-url` / 纯文本 / 空剪贴板 / 无法解码 → `nil`；同时含文本与图片 → 返回图片；② `ImageFormatNormalizer.swift`——`ImageFormatNormalizing` 协议 + 默认实现：`normalize(_:) -> NormalizedImage?`（png / jpeg / gif 原样字节返回，tiff 走 ImageIO `CGImageSource` → `CGImageDestination` 转 PNG，不压缩 / 缩放 / 重采样，解码失败返回 `nil`）、`thumbnail(for:maxPixel:) -> NSImage?`（`CGImageSourceCreateThumbnailAtIndex`，固定 256px 最大边）；③ `DraftAttachmentStaging.swift`——`promptBoardAssetsDirectory`（`Application Support/FloatJot/PromptBoard/assets/`）、`quickNoteAssetsDirectory`（`Application Support/FloatJot/QuickNote/assets/`）、`cleanupPromptBoardOrphans(referenced: Set<String>)`、`resetQuickNoteStaging()`；④ App 层模型 `ClipboardImageSnapshot` / `NormalizedImage`（见 `design.md` 2.1.3）。所有编解码 / 写盘 API 均标注为在后台调用，不在主线程执行重活。
- **输入**：`design.md` 2.1.3 / 2.2.2 / 4；[004 技术探针](../../research/004-clipboard-image-paste-probe.md)；`proposal.md` REQ-401 / REQ-402 / REQ-404 / REQ-407 / REQ-412；Task 1 交付物（`AttachmentFormat`）。
- **输出（交付物）**：`FloatJotApp/Infrastructure/ClipboardImageReader.swift`、`FloatJotApp/Infrastructure/ImageFormatNormalizer.swift`、`FloatJotApp/Infrastructure/DraftAttachmentStaging.swift`，以及 `FloatJotAppTests/` 下对应单测（含 Mock 版 `ClipboardImageReading` / `ImageFormatNormalizing` 供后续任务复用）。
- **前置依赖**：Task 1。
- **验收标准（含单元测试）**：
  - [ ] 读取优先级与兜底：以可注入的假剪贴板 / 类型数据断言 PNG 优先于 TIFF；TIFF-only 命中 `.tiff`；JPEG / GIF 命中对应格式；兜底路径 `sourceFormat == .tiff` 且 `data == 原 tiffRepresentation`（REQ-402 / AC-402）。
  - [ ] `public.file-url` / 纯文本 / 空剪贴板 / 损坏二进制 → `snapshotImage()` 返回 `nil` 或 `normalize` 返回 `nil`，不崩溃且不产生文件（AC-414 / NG-03）。
  - [ ] PNG / JPEG / GIF 经 `normalize` 后输出字节与输入**逐字节相等**；TIFF → PNG 输出合法 PNG 魔数且 `pixelWidth/pixelHeight` 与原图一致（REQ-407 / AC-403）。
  - [ ] `thumbnail(for:maxPixel: 256)` 对 4K 图产出最大边 256 的缩略图；`cleanupPromptBoardOrphans(referenced:)` 仅删除未被引用文件、保留引用文件与目录本身；`resetQuickNoteStaging()` 清空速记暂存目录且不触碰 `PromptBoard/`（REQ-412 / AC-416）。
  - [ ] `xcodebuild -scheme FloatJot -destination 'platform=macOS' build` 通过；新增代码仅在 `Infrastructure` 层 import `AppKit` / `ImageIO`。

### Task 3：FloatUI 速记链路（粘贴入口 / 缩略图条 / 归档落盘与回滚）
- **描述**：① `FloatUI/NativeTextView.swift`——`NativeTextView` / `KeyRoutingTextView` 增加 `onPasteCommand: (() -> Bool)?`，在 `performKeyEquivalent` 的 `Cmd+V` 分支先询问回调，返回 `true` 消费事件且不插入任何文本，返回 `false` / 未设置才走既有 `pasteAsPlainText(nil)`；不动 `Cmd+C/A/X/Z` 与中文 IME 组合态判断；② `FloatUI/DraftAttachmentList.swift`——`DraftAttachmentItem`（`id` / `reference?` / `thumbnail?` / `failureMessage?`）、`PreparedAttachment`（`reference` / `thumbnail?` / `stagedFileURL`）与轻量缩略图条视图（仅缩略图 + 右上角 `×`，固定高度 + 横向 `ScrollView`，占位块与就绪缩略图同尺寸；**禁用 `minWidth` + `maxWidth` 组合与 `.layoutPriority`**，避免 `docs/pitfalls.md` #4 约束循环崩溃；不展示文件名 / 尺寸 / 体积 / 引用行）；③ `FloatUI/QuickNoteViewModel.swift`——新增 `attachments: [DraftAttachmentItem]`、`handlePasteCommand() -> Bool`、`removeAttachment(id:)`、`hasDraftContent`；粘贴时主线程仅 `snapshotImage()` + 追加占位项，归一化 / 暂存落盘（写入 `QuickNote/assets/`）/ 缩略图在后台 `Task`，完成后回主线程替换为就绪项；`removeAttachment(id:)` 移除处于占位中（`reference == nil`）的附件项时需取消其后台 `Task` 并移除占位项，不残留暂存文件或引用；`persistCurrentEntrySync` 归档时正文 = `thought` +（有附件时空行）+ 每条 `![](assets/<fileName>)` 一行，图片 `materialize` 到笔记文件同级 `assets/`，仅图片无文字视为非空条目；移除附件后下一次归档成功时若该笔记文件全文不再引用该 `fileName` 则 `removeFile` 定向删除；暂存文件删除按**当前会话附件项引用计数**保护（同 `fileName` 仍被其它项引用时不删）；`assets/` 或目录不可用时沿用 `saveState = .error` 并保留内存草稿、缩略图与暂存文件；会话结束（收起浮窗 / 新建条目 / 切换上下文模式 / 切换条目）`flushPendingSave` 后清空附件项并删除无引用暂存文件；「复制给 AI」路径调用 `promptAssembler.assemble`（当前单条 / 整篇读书两类）与 `nonReadingAssembler.assemble`（当前单条 / 整篇两类）共 4 处调用点均传入该 `.md` 所在目录作为 `baseDirectory`，使条目正文里的 `assets/` 相对引用改写为绝对路径；④ `FloatJotApp.swift` 组合根注入速记侧依赖（`ClipboardImageReading` / `ImageFormatNormalizing` / `DraftAttachmentStaging`），并在 `applicationDidFinishLaunching` 启动时调用 `resetQuickNoteStaging()` 清空速记暂存目录。
- **输入**：`design.md` 1.3 / 2.2.2 / 2.2.3 / 2.3.2 / 4；`proposal.md` REQ-401 / REQ-403 / REQ-405 / REQ-411 / REQ-414；Task 1、Task 2 交付物。
- **输出（交付物）**：`FloatJotApp/FloatUI/NativeTextView.swift` 扩展、`FloatJotApp/FloatUI/DraftAttachmentList.swift` 新增、`FloatJotApp/FloatUI/QuickNoteViewModel.swift` 扩展、`FloatJotApp/FloatJotApp.swift` 组合根注入，以及 `FloatJotAppTests/` 下速记粘贴 / 归档 / 回滚集成用例。
- **前置依赖**：Task 2（并复用 Task 1 的 `NoteAttachmentStore` / `MarkdownImageSyntax`）。
- **验收标准（含单元测试）**：
  - [ ] `Cmd+V` 图片拦截：图片剪贴板时 `handlePasteCommand()` 返回 `true` 且编辑区文本不变；纯文本剪贴板返回 `false` 并回退 `pasteAsPlainText`，行为与现状一致（AC-402 / NG-06）。
  - [ ] 异步非阻塞：粘贴后立即出现占位项，归一化 / 写盘在后台完成；用 Mock 断言主线程调用路径不含编解码与磁盘写入（REQ-404 / AC-408）。
  - [ ] 三类落点（`<书名>.md` / `闪念.md` / `<主题>.md`）归档：笔记同级 `assets/` 生成对应文件，正文追加 `![](assets/img-xxx.png)`，文件中无 base64；仅图片无文字的条目可正常归档（AC-403 / REQ-411）。
  - [ ] 移除即回滚：移除缩略图后重新归档引用消失；当笔记全文不再引用该 `fileName` 时对应 `assets/` 文件被删除，仍被其它条目引用时不删（REQ-414 / ADR-010 决定 5）。
  - [ ] 占位态移除：粘贴后尚未就绪即移除该项，对应后台 `Task` 被取消、占位消失，暂存目录与归档产物均不残留该图（design.md 2.3.2）。
  - [ ] 速记「复制给 AI」产物：读书与非读书两套复制路径（单条 / 整篇）中条目正文的 `assets/` 相对引用均改写为该 `.md` 所在目录的绝对路径；无图片条目输出与现状逐字节一致（ADR-010 决定 4 / AC-413 / AC-417）。
  - [ ] 暂存引用计数保护：同一剪贴板内容粘贴两次共享同一 `fileName`，移除其中一项后暂存文件仍存在；仅移除最后一项 / 会话结束时才删除（`design.md` 2.2.3）。
  - [ ] 失败态：笔记目录只读或 `assets/` 创建失败 → `saveState == .error` 且 `attachments`、暂存文件与 `currentEntry.thought` 全部保留；解码失败 → 移除占位项并给出可读提示，不崩溃（AC-412 / AC-414）。
  - [ ] 同条目多图与超大尺寸截图均正常落盘并生成缩略图，不设任何尺寸 / 体积 / 张数上限（AC-415 / NG-02）。
  - [ ] 启动清理：App 启动时 `resetQuickNoteStaging()` 清空速记暂存目录且不触碰 `PromptBoard/`（ADR-010 决定 3）。
  - [ ] `xcodebuild -scheme FloatJot -destination 'platform=macOS' build` 通过（组合根注入无缺参）。

### Task 4：FloatUI 白板链路（草稿恢复 / 复制交付 / 清空）
- **描述**：扩展 `FloatUI/PromptBoardViewModel.swift`：① 新增 `attachments: [DraftAttachmentItem]`、`handlePasteCommand() -> Bool`、`removeAttachment(id:)`，粘贴链路复用 Task 3 的「主线程只取快照 + 后台归一化 / 写暂存区（`PromptBoard/assets/`）+ 缩略图」范式与 `DraftAttachmentList` 组件；② `init` 从 `draftStore.load()` 恢复附件并按暂存目录校验文件存在，暂存文件缺失的附件静默丢弃、sidecar 损坏按空附件处理；③ `persistDraftSync` 随防抖把 `draft.txt` 与 sidecar 一并保存；④ `copyToPasteboard` 先按 `copyMode` 渲染 `draftText`（展开模式只展开 `@` 引用），再把附件解析为暂存区**绝对路径**传给 `PromptRenderer.render(_:mode:template:fileLoader:attachments:)`，同一 `fileName` 去重只发一行，含空白 / 括号路径由 `MarkdownImageSyntax` 用 `<...>` 包裹；仅图片无文字视为非空可复制；⑤ `resetDraft` 清空文本与 sidecar，并按当前附件项引用计数删除暂存图片文件；⑥ 移除附件仅在草稿内无其它项引用该 `fileName` 时删暂存文件；处于占位中（`reference == nil`）的附件项被移除时取消对应后台 `Task` 并移除占位项，不残留暂存文件或引用（同 Task 3 / `design.md` 2.3.2）；⑦ 启动时接入 `cleanupPromptBoardOrphans(referenced:)`（引用集合取 sidecar 剩余引用）；⑧ `FloatJotApp.swift` 组合根注入白板侧依赖。
- **输入**：`design.md` 2.2.2 / 2.2.3 / 2.3.2 / 4；[ADR-010](../../decisions/010-image-attachment-storage-and-markdown-reference.md)；`proposal.md` REQ-405 / REQ-408 / REQ-412 / REQ-413 / AC-416；Task 1～Task 3 交付物。
- **输出（交付物）**：`FloatJotApp/FloatUI/PromptBoardViewModel.swift` 扩展、`FloatJotApp/FloatJotApp.swift` 组合根注入补充，以及 `FloatJotAppTests/` 下白板草稿 / 复制 / 清空 / 恢复集成用例。
- **前置依赖**：Task 3（`DraftAttachmentList` 组件与粘贴范式）。
- **验收标准（含单元测试）**：
  - [ ] 白板复制交付：引用与展开两种模式输出均为纯 Markdown，图片以暂存区绝对路径出现在正文末尾（含空白 / 括号路径用 `<...>` 包裹），无 base64，展开模式不破坏图片引用；同一 `fileName` 只输出一行；仅图片无文字可复制（AC-404 / REQ-413 / ADR-010 决定 4）。
  - [ ] 草稿阶段用户笔记目录零写入：粘贴并保存草稿后笔记目录 `assets/` 不出现任何文件（AC-416 / REQ-412）。
  - [ ] 重启恢复：重建 ViewModel 后 `draft.txt` 文本、sidecar 附件与缩略图恢复；暂存文件缺失的附件静默丢弃；sidecar 损坏时文本仍恢复（AC-406）。
  - [ ] 清空白板：`resetDraft` 后 sidecar 与无引用暂存图片文件被删除；sidecar 语法上无残留附件（ADR-010 决定 3）。
  - [ ] 占位态移除：粘贴后尚未就绪即移除该项，对应后台 `Task` 被取消、占位消失，暂存目录与 sidecar 均不残留该图（`design.md` 2.3.2）。
  - [ ] 无图片场景白板复制输出与现状逐字节一致（新增回归断言，AC-417 / NG-06）。
  - [ ] `xcodebuild -scheme FloatJot -destination 'platform=macOS' build` 通过。

### Task 5：面板视图缩略图条 + 端到端集成与实机验收
- **描述**：① `QuickNotePanelView` 与 `PromptBoardPanelView` 在输入框下方、底部操作栏上方接入轻量缩略图条（`DraftAttachmentList` 视图），无附件时不占位、不改变现有布局，**不新增任何选择 / 上传 / 管理附件按钮或面板**，严格按 `design.md` 2.3.1 与 §6 定稿原型 v2 的**正式界面部分**实现（原型中的卡片信息、Prompt 预览、演示控制与 `assets/` 列表属演示壳，不进正式 App）；② 补齐 `design.md` 第 5 节全部集成验证点与 `proposal.md` 第 3 节 E2E 验收；③ 产出 `docs/specs/004-clipboard-image-paste/verification.md` 待人工 / 独立验证代理签收。
- **输入**：`design.md` 2.3 / 5 / 6；`proposal.md` 第 3 节（AC-401～AC-417）；`docs/pitfalls.md` #4；Task 3、Task 4 交付物。
- **输出（交付物）**：`FloatJotApp/FloatUI/QuickNotePanelView.swift`、`FloatJotApp/FloatUI/PromptBoardPanelView.swift` 视图接入、`FloatJotAppTests` 集成用例、`docs/specs/004-clipboard-image-paste/verification.md`。
- **前置依赖**：Task 3、Task 4。
- **验收标准（含单元测试）**：
  - [ ] 完成 `design.md` 第 5 节 12 条集成验证点（`Cmd+V` 拦截、文本 + 图片优先级、格式与字节保真、三类落点归档与回滚、白板绝对路径复制交付、草稿恢复、幂等去重与冲突不覆盖、目录不可用、中文 / 空格 / iCloud 路径、速记复制产物相对→绝对改写、`NoteCore` `swift test` 覆盖与零 UI import、性能回归）。
  - [ ] `cd Packages/NoteCore && swift test` 与 `FloatJotAppTests` 的 `xcodebuild test` 全绿，Debug `FloatJot.app` 构建成功。
  - [ ] 实机验收：系统截图在速记与白板 `Cmd+V` 出现缩略图且无乱码（AC-401）；纯文本粘贴与中文 IME 组合态回归无变化（AC-402 / AC-417）；Typora / Obsidian 打开归档后的 `.md` 能渲染图片且无 base64（AC-403）；4K 截图粘贴时继续键入与中文候选框不卡顿（AC-408）。
  - [ ] 真机启动测试无 Auto Layout 约束循环崩溃（`docs/pitfalls.md` #4 防复发，含缩略图条出现后的多图场景）。
  - [ ] 实机复核真实网页右键复制图片的剪贴板类型组合（`docs/research/004-clipboard-image-paste-probe.md`「待验证项」），按图片优先于文本处理且不读取 `public.file-url` 指向的文件。

## 3. 阶段收尾检查
- [ ] 完成 `design.md` 中的集成测试验证
- [ ] 完成 `proposal.md` 中的 E2E 端到端验收
- [ ] 产出 `verification.md` 并完成人工 / 独立验证代理证据签收（防共谋抽查）
- [ ] 若本模块调整了全局模块边界或接口，已同步更新 `docs/architecture.md` 与 `docs/decisions/`（无变更可跳过）
- [ ] 标记本模块 `proposal.md`、`design.md`、`tasks.md`、`verification.md` 为「已冻结」，并同步 `docs/status.md`
