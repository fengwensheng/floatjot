# [004-clipboard-image-paste] 验收清单

- 状态：已冻结（2026-12-24）
- 关联规格：[proposal.md](./proposal.md) · [design.md](./design.md) · [tasks.md](./tasks.md)
- 使用方式：保留 **3–6 项** 高杠杆验收，写操作放在 `/tmp/` 临时项目。每项用一句话说明测试目标，操作步骤使用从 1 开始连续编号的 Markdown 列表。由开发者勾选各项及文末整体验收结论。
- 说明：本文件覆盖 Task 1～Task 5 的自动化验收与实机人工操作项：Task 1（`NoteCore` 附件内核与白板草稿 sidecar）、Task 2（`Infrastructure` 剪贴板读取、格式归一化与暂存区）、Task 3（`FloatUI` 速记粘贴 / 缩略图条 / 归档落盘与回滚）、Task 4（`FloatUI` 白板链路：草稿恢复 / 复制交付 / 清空）与 Task 5（面板视图缩略图条接入、端到端集成与实机验收）。

---

## 准备工作

```bash
cd /Users/vincentfeng/Dev/ai/demo/floatjot
```

---

## 验收项 1：NoteCore 附件内核单测全绿（命名 / 幂等 / 冲突不覆盖 / 路径穿越 / 定向删除）
- **验收类型**：【自动化 · 可跳过复跑】
- **测试目标**：验证内容寻址文件名、同字节幂等复用、哈希前缀冲突追加 `-2`/`-3` 且既有文件字节不变、`fileURL` 拒绝 `../` 与非法名、`removeFile` 定向删除且不存在时无操作（REQ-406 / REQ-414 / AC-411）。

### 操作步骤

1. 运行 `NoteCore` 全部单测。
2. 核对新增附件用例全部通过且既有 24 个用例无回归。

### 通过标准

- `swift test` 输出 `41 tests in 4 suites passed`，无失败用例。
- 既有 `NoteCoreTests` / `NonReadingCoreTests` / `PromptBoardCoreTests` 全部保持通过。

- **预跑情况**：已通过（2026-12-24，`swift test` 输出 41 tests passed，见技术证据附录）。

### 验收结果

- [ ] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 2：白板草稿 `draft.txt` 纯文本格式不变与 sidecar `draft-attachments.json` 兼容降级
- **验收类型**：【自动化 · 可跳过复跑】
- **测试目标**：验证 `draft.txt` 字节格式与现状一致、sidecar 往返读写、附件为空时删除 sidecar、sidecar 缺失 / 损坏 / 字段非法（路径穿越、格式不匹配、像素非正）时降级为空附件且文本照常读取（REQ-412 / AC-406）。

### 操作步骤

1. 运行 `NoteCore` 草稿存储相关单测。
2. 核对 sidecar 往返读写、空附件删除、缺失/损坏/非法字段降级与 `reset` 清理断言全部通过。

### 通过标准

- `draft.txt` 内容字节与 `text.utf8` 完全相等，sidecar 文件名固定 `draft-attachments.json` 且与 `draft.txt` 同目录。
- 全部降级分支返回空附件列表而不影响 `draft.txt` 文本读取。

- **预跑情况**：已通过（见技术证据附录）。

### 验收结果

- [ ] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 3：无附件时 Prompt 渲染输出逐字节不变与 Markdown 图片语法 / 分层红线
- **验收类型**：【自动化 · 可跳过复跑】
- **测试目标**：验证无附件时 `PromptRenderer.render` 与两套 `assemble(baseDirectory: nil)` 输出与现状逐字节相等，`MarkdownImageSyntax` 包裹 / 解析 / 相对→绝对改写规则正确，且 `NoteCore` 零 UI / 系统依赖导入（REQ-408 / REQ-410 / AC-405 / AC-413 / AC-417）。

### 操作步骤

1. 运行 `NoteCore` 全部单测并核对回归断言。
2. 执行禁用 import 静态检查。

### 通过标准

- `imageLine` 干净路径不加 `<...>`、含空白/括号/尖括号加包裹；`parseLocalImagePaths` 跳过 `http(s)://`、`data:` 与 base64；`rewritingRelativeAssetPaths` 仅改写 `assets/<合规文件名>` 相对引用，其余文本逐字不变。
- 无附件 / `baseDirectory: nil` 输出与旧行为逐字节相等，含附件 / 非空 `baseDirectory` 输出符合契约。
- 禁用 import 检查无命中，`NoteCore` 仅使用 `Foundation` 与 `CryptoKit`。

- **预跑情况**：已通过（见技术证据附录）。

### 验收结果

- [ ] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 4：剪贴板图片读取优先级、格式识别与非图片 / 异常剪贴板返回 nil
- **验收类型**：【自动化 · 可跳过复跑】
- **测试目标**：验证读取优先级固定 `public.png` → `public.tiff` → `public.jpeg` → `com.compuserve.gif` → `NSImage(pasteboard:)` 兜底，PNG 与 TIFF/文本共存时以 PNG 为准、TIFF-only 命中 `.tiff`、JPEG/GIF-only 命中对应格式、兜底路径 `sourceFormat == .tiff` 且 `data == 原 tiffRepresentation`，`public.file-url` / 纯文本 / 空剪贴板返回 `nil` 且不读取文件、损坏二进制 `normalize` 返回 `nil`（REQ-402 / AC-402 / AC-414 / NG-03）。

### 操作步骤

1. 运行 `FloatJotAppTests` 中 `ClipboardImageInfrastructureTests` 套件的读取与异常剪贴板用例。
2. 核对 PNG 优先于 TIFF、注入优先级矩阵（png > tiff > jpeg > gif）、兜底 `NSImage(pasteboard:)` 路径、file-url / 纯文本 / 空剪贴板 / 损坏二进制断言全部通过。

### 通过标准

- 真实命名 `NSPasteboard` 用例：PNG + TIFF + 文本 → `.png` 且字节等于 PNG 输入；TIFF-only → `.tiff`；PDF 剪贴板（非四类显式类型）走兜底 → `.tiff` 且 `data` 等于 `NSImage(pasteboard:).tiffRepresentation`。
- 注入类型数据用例：仅 JPEG → `.jpeg`、仅 GIF → `.gif`、JPEG + GIF → `.jpeg`；文件 URL / 纯文本 / 空剪贴板 → `nil`；四种格式的损坏二进制 `normalize` 与 `thumbnail` 均返回 `nil` 且不产生文件。

- **预跑情况**：已通过（2026-12-24，新套件 21 项用例全绿，见技术证据附录）。

### 验收结果

- [ ] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 5：PNG / JPEG / GIF 原样字节保真、TIFF → PNG 归一化与 256px 缩略图
- **验收类型**：【自动化 · 可跳过复跑】
- **测试目标**：验证 `DefaultImageFormatNormalizer.normalize` 对 PNG / JPEG / GIF 输出与输入逐字节相等并带正确像素尺寸，TIFF → PNG 输出合法 PNG 魔数且 `pixelWidth/pixelHeight` 与原图一致；`thumbnail(for:maxPixel: 256)` 对 4K 图产出最大边 256 的缩略图（REQ-407 / AC-403 / REQ-412）。

### 操作步骤

1. 运行 `DefaultImageFormatNormalizer` 相关单测（原样字节保真、TIFF→PNG、缩略图）。
2. 核对 PNG/JPEG/GIF 逐字节相等断言、TIFF 输出 PNG 魔数 `89 50 4E 47 0D 0A 1A 0A` 与尺寸一致断言、4K PNG（3840×2160）缩略图 256×144 断言全部通过。

### 通过标准

- PNG / JPEG / GIF 经 `normalize` 后 `data` 与输入字节逐字节相等，`format` 分别为 `.png` / `.jpeg` / `.gif`，像素尺寸与生成夹具一致。
- TIFF（80×50）经 `normalize` 后 `format == .png`、以 PNG 魔数开头、重新解码尺寸仍为 80×50。
- 4K 图 `thumbnail(maxPixel: 256)` 输出 256×144；TIFF 数据缩略图最大边 256；空数据 / 损坏数据缩略图为 `nil`。

- **预跑情况**：已通过（见技术证据附录）。

### 验收结果

