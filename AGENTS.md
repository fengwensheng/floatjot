# FloatJot（浮窗小记）

阅读时用快捷键唤出浮窗，速记想法、引用文档章节组织 prompt，按 Markdown 归档并一键交给 AI

目标平台：macOS 原生（Swift / SwiftUI）

## 开工前

1. 读 `docs/status.md`：当前进度、下一步、未决问题。
2. 按任务再读：
   - 做大决定前 → `docs/vision.md`
   - 想推翻某个已有做法 → 先查 `docs/decisions/`
   - 想加新功能 → 先查 `docs/backlog.md`，可能已经记过
   - 遇到奇怪问题 → `docs/pitfalls.md`
   - 需要调试或验证 → `docs/workflow.md`
   - 新建/改动模块或查全局结构 → `docs/architecture.md`
3. 文档总索引：`docs/README.md`。

## 协作规则

- **先方案后实现（按体量选档）**：
  - 小修/探索：口头讨论方案或效果图，用户明确说「实现」才改代码；
  - 已有模块内的单次改动/重构：走 `docs/tasks/TASK-XXX-<slug>.md` 单任务契约（`/task-doc` → `/task-run`）；
  - 新建完整模块或跨模块大功能（含单模块 0→1 首期）：走 `docs/specs/NNN-<slug>/` SDD 规格包（`/sdd`：先 `proposal` → `design` → `tasks` 逐层确认后再施工，自动化通过后产出 `verification.md` 经人工/独立代理验收签收再冻结）。
- 文档只写意图、取舍和坑；具体数值以代码为准，文档里写明在哪个文件、哪个变量。
- <!-- 项目专属约束写在这里（质量底线、性能红线、体验要求等），每条写明原因。没有就删掉这一行。 -->

## 收尾

- 每次会话结束前更新 `docs/status.md`。
- 做了重要取舍，就在 `docs/decisions/` 新增一条（编号递增，只追加，不改旧条目）。
- 完成一个 `docs/specs/` 模块/阶段后，须先通过该目录 `verification.md` 验收签收再整体标记冻结；若过程中调整了全局模块边界或关键选型，同步更新 `docs/architecture.md` 并补一条 `docs/decisions/`。
- **正式 SDD 双节点自动 Git 提交**：① `tasks.md` 确认锁定、动代码前自动本地 `git commit` 纯规格文档（不 push）；② `verification.md` 签收冻结并更新收尾文档后自动 `git commit` 实现与收尾并统一 `git push` 远端（无远端则仅本地 commit；真·小修维持常规单次提交）。
- 踩到新坑写进 `docs/pitfalls.md`。
- 讨论过、可以做但这次不做的功能点，记进 `docs/backlog.md`。
- `docs/vision.md` 里注明了来源想法文件的，一个阶段做完或项目整体收尾时，回写那个文件的「进展」和状态（先给用户看再写）。
- 阶段性结束时问一句：这次有什么做法值得提升回通用模板（`~/Dev/skills/project-init`）？有的话记进它的 `meta/backlog.md`。

## 目录

- `docs/`：文档（`vision.md`、`architecture.md`、`decisions/`、`specs/`、`status.md` 等）
- `Packages/NoteCore/`：纯领域与 Markdown 归档内核（本地 Swift Package，零 UI/系统依赖）
- `FloatJotApp/`：macOS 原生非沙盒 App（`FloatingShell/`、`ContextCapture/`、`FloatUI/`、`Infrastructure/`）
- `FloatJotAppTests/`：App 壳、上下文采集、边缘把手与 ViewModel 集成测试套件
- `FloatJot.xcodeproj/`：Xcode 工程与共享 Scheme
