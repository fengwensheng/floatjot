# 当前状态

更新于 2026-12-24

<!--
新会话只读这一个文件就要能接上工作。每次会话结束前更新。
- 已完成：写结果和结论，细节链接到 decisions / pitfalls / research，不要复述。
- 下一步：已经定了要做的，按顺序编号。
- 未决问题：还没想清楚、要先讨论的。
-->

## 已完成

- 项目骨架已搭好（2026-12-03）。
- 确认沿用 Swift 原生方案，补全 [vision.md](vision.md)、[architecture.md](architecture.md) 并新增 [decisions/005](decisions/005-非沙盒独立分发与本地SwiftPackage拆出NoteCore.md)（2026-12-03）。
- 完成 v1 规格包 [001-v1-quick-note](specs/001-v1-quick-note/tasks.md)（`proposal` / `design` / `tasks` 三层全部通过 B1 校验并锁定 `confirmed`）及局部选型 [decisions/006](decisions/006-v1局部选型-单书Markdown条目协议与快捷键及摘录策略.md)（2026-12-03）。
- 完成 `001-v1-quick-note` 全部 6 个 Task 编码实现与自动化测试（`NoteCore` `swift test` 5/5 通过、`ReadFloatAppTests` `xcodebuild test` 13/13 通过、`ReadFloat.app` 构建成功），并产出待人工签收的 [verification.md](specs/001-v1-quick-note/verification.md)（2026-12-03）。
- `001-v1-quick-note` 实机 5 项防共谋验收全部通过并完成 SpecFlow 冻结（2026-12-04），覆盖 Chrome PWA 微信读书四段式标题/章节识别、个人 `Apple Development` 签名持久化 TCC 权限、浮窗与偏好设置页权限自动刷新等（详见 [pitfalls.md](pitfalls.md) 与 [workflow.md](workflow.md)），最终测试全绿（`NoteCore` 5/5、`ReadFloatAppTests` 18/18）。
- 已将 v1 完成进展回写至来源想法文件 `IDEA-005`（2026-12-04）。
- 按 [decisions/007](decisions/007-项目更名为FloatJot浮窗小记.md) 完成全量更名：中文名「浮窗小记」、英文名 **FloatJot**、根目录迁移至 `~/Dev/ai/demo/floatjot`、Bundle ID 变更为 `com.vincentfeng.FloatJot`，且 `BookMarkdownCodec` 写入 `<!-- floatjot: ... -->` 并向下兼容旧 `<!-- readfloat: ... -->`（2026-12-04）。
- 已同步回写 `IDEA-005` 与 `07_Ideas/README.md` 的项目名称及目录路径（2026-12-04）。
- 完成 `v0.1.0` 里程碑收尾与开源发布准备：初始化 Git 仓库（`main`）、补齐 `.gitignore` 与 MIT `LICENSE`（2026 Vincent Feng）、采集 3 张脱敏实机功能截图至 `docs/assets/showcase/`、撰写中英双语 `README.md`、更新 [workflow.md](workflow.md) 为相对路径，并创建 GitHub public 仓库 `fengwensheng/floatjot` 推送初始提交与 `v0.1.0` tag（2026-12-04）。
- 在 [backlog.md](backlog.md) 新增两项远期想法：「非读书场景适配（Agent 对话 & 无上下文闪念）」与「AI 轻辅助减负（自动定标题/路径 + 要点一键润色 + 着色器动效）」（2026-12-04）。
- 完成 `002-prompt-board`（FloatJot v1.5 Prompt 白板 + Typora 章节引用）规格锁定、3 批次 5 个 Task 编码、实机 5 项验收与两轮问题修复（详见 [pitfalls.md](pitfalls.md) #2/#3），全量测试与构建全绿（`NoteCore` `swift test` 14/14 零 UI/系统依赖、`FloatJotAppTests` `xcodebuild test` 26/26、Debug `FloatJot.app` 构建成功），已冻结 [002-prompt-board](specs/002-prompt-board/verification.md)（2026-12-11）。
- 在 [backlog.md](backlog.md) 新增远期想法：「粘贴已复制图片（剪贴板图片粘贴）」（2026-12-18）。
- 完成 `003-non-reading-capture`（非读书场景适配）并冻结规格包（2026-12-18）：显式「跟随应用 / 闪念」上下文模式与模式记忆、非阅读应用自动降级为「Agent 对话 · <应用名>」（不再把窗口标题当书名）、`闪念.md` / `<主题>.md` 独立归档（历史 `未归类.md` 只读兼容，不迁移不重写）与含来源的纯 Markdown 一键复制；`NoteCore` 零 UI/系统依赖红线保持。实机 5 项防共谋验收（闪念零权限落盘、Claude Code / ChatGPT 降级与主题改写、读书场景回归、手改文件无损追加与复制产物、全量自动化与 Debug 构建）全部通过，测试基线：`NoteCore` `swift test` 24 tests / 3 suites、`FloatJotAppTests` `xcodebuild test` 43 tests / 9 suites、Debug `FloatJot.app` 构建成功；选型见 [decisions/009](decisions/009-non-reading-entry-source-and-archive.md)，实机踩坑见 [pitfalls.md](pitfalls.md) #4 / #5，签字见 [verification.md](specs/003-non-reading-capture/verification.md)；已清理 [backlog.md](backlog.md) 中对应的「非读书场景适配」条目。