- [ ] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 6：暂存区目录解析、白板孤儿清理、速记暂存清空与构建 / 分层红线
- **验收类型**：【自动化 · 可跳过复跑】
- **测试目标**：验证 `DraftAttachmentStaging` 目录映射到 `Application Support/FloatJot/PromptBoard/assets/` 与 `QuickNote/assets/`、`cleanupPromptBoardOrphans(referenced:)` 仅删除未引用文件并保留引用文件与目录本身、`resetQuickNoteStaging()` 清空速记暂存且不触碰 `PromptBoard/`；同时确认 `xcodebuild build` 通过且新增 `AppKit` / `ImageIO` import 仅出现在 `Infrastructure` 层（REQ-412 / AC-416）。

### 操作步骤

1. 运行 `DraftAttachmentStaging` 相关单测（默认目录映射、孤儿清理、速记清空、目录不存在无操作）。
2. 运行 macOS 构建命令并检查新增文件的 import 与 `NoteCore` 静态红线。

### 通过标准

- `promptBoardAssetsDirectory.path` 以 `/FloatJot/PromptBoard/assets` 结尾、`quickNoteAssetsDirectory.path` 以 `/FloatJot/QuickNote/assets` 结尾且含 `Application Support`。
- 清理后 `PromptBoard/assets/` 仅剩 `referenced` 中文件名、目录本身存在、`QuickNote/assets/` 文件不受影响；`resetQuickNoteStaging()` 后 `QuickNote/assets/` 为空且 `PromptBoard/assets/` 文件保留；目录不存在时两者均不创建目录。
- `xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' ... build` 输出 `** BUILD SUCCEEDED **`；`AppKit` / `ImageIO` 仅出现在 `FloatJotApp/Infrastructure/` 与 `FloatJotAppTests/`，`NoteCore` 禁用 import 检查无命中。

- **预跑情况**：已通过（见技术证据附录）。

### 验收结果

- [ ] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 7：Cmd+V 图片粘贴拦截、纯文本回退与后台异步准备（不阻塞主线程）
- **验收类型**：【自动化 · 可跳过复跑】
- **测试目标**：验证 `NativeTextView` / `KeyRoutingTextView` 的 `Cmd+V` 先询问 `onPasteCommand`（图片消费事件且不插入文本、纯文本回退 `pasteAsPlainText`），且 `handlePasteCommand()` 主线程只做 `snapshotImage()` + 追加占位项，归一化 / 暂存写盘 / 缩略图全部在后台线程完成（REQ-401 / REQ-404 / AC-404 / AC-408）。

### 操作步骤

1. 运行 `QuickNoteAttachmentTests` 中 Cmd+V 拦截与异步准备相关用例。
2. 核对图片剪贴板返回 `true` 且 `thought` 不追加文本、纯文本返回 `false`；核对注入探针归一化器记录的线程标记为非主线程、`maxPixel == 256`、暂存目录出现暂存文件且归档前正文不含 base64。

### 通过标准

- `handlePasteCommand()` 图片剪贴板返回 `true`、`attachments.count == 1`；纯文本 / `public.file-url` 返回 `false`。
- `KeyRoutingTextView` 在 `onPasteCommand` 返回 `true` 时不插入文本、返回 `false` 时回退纯文本粘贴。
- 归一化 / 缩略图 / 暂存写盘均发生在非主线程，且粘贴瞬间即出现占位项。

- **预跑情况**：已通过（2026-12-24，`QuickNoteAttachmentTests` 12 项用例全绿，见技术证据附录）。

### 验收结果

- [ ] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 8：三类落点归档到同级 `assets/`、图片-only 条目与多图 / 超大截图无上限
- **验收类型**：【自动化 · 可跳过复跑】
- **测试目标**：验证 `<书名>.md`、`闪念.md`、`<主题>.md` 三类落点归档时图片 `materialize` 到同级 `assets/` 并追加 `![](assets/img-xxx.png)` 且无 base64、纯图片（无文字）条目照常落盘、同条目多图（含 3200×2000 大图）全部落盘并生成缩略图且不设尺寸 / 数量上限（REQ-405 / REQ-409 / AC-403 / AC-407）。

### 操作步骤

1. 运行 `QuickNoteAttachmentTests` 中三类落点归档与多图 / 超大截图用例。
2. 核对三类落点目标目录下均出现同级 `assets/` 与 `img-*.png` 文件、归档正文含 `![](assets/<fileName>)` 且不含 `data:image` / base64；核对纯图片条目 `hasDraftContent == true` 并写盘成功、3 张图（含 3200×2000）全部落盘且缩略图最大边 ≤ 260。

### 通过标准

- 三类落点均生成 `<笔记>.md` 同级 `assets/img-*.png`，正文为 `thought` + 空行 + 逐行 `![](assets/<fileName>)`，无 base64。
- 无文字仅图片的条目视为非空条目并落盘。
- 3 张图含 3200×2000 截图全部落盘无尺寸 / 张数限制。

- **预跑情况**：已通过（见技术证据附录）。

### 验收结果

- [ ] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 9：移除附件回滚（占位取消 Task / 引用计数删暂存 / 全文不再引用才删 assets）与会话结束清理
- **验收类型**：【自动化 · 可跳过复跑】
- **测试目标**：验证移除占位项会取消后台 `Task` 且不残留暂存文件与归档引用；移除已就绪附件后再次归档会将引用从正文移除，仅当笔记全文不再引用该 `fileName` 时才 `removeFile` 删除 assets 文件（仍被其它条目引用时保留）；同图两项共享 `fileName` 按会话级引用计数删暂存；收起浮窗 / 切条目 / 新建条目 / 切上下文模式时 `flushPendingSave` 后清空附件与未引用暂存文件（REQ-406 / REQ-410 / AC-405 / AC-410）。

### 操作步骤

1. 运行 `QuickNoteAttachmentTests` 中移除回滚、占位取消、引用计数与会话清理用例。
2. 核对占位移除后暂存目录与归档产物无该图残留、第一条移除后正文不再含该文件名但第二条引用仍存在时归档文件保留、最后一条移除后 assets 文件被删除；核对同图两项移除其一暂存保留、移除最后一项暂存删除；核对切换条目 / 新建条目 / 切模式后 `attachments` 为空且暂存目录无残留。

### 通过标准

- 占位态移除后后台 Task 被取消，暂存文件与归档引用均不残留。
- 笔记全文仍含其它条目 `![](assets/<fileName>)` 时 `assets/` 文件保留；引用消失后该文件被删除。
- 共享 `fileName` 的暂存文件按引用计数删除；四类会话结束入口均清空附件并删除未引用暂存文件。

- **预跑情况**：已通过（见技术证据附录）。

### 验收结果

- [ ] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 10：复制给 AI 四调用点绝对路径改写、失败态保留草稿与启动清空速记暂存
- **验收类型**：【自动化 · 可跳过复跑】
- **测试目标**：验证读书 / 非读书 × 单条 / 整篇四个复制调用点均传入 `.md` 所在目录作为 `baseDirectory`，`assets/` 相对引用改写为绝对路径且无图片时输出逐字节不变；笔记目录不可用 / `assets/` 创建失败时 `saveState == .error` 且保留 `thought`、`attachments` 与暂存文件；解码失败移除占位并给出可读提示；应用启动调用 `resetQuickNoteStaging()` 且不触碰 `PromptBoard/`（REQ-410 / REQ-412 / AC-405 / AC-412 / AC-414 / AC-416）。

### 操作步骤

1. 运行 `QuickNoteAttachmentTests` 中复制改写、失败态与启动清空用例，并跑完整 App 测试套件与构建。
2. 核对四个调用点复制结果含绝对路径 `![](<notesDir>/assets/<fileName>)` 且不含相对引用，无图片条目复制输出与旧行为逐字节相同；核对失败态 `saveState == .error`、`attachments` 与暂存文件保留、`attachmentNoticeMessage` 含「无法读取剪贴板图片」；核对 `resetQuickNoteStaging()` 仅清空 `QuickNote/assets/`，`PromptBoard/assets/` 原样保留。

### 通过标准

- 四调用点绝对路径改写全部生效，无图片输出不变。
- 失败态保留内存草稿、缩略图与暂存文件并呈现可读提示；解码失败移除占位。
- `resetQuickNoteStaging()` 不触碰 `PromptBoard/`；`xcodebuild test` 全部用例通过，`xcodebuild build` 输出 `** BUILD SUCCEEDED **`。

- **预跑情况**：已通过（2026-12-24，`xcodebuild test` 输出 76 tests in 11 suites passed，`swift test` 保持 41 tests passed，见技术证据附录）。

### 验收结果

