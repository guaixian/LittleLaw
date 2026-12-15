import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'call.dart';
import 'globals.dart';
import 'theme/glass_tokens.dart';
import 'widgets/app_icon.dart';

/// 通话页:远程画面全屏 + 本地画中画 + 控制条;
/// 来电状态显示接听/拒绝;结束自动返回。
class CallPage extends StatefulWidget {
  const CallPage({super.key, required this.manager});

  final CallManager manager;

  @override
  State<CallPage> createState() => _CallPageState();
}

class _CallPageState extends State<CallPage> {
  StreamSubscription<CallStateChange>? _sub;
  CallState _state = CallState.outgoing;
  bool _muted = false;
  bool _speakerOn = true;
  var _seconds = 0;
  Timer? _durationTimer;

  /// 本页是否已主动 pop,防 ended 自动返回与返回键处理重复 pop。
  bool _popped = false;

  @override
  void initState() {
    super.initState();
    _state = widget.manager.state;
    _muted = widget.manager.muted;
    _speakerOn = widget.manager.speakerOn;
    _sub = widget.manager.stateChanges.listen((s) {
      if (!mounted) return;
      setState(() {
        _state = s.state;
        // 静音/扬声器以 manager 为事实来源同步:新通话重置后
        // UI 不残留上一通的图标状态。
        _muted = widget.manager.muted;
        _speakerOn = widget.manager.speakerOn;
      });
      if (s.state == CallState.active) {
        _durationTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted) setState(() => _seconds++);
        });
      }
      if (s.state == CallState.ended) {
        _durationTimer?.cancel();
        _durationTimer = null;
        _scheduleEndedPop(0);
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _durationTimer?.cancel();
    super.dispose();
  }

  /// 通话结束自动返回:只 pop 自己这一页。旧版无条件 pop 栈顶,
  /// 若结束时栈顶已是别的页面(来电页叠加、用户已打开其他页),
  /// 会误弹别人的页面。自己不在栈顶时有限重试几次:glare 时
  /// outgoing 页与 incoming 页可能叠两层,上层 pop 后下层也要
  /// 能自己退出;重试耗尽则停,等用户返回键处理,不无限轮询。
  void _scheduleEndedPop(int attempt) {
    Future.delayed(
        Duration(milliseconds: attempt == 0 ? 600 : 400), () {
      if (!mounted || _popped) return;
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) {
        if (attempt < 5) _scheduleEndedPop(attempt + 1);
        return;
      }
      final nav = Navigator.of(context);
      if (nav.canPop()) {
        _popped = true;
        nav.pop();
      }
    });
  }

  /// 返回键处理:选挂断,不做最小化——当前没有悬浮窗/后台通话
  /// 入口 UI,最小化会让通话无处可回、麦克风却还开着。挂断后
  /// ended 事件走 _scheduleEndedPop 自动返回;已结束时直接 pop 本页。
  void _onBackPressed() {
    final m = widget.manager;
    if (_state == CallState.ended || _state == CallState.idle) {
      if (!_popped && Navigator.of(context).canPop()) {
        _popped = true;
        Navigator.of(context).pop();
      }
      return;
    }
    if (_state == CallState.incoming) {
      unawaited(m.reject());
    } else {
      unawaited(m.hangUp());
    }
  }

  String get _stateText => switch (_state) {
        CallState.outgoing => '正在呼叫…',
        CallState.incoming => '来电',
        CallState.connecting => '连接中…',
        CallState.active => _formatDuration(_seconds),
        CallState.ended => '通话结束',
        CallState.idle => '通话结束',
      };

  String _formatDuration(int s) {
    final m = s ~/ 60;
    final sec = s % 60;
    if (m >= 60) {
      final h = m ~/ 60;
      return '$h:${(m % 60).toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.manager;
    final p = GlassPalette.of(context);
    final peer = m.peerId != null ? rtcManager?.engine.peerById(m.peerId!) : null;
    final title = peer?.deviceName ?? 'LittleLaw 通话';

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBackPressed();
      },
      child: Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // 远程画面(全屏)。
          Positioned.fill(
            child: RTCVideoView(
              m.remoteRenderer,
              objectFit:
                  RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
            ),
          ),
          // 本地画中画。
          if (m.isVideo)
            Positioned(
              right: 16,
              top: MediaQuery.of(context).padding.top + 70,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: 108,
                  height: 150,
                  child: RTCVideoView(
                    m.localRenderer,
                    mirror: true,
                    objectFit:
                        RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                  ),
                ),
              ),
            ),
          // 顶部信息(带渐变遮罩,亮画面下文字仍可读)。
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black54, Colors.transparent],
                ),
              ),
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: p.accent,
                            child: AppGlyph(
                              m.isVideo ? Icons.videocam : Icons.call,
                              color: p.onAccent,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(_stateText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.8),
                              fontSize: 13)),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // 底部控制(带渐变遮罩)。
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Colors.black54, Colors.transparent],
                ),
              ),
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: _controls(),
                ),
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _controls() {
    final m = widget.manager;
    final p = GlassPalette.of(context);
    if (_state == CallState.incoming) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _roundButton(
            icon: Icons.call_end_rounded,
            color: p.critical,
            onTap: m.reject,
          ),
          _roundButton(
            icon: Icons.call_rounded,
            color: p.good,
            onTap: m.accept,
          ),
        ],
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _roundButton(
          icon: _muted ? Icons.mic_off_rounded : Icons.mic_rounded,
          active: _muted,
          onTap: () {
            m.toggleMute();
            setState(() => _muted = m.muted);
          },
        ),
        if (m.isVideo)
          _roundButton(
            icon: Icons.cameraswitch_outlined,
            onTap: () => m.switchCamera(),
          ),
        _roundButton(
          icon: _speakerOn ? Icons.volume_up_rounded : Icons.volume_off_rounded,
          active: _speakerOn,
          onTap: () {
            m.toggleSpeaker();
            setState(() => _speakerOn = m.speakerOn);
          },
        ),
        _roundButton(
          icon: Icons.call_end_rounded,
          color: p.critical,
          onTap: m.hangUp,
        ),
      ],
    );
  }

  Widget _roundButton({
    required IconData icon,
    required VoidCallback onTap,
    Color? color,
    bool active = false,
  }) {
    final p = GlassPalette.of(context);
    // 未激活底色加深 + 细边框,保证亮视频画面上按钮仍可见。
    final bg = color ??
        (active
            ? p.accent
            : Colors.black.withValues(alpha: 0.45));
    return Material(
      color: bg,
      shape: CircleBorder(
        side: active || color != null
            ? BorderSide.none
            : BorderSide(color: Colors.white.withValues(alpha: 0.35)),
      ),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 60,
          height: 60,
          child: AppGlyph(icon, color: Colors.white, size: 24),
        ),
      ),
    );
  }
}
