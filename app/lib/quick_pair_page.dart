import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:nfc_manager/nfc_manager.dart';

import 'blob_widgets.dart';
import 'nfc_pair.dart';
import 'smart_qr.dart';
import 'theme/glass_tokens.dart';
import 'toast.dart';
import 'widgets/glass.dart';
import 'widgets/app_icon.dart';

/// 局域网快速配对页:碰一碰(NFC)或扫一扫(二维码),免 PIN。
///
/// 原理:配对载荷(设备地址 + 一次性 tap 令牌 + 证书指纹)经物理通道
/// 传递,物理在场即最强认证,故无需 PIN 核对。窗口 2 分钟,令牌一次性。
class QuickPairPage extends StatefulWidget {
  const QuickPairPage({super.key, required this.engine});
  final LittleLawEngine engine;

  @override
  State<QuickPairPage> createState() => _QuickPairPageState();
}

class _QuickPairPageState extends State<QuickPairPage> {
  String? _payload;
  int _remainSeconds = 0;
  Timer? _countdown;
  String _status = '';
  bool _busy = false;
  bool _nfcAvailable = false;

  /// 配对窗口是否已开启(令牌已生成)。dispose/到期/失败时据此关闭,
  /// 不留 2 分钟内仍有效的令牌而页面已离开、无人知晓。
  bool _windowOpen = false;

  /// NFC 读卡会话进行中:离开页面时主动停会话取消配对。
  bool _nfcReading = false;

  @override
  void initState() {
    super.initState();
    NfcPairManager.isAvailable().then((v) {
      if (mounted) setState(() => _nfcAvailable = v);
    });
  }

  @override
  void dispose() {
    // 离开页面即关闭配对窗口(撤销已展示的二维码/NFC 载荷)。
    _closePairWindow();
    if (_nfcReading) {
      _nfcReading = false;
      // 停 NFC 读卡会话;readAndPair 的 Future 随后超时/报错,
      // 其续体已判 mounted,不会再 setState。
      unawaited(NfcManager.instance.stopSession().catchError((_) {}));
    }
    super.dispose();
  }

  void _setStatus(String s) {
    if (mounted) setState(() => _status = s);
  }

  /// 关闭配对窗口:清 NFC 广播载荷并撤销令牌,已展示载荷立即失效。
  void _closePairWindow() {
    _countdown?.cancel();
    _countdown = null;
    if (!_windowOpen) return;
    _windowOpen = false;
    widget.engine.pairing.revokeTapToken();
    unawaited(NfcPairManager.disableTapToPair());
  }