- [ ] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 11：白板复制交付绝对路径 Markdown 与草稿阶段笔记目录零写入
- **验收类型**：【自动化 · 可跳过复跑】
- **测试目标**：验证白板复制在引用 / 展开两种模式下均输出纯 Markdown、图片以暂存区绝对路径追加在正文末尾（含空格 / 括号路径由 `MarkdownImageSyntax` 用 `<...>` 包裹）、无 base64、展开模式不破坏图片引用、同一 `fileName` 只输出一行、仅图片无文字可复制；草稿粘贴并保存后用户笔记目录 `assets/` 零写入（REQ-408 / REQ-412 / REQ-413 / AC-404 / AC-416 / ADR-010 决定 4）。

### 操作步骤

1. 运行 `PromptBoardAttachmentTests` 中「白板复制交付：引用 / 展开两模式均输出纯 Markdown 绝对路径……」用例。
2. 核对引用 / 展开两种输出末尾均为唯一一行 `![](<暂存区绝对路径>)` 且不含 `data:image` / `base64`，展开模式仅展开 `@` 引用；空文本 + 单图时仍可复制。
3. 运行「草稿阶段粘贴并保存后，用户笔记目录与 assets/ 不出现任何文件」用例，核对 `notes/` 下无 `assets/` 且目录为空，草稿侧 `draft.txt` + sidecar + 暂存区文件均已落盘。

### 通过标准

- 引用 / 展开两模式输出均为纯 Markdown，含空格与括号的暂存路径被 `<...>` 包裹，图片行只出现一次且位于正文末尾；无 base64；仅图片无文字可复制且反馈「已复制（引用模式）」。
- 草稿阶段用户笔记目录 `assets/` 不出现任何文件，草稿内容仅存于 App 草稿区。

- **预跑情况**：已通过（2026-12-24，`xcodebuild test` 输出 83 tests in 12 suites passed，见技术证据附录）。

### 验收结果

- [ ] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 12：白板草稿重启恢复、清空白板、占位态移除与暂存引用计数
- **验收类型**：【自动化 · 可跳过复跑】
- **测试目标**：验证重建 ViewModel 后 `draft.txt` 文本、sidecar 附件与缩略图恢复，暂存文件缺失的附件静默丢弃、sidecar 损坏时文本仍恢复；`resetDraft` 删除 sidecar 与暂存图片文件且无残留附件；占位中附件项被移除时后台 `Task` 被取消、不残留暂存文件或 sidecar 引用；同 `fileName` 多项引用时移除其一保留暂存文件、移除最后一项才删除（REQ-405 / REQ-414 / AC-406 / ADR-010 决定 3 / `design.md` 2.2.3、2.3.2）。

### 操作步骤

1. 运行「重启恢复：文本 / sidecar 附件 / 缩略图恢复；暂存文件缺失静默丢弃；sidecar 损坏文本仍恢复」用例。
2. 运行「清空白板：resetDraft 删除 sidecar 与暂存图片文件，sidecar 无残留附件」用例。
3. 运行「占位态移除：取消后台 Task，占位消失，暂存目录与 sidecar 均不残留该图」用例。
4. 运行「空引用计数：同图两项共享 fileName，移除其一保留暂存文件，移除最后一项才删除」用例。

### 通过标准

- 重建 ViewModel 后文本、附件文件名集合与缩略图均恢复；缺失暂存文件的附件被丢弃且文本无损；sidecar 损坏降级为空附件。
- `resetDraft` 后 `draft.txt` / sidecar / 暂存图片均不存在，复制输出为空提示。
- 占位态移除后 `thumbnailCallCount == 0`、暂存目录为空、sidecar 无残留；引用计数保护下暂存文件仅在最后一项移除时删除。

- **预跑情况**：已通过（2026-12-24，见技术证据附录）。

### 验收结果

- [ ] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 13：无图片白板复制逐字节回归与组合根注入构建通过
- **验收类型**：【自动化 · 可跳过复跑】
- **测试目标**：验证纯文本剪贴板 `handlePasteCommand()` 返回 `false` 且不产生附件项；无图片场景白板引用 / 展开复制输出与现状逐字节一致（AC-417 / NG-06）；`FloatJotApp.swift` 组合根注入白板侧依赖与启动孤儿清理后 `xcodebuild build` 通过。

### 操作步骤

1. 运行「纯文本剪贴板回退返回 false；无图片场景白板复制输出与现状逐字节一致」用例。
2. 运行 `xcodebuild -scheme FloatJot -destination 'platform=macOS' build`。
3. 核对构建输出 `** BUILD SUCCEEDED **` 且既有 `QuickNoteAttachmentTests` / `PromptBoardIntegrationTests` / `NoteCore` 单测全绿。

### 通过标准

- 无图片时引用 / 展开复制输出与 `PromptRenderer.render` 无 `attachments` 参数输出逐字节相等，不含 `![`。
- App 构建成功、完整 `xcodebuild test` 与 `cd Packages/NoteCore && swift test` 无回归。

- **预跑情况**：已通过（2026-12-24，`xcodebuild test` 输出 83 tests in 12 suites passed，`swift test` 保持 41 tests passed，`build` 输出 `** BUILD SUCCEEDED **`，见技术证据附录）。

### 验收结果

- [ ] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 14：面板视图缩略图条接入与多图布局防回归（`QuickNotePanelView` / `PromptBoardPanelView`）
- **验收类型**：【自动化 · 可跳过复跑】
- **测试目标**：验证两个面板在输入区下方、底部操作栏上方接入 `DraftAttachmentList` 轻量缩略图条（仅缩略图 + 右上角 ×，不新增任何选择 / 上传 / 管理附件按钮或面板）；无附件时不占位、有附件时占据固定高度且不撑宽窗口，4 张图场景下布局收敛、无 Auto Layout 约束循环崩溃（`design.md` 2.3.1 / `docs/pitfalls.md` #4）。

### 操作步骤

1. 运行 `FloatJotAppTests/PanelAttachmentIntegrationTests` 套件中的多图缩略图条布局用例。
2. 核对空态与 4 图态 `NSHostingView` 尺寸断言（宽度 ≤ 520、窗口宽度保持 440、高度有限且 ≤ 900、有附件时高度大于空态）与无约束循环日志。
3. 静态核对 `QuickNotePanelView.swift` / `PromptBoardPanelView.swift`：仅在编辑区与底栏之间条件渲染 `DraftAttachmentList`，未新增选择 / 上传 / 管理附件按钮。

### 通过标准

- 速记与白板各 4 张缩略图时窗口宽度保持 440，`fittingSize` 收敛且无 `NSGenericException` / layout recursion 日志。
- 空态不渲染缩略图条、不产生额外高度；有附件时高度大于空态。
- 仅新增缩略图条与粘贴失败提示条，无任何新增选择 / 上传 / 管理附件入口。

- **预跑情况**：已通过（2026-12-24，`PanelAttachmentIntegrationTests` 4 项用例全绿；完整 App 测试套件 `87 tests in 13 suites passed` 连续 3 次通过，见技术证据附录）。

### 验收结果

- [ ] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 15：面板端到端集成（真实剪贴板读取 → Cmd+V → 缩略图 → 归档 / 复制交付 / 移除回滚 / 路径与冲突）
- **验收类型**：【自动化 · 可跳过复跑】
- **测试目标**：用真实 `SystemClipboardImageReader` + `DefaultImageFormatNormalizer` 经面板宿主 `Cmd+V` 走通速记与白板全链路：图文剪贴板以图片优先且文本不变、TIFF 截图转 PNG、缩略图条出现、速记归档到 `闪念.md` / 含中文空格与 iCloud 风格路径的 `<书名>.md` 同级 `assets/` 且无 base64、复制产物绝对路径改写、移除回滚删除未引用文件、重复粘贴幂等去重与 `-2` 冲突不覆盖、白板复制交付暂存区绝对路径且笔记目录零写入（`design.md` 第 5 节全部集成验证点）。

### 操作步骤

1. 运行 `FloatJotAppTests/PanelAttachmentIntegrationTests` 套件全部用例。
2. 核对速记端到端用例：真实命名 `NSPasteboard` 设 PNG + 文本 → 面板内 `performKeyEquivalent` 消费 `Cmd+V`、不污染编辑区文本、缩略图就绪、PNG 字节原样落暂存、TIFF 截图归一化为 100×70 PNG、归档 `闪念.md` 仅两份 `assets/img-*.png` 且无 base64、复制产物含 `<绝对路径>` 且文件可读、移除第一张后引用消失且文件删除、第二张保留。
3. 核对白板端到端用例：面板 `Cmd+V` 入缩略图条、复制交付输出 `![](</…/staging base (004)/PromptBoard/assets/img-….png>)`、`parseLocalImagePaths` 唯一路径存在、`notes/assets` 不出现。
4. 核对路径与冲突用例：iCloud 风格中文空格路径下 `<书名>.md` 正常归档、同图两次粘贴仅一份暂存与一份 assets 文件（正文两行引用）、预置哈希碰撞文件后新图落 `-2` 且既有文件字节不变。

