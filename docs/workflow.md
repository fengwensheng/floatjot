# 运行、调试与验证

## 构建与测试

### 1. 运行纯领域内核单测（`NoteCore`，秒级）
```bash
cd Packages/NoteCore && swift test
```

### 2. 运行完整 macOS App 测试套件
```bash
xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -destination 'platform=macOS' -derivedDataPath .build-xcode -scmProvider system test
```

### 3. 构建并启动可运行 App
```bash
xcodebuild -project FloatJot.xcodeproj -scheme FloatJot -configuration Debug -derivedDataPath .build-xcode -scmProvider system build
open .build-xcode/Build/Products/Debug/FloatJot.app
```

## 首次运行授权与签名说明

- **菜单栏常驻**：FloatJot（浮窗小记）设置了 `LSUIElement = YES`，启动后不在程序坞显示图标，请查看屏幕右上角菜单栏的书本图标。
- **默认快捷键**：
  - 唤出 / 隐藏浮窗：`⌥⇧N`
  - 一键摘录选中文本：`⌥⇧E`
- **系统权限**：
  1. **辅助功能（Accessibility）**：用于降级采集复杂网页（如微信读书网页版）选中文本。点击浮窗内提示条或菜单栏「偏好设置… → 打开辅助功能设置」授权。
  2. **自动化（Automation）**：首次在 Safari / Chrome / Arc 等浏览器唤出时系统会弹窗请求控制对应浏览器以读取标签页标题和 URL，点击允许即可。
- **跨编译权限持久化说明**：当前工程已默认配置使用个人 `Apple Development` 证书（Team ID `Y5T82YNDZT`，`CODE_SIGN_STYLE = Automatic`，保持非沙盒 `ENABLE_APP_SANDBOX = NO`）签名。macOS TCC 会将辅助功能与自动化权限绑定到稳定的 Bundle ID + Team ID，后续每次重新编译或重启 App 均可直接继承已授权限，无需反复重新勾选。

## 架构红线检查
```bash
! grep -rnE "import (AppKit|SwiftUI|Cocoa|KeyboardShortcuts)" Packages/NoteCore/Sources
```
