import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:share_plus/share_plus.dart';

import 'smart_qr.dart';
import 'theme/glass_tokens.dart';
import 'toast.dart';
import 'widgets/glass.dart';
import 'widgets/app_icon.dart';

/// 引导包展示组件:
///  - 【单码模式】数据 ≤ 单张二维码容量时默认:一张完整大码(自适应放大);
///  - 【分片模式】扫不出来可一键切换,或数据超限时自动:切为小帧轮播;
///  - 顶部主操作:复制 / 导出文件 / 分享;
///  - 原始文本折叠展示。
class BlobDisplay extends StatefulWidget {
  const BlobDisplay({super.key, required this.title, required this.blob});
  final String title;
  final String blob;

  /// 单张二维码容量(字节模式 v40-L)。
  static const singleQrCapacity = 2953;

  @override
  State<BlobDisplay> createState() => _BlobDisplayState();
}

class _BlobDisplayState extends State<BlobDisplay> {
  // 非 final:blob 变化(二次生成邀请/应答)时 didUpdateWidget 重算。
  late List<String> _frames;
  late bool _fitsSingle;
  late bool _singleMode;
  int _index = 0;
  bool _autoPlay = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _frames = QrChunker.split(widget.blob);
    // 单码容量按【字节数】判定——UTF-16 length 对非 ASCII 载荷会
    // 低估实际编码体积,永远进不了单码模式。
    _fitsSingle = utf8.encode(widget.blob).length <= BlobDisplay.singleQrCapacity;
    _singleMode = _fitsSingle;
    _startAutoPlay();
  }

  @override
  void didUpdateWidget(BlobDisplay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.blob == widget.blob) return;
    // 二次生成邀请/应答时 blob 已换新:分片必须与复制/单码同源重算,
    // 否则分片码仍是旧载荷,对方扫到过期应答而复制出去的却是新的。
    _frames = QrChunker.split(widget.blob);
    _fitsSingle =
        utf8.encode(widget.blob).length <= BlobDisplay.singleQrCapacity;
    _singleMode = _fitsSingle;
    _index = 0;
    _autoPlay = true;
    _startAutoPlay();
  }

  void _startAutoPlay() {
    _timer?.cancel();
    _timer = null;
    if (_frames.length <= 1) return;
    _timer = Timer.periodic(const Duration(milliseconds: 900), (_) {
      if (!_autoPlay || !mounted || _singleMode) return;
      setState(() => _index = (_index + 1) % _frames.length);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.blob));
    showToast('已复制到剪贴板', type: ToastType.success);
  }

  Future<void> _exportFile() async {
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        await SharePlus.instance.share(
            ShareParams(text: widget.blob, subject: 'LittleLaw 引导包'));
      } else {
        final path = await FilePicker.saveFile(
          dialogTitle: '导出引导包',
          fileName: 'littlelaw-invite.llink',
          bytes: Uint8List.fromList(utf8.encode(widget.blob)),
        );
        if (path != null) {
          showToast('已导出到 $path', type: ToastType.success);
        }
      }
    } catch (e) {
      showToast('导出失败: $e', type: ToastType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final multi = _frames.length > 1;
    final p = GlassPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.title, style: GlassText.headline(p)),
        const SizedBox(height: GlassSpace.md),
        // 主操作按钮置顶。
        Wrap(
          spacing: GlassSpace.sm,
          runSpacing: GlassSpace.sm,
          children: [
            GlassButton(
              label: '复制引导包',
              icon: Icons.copy_all_outlined,
              height: 40,
              onPressed: _copy,
            ),
            GlassButton(
              label: Platform.isAndroid || Platform.isIOS ? '分享' : '导出文件',
              icon: Platform.isAndroid || Platform.isIOS
                  ? Icons.ios_share_outlined
                  : Icons.save_outlined,
              kind: GlassButtonKind.secondary,
              height: 40,
              onPressed: _exportFile,
            ),
            if (multi && _fitsSingle)
              GlassButton(
                label: _singleMode ? '切分片码' : '切单码',
                icon: _singleMode
                    ? Icons.grid_view_outlined
                    : Icons.crop_square_outlined,
                kind: GlassButtonKind.secondary,
                height: 40,
                onPressed: () => setState(() => _singleMode = !_singleMode),
              ),
          ],
        ),
        const SizedBox(height: GlassSpace.md),
        Center(
          child: _singleMode ? _singleQr(context) : _chunkedQr(context, multi),
        ),
        const SizedBox(height: GlassSpace.sm),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('原始引导包文本',
              style: GlassText.caption(p).copyWith(color: p.textSecondary)),
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(GlassSpace.sm),
              decoration: BoxDecoration(
                color: p.fieldFill,
                border: Border.all(color: p.separator),
                borderRadius: BorderRadius.circular(GlassRadius.field),
              ),
              child: SelectableText(
                widget.blob,
                maxLines: 6,
                style: GlassText.mono(p, size: 10),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 单张完整大码:自适应取可用宽度(上限 480),最优模式渲染。
  Widget _singleQr(BuildContext context) {
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final size = constraints.maxWidth.clamp(280.0, 480.0);
        return Container(
          padding: const EdgeInsets.all(GlassSpace.md),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(GlassRadius.card),
          ),
          child: SmartQrView(data: widget.blob, size: size),
        );
      },
    );
  }

  /// 分片轮播小码。
  Widget _chunkedQr(BuildContext context, bool multi) {
    final p = GlassPalette.of(context);
    return Column(
      children: [
        if (multi)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('分片码 ${_index + 1}/${_frames.length}',
                    style: GlassText.body(p)
                        .copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: () => setState(() => _autoPlay = !_autoPlay),
                  child: AppGlyph(
                    _autoPlay
                        ? Icons.pause_circle_outline
                        : Icons.play_circle_outline,
                    size: 20,
                    color: p.accent,
                  ),
                ),
              ],
            ),
          ),
        GestureDetector(
          onTap: () => setState(() => _autoPlay = !_autoPlay),
          child: Container(
            padding: const EdgeInsets.all(GlassSpace.sm),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(GlassRadius.card),
            ),
            child: SmartQrView(
              key: ValueKey(_index),
              data: _frames[_index],
              size: 260,
            ),
          ),
        ),
        if (multi)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('对方逐张扫描即可,无需按顺序',
                style: GlassText.caption2(p)),
          ),
      ],
    );
  }
}

