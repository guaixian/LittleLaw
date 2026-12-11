# LittleLaw 应用图标

## 设计

- 原创组合标：粗几何 **L** 与左右平衡的实心天平，避免在小尺寸依赖细线、文字或复杂纹样。
- 背景：`#06162E → #0A4267 → #007F91` 深蓝／青色对角渐变，叠加低透明度光晕与玻璃面板。
- 前景：纯白色，主图形占画布约 62.5%，最细悬挂杆也有 40/1024 的画布宽度，便于 16 px 识别。
- iOS 使用不透明方形源图，由系统应用圆角；macOS、Windows 和 Android 旧版图标使用透明圆角版本。
- Android 8.0+ 另含自适应背景与前景，主图形位于安全区内。

## 可复现源文件

- `littlelaw_icon.svg`：可编辑矢量源，1024 × 1024 viewBox。
- `littlelaw_icon_1024.png`：不透明方形母版。
- `littlelaw_icon_rounded_1024.png`：透明圆角母版。
- `preview.png`：含 16、24、32、48、64、96 px 原生尺寸预览的展示板，不是运行时资源。

这些品牌文件只用于设计和生成，不需要加入 `pubspec.yaml` 的运行时 assets。

## 生成与检查

在 `app/` 目录使用已安装 Pillow 的 Python：

```powershell
python tool/generate_app_icons.py
python tool/generate_app_icons.py --check
```

也可以从其他工作目录使用脚本的绝对路径。脚本定位自身所在的 `app/`，只写入品牌文件和各平台图标资源，不需要网络、第三方账户或凭据。除 Pillow 外无额外 Python 依赖。

脚本会：

1. 重建 SVG、母版 PNG 和预览图。
2. 生成 Android 48/72/96/144/192 px 旧版 mipmap，以及 108/162/216/324/432 px 自适应背景、前景。
3. 按现有 `Contents.json` 生成全部 iOS 和 macOS PNG。
4. 生成包含 16/24/32/48/64/128/256 px 图像的 Windows `app_icon.ico`。
5. 自动检查像素尺寸、颜色模式、透明圆角、Contents.json 槽位、自适应 XML 引用和 ICO 帧。

## 可选 ICNS（仅在 macOS）

Xcode 直接使用 `macos/Runner/Assets.xcassets/AppIcon.appiconset`，通常不需要单独提交 ICNS。如构建流程确需 ICNS，可在 Mac 上运行：

```sh
python3 tool/generate_app_icons.py --icns build/LittleLaw.icns
```

脚本会建立临时 `.iconset`，调用系统 `iconutil`，并将结果写到指定路径；临时目录会自动清理。
