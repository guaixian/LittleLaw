# LittleLaw 应用图标

当前图标:二次元少女抱薄荷气泡(用户确认稿)。母版为方形图,圆角版由脚本加透明圆角遮罩。

## 入库方式(重要)

GitHub App 推送通道只支持 UTF-8 文本,二进制 icon 无法直接入库。因此:

- 五端全部 icon 尺寸以 base64 文本存放在 `app/tool/icon_assets/**/*.b64`(与目标路径镜像)。
- 各平台构建前自动解码还原:`app/tool/decode_icons.dart`
  (Android gradle `decodeAppIcons` 任务、iOS/macOS "Decode App Icons" 构建阶段、
  Windows/Linux CMake configure 时执行)。
- 仓库里现有的 icon PNG/ICO 是旧占位文件,构建时会被解码覆盖,不要手动提交二进制改动。
- `icon_master.b64`:1024px JPEG 母版。`littlelaw_icon.svg`:内嵌位图的预览包装,非矢量源。

## 重新生成

```sh
python3 app/tool/generate_app_icons.py <母版图路径>   # 需 Pillow,方形 >=1024px
dart app/tool/decode_icons.dart                      # 本地还原二进制验证
```

生成范围:Android mipmap+自适应前景/背景、iOS appiconset、macOS appiconset、
Windows ICO(16-256)、Linux icon.png、branding 母版/预览。PNG 均 256 色量化压缩。