### 通过标准

- `PanelAttachmentIntegrationTests` 4 项用例全部通过；完整 `xcodebuild test` 输出 `87 tests in 13 suites passed`（含既有测试无回归）；`cd Packages/NoteCore && swift test` 输出 `41 tests in 4 suites passed`；Debug `FloatJot.app` `** BUILD SUCCEEDED **`。
- 速记与白板复制产物均无 `data:image` / `base64`，绝对路径文件均存在；笔记目录含中文 / 空格路径时相对引用仍为 ASCII `assets/img-*.png`。

- **预跑情况**：已通过（2026-12-24，`PanelAttachmentIntegrationTests` 4/4 通过；完整套件 `87 tests in 13 suites passed` 连续 3 次通过；`NoteCore` `41 tests in 4 suites passed`；`build` 输出 `** BUILD SUCCEEDED **`，见技术证据附录）。

### 验收结果

- [ ] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 16：实机验收：系统截图 / 网页右键复制图片在速记与白板 `Cmd+V` 出缩略图、纯文本与中文 IME 回归及 4K 流畅度
- **验收类型**：【人工操作 · 需体验】
- **测试目标**：在真实 macOS 环境验证系统截图与真实网页右键复制图片粘贴后缩略图正常、编辑区无乱码；纯文本粘贴与中文 IME 组合态行为无变化；4K 截图粘贴时继续键入与候选框不卡顿；同时复核真实网页复制图片的剪贴板类型组合（`docs/research/004-clipboard-image-paste-probe.md`「待验证项」），并确认正式界面只保留轻量缩略图条（AC-401 / AC-402 / AC-408 / AC-409 / AC-410 / AC-417）。

### 操作步骤

1. 启动 Debug `FloatJot.app`，确认设置中笔记目录指向临时验证目录（如 `/tmp/floatjot-verify-notes`）。
2. 用系统截图（`Cmd+Shift+3` 截取一张 4K 区域或 `Cmd+Shift+4` 选 4K 屏幕区域）后，唤出速记浮窗并在想法输入框按 `Cmd+V`：确认出现占位块 → 替换为真实缩略图，编辑区没有插入乱码或文本；观察界面仅有缩略图与右上角 `×`，无文件名 / 尺寸 / 体积 / 引用行，也未出现任何新增的「选择图片 / 上传 / 管理附件」按钮或面板。
3. 切到 Prompt 白板标签页重复 `Cmd+V` 粘贴截图，确认缩略图条出现在编辑区下方、底栏上方，草稿文本未变。
4. 在剪贴板为纯文本（复制一段中文正文）时，分别在速记与白板输入框 `Cmd+V`，确认回退原纯文本粘贴行为、与历史版本一致；随后将输入法切到简体拼音，在编辑区连续输入并观察候选框与组字过程正常，粘贴图片不打断 IME 组合态。
5. 粘贴 4K / 超大截图（如 6000×4000 截图）的瞬间继续快速键入文字并观察中文候选框：确认没有可感知的卡顿或丢字（AC-408）；记录浮窗呼出与归档耗时，确认与无图场景基本持平（AC-409 / AC-410）。
6. 在 Safari / Chrome 中打开一张真实网页图片，右键「复制图像」（可先执行 `osascript -e 'clipboard info'` 记录剪贴板类型组合），分别在速记与白板 `Cmd+V`：确认缩略图出现、无文本乱码；确认 App 不读取 `public.file-url` 指向的本地文件；将实际观察到的类型组合记录到验收反馈中供回写探针文档。
7. 在纯图片（无文字）状态下确认速记可正常归档、白板「复制给 AI」按钮可用。

### 通过标准

- 系统截图与网页右键复制图片粘贴后均出现可辨识缩略图，编辑区无乱码 / 无文本插入。
- 纯文本 `Cmd+V` 与中文 IME 组合态输入行为与历史一致；4K 截图粘贴时键入与候选框无明显卡顿。
- 正式界面只有缩略图 + `×`，无新增附件管理入口；真实网页复制图片按图片优先处理且不读取本地文件路径。

- **预跑情况**：未执行（需人工在真实桌面与系统剪贴板下操作体验）。

### 验收结果

- [x] 通过
- [ ] 存在问题

> 反馈：
> - 人工反馈：当不同笔记或闪念条目切换后，回来只显示path，不显示缩略图了，需要正常解析显示缩略图。
> - 修复进展（待人工用最新构建复验）：`QuickNoteViewModel.selectEntry(_:)` 现在会解析归档条目正文里的 `![](assets/<合规文件名>)` 行，从编辑区剥离路径行，并按笔记同级 `assets/` 的既有文件还原缩略图附件项（读书 `<书名>.md`、`闪念.md`、Agent 主题条目均走同一路径）；重新归档幂等不重复追加引用，移除缩略图仍按「全文不再引用才删 `assets/` 文件」回滚；缺失文件 / 非法文件名 / 外链保持原样文本不误删。条目切换芯片对仅图片条目显示「图片」。新增回归用例见 `QuickNoteAttachmentTests.testSelectEntryHydratesFlashEntryAttachments` / `testSelectEntryHydratesReadingEntryAndCopyRewritesAbsolutePaths`，完整套件 `89 tests in 13 suites passed`，`NoteCore` `41 tests in 4 suites passed`。

---

## 验收项 17：实机验收：Typora / Obsidian 打开归档 `.md` 正常渲染图片且无 base64
- **验收类型**：【人工操作 · 需体验】
- **测试目标**：验证速记归档产出的 Markdown（`![](assets/img-xxx.png)` 相对引用）可被 Typora 与 Obsidian 正常渲染，`assets/` 文件完整，文档无 `base64` / `data:image`；移除缩略图后重新归档能撤回删除未被引用的 `assets` 文件（AC-401 / AC-403 / REQ-414）。

### 操作步骤

1. 笔记目录指向 `/tmp/floatjot-verify-notes`，在速记中粘贴一张截图并输入文字，等待底部出现自动归档反馈（或收起浮窗触发归档）。
2. 用 Finder 进入笔记目录，确认生成 `<书名>.md` 或 `闪念.md`，同级出现 `assets/img-<16位hex>.png`，用文本编辑器打开发现在正文末尾有 `![](assets/img-….png)` 且搜索无 `base64` / `data:image`。
3. 分别用 Typora 与 Obsidian 打开该 `.md`：确认图片正常渲染显示（不是裂图）。
4. 重新唤出浮窗，在仍有缩略图的一轮编辑会话中点击某张缩略图右上角 `×` 移除并等待归档：确认 `.md` 中对应引用行消失，且当笔记全文不再引用该文件名时 `assets/` 中对应文件被删除（若仍被其它条目引用则保留）。
5. 可选：在白板粘贴图片后点击「复制给 AI」，粘贴到支持 Markdown 预览的编辑器，确认绝对路径图片能渲染。

### 通过标准

- Typora 与 Obsidian 均能渲染归档笔记中的图片；`.md` 文本仅含相对引用、无 base64 / data URI。
- 移除缩略图并重新归档后引用消失，不再被引用的 `assets` 文件被定向删除，仍被引用时保留。

- **预跑情况**：未执行（需人工以 Typora / Obsidian 打开真实归档文件体验）。

### 验收结果

- [x] 通过
- [ ] 存在问题

> 反馈：

---

## 验收项 18：实机验收：真机启动与多图缩略图条无 Auto Layout 约束循环崩溃
- **验收类型**：【人工操作 · 需体验】
- **测试目标**：验证真机启动 Debug `FloatJot.app` 后，在速记 / 白板粘贴多张图片出现多图缩略图条、横向滚动与收起再唤出恢复草稿时，窗口尺寸正常、无 `NSGenericException` 或 layout recursion 日志（`docs/pitfalls.md` #4 / `design.md` 2.3.1）。

### 操作步骤

