# 004-clipboard-image-paste 技术探针：剪贴板图片类型与 TIFF → PNG 归一化

- 日期：2026-12-20
- 关联规格：`docs/specs/004-clipboard-image-paste/proposal.md`（REQ-401 / REQ-402 / REQ-407 / AC-402 / AC-408）
- 探针性质：只读、有界（约 10 分钟），不写业务代码；临时脚本写在 `/tmp`，不进入仓库。

## 调研问题

1. macOS 系统截图写入 `NSPasteboard.general` 后，实际暴露哪些图片类型、各占多少字节、是否可直接按类型读到原始字节？
2. 剪贴板同时含多种图片类型时，按什么优先级读取最稳、最省内存、最符合「PNG/JPEG/GIF 原样字节落盘」？
3. 若剪贴板只提供 TIFF，用 ImageIO / `NSBitmapImageRep` 转 PNG 是否像素保真、耗时是否足以支撑异步落盘与缩略图生成？

## 结论（TL;DR）

- 本机（macOS 27 环境）`screencapture -c` 产生的剪贴板**同时**提供 `public.png` 与 `public.tiff`（另加 Apple / NeXT 私有别名类型）。`public.png` 字节数约为 `public.tiff` 的 1/11（实测 1.9MB vs 22MB）。
- **优先级 `public.png` > `public.tiff` > `public.jpeg` > `com.compuserve.gif` 顺序读取可行**：截图场景会直接命中 `public.png`，既可原样字节落盘（满足 REQ-407「PNG 原样字节」），又避免把 22MB TIFF 读进内存。
- `NSImage(pasteboard:)` 在截图场景可用（读到 1470×956 pt），可作为兜底解码路径，但不应作为首选（会丢失原始字节保真）。
- TIFF → PNG 归一化（ImageIO `CGImageSource` → `CGImageDestination`，或 `NSBitmapImageRep.representation(using: .png)`）输出合法 PNG 魔数且尺寸一致；**4K（3840×2160）合成图转换约 40ms，缩略图解码约 22ms** —— 计算量轻，但仍应放到非主线程，避免叠加 22MB 数据拷贝卡主线程。
- 剪贴板快照/恢复（`pasteboardItems` 逐类型取 `data` → 写回）实测可还原原类型清单，探针结束后已恢复原剪贴板。

## 详细发现

### 1. 系统截图的剪贴板类型（`screencapture -c -x` 后立即枚举）

| 类型 | 字节数 | 文件头魔数 | 说明 |
|---|---|---|---|
| `public.png` | 1,968,591 | `89 50 4e 47 0d 0a 1a 0a` | 标准 PNG，可直接原样落盘 |
| `Apple PNG pasteboard type` | 1,968,591 | 同上 | Apple 私有别名，重复数据 |
| `public.tiff` | 22,487,382 | `4d 4d 00 2a` | 未压缩 TIFF，体积大 |
| `NeXT TIFF v4.0 pasteboard type` | 22,487,382 | 同上 | 私有别名 |

- `availableType(from:)` 查询：`public.png` / `public.tiff` 可用，`public.jpeg` / `com.compuserve.gif` 不可用。
- `NSImage(pasteboard: pb)` 返回可用图像，尺寸 `(1470.0, 956.0)`。

### 2. 归一化与缩略图耗时（离线合成图，ImageIO）

| 用例 | 结果 |
|---|---|
| 64×40 TIFF → PNG（ImageIO） | 10,450 B → 276 B，PNG 魔数正确，解码尺寸 64×40 |
| 64×40 TIFF → PNG（`NSBitmapImageRep`） | 276 B，与 ImageIO 结果一致 |
| 3840×2160 TIFF → PNG | 31.64MB → 0.14MB，耗时约 **40ms** |
| 4K PNG 缩略图（`CGImageSourceCreateThumbnailAtIndex`，256px） | 耗时约 **22ms**，输出 256×144 |

注意：合成为大色块图，PNG 压缩率极高（0.14MB），**不代表真实截图的落盘体积**；真实截图的耗时与体积会更高，因此设计上仍按「主线程只做粘贴板数据快照，解码/归一化/写盘/缩略图全部后台」处理（对应 REQ-404 / AC-408）。

## 对设计的影响（将在 design.md 落实）

1. **读取优先级固定为 `public.png` → `public.tiff` → `public.jpeg` → `com.compuserve.gif` → `NSImage(pasteboard:)` 兜底**；命中 `public.png` / `public.jpeg` / `com.compuserve.gif` 时**原样字节**落盘，仅 `public.tiff` / 兜底解码路径走 TIFF → PNG 归一化（REQ-407）。
2. 读取必须在主线程同步完成「从 pasteboard 取 `Data` 快照」，否则用户随后复制别的内容会改变剪贴板；解码/归一化/落盘/缩略图放后台 Task（REQ-404 / AC-408）。
3. `public.png` 优先还带来一个契约收益：截图落盘文件名后缀为 `.png` 且字节与剪贴板原样一致，无需二次编码。
4. 剪贴板同时含文本与图片（网页右键复制图片）走图片分支；仅 `public.file-url` / 纯文本 / 空剪贴板均不产生图片（NG-03 / AC-414）。

## 待验证项

- 真实网页右键复制图片（同时含 `public.tiff` / `public.html` / 文本）时的类型组合，在实机验收（`verification.md`）阶段以真实剪贴板复核一次即可；读取逻辑已按「图片优先于文本」「文件 URL 不视作图片」覆盖。
