import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:littlelaw_core/littlelaw_core.dart';

import 'blob_widgets.dart';
import 'chat_page.dart';
import 'globals.dart';
import 'smart_qr.dart';
import 'theme/glass_tokens.dart';
import 'toast.dart';
import 'webrtc_link.dart';
import 'widgets/glass.dart';
import 'widgets/app_icon.dart';

/// 远程配对页(Tab 结构):
///
/// 【创建邀请】
///   - 同一局域网:超小 tap 配对码(单张稀疏码,对方一扫即连,不经 WebRTC);
///   - 跨互联网:完整 WebRTC 邀请包(分片码 / 复制 / 导出文件 / 分享)。
/// 【加入邀请】
///   - 扫一扫(支持分片码序列自动重组)/ 粘贴文本 / 导入 .llink 文件;
///   - 应答自动回传给邀请方(地址可达时),否则展示应答引导包手动回传。
class RemotePairPage extends StatefulWidget {
  const RemotePairPage({super.key, required this.rtc});
  final WebRtcLinkManager rtc;

  @override
  State<RemotePairPage> createState() => _RemotePairPageState();
}

class _RemotePairPageState extends State<RemotePairPage> {
  // ---- 创建邀请(跨网) ----
  String? _offerBlob;
  // ---- 局域网小码 ----
  String? _lanPayload;
  int _lanRemain = 0;
  Timer? _lanTimer;
  // ---- 加入邀请 ----
  String? _answerBlob;
  String _status = '';
  String? _lastError;
  final _pasteCtrl = TextEditingController();
  bool _busy = false;

  /// 局域网配对窗口是否已开启(tap 令牌已生成)。离开页面据此关窗,
  /// 不留 2 分钟内仍有效的令牌而无人知晓。WebRTC 邀请不在此列:
  /// 用户常离开本页去发送邀请包、再回来粘贴应答,关掉会断流程。
  bool _lanWindowOpen = false;

  @override
  void dispose() {
    _closeLanWindow();
    _pasteCtrl.dispose();
    super.dispose();
  }

  void _setStatus(String s) {
    if (mounted) setState(() => _status = s);
  }

  void _reportError(String prefix, Object e) {
    if (mounted) setState(() => _lastError = '$prefix: $e');
    showToast('$prefix,点下方查看详情', type: ToastType.error);
  }

  /// 关闭局域网配对窗口,撤销令牌使已展示小码立即失效。
  void _closeLanWindow() {
    _lanTimer?.cancel();
    _lanTimer = null;
    if (!_lanWindowOpen) return;
    _lanWindowOpen = false;
    widget.rtc.engine.pairing.revokeTapToken();
  }

  // ---------------------------------------------------------- 创建邀请