1. 运行 `xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath .build-xcode -scmProvider system build`，从 `.build-xcode/Build/Products/Debug/` 启动 `FloatJot.app`。
2. 在速记浮窗连续粘贴 4 张以上不同尺寸截图：确认缩略图条横向排列、可横向滚动、窗口宽度未被撑开（无 2000+ pt 异常宽度），App 不崩溃。
3. 切到白板标签页粘贴 4 张图，然后收起浮窗（热键或关闭）再次唤出：确认文本、sidecar 与缩略图全部恢复，窗口尺寸与布局正常。
4. 打开「控制台.app」或终端 `log stream --predicate 'process == "FloatJot"' --level debug`，在步骤 2～3 期间确认无 `NSGenericException`、`Update Constraints in Window` 或 `layoutSubtreeIfNeeded` 递归日志。

### 通过标准

- 多图缩略图条出现、滚动、收起再唤出全过程无崩溃、无窗口宽度异常膨胀。
- 日志无 Auto Layout 约束循环相关异常；白板恢复后缩略图与文本正常显示。

- **预跑情况**：未执行（需人工真机启动 App 观察；自动化兜底见验收项 14）。

### 验收结果

- [x] 通过
- [ ] 存在问题

> 反馈：

---

## 技术证据与可选复跑

### 验收项 1：技术证据

- **关键入口**：`Packages/NoteCore/Sources/NoteCore/Attachments/AttachmentFileNamePolicy.swift`、`Attachments/NoteAttachmentStore.swift`、`Packages/NoteCore/Tests/NoteCoreTests/AttachmentsCoreTests.swift`
- **预跑证据**：`cd Packages/NoteCore && swift test` 输出 `✔ Test run with 41 tests in 4 suites passed after 0.026 seconds.`（包含既有 24 个用例与新增 17 个用例）。

#### 操作步骤（可选复跑）

1. 运行 `NoteCore` 全部单测：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot/Packages/NoteCore && swift test
   ```

2. 仅跑附件新增用例：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot/Packages/NoteCore && swift test --filter AttachmentsCoreTests
   ```

### 验收项 2：技术证据

- **关键入口**：`Packages/NoteCore/Sources/NoteCore/Storage/PromptBoardDraftStore.swift`、`Models/PromptBoardModels.swift`、`Packages/NoteCore/Tests/NoteCoreTests/AttachmentsCoreTests.swift`
- **预跑证据**：用例「draft.txt 纯文本字节格式不变，sidecar 往返读写，空附件不残留 sidecar（REQ-412 / AC-406）」「sidecar 缺失、损坏或字段非法时降级为空附件且 draft.txt 文本照常读取」全部通过。

#### 操作步骤（可选复跑）

1. 仅跑草稿 sidecar 用例：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot/Packages/NoteCore && swift test --filter "sidecar"
   ```

### 验收项 3：技术证据

- **关键入口**：`Packages/NoteCore/Sources/NoteCore/Attachments/MarkdownImageSyntax.swift`、`Prompt/PromptRenderer.swift`、`Prompt/PromptAssembler.swift`、`Prompt/NonReadingPromptAssembler.swift`
- **预跑证据**：用例「无附件时 PromptRenderer.render 输出与现状逐字节一致」「PromptAssembler / NonReadingPromptAssembler：baseDirectory 为空逐字节不变，非空时改写 notes 中 assets 相对引用」「imageLine / parseLocalImagePaths / rewritingRelativeAssetPaths」全部通过；禁用 import 检查输出 `NO_MATCH`，`NoteCore` 全部 import 仅 `Foundation`（18 处）与 `CryptoKit`（1 处）。

#### 操作步骤（可选复跑）

1. 运行渲染与语法用例：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot/Packages/NoteCore && swift test --filter AttachmentsCoreTests
   ```

2. 执行分层红线静态检查：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && grep -rnE "import (AppKit|SwiftUI|Cocoa|ImageIO|KeyboardShortcuts|ApplicationServices)" Packages/NoteCore/Sources || echo "NO_MATCH"
   ```

### 验收项 4：技术证据

- **关键入口**：`FloatJotApp/Infrastructure/ClipboardImageReader.swift`（`ClipboardImageReading` / `SystemClipboardImageReader` / `ClipboardImageSnapshot` / `ClipboardSourceFormat`）、`FloatJotAppTests/ClipboardImageInfrastructureTests.swift`、`FloatJotAppTests/AttachmentTestSupport.swift`
- **预跑证据**：`xcodebuild ... test -only-testing:FloatJotAppTests/ClipboardImageInfrastructureTests` 输出 `✔ Test run with 21 tests in 1 suite passed`；其中「读取优先级：PNG 优先于 TIFF（同时含文本与图片时返回图片）」「读取优先级矩阵（注入类型数据）：png > tiff > jpeg > gif」「TIFF-only 命中 .tiff 且字节原样」「JPEG-only / GIF-only 命中对应格式」「兜底路径：非四类图片类型走 NSImage(pasteboard:)，sourceFormat == .tiff 且 data == 原 tiffRepresentation」「public.file-url / 纯文本 / 空剪贴板返回 nil」「损坏二进制：normalize 返回 nil，不崩溃且不产生文件」全部通过。

#### 操作步骤（可选复跑）

1. 仅跑 Task 2 新增套件：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath .build-xcode -scmProvider system test -only-testing:FloatJotAppTests/ClipboardImageInfrastructureTests
   ```

2. 跑完整 App 测试套件回归：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath .build-xcode -scmProvider system test
   ```

### 验收项 5：技术证据

- **关键入口**：`FloatJotApp/Infrastructure/ImageFormatNormalizer.swift`（`ImageFormatNormalizing` / `DefaultImageFormatNormalizer` / `NormalizedImage`）、`FloatJotAppTests/AttachmentTestSupport.swift`（ImageIO 合成 PNG / TIFF / JPEG / GIF 夹具）
- **预跑证据**：用例「PNG 经 normalize 后输出字节逐字节相等并带正确像素尺寸」「JPEG 经 normalize 后输出字节逐字节相等」「GIF 经 normalize 后输出字节逐字节相等」「TIFF → PNG：输出合法 PNG 魔数且像素尺寸与原图一致」「thumbnail 对 4K 图产出最大边 256 的缩略图（3840×2160 → 256×144）」「thumbnail 支持 TIFF 数据并按最大边下采样」全部通过；完整套件 `✔ Test run with 64 tests in 10 suites passed after 0.272 seconds.`（既有 43 项 + 新增 21 项，无回归）。

#### 操作步骤（可选复跑）

1. 仅跑归一化与缩略图用例：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath .build-xcode -scmProvider system test -only-testing:FloatJotAppTests/ClipboardImageInfrastructureTests
   ```

### 验收项 6：技术证据

- **关键入口**：`FloatJotApp/Infrastructure/DraftAttachmentStaging.swift`（`DraftAttachmentStaging`）、`FloatJot.xcodeproj/project.pbxproj`（新增 3 个 App 源文件与 2 个测试文件已注册）、`FloatJotAppTests/AttachmentTestSupport.swift`（`MockClipboardImageReader` / `MockImageFormatNormalizer` 供 Task 3 / Task 4 复用）
- **预跑证据**：用例「暂存目录路径映射到 Application Support/FloatJot 下的两类 assets/」「cleanupPromptBoardOrphans 仅删除未被引用文件，保留引用文件与目录本身」「resetQuickNoteStaging 清空速记暂存目录且不触碰 PromptBoard/」「目录不存在时清理 / 清空均为无操作且不创建目录」「Mock 版 ClipboardImageReading / ImageFormatNormalizing 可注入并记录调用」全部通过；`xcodebuild ... build` 输出 `** BUILD SUCCEEDED **`；`grep -rnE "import (AppKit|SwiftUI|Cocoa|ImageIO|KeyboardShortcuts)" Packages/NoteCore/Sources` 无命中；新增源码 import 仅 `ClipboardImageReader.swift` 的 `AppKit`/`Foundation`、`ImageFormatNormalizer.swift` 的 `AppKit`/`Foundation`/`ImageIO`/`NoteCore`、`DraftAttachmentStaging.swift` 的 `Foundation`；`cd Packages/NoteCore && swift test` 保持 `41 tests in 4 suites passed`。

#### 操作步骤（可选复跑）

