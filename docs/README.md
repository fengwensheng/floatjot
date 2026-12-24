# 文档索引

| 文档 | 内容 | 多久变一次 | 什么时候读 |
|---|---|---|---|
| [status.md](status.md) | 当前进度、下一步、未决问题 | 每次会话 | 每次开工 |
| [vision.md](vision.md) | 目标、原则、不做什么 | 很少 | 做大决定前 |
| [architecture.md](architecture.md) | 全局模块划分、协作与统一开发规范 | 很少（改须先写 ADR） | 新建/改动模块、写 design.md 前 |
| [backlog.md](backlog.md) | 以后可以做、但现在不做的功能点 | 偶尔 | 想加新功能前；决定「先不做」时记进去 |
| [decisions/](decisions/README.md) | 决策记录（为什么这样做） | 只追加 | 想推翻已有做法时 |
| [pitfalls.md](pitfalls.md) | 踩过的坑和解法 | 只追加 | 遇到怪问题时 |
| [workflow.md](workflow.md) | 怎么运行、调试、验证 | 偶尔 | 需要验证或调试时 |
| [research/](research/README.md) | 调研和可行性实验结论 | 按需 | 做技术选型时 |
| [specs/001-v1-quick-note/](specs/001-v1-quick-note/proposal.md) | v1（悬浮速记 + 复制给 AI）SDD 规格包（已冻结） | 已冻结 | 历史追溯与边界参照 |
| [specs/002-prompt-board/](specs/002-prompt-board/proposal.md) | v1.5（Prompt 白板 + Typora 章节引用）SDD 规格包（已冻结） | 已冻结 | 历史追溯与边界参照 |
| [specs/003-non-reading-capture/](specs/003-non-reading-capture/proposal.md) | 非读书场景适配（上下文模式 + `闪念.md` / `<主题>.md` 归档）SDD 规格包（已冻结） | 已冻结 | 历史追溯与边界参照 |
| [specs/004-clipboard-image-paste/](specs/004-clipboard-image-paste/proposal.md) | 剪贴板图片粘贴（`Cmd+V` 粘贴图片 + 笔记同级 `assets/` 相对引用 + 白板绝对路径交付）SDD 规格包（已冻结） | 已冻结 | 历史追溯与边界参照 |

<!--
实现级文档按需长出（做完即冻结），创建时在上表加一行：
- `specs/NNN-<slug>/`：新建模块或跨模块大功能的 SDD 规格包（`proposal` / `design` / `tasks` / `verification`，做完冻结）
- `tasks/TASK-XXX-<slug>.md`：已有模块内的单次改动契约（做完回写偏差并冻结）
- 其他领域专属目录
-->