/// 相机错误态(权限被拒/设备不支持/启动失败):MobileScanner 的
/// errorBuilder 共用,避免黑屏无提示。quick_pair 扫码页亦用此组件。
class ScannerErrorView extends StatelessWidget {
  const ScannerErrorView({super.key, required this.error});
  final MobileScannerException error;

  @override
  Widget build(BuildContext context) {
    final (title, message) = switch (error.errorCode) {
      MobileScannerErrorCode.permissionDenied => (
          '相机权限未开启',
          '请在系统设置中允许 LittleLaw 使用相机后重试;'
              '也可以改用粘贴文本或导入文件完成配对。',
        ),
      MobileScannerErrorCode.unsupported => (
          '此设备不支持相机扫码',
          '请改用粘贴文本或导入文件完成配对。',
        ),
      _ => (
          '相机启动失败',
          '相机可能正被其他应用占用,请关闭后重试;'
              '也可以改用粘贴文本或导入文件完成配对。',
        ),
    };
    return EmptyState(
      icon: Icons.videocam_off_outlined,
      title: title,
      message: message,
      action: GlassButton(
        label: '返回',
        icon: Icons.arrow_back_rounded,
        kind: GlassButtonKind.secondary,
        height: 40,
        onPressed: () => Navigator.of(context).maybePop(),
      ),
    );
  }
}

/// 扫码页:支持单帧与分片序列自动重组。
class BlobScanPage extends StatefulWidget {
  const BlobScanPage({super.key});

  @override
  State<BlobScanPage> createState() => _BlobScanPageState();
}

class _BlobScanPageState extends State<BlobScanPage> {
  final _reassembler = QrReassembler();
  var _done = false;

  @override
  Widget build(BuildContext context) {
    final total = _reassembler.total;
    final received = _reassembler.received;
    return GlassScaffold(
      title: '扫描引导包',
      body: Stack(
        children: [
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(GlassRadius.card),
              child: MobileScanner(
                errorBuilder: (ctx, error) => ScannerErrorView(error: error),
                onDetect: (capture) {
                  if (_done) return;
                  for (final code in capture.barcodes) {
                    final raw = code.rawValue;
                    if (raw == null) continue;
                    if (QrChunker.isChunk(raw)) {
                      if (_reassembler.add(raw)) {
                        if (mounted) setState(() {});
                      }
                      if (_reassembler.complete) {
                        _done = true;
                        // 相机异步停止窗口:pop 前检查 mounted。
                        if (mounted) {
                          Navigator.of(context).pop(_reassembler.payload);
                        }
                        return;
                      }
                    } else if (raw.startsWith('LLB') ||
                        raw.startsWith('LLT')) {
                      _done = true;
                      if (mounted) Navigator.of(context).pop(raw);
                      return;
                    }
                  }
                },
              ),
            ),
          ),
          if (total > 0)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                minimum: const EdgeInsets.only(bottom: 24),
                child: Center(
                  child: GlassContainer(
                    radius: GlassRadius.pill,
                    blur: true,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 8),
                    child: Text(
                      '分片码进度 $received/$total,继续扫描',
                      style: TextStyle(
                          color: GlassPalette.of(context).textPrimary,
                          fontSize: 13),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