1. 运行构建：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath .build-xcode -scmProvider system build
   ```

2. 检查分层红线与新增文件 import：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && grep -rnE "import (AppKit|SwiftUI|Cocoa|ImageIO|KeyboardShortcuts|ApplicationServices)" Packages/NoteCore/Sources || echo "NO_MATCH"
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && grep -n "^import" FloatJotApp/Infrastructure/ClipboardImageReader.swift FloatJotApp/Infrastructure/ImageFormatNormalizer.swift FloatJotApp/Infrastructure/DraftAttachmentStaging.swift
   ```

### 验收项 7：技术证据

- **关键入口**：`FloatJotApp/FloatUI/NativeTextView.swift`（`onPasteCommand`）、`FloatJotApp/FloatUI/QuickNoteViewModel.swift`（`handlePasteCommand()` / `prepareAttachment`）、`FloatJotAppTests/QuickNoteAttachmentTests.swift`
- **预跑证据**：用例「Cmd+V 图片拦截：图片剪贴板消费事件且文本不变；纯文本回退返回 false」「KeyRoutingTextView：Cmd+V 先问 onPasteCommand，返回 true 时不插入文本，false 回退纯文本粘贴」「粘贴后立即出现占位项；归一化 / 暂存写盘 / 缩略图均在后台线程完成」全部通过（探针确认 `normalize` / `thumbnail` 不在主线程，`maxPixel == 256`）。

#### 操作步骤（可选复跑）

1. 仅跑 Task 3 集成测试套件：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath .build-xcode -scmProvider system test -only-testing:FloatJotAppTests/QuickNoteAttachmentTests
   ```

### 验收项 8：技术证据

- **关键入口**：`FloatJotApp/FloatUI/QuickNoteViewModel.swift`（`persistCurrentEntrySync` / `archivedEntry(from:references:)` / `hasDraftContent`）、`FloatJotApp/FloatUI/DraftAttachmentList.swift`
- **预跑证据**：用例「三类落点（书名 / 闪念 / 会话主题）归档到同级 assets/，正文追加相对引用且无 base64」「同条目多图 + 超大尺寸截图：全部落盘并生成缩略图，不设尺寸 / 张数上限」全部通过。

#### 操作步骤（可选复跑）

1. 仅跑归档与多图用例：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath .build-xcode -scmProvider system test -only-testing:FloatJotAppTests/QuickNoteAttachmentTests
   ```

### 验收项 9：技术证据

- **关键入口**：`FloatJotApp/FloatUI/QuickNoteViewModel.swift`（`removeAttachment(id:)` / `rollbackRemovedAssetFiles` / `discardStagedFileIfUnreferenced` / `clearAttachmentsAfterFlush`）、`Packages/NoteCore/Sources/NoteCore/Attachments/NoteAttachmentStore.swift`（`removeFile`）
- **预跑证据**：用例「移除附件后重新归档：引用消失，笔记全文不再引用时删除 assets 文件；仍被其它条目引用时不删」「占位态移除：取消后台 Task，暂存目录与归档产物不残留该图」「暂存文件引用计数：同图两项共享 fileName，移除其一保留、移除最后一项删除；会话结束清空附件并删暂存」「切换条目 / 新建条目 / 切换上下文模式：flush 后清空附件项与暂存文件」全部通过。

#### 操作步骤（可选复跑）

1. 仅跑回滚与会话清理用例：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath .build-xcode -scmProvider system test -only-testing:FloatJotAppTests/QuickNoteAttachmentTests
   ```

### 验收项 10：技术证据

- **关键入口**：`FloatJotApp/FloatUI/QuickNoteViewModel.swift`（`copyForAI` / `copyForAIEntry` / `copyUnorganized` 等四个调用点的 `baseDirectory:` 传参、失败态分支）、`FloatJotApp/FloatJotApp.swift`（依赖注入 + 启动 `resetQuickNoteStaging()`）、`FloatJotAppTests/QuickNoteAttachmentTests.swift`
- **预跑证据**：用例「复制给 AI（读书 / 非读书 × 单条 / 整篇）将 assets/ 相对引用改写为绝对路径；无图片输出保持不变」「笔记目录不可用：saveState == .error 且保留 thought、attachments 与暂存文件；解码失败移除占位并给出提示」「resetQuickNoteStaging 清空速记暂存目录且不触碰 PromptBoard/」全部通过；完整 App 测试套件输出 `✔ Test run with 76 tests in 11 suites passed`，`cd Packages/NoteCore && swift test` 输出 `✔ Test run with 41 tests in 4 suites passed`，`xcodebuild -scheme FloatJot -destination 'platform=macOS' build` 输出 `** BUILD SUCCEEDED **`。

#### 操作步骤（可选复跑）

1. 构建 + 完整 App 测试套件 + `NoteCore` 回归：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -scheme FloatJot -destination 'platform=macOS' build
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -scheme FloatJot -destination 'platform=macOS' test
   cd /Users/vincentfeng/Dev/ai/demo/floatjot/Packages/NoteCore && swift test
   ```

2. 确认 Task 3 未改动 `QuickNotePanelView.swift`（Task 5 归属）：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && git diff --stat -- FloatJotApp/FloatUI/QuickNotePanelView.swift
   ```

### 验收项 11：技术证据

- **关键入口**：`FloatJotApp/FloatUI/PromptBoardViewModel.swift`（`copyToPasteboard` / `resolvedAttachmentAbsolutePaths` / `handlePasteCommand`）、`Packages/NoteCore/Sources/NoteCore/Prompt/PromptRenderer.swift`（`attachments:` 参数）、`FloatJotAppTests/PromptBoardAttachmentTests.swift`
- **预跑证据**：用例「白板复制交付：引用 / 展开两模式均输出纯 Markdown 绝对路径，含空格括号路径加 `<...>`，去重一行，仅图片可复制」与「草稿阶段粘贴并保存后，用户笔记目录与 assets/ 不出现任何文件」全部通过；测试中以含空格与括号的暂存目录 `staging base (004)/PromptBoard/assets/` 验证输出形如 `![](</…/staging base (004)/PromptBoard/assets/img-….png>)`，同一 `fileName` 仅一行，`normalizeOnMainThread == false` / `thumbnailOnMainThread == false` / `maxPixel == 256`；`notes/` 下无 `assets/` 且目录为空。

#### 操作步骤（可选复跑）

1. 仅跑 Task 4 白板附件集成套件：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -scheme FloatJot -destination 'platform=macOS' test -only-testing:FloatJotAppTests/PromptBoardAttachmentTests
   ```

2. 关键字过滤复制交付与零写入用例：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -scheme FloatJot -destination 'platform=macOS' test -only-testing:FloatJotAppTests/PromptBoardAttachmentTests 2>&1 | grep -E "白板复制交付|草稿阶段粘贴"
   ```

### 验收项 12：技术证据

- **关键入口**：`FloatJotApp/FloatUI/PromptBoardViewModel.swift`（`restoreAttachments` / `persistDraftSync` / `resetDraft` / `removeAttachment(id:)` / `finishAttachmentPreparation` / `discardStagedFileIfUnreferenced`）、`Packages/NoteCore/Sources/NoteCore/Storage/PromptBoardDraftStore.swift`、`FloatJotAppTests/PromptBoardAttachmentTests.swift`
- **预跑证据**：用例「重启恢复：文本 / sidecar 附件 / 缩略图恢复；暂存文件缺失静默丢弃；sidecar 损坏文本仍恢复」「清空白板：resetDraft 删除 sidecar 与暂存图片文件，sidecar 无残留附件」「占位态移除：取消后台 Task，占位消失，暂存目录与 sidecar 均不残留该图」「空引用计数：同图两项共享 fileName，移除其一保留暂存文件，移除最后一项才删除」全部通过；探针确认占位态移除后 `thumbnailCallCount == 0`、`PromptBoard/assets/` 为空、sidecar 未生成，引用计数保护下暂存文件仅在最后一项移除时删除。

#### 操作步骤（可选复跑）

1. 关键字过滤恢复 / 清空 / 占位移除 / 引用计数用例：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -scheme FloatJot -destination 'platform=macOS' test -only-testing:FloatJotAppTests/PromptBoardAttachmentTests 2>&1 | grep -E "重启恢复|清空白板|占位态移除：取消后台 Task，占位消失|空引用计数"
   ```

### 验收项 13：技术证据

