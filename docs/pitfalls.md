# 踩过的坑

只追加。每条写：现象 → 原因 → 解法。能指到代码就写明文件和函数。

## 1
**Ad-hoc 签名导致重新编译后 macOS 辅助功能权限“开关仍蓝但实际无权限”**：重编译启动新版 App（原名 `ReadFloat.app`，现更名为 `FloatJot.app`）后，系统设置（Privacy & Security → Accessibility）里开关仍显示开启（蓝色），但 App 内 `AXIsProcessTrusted()` 返回 `false` 并持续弹出未授权提示。原因是 Ad-hoc 签名（`CODE_SIGN_IDENTITY = "-"`）下 macOS TCC 将权限绑定到二进制 CDHash，每次重编译 CDHash 都会变化，导致系统设置显示旧条目、运行时却不认新二进制。解法：在 `FloatJot.xcodeproj` 将 `FloatJot` 与 `FloatJotAppTests` 切换为个人 `Apple Development` 证书签名（Team ID `Y5T82YNDZT`，`CODE_SIGN_STYLE = Automatic`，保持非沙盒 `ENABLE_APP_SANDBOX = NO`），使 TCC 绑定到稳定的 Designated Requirement；同时在 `QuickNoteViewModel.setPanelVisible(_:)` / `startPermissionWatchIfNeeded()` 与 `SettingsView` 中仅当缺失权限且界面可见时按 1s 轮询 `refreshPermissions()`。注意：`PermissionChecker.openSystemSettings(for: .accessibility)` 只需调用 `NSWorkspace.shared.open(url)` 直接跳转系统设置，切勿同时调用 `AXIsProcessTrustedWithOptions(prompt: true)`，否则会在已打开的系统设置上方叠加多余的跳转弹窗。
