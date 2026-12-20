# 当前状态

更新于 2026-12-20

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

## 下一步

1. （可选）回写来源想法文件 `IDEA-005` 的 v1.5 Prompt 白板与 003 进展，并视需要打 `v0.2.0` tag / 更新 `README.md`（徽章仍为 v0.1.0，缺 003 说明）。
2. 视日常使用反馈规划 v2（附带 reading-notes skill 自动回写）或 [backlog.md](backlog.md) 中的后续想法。

## 未决问题

- 