  /// 跨互联网完整邀请(WebRTC offer 引导包)。
  Future<void> _createInvite() async {
    setState(() {
      _busy = true;
      _offerBlob = null;
      _lastError = null;
      _status = '正在生成邀请(收集网络候选,约 3 秒)…';
    });
    try {
      final blob = await widget.rtc.createInvite();
      // 生成期间离开页面:邀请仍挂在 rtc 上,回来粘贴应答照样可用,
      // 这里只跳过 UI 更新,不 setState 已销毁的 State。
      if (!mounted) return;
      setState(() {
        _offerBlob = blob;
        _status = '邀请已生成:发送给对方,等待其加入';
      });
      showToast('邀请已生成', type: ToastType.success);
    } catch (e) {
      _setStatus('创建邀请失败');
      _reportError('创建邀请失败', e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 局域网超小配对码(tap 载荷,单张二维码)。
  Future<void> _createLanCode() async {
    setState(() => _busy = true);
    // 先置位再 await:enableTapPairing 同步生成令牌后才挂起,
    // 期间离开页面 dispose 才能把窗口关掉。
    _lanWindowOpen = true;
    try {
      final engine = widget.rtc.engine;
      final payload = await engine.enableTapPairing();
      if (!mounted) {
        // 生成期间已离开:dispose 可能早于令牌生成,补关一次。
        _closeLanWindow();
        return;
      }
      setState(() {
        _lanPayload = payload;
        _lanRemain = 120;
        _status = '局域网配对码已开启(2 分钟),对方扫这一张即可';
      });
      _lanTimer?.cancel();
      _lanTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) {
          t.cancel();
          return;
        }
        setState(() => _lanRemain--);
        if (_lanRemain <= 0) {
          _closeLanWindow();
          setState(() {
            _lanPayload = null;
            _status = '局域网配对窗口已关闭';
          });
        }
      });
    } catch (e) {
      // 令牌已生成但小码未展示成功:关窗,不留有效令牌。
      _closeLanWindow();
      if (mounted) setState(() => _lanPayload = null);
      _reportError('生成配对码失败', e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------------------------------------------------------- 加入邀请

  Future<void> _acceptAnswer(String text) async {
    setState(() {
      _busy = true;
      _lastError = null;
    });
    try {
      final peer = await widget.rtc.acceptAnswer(_stripNl(text));
      showToast('已与 ${peer.deviceName} 配对', type: ToastType.success);
      // 处理期间离开页面:配对已完成,但不再读已销毁的控制器、
      // 也不把用户从当前页面拽进聊天页。
      if (!mounted) return;
      _setStatus('已与 ${peer.deviceName} 配对,链路建立中(数秒)…');
      _pasteCtrl.clear();
      // 直接进入聊天页。
      _gotoChat(peer.deviceId);
    } catch (e) {
      // 应答已被对方自动回传处理过(令牌已消费)属正常,不是错误。
      if ('$e'.contains('没有进行中的邀请')) {
        _setStatus('该应答已自动处理,等待链路建立…');
        showToast('该应答已自动处理,等待链路建立', type: ToastType.info);
      } else {
        _setStatus('应答无效');
        _reportError('应答无效', e);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _joinInvite(String text) async {
    setState(() {
      _busy = true;
      _lastError = null;
    });
    try {
      final answer = await widget.rtc.joinInvite(_stripNl(text));
      if (!mounted) return;
      _pasteCtrl.clear();
      if (answer.isEmpty) {
        _setStatus('已配对!应答已自动回传给邀请方,链路建立中…');
        showToast('应答已自动回传,等待链路建立', type: ToastType.success);
        // 直接进入聊天页。
        final peerId = widget.rtc.lastPairedPeer?.deviceId;
        if (peerId != null) _gotoChat(peerId);
      } else {
        setState(() {
          _answerBlob = answer;
          _status = '对方网络不可达,请把应答引导包回传给邀请方';
        });
        showToast('请把应答回传给邀请方', type: ToastType.success);
      }
    } catch (e) {
      _setStatus('邀请无效');
      _reportError('邀请无效', e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan() async {
    final result = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const BlobScanPage()));
    if (result == null || !mounted) return;
    _routeIncoming(result);
  }

  /// 导入 .llink 引导包文件。
  Future<void> _importFile() async {
    try {
      final files = await FilePicker.pickFiles();
      if (files.isEmpty || !mounted) return;
      final text = utf8.decode(await files.single.readAsBytes());
      if (!mounted) return;
      if (text.isEmpty) {
        showToast('文件内容为空', type: ToastType.error);
        return;
      }
      _routeIncoming(text);
    } catch (e) {
      _reportError('导入文件无效', e);
    }
  }

  /// 输入净化:只剥换行类空白(base45 载荷可含空格,不能 trim)。
  static String _stripNl(String s) => s.replaceAll(RegExp(r'[\r\n\t]'), '');

  /// 跳回主页并进入与指定设备的聊天页。
  void _gotoChat(String peerId) {
    final engine = widget.rtc.engine;
    final peer = engine.peerById(peerId);
    if (peer == null) return;
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    nav.popUntil((route) => route.isFirst);
    nav.push(
      MaterialPageRoute(
        builder: (_) => ChatPage(peer: peer, engine: engine),
      ),
    );
  }

  /// 局域网扫码:先并行剔除不可达地址,再执行原有 TLS/tap 配对。
  Future<void> _pairViaLan(String text) async {
    setState(() {
      _busy = true;
      _lastError = null;
      _status = '正在连接对方设备…';
    });
    try {
      final engine = widget.rtc.engine;
      final payload = LanOobPayload.decode(text);
      final r = await payload.useFirstReachable(
        (host, port) => engine.pairing.pairViaTap(
          host,
          port,
          payload.tapToken,
          payload.fingerprint,
          expectedDeviceId: payload.deviceId,
        ),
      );
      if (!mounted) return;
      if (r.accepted) {
        final peer = engine.peerById(r.peerInfo?.deviceId ?? '');
        // 使用刚刚配对成功的真实地址立即建链,不等待 UDP/30s revive。
        if (peer != null) engine.sync.ensureSession(peer);
        _pasteCtrl.clear();
      }
      _setStatus(
        r.accepted
            ? '已与 ${r.peerInfo?.deviceName ?? "对方"} 完成配对,链路建立中…'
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
      _setStatus('局域网配对失败');
      _reportError('局域网配对失败', e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 输入内容自动路由:局域网 tap 载荷 / offer / answer。
  void _routeIncoming(String text) {
    try {
      if (text.startsWith('LLT1.')) {
        // 局域网 tap 配对码:直接完成免 PIN 配对。
        unawaited(_pairViaLan(text));
        return;
      }
      final blob = OobBlob.decode(text);
      if (blob.isOffer) {
        _joinInvite(text);
      } else {
        _acceptAnswer(text);
      }
    } catch (e) {
      _reportError('内容无效', e);
    }
  }

  // ---------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      title: '远程连接',
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              GlassSpace.gutter,
              GlassSpace.sm,
              GlassSpace.gutter,
              GlassSpace.sm,
            ),
            child: Center(
              child: GlassSegmentedControl<int>(
                values: const [0, 1],
                labelOf: (v) => v == 0 ? '创建邀请' : '加入邀请',
                selected: _tab,
                onChanged: (v) => setState(() => _tab = v),
              ),
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _tab,
              children: [_createTab(), _joinTab()],
            ),
          ),
        ],
      ),
    );
  }

  int _tab = 0;

  // ------------------------------------------------------------ 创建页

  Widget _createTab() {
    final p = GlassPalette.of(context);
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        // 卡 1:同一局域网(小码,一扫即连)
        GlassCard(
          margin: const EdgeInsets.fromLTRB(
            GlassSpace.gutter,
            GlassSpace.xs,
            GlassSpace.gutter,
            GlassSpace.xs,
          ),
          padding: const EdgeInsets.all(GlassSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  AppGlyph(Icons.wifi_outlined, color: p.accent, size: 20),
                  const SizedBox(width: GlassSpace.sm),
                  Text('同一局域网', style: GlassText.headline(p)),
                ],
              ),
              const SizedBox(height: GlassSpace.xs),
              Text(
                '设备都在身边/同一网络:出示这张小码,对方一扫即完成配对,无需回传。',
                style: GlassText.caption(p),
              ),
              const SizedBox(height: GlassSpace.md),
              GlassButton(
                label: '生成局域网配对码',
                icon: Icons.qr_code_2_rounded,
                kind: GlassButtonKind.secondary,
                expand: true,
                onPressed: _busy ? null : _createLanCode,
              ),
              if (_lanPayload != null) ...[
                const SizedBox(height: GlassSpace.md),
                Center(
                  child: Text(
                    '剩余 ${_lanRemain}s',
                    style: GlassText.caption(p).copyWith(color: p.accent),
                  ),
                ),
                const SizedBox(height: GlassSpace.sm),
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(GlassSpace.sm),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(GlassRadius.card),
                    ),
                    child: SmartQrView(data: _lanPayload!, size: 240),
                  ),
                ),
              ],
            ],
          ),
        ),
        // 卡 2:跨互联网(完整邀请包)
        GlassCard(
          margin: const EdgeInsets.fromLTRB(
            GlassSpace.gutter,
            GlassSpace.xs,
            GlassSpace.gutter,
            GlassSpace.xs,
          ),
          padding: const EdgeInsets.all(GlassSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  AppGlyph(
                    Icons.travel_explore_outlined,
                    color: p.accent,
                    size: 20,
                  ),
                  const SizedBox(width: GlassSpace.sm),
                  Text('跨互联网(WebRTC)', style: GlassText.headline(p)),
                ],
              ),
              const SizedBox(height: GlassSpace.xs),
              Text(
                '双方不在同一网络:生成完整邀请包,经聊天工具/文件/分片码传递。',
                style: GlassText.caption(p),
              ),
              const SizedBox(height: GlassSpace.md),
              GlassButton(
                label: '创建远程邀请',
                icon: Icons.send_outlined,
                expand: true,
                loading: _busy,
                onPressed: _busy ? null : _createInvite,
              ),
            ],
          ),
        ),
        if (_status.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              GlassSpace.gutter,
              GlassSpace.sm,
              GlassSpace.gutter,
              0,
            ),
            child: Text(
              _status,
              style: GlassText.body(p).copyWith(color: p.accent),
            ),
          ),
        if (_lastError != null) _errorBox(),
        if (_offerBlob != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              GlassSpace.gutter,
              GlassSpace.md,
              GlassSpace.gutter,
              0,
            ),
            child: BlobDisplay(title: '我的邀请(发给对方)', blob: _offerBlob!),
          ),
        const SizedBox(height: GlassSpace.xxl),
      ],
    );
  }

  // ------------------------------------------------------------ 加入页

  Widget _joinTab() {
    final p = GlassPalette.of(context);
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            GlassSpace.gutter,
            GlassSpace.xs,
            GlassSpace.gutter,
            0,
          ),
          child: Row(
            children: [
              Expanded(
                child: GlassButton(
                  label: '扫一扫',
                  icon: Icons.qr_code_scanner_rounded,
                  onPressed: _busy ? null : _scan,
                ),
              ),
              const SizedBox(width: GlassSpace.md),
              Expanded(
                child: GlassButton(
                  label: '导入文件',
                  icon: Icons.file_open_outlined,
                  kind: GlassButtonKind.secondary,
                  onPressed: _busy ? null : _importFile,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: GlassSpace.md),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: GlassSpace.gutter),
          child: GlassTextField(
            controller: _pasteCtrl,
            hint: '或粘贴引导包文本(LLB2. / LLT1. 开头)',
            minLines: 3,
            maxLines: 5,
            suffix: GlassIconButton(
              tooltip: '从剪贴板读取',
              icon: Icons.content_paste_rounded,
              size: 36,
              iconSize: 18,
              onPressed: () async {
                final data = await Clipboard.getData('text/plain');
                if (!mounted) return;
                if (data?.text != null) _pasteCtrl.text = data!.text!;
              },
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            GlassSpace.gutter,
            GlassSpace.md,
            GlassSpace.gutter,
            0,
          ),
          child: GlassButton(
            label: '确认加入',
            icon: Icons.login_rounded,
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : () => _routeIncoming(_pasteCtrl.text),
          ),
        ),
        if (_status.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              GlassSpace.gutter,
              GlassSpace.sm,
              GlassSpace.gutter,
              0,
            ),
            child: Text(
              _status,
              style: GlassText.body(p).copyWith(color: p.accent),
            ),
          ),
        if (_lastError != null) _errorBox(),
        if (_answerBlob != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              GlassSpace.gutter,
              GlassSpace.md,
              GlassSpace.gutter,
              0,
            ),
            child: BlobDisplay(title: '我的应答(回传给邀请方)', blob: _answerBlob!),
          ),
        const SizedBox(height: GlassSpace.xxl),
      ],
    );
  }

  Widget _errorBox() {
    final p = GlassPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        GlassSpace.gutter,
        GlassSpace.sm,
        GlassSpace.gutter,
        0,
      ),
      child: GlassContainer(
        tint: p.critical.withValues(alpha: 0.08),
        padding: const EdgeInsets.all(GlassSpace.md),
        shadow: false,
        child: SelectableText(
          _lastError!,
          style: GlassText.caption(p).copyWith(color: p.critical),
        ),
      ),
    );
  }
}