- **关键入口**：`FloatJotApp/FloatUI/PromptBoardViewModel.swift`（`handlePasteCommand` 纯文本回退与 `copyToPasteboard` 无附件路径）、`FloatJotApp/FloatJotApp.swift`（组合根注入 `clipboardImageReader` / `imageFormatter` / `staging` 与启动 `cleanupPromptBoardOrphans(referenced:)`）、`FloatJotAppTests/PromptBoardAttachmentTests.swift`
- **预跑证据**：用例「纯文本剪贴板回退返回 false；无图片场景白板复制输出与现状逐字节一致」通过；`xcodebuild -scheme FloatJot -destination 'platform=macOS' build` 输出 `** BUILD SUCCEEDED **`；完整 App 测试套件输出 `✔ Test run with 83 tests in 12 suites passed`（既有 76 项 + Task 4 新增 7 项，无回归）；`cd Packages/NoteCore && swift test` 输出 `✔ Test run with 41 tests in 4 suites passed`。

#### 操作步骤（可选复跑）

1. 构建 + 完整 App 测试套件 + `NoteCore` 回归：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -scheme FloatJot -destination 'platform=macOS' build
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -scheme FloatJot -destination 'platform=macOS' test
   cd /Users/vincentfeng/Dev/ai/demo/floatjot/Packages/NoteCore && swift test
   ```

2. 仅跑 Task 4 白板附件集成套件（含无图片回归用例）：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -scheme FloatJot -destination 'platform=macOS' test -only-testing:FloatJotAppTests/PromptBoardAttachmentTests
   ```

### 验收项 14：技术证据

- **关键入口**：`FloatJotApp/FloatUI/QuickNotePanelView.swift`（`attachmentStrip` / `attachmentNoticeBar` 与 `NativeTextView(onPasteCommand:)` 接线）、`FloatJotApp/FloatUI/PromptBoardPanelView.swift`（`attachmentStrip` / `attachmentNoticeBar` / `hasBoardDraftContent`）、`FloatJotApp/FloatUI/DraftAttachmentList.swift`、`FloatJotAppTests/PanelAttachmentIntegrationTests.swift`
- **预跑证据**：用例「多图缩略图条：速记与白板各 4 张缩略图时布局收敛、不撑宽窗口、无 Auto Layout 约束循环崩溃」通过：空态 `fittingSize.height` 有限且 ≤ 520 宽；4 图态白板 / 速记窗口宽度保持 440，`fittingSize.height` 有限且 ≤ 900 并大于空态（证明缩略图条占据自身固定高度且无附件时不占位）；运行日志无 `NSGenericException` / layout recursion。
- **静态核对**：两个面板仅在 `editorArea` 与 `Divider + footerBar` 之间 `if !viewModel.attachments.isEmpty { attachmentStrip }` 渲染 `DraftAttachmentList`；未新增任何选择 / 上传 / 管理附件按钮或面板；缩略图条复用 `DraftAttachmentList` 78×58 / 间距 12 的固定高度实现，未使用 `minWidth`+`maxWidth` 或 `.layoutPriority`。

#### 操作步骤（可选复跑）

1. 仅跑 Task 5 面板集成套件：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath .build-xcode -scmProvider system test -only-testing:FloatJotAppTests/PanelAttachmentIntegrationTests
   ```

2. 静态核对两个面板的缩略图条接入（应只在编辑区与底栏之间、条件渲染）：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && grep -n "attachmentStrip\|DraftAttachmentList\|attachmentNoticeBar" FloatJotApp/FloatUI/QuickNotePanelView.swift FloatJotApp/FloatUI/PromptBoardPanelView.swift
   ```

### 验收项 15：技术证据

- **关键入口**：`FloatJotAppTests/PanelAttachmentIntegrationTests.swift`（`testQuickNotePanelEndToEndFlow` / `testPromptBoardPanelEndToEndFlow` / `testMultipleThumbnailStripLayoutDoesNotBlowUpOrLoop` / `testArchivePathWithChineseSpacesDedupeAndCollision`）
- **预跑证据**：`xcodebuild ... test -only-testing:FloatJotAppTests/PanelAttachmentIntegrationTests` 输出 `✔ Test run with 4 tests in 1 suite passed`：
  - 速记端到端用例用真实 `SystemClipboardImageReader` + `DefaultImageFormatNormalizer` + 命名 `NSPasteboard`：PNG + 文本剪贴板经宿主 `KeyRoutingTextView.performKeyEquivalent(Cmd+V)` 消费事件 → 文本不变、缩略图就绪、PNG 字节原样落暂存；TIFF-only 截图转 PNG 且像素尺寸保持 100×70；归档 `闪念.md` 含两条 `![](assets/...)`、无 base64 / `data:image`，`assets/` 恰两份文件；`copyForAI(.currentEntryOnly)` 输出绝对路径 `<...>` 包裹且 `parseLocalImagePaths` 路径可读；移除第一张后引用消失、对应 `assets` 文件删除、第二张保留。
  - 白板端到端用例：面板 `Cmd+V` 接入缩略图条、草稿文本不变，`copyToPasteboard()` 输出含 `![](</…/staging base (004)/PromptBoard/assets/img-….png>)` 且 `notes/assets` 不存在。
  - 路径与冲突用例：iCloud 风格含中文 / 空格路径下归档 `<书名>.md` 正常，同图两次粘贴只生成一份暂存文件与一份 assets 文件（正文两行引用），预置哈希碰撞文件后新图以 `-2` 落盘且既有文件字节不变。
- **完整回归证据**：`xcodebuild ... test` 连续 3 次输出 `✔ Test run with 87 tests in 13 suites passed`；`cd Packages/NoteCore && swift test` 输出 `✔ Test run with 41 tests in 4 suites passed`；`xcodebuild ... build` 输出 `** BUILD SUCCEEDED **`。

#### 操作步骤（可选复跑）

1. 运行 Task 5 面板集成套件：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath .build-xcode -scmProvider system test -only-testing:FloatJotAppTests/PanelAttachmentIntegrationTests
   ```

2. 运行完整回归（App 测试套件 + `NoteCore` + Debug 构建）：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath .build-xcode -scmProvider system test
   cd /Users/vincentfeng/Dev/ai/demo/floatjot/Packages/NoteCore && swift test
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath .build-xcode -scmProvider system build
   ```

3. 运行完整测试期间确认无 `NSGenericException` / `layoutSubtreeIfNeeded` 递归告警：

   ```bash
   cd /Users/vincentfeng/Dev/ai/demo/floatjot && xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath .build-xcode -scmProvider system test 2>&1 | grep -E "NSGenericException|Update Constraints|layoutSubtreeIfNeeded|layout recursion|TEST (FAILED|SUCCEEDED)" || true
   ```

### 补充说明

以上复跑命令均为只读 / 临时目录操作，不影响项目源码与用户数据。

---

## 清理临时沙盒

```bash
# 测试临时目录由用例内 defer 清理，无需手工清理
```

---

## 本次默认假设与隐式决策披露（L2，供人 30 秒快审）