  /// 展示我的配对码(二维码 + Android 同时开启 NFC 广播)。
  Future<void> _showMyCode() async {
    setState(() => _busy = true);
    // 先置位再 await:enableTapToPair 同步生成令牌后才挂起,
    // 期间离开页面 dispose 才能把窗口关掉。
    _windowOpen = true;
    try {
      final payload = await NfcPairManager.enableTapToPair(widget.engine);
      if (!mounted) {
        // 生成期间已离开:dispose 可能早于令牌生成,补关一次。
        _closePairWindow();
        return;
      }
      setState(() {
        _payload = payload;
        _remainSeconds = 120;
        _status = '配对窗口已开启(2 分钟)。对方扫码或用 NFC 碰本机即可配对';
      });
      _countdown?.cancel();
      _countdown = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) {
          t.cancel();
          return;
        }
        setState(() => _remainSeconds--);
        if (_remainSeconds <= 0) {
          _closePairWindow();
          setState(() {
            _payload = null;
            _status = '配对窗口已关闭';
          });
        }
      });
    } catch (e) {
      // 令牌已生成但载荷未展示成功(如 NFC 写失败):关窗,不留有效令牌。
      _closePairWindow();
      if (!mounted) return;
      setState(() => _payload = null);
      _setStatus('开启配对窗口失败: $e');
      showToast('开启配对窗口失败: $e', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 扫对方二维码配对。
  Future<void> _scanToPair() async {
    final result = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const _QrScanPage()));
    if (result == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final payload = LanOobPayload.decode(result);
      final r = await payload.useFirstReachable(
        (host, port) => widget.engine.pairing.pairViaTap(
          host,
          port,
          payload.tapToken,
          payload.fingerprint,
          expectedDeviceId: payload.deviceId,
        ),
      );
      if (!mounted) return;
      if (r.accepted) {
        // pairViaTap 已把本次实际可用地址写入 peer.lastHost/lastPort,
        // 立即建链,不再等下一次 UDP 宣告或 30s 会话复活扫描。
        final peer = widget.engine.peerById(r.peerInfo?.deviceId ?? '');
        if (peer != null) widget.engine.sync.ensureSession(peer);
      }
      _setStatus(
        r.accepted
            ? '已与 ${r.peerInfo?.deviceName ?? "对方"} 完成配对'
            : '配对失败: ${r.message}',
      );
      showToast(
        r.accepted
            ? '已与 ${r.peerInfo?.deviceName ?? "对方"} 完成配对'
            : '配对失败: ${r.message}',
        type: r.accepted ? ToastType.success : ToastType.error,
      );
    } catch (e) {
      if (!mounted) return;
      _setStatus('配对失败: $e');
      showToast('配对失败: $e', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// NFC 一碰配对(本机作读卡器,读取对方 HCE 广播)。
  Future<void> _nfcPair() async {
    setState(() {
      _busy = true;
      _status = '请将本机靠近对方手机背部…';
    });
    _nfcReading = true;
    try {
      final r = await NfcPairManager.readAndPair(widget.engine);
      if (!mounted) return;
      _setStatus(
        r.accepted
            ? '已与 ${r.peerInfo?.deviceName ?? "对方"} 完成配对'
            : '配对失败: ${r.message}',
      );
      showToast(
        r.accepted
            ? '已与 ${r.peerInfo?.deviceName ?? "对方"} 完成配对'
            : '配对失败: ${r.message}',
        type: r.accepted ? ToastType.success : ToastType.error,
      );
    } catch (e) {
      if (!mounted) return;
      _setStatus('配对失败: $e');
      showToast('配对失败: $e', type: ToastType.error);
    } finally {
      _nfcReading = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return GlassScaffold(
      title: '碰一碰 / 扫一扫配对',
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          GlassContainer(
            margin: const EdgeInsets.fromLTRB(
              GlassSpace.gutter,
              GlassSpace.sm,
              GlassSpace.gutter,
              GlassSpace.xs,
            ),
            padding: const EdgeInsets.all(GlassSpace.lg),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p.accentTint,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: AppGlyph(Icons.shield_outlined, color: p.accent, size: 21),
                ),
                const SizedBox(width: GlassSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('免 PIN 快速配对(同一局域网)', style: GlassText.headline(p)),
                      const SizedBox(height: 2),
                      Text(
                        '载荷经物理通道(二维码/NFC)传递并含一次性令牌,'
                        '配对窗口 2 分钟,令牌用后即焚。',
                        style: GlassText.caption(p),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              GlassSpace.gutter,
              GlassSpace.md,
              GlassSpace.gutter,
              0,
            ),
            child: Column(
              children: [
                GlassButton(
                  label: '展示我的配对码',
                  icon: Icons.qr_code_2_rounded,
                  expand: true,
                  loading: _busy,
                  onPressed: _busy ? null : _showMyCode,
                ),
                const SizedBox(height: GlassSpace.sm),
                GlassButton(
                  label: '扫对方码配对',
                  icon: Icons.qr_code_scanner_rounded,
                  kind: GlassButtonKind.secondary,
                  expand: true,
                  onPressed: _busy ? null : _scanToPair,
                ),
                if (_nfcAvailable) ...[
                  const SizedBox(height: GlassSpace.sm),
                  GlassButton(
                    label: 'NFC 一碰配对',
                    icon: Icons.nfc_rounded,
                    kind: GlassButtonKind.secondary,
                    expand: true,
                    onPressed: _busy ? null : _nfcPair,
                  ),
                ],
              ],
            ),
          ),
          if (_status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                GlassSpace.gutter,
                GlassSpace.lg,
                GlassSpace.gutter,
                0,
              ),
              child: Text(
                _status,
                textAlign: TextAlign.center,
                style: GlassText.body(p).copyWith(color: p.accent),
              ),
            ),
          if (_payload != null) ...[
            const SizedBox(height: GlassSpace.lg),
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: p.accentTint,
                  borderRadius: BorderRadius.circular(GlassRadius.pill),
                ),
                child: Text(
                  '剩余 ${_remainSeconds}s',
                  style: GlassText.caption(p).copyWith(color: p.accent),
                ),
              ),
            ),
            const SizedBox(height: GlassSpace.md),
            Center(
              child: Container(
                padding: const EdgeInsets.all(GlassSpace.md),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(GlassRadius.card),
                ),
                child: SmartQrView(data: _payload!, size: 260),
              ),
            ),
            const SizedBox(height: GlassSpace.sm),
            Center(
              child: Text(
                'Android 手机也可直接 NFC 触碰本机背部配对',
                style: GlassText.caption2(p),
              ),
            ),
          ],
          const SizedBox(height: GlassSpace.xxl),
        ],
      ),
    );
  }
}

class _QrScanPage extends StatelessWidget {
  const _QrScanPage();

  @override
  Widget build(BuildContext context) {
    var done = false;
    return GlassScaffold(
      title: '扫描对方配对码',
      body: ClipRRect(
        borderRadius: BorderRadius.circular(GlassRadius.card),
        child: MobileScanner(
          errorBuilder: (ctx, error) => ScannerErrorView(error: error),
          onDetect: (capture) {
            if (done) return;
            for (final code in capture.barcodes) {
              final raw = code.rawValue;
              if (raw != null && raw.startsWith('LLT1.')) {
                done = true;
                Navigator.of(context).pop(raw);
                return;
              }
            }
          },
        ),
      ),
    );
  }
}