- 002 / 003 实现与文档已提交并推送至 `origin/main`（`c9c6d02`），工作区干净（2026-12-20）。
- 完成 `004-clipboard-image-paste` Task 1（`NoteCore` 附件内核与白板草稿 sidecar）实现：新增 `Attachments/` 4 个纯逻辑文件（`ImageAttachmentModels` / `AttachmentFileNamePolicy` / `NoteAttachmentStore` / `MarkdownImageSyntax`），扩展 `PromptBoardDraft`、`FilePromptBoardDraftStore`（`draft-attachments.json` sidecar）、`PromptRenderer.render(attachments:)` 与两套 `PromptAssembling`/`NonReadingPromptAssembling.assemble(baseDirectory:)`；`NoteCore` `swift test` 41 tests / 4 suites 全绿，零 UI/系统依赖红线保持；已初始化 [verification.md](specs/004-clipboard-image-paste/verification.md) 的 Task 1 三项自动化证据（待验收，Task 2～5 待工作台继续派发）。
- 完成 `004-clipboard-image-paste` Task 2（`Infrastructure` 剪贴板读取、格式归一化与暂存区）实现：新增 `FloatJotApp/Infrastructure/ClipboardImageReader.swift`（`ClipboardImageReading` / `SystemClipboardImageReader`，`public.png`→`public.tiff`→`public.jpeg`→`com.compuserve.gif`→`NSImage(pasteboard:)` 兜底，file-url 不读文件）、`ImageFormatNormalizer.swift`（PNG/JPEG/GIF 原样字节、TIFF→PNG、256px 缩略图）、`DraftAttachmentStaging.swift`（PromptBoard / QuickNote 暂存目录、孤儿清理与速记清空），并在 `FloatJotAppTests` 新增 `AttachmentTestSupport.swift`（含可复用 Mock 与图片夹具）与 `ClipboardImageInfrastructureTests.swift`（21 用例）；`FloatJotAppTests` `xcodebuild test` 全绿（64 tests / 10 suites，既有 43 项无回归）、Debug `FloatJot.app` 构建成功、`NoteCore` `swift test` 保持 41 tests / 4 suites，已追加 [verification.md](specs/004-clipboard-image-paste/verification.md) 验收项 4～6 与技术证据 / L2 披露（待人工签收）。
- 完成 `004-clipboard-image-paste` Task 3（速记链路：`Cmd+V` 图片拦截、`DraftAttachmentList` 缩略图条、后台归一化 / 暂存 / 缩略图、防抖归档写 `assets/`、移除回滚、复制产物相对→绝对改写）、Task 4（白板链路：草稿 sidecar 恢复 / 复制交付绝对路径 / 清空白板 / 暂存引用计数 / 启动孤儿清理）与 Task 5（`QuickNotePanelView` / `PromptBoardPanelView` 接入轻量缩略图条与粘贴失败提示条、`PanelAttachmentIntegrationTests` 端到端集成与多图布局防回归用例、补齐 `verification.md` 验收项 14～18 与 L2 披露 21～25）。同时修复既有测试在完整套件并行运行下的定时器抖动偶发失败（`QuickNoteViewModelTests` / `EdgeHandleTests` 改为条件轮询等待，断言语义不变）。测试基线：`NoteCore` `swift test` 41 tests / 4 suites、`FloatJotAppTests` `xcodebuild test` 89 tests / 13 suites（全绿）、Debug `FloatJot.app` 构建成功；`verification.md` 已补齐自动化验收与 3 项实机人工验收项，待人工签收。
- 修复实机验收反馈（验收项 16）：切换读书 / 闪念 / Agent 主题条目回来时，`QuickNoteViewModel.selectEntry(_:)` 解析归档正文中的 `![](assets/<合规文件名>)` 行为缩略图附件项并剥离编辑区路径行，重存幂等、移除回滚与复制绝对路径改写保持正确；缺失文件保留原样文本；仅图片条目芯片显示「图片」。新增 2 项回归用例后完整套件 `89 tests in 13 suites passed`、`NoteCore` `41 tests in 4 suites passed`，最新 Debug App 复验通过（实质回归见 [pitfalls.md](pitfalls.md) #6）。
- 完成 `004-clipboard-image-paste`（剪贴板图片粘贴）并冻结规格包（2026-12-24）：速记与 Prompt 白板输入框 `Cmd+V` 粘贴系统截图 / PNG / TIFF / JPEG / GIF / 网页右键复制图片（图文同存以图片为准，`public.file-url` 不读本地文件），轻量缩略图条（占位 → 就绪 → 移除，未新增任何选择 / 上传 / 管理附件入口），归一化、暂存写盘与 256px 缩略图全部后台异步不阻塞输入与中文 IME；图片按内容寻址 `img-<sha256 前 16 位>.<ext>` 落盘到笔记同级 `assets/`（PNG / JPEG / GIF 原样字节，TIFF → PNG 一次性归一化、不压缩不缩放），正文写标准 Markdown 相对引用、全程禁止 base64；未归档草稿暂存在 `Application Support/FloatJot/{PromptBoard,QuickNote}/assets/` 不污染用户笔记目录，白板复制交付与速记「复制给 AI」均交付绝对路径（含空白 / 括号用 `<...>` 包裹）；移除即回滚（占位取消后台 Task 并删暂存，已归档图片仅当笔记全文不再引用才定向删除 `assets/` 文件）；切换条目时归档正文的 `![](assets/<合规文件名>)` 还原为缩略图附件项。分层红线：附件引用模型、内容寻址命名与冲突消解、路径解析、Markdown 图片语法与相对→绝对改写全部下沉 `NoteCore`（仅 `Foundation` + `CryptoKit`），剪贴板读取（`NSPasteboard`）与图片编解码（`NSImage` / ImageIO）留在 `Infrastructure`。15 项自动化验收与 3 项实机人工验收全部通过，测试基线：`NoteCore` `swift test` 41 tests / 4 suites、`FloatJotAppTests` `xcodebuild test` 89 tests / 13 suites、Debug `FloatJot.app` 构建成功；选型见 [decisions/010](decisions/010-image-attachment-storage-and-markdown-reference.md)，技术探针见 [research/004-clipboard-image-paste-probe.md](research/004-clipboard-image-paste-probe.md)，验收记录见 [verification.md](specs/004-clipboard-image-paste/verification.md)；已从 [backlog.md](backlog.md) 移除对应条目并补记本期明确不做的拖拽导入与附件管理两条。

## 下一步

1. （可选）回写来源想法文件 `IDEA-005` 的 v1.5 Prompt 白板、003 非读书场景与 004 剪贴板图片粘贴进展；并视需要打 `v0.2.0` tag、更新 `README.md`（徽章仍为 v0.1.0，缺 003 / 004 说明）。
2. 视日常使用反馈规划 v2（附带 reading-notes skill 自动回写）或 [backlog.md](backlog.md) 中的后续想法（近邻候选：拖拽 / Finder 文件粘贴导入、附件管理 / 孤儿图片 GC——两者均须在 [decisions/010](decisions/010-image-attachment-storage-and-markdown-reference.md) 契约之上新立 ADR；图片 OCR / AI 识图属 backlog 的「AI 轻辅助减负」，须先立 AI 例外通道 ADR）。

## 未决问题

- 
