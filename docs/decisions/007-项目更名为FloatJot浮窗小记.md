# 007 项目更名为 FloatJot（浮窗小记）
- 日期：2026-12-04
- 状态：已采纳

## 背景
v1 交付冻结后，产品定位从单纯的“读书速记”进一步扩展至即将到来的 v1.5 Prompt 白板与通用阅读/技术调研场景。原名 `ReadFloat` 带有较强的“阅读”限定，同时市面上已有竞品 `FloatNotes`。

## 决定
1. 中文名正式定为 **「浮窗小记」**，英文名定为 **FloatJot**。
2. 按全量改名执行：
   - 项目根目录由 `~/Dev/ai/demo/readfloat` 更名为 `~/Dev/ai/demo/floatjot`；
   - Xcode 工程、Target、Scheme、目录与 Bundle ID 统一更名为 `FloatJot`、`FloatJotApp`、`FloatJotAppTests`、`com.vincentfeng.FloatJot`；
   - App 显示名（`CFBundleDisplayName`）设为「浮窗小记」，`UserDefaults` 键改为 `FloatJot.AppPreferences.v1`，默认本地目录兜底路径改为 `~/Documents/FloatJotNotes`。
3. Markdown 归档元数据注释写入改为 `<!-- floatjot: id=... status=... -->`，同时在 `BookMarkdownCodec` 解析正则中向下兼容旧版 `<!-- readfloat: ... -->`（不破坏已有笔记文件）。
4. 已冻结的 `docs/specs/001-v1-quick-note/` 与历史决策 `001`–`006` 保持原样不回溯篡改。

## 理由
- `Float`（浮窗）+ `Jot`（随手小记）与「浮窗小记」一一对应，短促好记且避开 `FloatNotes` 等现有竞品。
- 趁 v1 刚收尾、v1.5 尚未开工前完成全量标识统一，避免后续版本在 Bundle ID、偏好键和工程命名上长期背负历史包袱。

## 影响
- 因 `PRODUCT_BUNDLE_IDENTIFIER` 变更为 `com.vincentfeng.FloatJot`，本机需在系统设置中为 `FloatJot.app` 重新勾选一次「辅助功能」权限，原有偏好设置也将以新键重新初始化。
