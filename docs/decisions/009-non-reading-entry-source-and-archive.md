# 009 非读书条目的来源编码与归档落点

- 日期：2026-12-18
- 状态：已采纳

## 背景

在 `003-non-reading-capture`（非读书场景适配）的架构设计阶段，需要为非阅读应用产生的条目（Agent / AI 对话）与不依附任何前台上下文的「纯闪念」确定两件事：这些条目如何把「来源」写进 ADR-006 / ADR-007 定义的 Markdown 条目协议，以及它们落在笔记目录的哪个文件。两者都会影响 AI 消费者的可读性与既有文件格式的兼容性，属于需要长期留档的取舍。

## 决定

1. **元数据注释追加可选来源键**：在既有二级小标题 + 隐形 HTML 元数据注释 + 正文的结构上，元数据注释新增可选键：
   - 闪念条目：`id=… status=… source=flash`；
   - Agent 对话条目：`id=… status=… source=agent app=<URL 编码应用名>`；
   - **不带 `source=` 的旧条目一律按读书条目（`.reading`）解析**，`readfloat:` 前缀注释继续向下兼容，v1 单书文件与 v1.5 白板草稿格式零变化。
   - 非读书条目无原文引用块，二级小标题只写时间不写章节。
2. **新增两个归档落点**：纯闪念写入笔记目录下的 `闪念.md`（单文件累积）；Agent 对话按会话主题写入 `<主题>.md`（主题默认取来源应用名、用户可改写，文件名经 `FilenameSanitizer` 清洗）。历史兜底文件 `未归类.md` 只读兼容，不再写入新条目，不迁移、不删除、不重写。
3. **复用现有 frontmatter，用 `book` 字段承载归档名**（`闪念` 或会话主题），不新增 frontmatter 键。

## 理由

- 只增不改的元数据键能让 `BookMarkdownCodec` 的解析正则与无损写回逻辑平滑扩展，并且旧文件在新版本里读写结果完全一致，避免为兼容写迁移逻辑（NG-07）。
- 来源写在条目级而非仅靠文件名推断：`闪念.md` 与 `<主题>.md` 可以并存，条目被单独复制（REQ-207）或后续被 AI 读取时也能自证来源，符合 `docs/vision.md` 原则 2「纯文本主权与 AI 可读性」。
- 复用 `book` 字段换取 `BookMarkdownCodec` 的 `extraFrontmatterLines` 保留与序列化逻辑零改动；`book: 闪念` 对 AI 消费者语义清晰，不值得为字段命名分叉出第二套 frontmatter 模式。

## 影响

- `NoteCore`：`BookMarkdownCodec` 需解析/序列化 `source=` 与 `app=` 可选键；新增 `NonReadingNoteRepository`（落点 `闪念.md` / `<主题>.md`）与 `NonReadingPromptAssembler`（复制文本含来源 / 时间 / 正文）；`QuickNoteEntry` 追加 `source: QuickNoteSource`。
- `ContextCapture`：新增 `ForegroundContextResolving.resolveForegroundContext()`，非阅读应用降级为 `.nonReading(appName:bundleIdentifier:)`，不再把窗口标题当书名；「闪念」模式不调用任何采集能力（零权限）。
- 后续若 AI 侧需要更强的结构化（例如 frontmatter 增 `kind:`），须在此协议之上追加兼容键，不得改写本 ADR 已定语义或回溯修改 ADR-006 / ADR-007。
