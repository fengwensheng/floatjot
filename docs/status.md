# 当前状态

更新于 2026-12-04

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

## 下一步

1. 为 `FloatJot.app` 重新勾选一次「辅助功能」权限，清理 `/tmp/readfloat-verify` 并在偏好设置中确认正式笔记目录。
2. 视实际使用反馈择机规划 `002-v1.5-prompt-board`（Prompt 白板 + Typora 章节引用）。

## 未决问题

- 
