# 010 图片附件的本地存储与 Markdown 引用契约

- 日期：2026-12-20
- 状态：已采纳

## 背景

`004-clipboard-image-paste`（剪贴板图片粘贴）需要把粘贴的图片落到磁盘，并以标准 Markdown 图片语法在笔记与 Prompt 白板复制产物中引用。以下取舍会被用户笔记文件长期承载、也会被下游 AI / Agent 直接读取，属于跨版本兼容契约：

1. 图片文件放在哪里、怎么命名、重名与重复粘贴怎么处理；
2. 剪贴板格式不统一（系统截图同时给出 PNG 与 TIFF，部分来源只有 TIFF）时落盘格式如何统一；
3. 未归档的草稿图片暂存在哪里、白板复制交付给 AI 时用相对路径还是绝对路径；
4. 速记「复制给 AI」产物中的图片引用是否改写为绝对路径。

只读技术探针（[004-clipboard-image-paste-probe.md](../research/004-clipboard-image-paste-probe.md)）实测本机 `screencapture -c` 同时写入 `public.png`（约 1.9MB）与 `public.tiff`（约 22MB），4K TIFF→PNG 归一化约 40ms。

## 决定

1. **笔记归档图片落在笔记文件同级 `assets/` 目录，文件名采用内容寻址**：
   - 文件名格式 `img-<sha256 前 16 位 hex>.<ext>`（如 `img-9f3a2c1b8e4d7a60.png`），扩展名 `png` / `jpg` / `gif`；
   - 同一内容重复落盘 → 命中同名同字节，直接复用，不产生冗余文件（幂等去重）；
   - 同名但字节不同（哈希前缀理论碰撞）→ 追加 `-2`、`-3` … 后缀，绝不覆盖既有文件；
   - 文件名一律纯 ASCII，天然规避中文 / 空格 / 非法字符清洗问题，相对引用 `![](assets/img-xxx.png)` 无需转义即可在 Typora / Obsidian / GitHub 渲染。
2. **剪贴板读取优先级固定为 `public.png` → `public.tiff` → `public.jpeg` → `com.compuserve.gif` → `NSImage(pasteboard:)` 兜底**；命中 PNG / JPEG / GIF 时**原样字节**落盘，仅 TIFF 与兜底解码路径做一次性 **TIFF → PNG 归一化**（ImageIO / `NSBitmapImageRep`，不压缩、不缩放、不重采样）。剪贴板同时含文本与图片时以图片为准；仅 `public.file-url` / 纯文本 / 空剪贴板不产生图片。
3. **未归档草稿图片存放在 App 内部暂存区，绝不写入用户笔记目录**：
   - 白板：既有 `Application Support/FloatJot/PromptBoard/draft.txt` 纯文本格式保持不变，新增 sidecar `draft-attachments.json` 与 `PromptBoard/assets/`；启动时按 sidecar 清理未被引用的暂存文件；清空白板时同步删除文件；
   - 速记：`Application Support/FloatJot/QuickNote/assets/`；当前「防抖自动归档 / 收起浮窗」即落盘到笔记同级 `assets/`；移除缩略图即刻删暂存文件；归档成功且面板会话结束（收起 / 新建 / 切换模式）后删暂存；启动时清空速记暂存目录（速记草稿文本本身不跨重启，沿用 v1 契约）。
4. **路径基准分两类**：
   - 笔记归档（`<书名>.md` / `闪念.md` / `<主题>.md`）用相对笔记文件的相对路径 `![](assets/img-xxx.png)`；
   - Prompt 白板草稿与复制交付用**指向 App 暂存区图片文件的绝对路径**（路径含空白或括号时用 `<...>` 包裹目标地址），保证本地 Agent 可直接读图；
   - 速记「复制给 AI」产物中，条目正文里的 `assets/` 相对引用按该 `.md` 所在目录**改写为绝对路径**（笔记文件本身仍为相对路径）。
5. **移除即回滚**：草稿中移除某张图片后，归档 / 复制产物不出现该引用；若速记已自动归档过的图片在移除后不再被该笔记文件任何条目引用，则撤回删除对应 `assets/` 文件（定向删除，不是孤儿清理功能，NG-05 仍不做附件管理页与全库 GC）。
6. **分层**：附件引用模型、内容寻址文件名与重名消解、`assets/` 路径生成与解析、Markdown 图片语法序列化 / 解析 / 相对→绝对改写全部下沉 `NoteCore`（仅 Foundation + CryptoKit 纯计算，零 UI / 系统采集依赖）；剪贴板读取（`NSPasteboard`）、图片编解码（`NSImage` / ImageIO）与缩略图渲染留在 App 层。

## 理由

- 内容寻址文件名同时解决幂等去重（AC-411）、重名不覆盖（AC-411）、文件名清洗（AC-415）与相对路径免转义（AC-413）四个边界问题，代价只是文件名不携带原始语义；相比「时间戳 + 原名清洗」方案需要逐字节扫描比对与多套路径转义，规则更简单、可单测、可预测。
- 探针实测系统截图同时提供 PNG 与 TIFF，PNG 优先既保住「PNG 原样字节落盘」，又省掉把 22MB TIFF 读进内存与不必要的转码。
- 白板草稿未归属任何笔记文件，相对路径无法被 Agent 定位，必须用暂存区绝对路径交付；笔记归档归属明确，用相对路径才能在 iCloud / 换机后继续可渲染（`docs/vision.md` 原则 2 纯文本主权）。
- 速记复制产物改写为绝对路径让「一键交给 AI」对图片同样成立，且不改写用户笔记文件本身，不违反 NG-06 / NG-07 的无损追加与既有契约。
- 暂存区放 App 数据目录、归档后才写入用户笔记目录 `assets/`，保证未归档草稿不污染笔记库（AC-416 / 原则 3 本地优先与功能克制）。

## 影响

- `NoteCore` 新增附件命名 / 落盘 / Markdown 图片语法模块（`swift test` 覆盖），`PromptBoardDraft` 增加 `attachments` 字段并从 `draft-attachments.json` sidecar 读写（旧 `draft.txt` 与旧 mock 不受影响），`PromptRenderer` / `PromptAssembler` / `NonReadingPromptAssembler` 增加可选附件参数以支持绝对路径交付与改写（无图片输入时输出逐字节不变）。
- `FloatJotApp` 新增剪贴板图片读取、格式归一化、缩略图生成与暂存目录管理（`Infrastructure/`），`NativeTextView` 桥接层新增 Cmd+V 图片拦截回调，两个面板视图新增轻量附件缩略图条（占位 → 就绪 → 移除）。
- 后续若需图片重命名、附件管理页或孤儿图片 GC，须在此契约之上新立 ADR，不得改写内容寻址命名与 `assets/` 相对路径语义。