| # | 隐式决策 / 默认假设 | 本次采用的默认值 | 备选方案 | 影响范围 |
|---|---|---|---|---|
| 1 | 冲突选名扫描时 `-2` 槽位已存在且字节相同 | 直接复用 `-2`（幂等） | 继续追加 `-3` 产生冗余文件 | `AttachmentFileNamePolicy.fileName` 冲突消解 |
| 2 | sidecar 字段合法性判定口径 | `id` 非空、文件名过白名单且扩展名与 `format` 一致、像素尺寸缺省或 > 0；任一条目非法整表降级为空 | 只丢弃非法条目、保留其余 | `FilePromptBoardDraftStore.load` 降级策略 |
| 3 | `PromptRenderer` 正文与图片行之间分隔 | 空行分隔（`\n\n`），多张图片逐行排列 | 单换行 `\n` | 白板复制交付文本格式 |
| 4 | 旧实现（含测试 Mock）未覆盖 5 参 `assemble` 时的兼容行为 | 协议扩展默认转发 4 参实现、忽略 `baseDirectory` | 强制所有实现重写 5 参版本 | `PromptAssembling` / `NonReadingPromptAssembling` 兼容性 |
| 5 | `baseDirectory` 含空格时改写后的绝对路径 | 按 `MarkdownImageSyntax` 同一规则用 `<...>` 包裹 | 始终不包裹 | 速记复制交付 Markdown（AC-413） |
| 6 | JPEG / GIF-only 剪贴板如何做优先级单测 | 增加 internal 测试注入初始化器 `SystemClipboardImageReader(typeData:fallbackImage:)` 隔离 `NSPasteboard` 自动补 `public.tiff` 派生类型的系统行为；生产路径仍只走 `NSPasteboard` | 仅用真实 `NSPasteboard.setData`（会被系统补 `public.tiff`，按固定优先级命中 TIFF 分支，无法测到 JPEG/GIF 分支） | 读取优先级验证方式（真实剪贴板仍是 tiff > jpeg 生效） |
| 7 | 含 `public.file-url` 的剪贴板在四类显式类型均未命中时 | 直接返回 `nil`，不调用 `NSImage(pasteboard:)` 兜底，避免读取 URL 指向的文件（NG-03） | 仍调用 `NSImage(pasteboard:)`（若剪贴板同时带图片类型可读到图，但可能读取文件内容） | `SystemClipboardImageReader` 兜底判定 |
| 8 | PNG / JPEG / GIF 原样返回前是否做解码校验 | 用 `CGImageSource` 读属性并 `CGImageSourceCreateImageAtIndex` 校验可解码，拒绝损坏二进制，不改输出字节 | 仅读头属性不校验完整解码（损坏数据可能进入 `assets/`） | `DefaultImageFormatNormalizer.normalize` 校验强度 |
| 9 | TIFF → PNG 的 PNG 编码参数 | `CGImageDestinationAddImage(dest, cgImage, nil)` 用 ImageIO 默认 PNG 无损编码，不设压缩 / 缩放 / 重采样参数 | 手动指定压缩率等属性（违背 NG-02 且无必要） | `DefaultImageFormatNormalizer.tiffToPNG` 输出字节 |
| 10 | 暂存清理 / 清空对目录本身与不存在目录的处理 | 保留目录本身、不创建不存在的目录；仅删普通文件（白板孤儿清理跳过子目录） | 删除目录本身 / 不存在时也创建目录 | `DraftAttachmentStaging` 的调用副作用与 Task 3/4 落盘前置条件 |
| 11 | 缩略图 `NSImage` 的 size 语义 | `size` 直接取降采样后像素尺寸（如 256×144），与像素一致 | 用原始 pt 尺寸（显示会被再次缩放） | 缩略图条渲染尺寸（Task 3/4/5 视图接入） |
| 12 | 归档后会话结束清空附件但保留 `currentEntry` 时，正文图片行如何保持 | 记住本次会话已归档的 `AttachmentReference`（`clearedSessionReferences`），`flushPendingSave()` 再次落盘时仍拼上 `![](assets/...)` | 清空后第二次 flush 只写文字、丢失图片行 | `QuickNoteViewModel` 收起面板后重复落盘 |
| 13 | 收起面板 / 会话结束遇 `saveState == .error` | 保留 `attachments`、缩略图与暂存文件（`retainOnError: true`），待用户重试 | 一律清空（失败后草稿丢失图片） | `setPanelVisible(false)` 的清理策略（AC-412 / AC-414） |
| 14 | 移除附件后回滚删除 `assets/` 文件的判定口径 | 扫描整篇笔记 Markdown 全文，仅当不再包含该 `fileName` 时调用 `NoteAttachmentStore.removeFile` | 按当前条目判删（会误删其它条目引用的图） | 跨条目共享图片的回滚删除 |
| 15 | 占位态移除与后台准备的竞态处理 | 移除时取消对应 `Task`；后台完成回调若发现 `attachments` 中无该 `id` 则丢弃并删除刚写出的暂存文件 | 不取消、完成后重新插回条目 | `removeAttachment(id:)` 与 `prepareAttachment` 协作 |
| 16 | 应用启动 `resetQuickNoteStaging()` 的执行时机 | `applicationDidFinishLaunching` 中 `Task.detached(priority: .utility)` 后台尽力清空 `QuickNote/assets/`，不阻塞启动 | 主线程同步清空（启动卡顿） | `FloatJotApp.swift` 启动流程 |
| 17 | 白板草稿恢复时缩略图生成时机 | `PromptBoardViewModel.init` 内同步按 256px 最大边生成（仅恢复已有草稿的少量图片） | 后台异步补齐缩略图（恢复瞬间缩略图区短暂占位） | 重启恢复体验与单测确定性 |
| 18 | 白板复制时同 `fileName` 多附件项的输出 | 按首次出现顺序去重，仅输出一行绝对路径图片引用 | 每项各输出一行（重复图片行） | `resolvedAttachmentAbsolutePaths` 与复制产物 |
| 19 | 白板启动孤儿清理引用集合来源与执行时机 | 启动时同步读 sidecar 剩余引用（先于任何新粘贴），`Task.detached(priority: .utility)` 后台删除孤儿文件 | 用 ViewModel 恢复后的附件集合 / 主线程同步清理 | `FloatJotApp.swift` 启动流程与暂存区清理安全 |
| 20 | `resetDraft` 删除暂存图片与 `draftStore.reset()` 的失败耦合 | 先按引用去重删除暂存图片再调用 `draftStore.reset()`，任一步失败不阻塞清空内存态 | 仅当 `reset()` 成功后才删除暂存图片（失败时残留孤儿文件） | 清空白板失败边界的暂存区卫生 |
| 21 | 粘贴失败提示在面板内的展示位置与形态 | 在顶部错误条下方新增轻量可关闭提示条（`attachmentNoticeMessage`，`exclamationmark.circle` + 文案 + `×`），同时保留既有底部短反馈 | 仅用底部 3 秒消失短反馈（用户可能错过） | `QuickNotePanelView` / `PromptBoardPanelView` 失败态提示 |
| 22 | 纯图片无文字时底部操作按钮是否可用 | 速记用 `hasDraftContent`（含附件）、白板用 `hasBoardDraftContent`（trim 后文本非空或有附件），仅图片也可复制 / 归档 / 清空 | 仅按文本非空禁用按钮（仅图片草稿无法复制） | 两个面板底部按钮 `.disabled` 条件 |
| 23 | 缩略图条尺寸与无附件占位口径 | 沿用 `DraftAttachmentList` 常量 78×58、间距 12、固定条高，`if !attachments.isEmpty` 条件渲染，无附件不占任何高度 | 始终保留空条占位 / 使用弹性框 | 两个面板垂直布局与多图滚动 |
| 24 | 既有测试时序稳健性调整（Task 5 中发现完整套件并行运行偶发失败） | 将 `QuickNoteViewModelTests` 的 IT-03 90ms 与权限轮询 120ms 固定 sleep 改为最长 3s 条件轮询；`EdgeHandleTests` 悬停阈值测试 `hoverDelay` 由 60ms 调整为 300ms 并轮询等待展开，断言语义不变 | 保持原固定 sleep（并行负载下偶发红） | `QuickNoteViewModelTests.swift` / `EdgeHandleTests.swift`（测试代码，不影响产品逻辑） |
| 25 | 面板 `Cmd+V` 集成测试的按键事件模拟方式 | 构造 `NSEvent.keyEvent`（`.command` + `"v"`）直接调用宿主 `KeyRoutingTextView.performKeyEquivalent(with:)`，不依赖前台焦点与真实键盘事件 / TCC 授权 | 用 CGEvent 发真实按键（受焦点与辅助功能权限影响，测试不稳定） | `PanelAttachmentIntegrationTests.swift` 的 Cmd+V 拦截与纯文本回退验证 |
| 26 | 切换条目回来时归档图片引用的恢复口径（实机验收反馈修复） | 选中归档条目时解析正文中纯 `![](assets/<合规文件名>)` 且文件存在的行 → 剥离路径行并还原缩略图附件项（缩略图同步按 256px 生成，与白板草稿恢复一致）；重新归档保留原文件名不重复追加；缺失文件 / 非 `assets/` 引用保持原样文本不误删 | 保持 v1 行为只在编辑区显示 `![](assets/...)` 纯文本（实机反馈为体验缺陷） | `QuickNoteViewModel.selectEntry(_:)` 的条目切换恢复与 `QuickNotePanelView.entryPreviewTitle` 芯片文案 |

---

## 整体验收结论（供 AI 读取执行下一步）

> 上下文反哺自检（非阻塞）：若本次实机验收暴露了规格漏项或跨期工程坑位，冻结前请确认是否已按需回写规格文档、补加保护性回归测试或沉淀至 `docs/pitfalls.md`。

- [x] 全部通过（且确认以上 L2 默认假设无异议），同意冻结 `004-clipboard-image-paste`（`proposal.md` / `design.md` / `tasks.md` / `verification.md`）并同步 `docs/status.md`
- [ ] 存在待修复项（或需调整上述某条默认假设），请按上方各项反馈修复后重新验收

> 整体补充意见：
