import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:uuid/uuid.dart';

import 'webrtc_link.dart';

enum CallState { idle, outgoing, incoming, connecting, active, ended }

class CallStateChange {
  CallStateChange(this.state, {this.peerId, this.video = false, this.error});
  final CallState state;
  final String? peerId;
  final bool video;
  final String? error;
}

/// 音视频通话管理:信令走已认证信封通道(LAN gRPC / WebRTC 链路通用),
/// 媒体走独立 WebRTC PeerConnection(DTLS-SRTP 端到端加密)。
class CallManager {
  CallManager({required this.engine, List<String>? iceServers})
      : iceServers = iceServers ?? WebRtcLinkManager.defaultIceServers;

  final LittleLawEngine engine;
  List<String> iceServers;

  /// TURN 凭据(设置页配置):CGNAT 下通话必须靠中继兜底,
  /// 旧版只把凭据给了 WebRTC 链路,通话侧永远拿不到 → 打洞失败即断。
  String? _turnUsername;
  String? _turnCredential;

  void configureTurn({String? username, String? credential}) {
    _turnUsername = username;
    _turnCredential = credential;
  }

  final _stateChanges = StreamController<CallStateChange>.broadcast();
  Stream<CallStateChange> get stateChanges => _stateChanges.stream;

  final localRenderer = RTCVideoRenderer();
  final remoteRenderer = RTCVideoRenderer();

  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  StreamSubscription<EngineEvent>? _eventSub;

  String? _callId;
  String? _peerId;
  bool _video = false;

  /// 每通新通话的控制默认值。teardown 与新通话开始时都重置到这里并
  /// 实际应用(轨道 enabled / 音频路由),避免上一通的静音/听筒状态
  /// 残留到下一通、且 UI 显示与实际不一致(隐私问题:以为静音其实没静)。
  static const bool _defaultSpeakerOn = true;
  bool _muted = false;
  bool _speakerOn = _defaultSpeakerOn;
  CallOffer? _pendingOffer;
  Timer? _ringTimeout;
  Timer? _connectTimeout;

  /// ICE/DTLS 是否真正连通(onConnectionState=connected)。
  /// onTrack 在 SRD 时就会触发、把状态推到 active,但那不等于
  /// ICE 连通:connecting 超时只认这个标志,connected 后才取消。
  bool _iceConnected = false;

  /// 通话代次:新通话开始、glare 放弃 outgoing、teardown 时递增。
  /// startCall/accept 的每个 await 后都复查代次+callId+状态:期间已
  /// 挂断或被 glare 切换取代的旧尝试只清理自己新建的 pc/轨道,
  /// 绝不发 offer/answer,也绝不 teardown 掉接替它的新通话。
  int _gen = 0;

  /// 被叫响铃期间先到的 ICE 候选缓冲(主叫 host 候选几秒内收完,
  /// 晚接电话≈全部到达;旧版 _pc == null 直接丢弃,对称 NAT 下
  /// 打洞必败)。SRD 完成后统一 flush。
  final _earlyCandidates = <RTCIceCandidate>[];

  /// 已处理过的 answer(防重复投递触发 "wrong state" 异常)。
  final _answeredCallIds = <String>{};

  CallState _state = CallState.idle;
  CallState get state => _state;
  String? get peerId => _peerId;
  bool get isVideo => _video;
  bool get muted => _muted;
  bool get speakerOn => _speakerOn;

  Map<String, dynamic> _rtcConfig() => {
        'iceServers': [
          for (final s in iceServers)
            s.startsWith('turn')
                ? {
                    'urls': s,
                    'username': _turnUsername,
                    'credential': _turnCredential,
                  }
                : {'urls': s},
        ],
        'sdpSemantics': 'unified-plan',
      };

  bool _isCurrent(int gen, String callId, CallState state) =>
      gen == _gen && callId == _callId && _state == state;

  // ------------------------------------------------------------ 生命周期

  void start() {
    _eventSub?.cancel();
    _eventSub = engine.events.listen(_onEngineEvent);
    unawaited(localRenderer.initialize());
    unawaited(remoteRenderer.initialize());
  }

  Future<void> dispose() async {
    await _eventSub?.cancel();
    await _teardown('dispose');
    await localRenderer.dispose();
    await remoteRenderer.dispose();
    await _stateChanges.close();
  }

  // ------------------------------------------------------------ 发起

  Future<bool> startCall(String peerId, {required bool video, bool screen = false}) async {
    if (_state != CallState.idle) return false;
    // 没有任何活链路(局域网 gRPC / WebRTC 均未建立)时,callOffer 会被
    // _pushLive 直接丢弃、不进离线邮箱:主叫会白等 45 秒超时。这里提前
    // 失败并让 UI 明确提示。
    if (!engine.isOnline(peerId)) return false;
    final gen = ++_gen;
    final callId = const Uuid().v4();
    _peerId = peerId;
    _video = video;
    _callId = callId;
    _pendingOffer = null;
    _earlyCandidates.clear();
    _iceConnected = false;
    _resetControls();
    // 同步先占状态:openUserMedia 有秒级 await,双击发起会创建两个 PC
    // (第一个 PC 与摄像头/麦克风轨道永不释放),失败时 teardown 复位。
    _setState(CallState.outgoing);
    RTCPeerConnection? pc;
    MediaStream? stream;
    try {
      stream = await _openUserMedia(video, gen, callId, screen: screen);
      // 竞态:打开摄像头期间用户已挂断/对方已取消/glare 已切换 →
      // 只清理自己新建的资源,不继续建 PC、发 offer,不误杀新通话。
      if (stream == null ||
          !_isCurrent(gen, callId, CallState.outgoing)) {
        await _cleanupAttempt(pc: pc, stream: stream);
        return false;
      }
      pc = await _createPc(
          stream: stream, gen: gen, callId: callId, peerId: peerId);
      if (pc == null || !_isCurrent(gen, callId, CallState.outgoing)) {
        await _cleanupAttempt(pc: pc, stream: stream);
        return false;
      }
      final offer = await pc.createOffer();
      if (!_isCurrent(gen, callId, CallState.outgoing)) {
        await _cleanupAttempt(pc: pc, stream: stream);
        return false;
      }
      await pc.setLocalDescription(offer);
      if (!_isCurrent(gen, callId, CallState.outgoing)) {
        await _cleanupAttempt(pc: pc, stream: stream);
        return false;
      }
      engine.sync.sendEnvelope(peerId, Envelope(
        id: const Uuid().v4(),
        callOffer: CallOffer(callId: callId, sdp: offer.sdp!, video: video),
      ));
      _armRingTimeout(gen, callId);
    } catch (e) {
      // 异常可能源于 glare/teardown 关掉了本尝试的 pc:此时已不是
      // 当前通话,只清理自己,不要 teardown 接替者。
      if (_isCurrent(gen, callId, CallState.outgoing)) {
        await _teardown('startCall failed: $e');
      } else {
        await _cleanupAttempt(pc: pc, stream: stream);
      }
    }
    return _isCurrent(gen, callId, CallState.outgoing);
  }

  // ------------------------------------------------------------ 接听/拒绝

  Future<void> accept() async {
    final offer = _pendingOffer;
    final callId = _callId;
    final peerId = _peerId;
    if (_state != CallState.incoming ||
        offer == null ||
        callId == null ||
        peerId == null) {
      return;
    }
    final gen = _gen;
    // SRD 时 onTrack 就可能把状态推到 active(远端轨道已协商),
    // 那不是竞态失效:connecting/active 都算本尝试仍存活。
    bool alive() =>
        gen == _gen &&
        callId == _callId &&
        (_state == CallState.connecting || _state == CallState.active);
    _pendingOffer = null;
    _ringTimeout?.cancel();
    // 同步先占状态(重入保护,同 startCall)。
    _setState(CallState.connecting);
    _armConnectTimeout(gen, callId);
    RTCPeerConnection? pc;
    MediaStream? stream;
    try {
      stream = await _openUserMedia(_video, gen, callId);
      if (stream == null ||
          !alive()) {
        await _cleanupAttempt(pc: pc, stream: stream);
        return;
      }
      pc = await _createPc(
          stream: stream, gen: gen, callId: callId, peerId: peerId);
      if (pc == null || !alive()) {
        await _cleanupAttempt(pc: pc, stream: stream);
        return;
      }
      await pc.setRemoteDescription(RTCSessionDescription(offer.sdp, 'offer'));
      if (!alive()) {
        await _cleanupAttempt(pc: pc, stream: stream);
        return;
      }
      await _flushEarlyCandidates(pc, callId);
      if (!alive()) {
        await _cleanupAttempt(pc: pc, stream: stream);
        return;
      }
      final answer = await pc.createAnswer();
      if (!alive()) {
        await _cleanupAttempt(pc: pc, stream: stream);
        return;
      }
      await pc.setLocalDescription(answer);
      // 最后一个 await 后再复查:期间已挂断则不发 answer,
      // 否则主叫会以为接通、对着已关闭的 pc 等 connecting 超时。
      if (!alive()) {
        await _cleanupAttempt(pc: pc, stream: stream);
        return;
      }
      engine.sync.sendEnvelope(peerId, Envelope(
        id: const Uuid().v4(),
        callAnswer:
            CallAnswer(callId: callId, sdp: answer.sdp!, accepted: true),
      ));
    } catch (e) {
      if (alive()) {
        await _teardown('accept failed: $e');
      } else {
        await _cleanupAttempt(pc: pc, stream: stream);
      }
    }
  }

  Future<void> reject() => _sendEnd('reject');

  Future<void> hangUp() => _sendEnd('hangup');

  Future<void> _sendEnd(String reason) async {
    if (_state == CallState.idle) return;
    final callId = _callId;
    final peerId = _peerId;
    if (callId != null && peerId != null) {
      engine.sync.sendEnvelope(peerId, Envelope(
        id: const Uuid().v4(),
        callEnd: CallEnd(callId: callId, reason: reason),
      ));
    }
    await _teardown(reason);
  }

  // ------------------------------------------------------------ 控制

  void toggleMute() {
    if (_state == CallState.idle || _state == CallState.ended) return;
    _muted = !_muted;
    // 轨道可能还没打开(outgoing/incoming 阶段):先记状态,
    // _openUserMedia 打开时按 _muted 应用,保证显示与实际一致。
    final stream = _localStream;
    if (stream != null) {
      for (final track in stream.getAudioTracks()) {
        track.enabled = !_muted;
      }
    }
    _stateChanges.add(CallStateChange(_state, peerId: _peerId, video: _video));
  }

  Future<void> switchCamera() async {
    final stream = _localStream;
    if (stream == null) return;
    try {
      for (final track in stream.getVideoTracks()) {
        await Helper.switchCamera(track);
      }
    } catch (_) {
      // 通话已结束/轨道已释放时切换失败不抛未处理异常。
    }
  }

  Future<void> toggleSpeaker() async {
    if (_state == CallState.idle || _state == CallState.ended) return;
    _speakerOn = !_speakerOn;
    final applied = _speakerOn;
    await _applySpeaker();
    // await 期间 teardown 已把状态重置为默认并应用:若实际路由被
    // 本次迟到的应用改掉,按当前 _speakerOn 重新应用对齐。
    if (_speakerOn != applied) await _applySpeaker();
    _stateChanges.add(CallStateChange(_state, peerId: _peerId, video: _video));
  }

  Future<void> _applySpeaker() async {
    try {
      await Helper.setSpeakerphoneOn(_speakerOn);
    } catch (_) {
      // 桌面端/无音频路由时忽略,状态字段仍是 UI 的事实来源。
    }
  }

  /// 重置静音/扬声器到默认并实际应用到现有轨道与音频路由。
  void _resetControls({bool applySpeaker = true}) {
    _muted = false;
    _speakerOn = _defaultSpeakerOn;
    final stream = _localStream;
    if (stream != null) {
      for (final track in stream.getAudioTracks()) {
        track.enabled = true;
      }
    }
    if (applySpeaker) unawaited(_applySpeaker());
  }

  // ------------------------------------------------------------ 信令事件

  void _onEngineEvent(EngineEvent e) {
    switch (e) {
      case CallOfferReceived(:final peerId, :final offer):
        _onOffer(peerId, offer);
      case CallAnswerReceived(:final peerId, :final answer):
        unawaited(_onAnswer(peerId, answer));
      case CallCandidateReceived(:final peerId, :final candidate):
        unawaited(_onCandidate(peerId, candidate));
      case CallEndReceived(:final peerId, :final end):
        if (peerId == _peerId && end.callId == _callId) {
          unawaited(_teardown(end.reason));
        }
      default:
        break; // 非通话事件
    }
  }

  void _onOffer(String peerId, CallOffer offer) {
    // 重复投递:同一 callId 的 offer 已在处理(incoming/connecting/
    // active)时直接忽略。旧版一律回 busy,而 busy 的 callId 与主叫
    // 当前通话相同,会反杀正在响铃/已接通的主叫。
    if (_state != CallState.idle &&
        peerId == _peerId &&
        offer.callId == _callId) {
      return;
    }
    if (_state == CallState.outgoing && peerId == _peerId) {
      // glare:双方同时拨打对方。按 deviceId 字典序消解,与
      // webrtc_link rendezvous 一致:小的一方是 offerer(保持主叫),
      // 大的一方放弃自己的 outgoing、转 incoming 接对方的 offer。
      // 两边用同一规则必然一留一退,不再双双回 busy 死锁等 45s。
      if (engine.identity.deviceId.compareTo(peerId) < 0) {
        // 我小:保持主叫,静默忽略对方 offer(不回 busy:对方大的一方
        // 收到我的 offer 后会自行放弃;busy 若抢先到达反而会把对方
        // 整个通话 teardown 掉、通话页闪退再重弹)。
        return;
      }
      // 我大:放弃自己的 outgoing(通知对方该 callId 已作废;对方
      // 按 callId 校验会忽略它,不影响它自己的主叫),转 incoming。
      final abandonedCallId = _callId;
      _abandonOutgoing();
      if (abandonedCallId != null) {
        engine.sync.sendEnvelope(peerId, Envelope(
          id: const Uuid().v4(),
          callEnd: CallEnd(callId: abandonedCallId, reason: 'glare'),
        ));
      }
      _adoptIncoming(peerId, offer);
      return;
    }
    if (_state != CallState.idle) {
      // 忙线(与第三方通话中,或同一对方的另一通新呼叫)。
      engine.sync.sendEnvelope(peerId, Envelope(
        id: const Uuid().v4(),
        callEnd: CallEnd(callId: offer.callId, reason: 'busy'),
      ));
      return;
    }
    _adoptIncoming(peerId, offer);
  }

  void _adoptIncoming(String peerId, CallOffer offer) {
    ++_gen;
    _peerId = peerId;
    _callId = offer.callId;
    _video = offer.video;
    _pendingOffer = offer;
    _earlyCandidates.clear();
    _iceConnected = false;
    _resetControls();
    _setState(CallState.incoming);
    _armRingTimeout(_gen, offer.callId);
  }

  /// glare 时放弃自己的 outgoing:递增代次使在途 startCall 的 await
  /// 全部失效,摘下并关闭旧 pc/轨道(先摘字段,旧回调按 identical
  /// 校验全部变过期),但不发 ended——通话页要原地转到来电界面。
  void _abandonOutgoing() {
    ++_gen;
    _ringTimeout?.cancel();
    _connectTimeout?.cancel();
    _pendingOffer = null;
    _earlyCandidates.clear();
    _iceConnected = false;
    final pc = _pc;
    _pc = null;
    final stream = _localStream;
    _localStream = null;
    localRenderer.srcObject = null;
    remoteRenderer.srcObject = null;
    if (pc != null) unawaited(_closeQuietly(pc));
    if (stream != null) unawaited(_disposeQuietly(stream));
  }

  Future<void> _onAnswer(String peerId, CallAnswer answer) async {
    if (peerId != _peerId || answer.callId != _callId || _pc == null) return;
    if (_state != CallState.outgoing) return;
    // 重复投递防护:同一 callId 的 answer 只处理一次(重复 SRD 抛
    // "wrong state" 未处理 zone 异常,状态机卡 connecting 等超时)。
    if (!_answeredCallIds.add(answer.callId)) return;
    final pc = _pc!;
    final gen = _gen;
    _ringTimeout?.cancel();
    if (!answer.accepted) {
      await _teardown('reject');
      return;
    }
    _setState(CallState.connecting);
    _armConnectTimeout(gen, answer.callId);
    try {
      await pc
          .setRemoteDescription(RTCSessionDescription(answer.sdp, 'answer'));
      // await 期间已挂断/已换通话:旧 answer 不得再动新状态。
      if (!identical(_pc, pc) ||
          _callId != answer.callId ||
          (_state != CallState.connecting &&
              _state != CallState.active)) {
        return;
      }
      await _flushEarlyCandidates(pc, answer.callId);
    } catch (e) {
      // 只 teardown 自己这通:迟到的异常不能误杀接替的新通话。
      if (identical(_pc, pc) && _callId == answer.callId) {
        await _teardown('bad answer: $e');
      }
    }
  }

  Future<void> _onCandidate(String peerId, CallCandidate candidate) async {
    if (peerId != _peerId || candidate.callId != _callId) {
      return;
    }
    final c = RTCIceCandidate(
        candidate.candidate, candidate.sdpMid, candidate.sdpMlineIndex);
    final pc = _pc;
    // 响铃期间 PC 未建:缓冲等 SRD 后补(SRD 前直接 addCandidate 会抛错)。
    if (pc == null) {
      if (_earlyCandidates.length < 64) _earlyCandidates.add(c);
      return;
    }
    try {
      await pc.addCandidate(c);
    } catch (_) {
      // SRD 恰好还在进行等时序错位:缓冲等 flush;但通话已换代时
      // 丢弃,旧候选不能混进新通话的缓冲。
      if (identical(_pc, pc) &&
          _callId == candidate.callId &&
          _earlyCandidates.length < 64) {
        _earlyCandidates.add(c);
      }
    }
  }

  Future<void> _flushEarlyCandidates(
      RTCPeerConnection pc, String callId) async {
    final pending = List.of(_earlyCandidates);
    _earlyCandidates.clear();
    for (final c in pending) {
      if (!identical(_pc, pc) || _callId != callId) return;
      try {
        await pc.addCandidate(c);
      } catch (_) {}
    }
  }

  // ------------------------------------------------------------ 内部

  /// 打开本地媒体;返回 null 表示打开期间通话已被挂断/glare 取代,
  /// 轨道已就地释放,调用方不要再用。
  Future<MediaStream?> _openUserMedia(bool video, int gen, String callId,
      {bool screen = false}) async {
    // 屏幕共享:桌面端 getDisplayMedia 采集屏幕(系统选源弹窗),
    // 失败回退摄像头。移动端平台不支持时同样回退。
    MediaStream stream;
    if (screen) {
      try {
        stream = await navigator.mediaDevices.getDisplayMedia({
          'audio': false,
          'video': true,
        });
        final mic = await navigator.mediaDevices
            .getUserMedia({'audio': true, 'video': false});
        for (final track in mic.getAudioTracks()) {
          await stream.addTrack(track);
        }
      } catch (_) {
        stream = await navigator.mediaDevices.getUserMedia({
          'audio': true,
          'video': {'facingMode': 'user', 'width': 640, 'height': 480},
        });
      }
    } else {
      stream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': video
            ? {'facingMode': 'user', 'width': 640, 'height': 480}
            : false,
      });
    }
    if (gen != _gen || callId != _callId) {
      await _disposeQuietly(stream);
      return null;
    }
    // 按当前静音状态应用到新轨道(UI 显示与实际一致)。
    for (final track in stream.getAudioTracks()) {
      track.enabled = !_muted;
    }
    _localStream = stream;
    localRenderer.srcObject = stream;
    return stream;
  }

  /// 建 pc 并挂回调;返回 null 表示建的过程中通话已被取代(pc 已关)。
  /// 回调闭包捕获 pc 实例与 callId/peerId 并校验 identical(_pc, pc):
  /// 旧 pc 的迟到回调(ICE/track/连接状态)不能给新通话发候选、
  /// 把新通话标 active 或 teardown 掉新通话,也不再强解包空字段。
  Future<RTCPeerConnection?> _createPc({
    required MediaStream stream,
    required int gen,
    required String callId,
    required String peerId,
  }) async {
    final pc = await createPeerConnection(_rtcConfig());
    if (gen != _gen || callId != _callId) {
      await _closeQuietly(pc);
      return null;
    }
    _pc = pc;
    pc.onIceCandidate = (c) {
      if (!identical(_pc, pc) || _callId != callId) return;
      if (c.candidate == null || c.candidate!.isEmpty) return;
      engine.sync.sendEnvelope(peerId, Envelope(
        id: const Uuid().v4(),
        callCandidate: CallCandidate(
          callId: callId,
          candidate: c.candidate!,
          sdpMid: c.sdpMid ?? '',
          sdpMlineIndex: c.sdpMLineIndex ?? 0,
        ),
      ));
    };
    pc.onTrack = (event) {
      if (!identical(_pc, pc) || _callId != callId) return;
      if (event.streams.isNotEmpty) {
        remoteRenderer.srcObject = event.streams.first;
        _markActive();
      }
    };
    pc.onConnectionState = (state) {
      if (!identical(_pc, pc) || _callId != callId) return;
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _iceConnected = true;
        _connectTimeout?.cancel();
        _markActive();
      } else if (state ==
              RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        unawaited(_teardown('connection $state'));
      }
    };
    for (final track in stream.getTracks()) {
      await pc.addTrack(track, stream);
    }
    return pc;
  }

  void _markActive() {
    _ringTimeout?.cancel();
    // 不在这里取消 connecting 超时:onTrack 触发的 active 不等于
    // ICE 连通,超时由 onConnectionState=connected 取消。
    if (_state == CallState.connecting ||
        _state == CallState.outgoing ||
        _state == CallState.incoming) {
      _setState(CallState.active);
    }
  }

  void _armRingTimeout(int gen, String callId) {
    _ringTimeout?.cancel();
    _ringTimeout = Timer(const Duration(seconds: 45), () {
      if (gen == _gen &&
          callId == _callId &&
          (_state == CallState.outgoing || _state == CallState.incoming)) {
        unawaited(_sendEnd('timeout'));
      }
    });
  }

  /// connecting 超时:接听(accept 进入 connecting)/收到 answer 后
  /// 30s 内 ICE 仍未连通则 teardown 并报失败(ended 事件带
  /// 'connect-timeout'),同时通知对方结束;connected 后由
  /// _markActive 取消。旧版无此超时,ICE 不通会永久卡 connecting。
  void _armConnectTimeout(int gen, String callId) {
    _connectTimeout?.cancel();
    _connectTimeout = Timer(const Duration(seconds: 30), () {
      if (gen == _gen &&
          callId == _callId &&
          !_iceConnected &&
          (_state == CallState.connecting ||
              _state == CallState.active)) {
        unawaited(_sendEnd('connect-timeout'));
      }
    });
  }

  void _setState(CallState s) {
    _state = s;
    _stateChanges
        .add(CallStateChange(s, peerId: _peerId, video: _video));
  }

  /// 清理某个已失效尝试自己新建的 pc/轨道:仍被字段引用时说明
  /// teardown/glare 已摘下并负责关闭,这里不重复动;已不被引用
  /// (被摘下或从未挂上)则就地关闭,防摄像头/麦克风泄漏。
  Future<void> _cleanupAttempt(
      {RTCPeerConnection? pc, MediaStream? stream}) async {
    if (pc != null && !identical(_pc, pc)) await _closeQuietly(pc);
    if (stream != null && !identical(_localStream, stream)) {
      await _disposeQuietly(stream);
    }
  }

  Future<void> _closeQuietly(RTCPeerConnection pc) async {
    try {
      await pc.close();
    } catch (_) {}
  }

  Future<void> _disposeQuietly(MediaStream stream) async {
    try {
      await stream.dispose();
    } catch (_) {}
  }

  bool _tearingDown = false;

  Future<void> _teardown(String reason) async {
    // 重入保护:pc.close() 会同步回调 onConnectionState=closed 再次进入
    // _teardown(旧版递归两次,重复发出 ended 事件、重复释放轨道)。
    if (_tearingDown) return;
    _tearingDown = true;
    try {
      // 先递增代次:在途 startCall/accept/_onAnswer 的 await 醒来后
      // 全部判定失效,只清理自己,不发信令、不误杀后续新通话。
      ++_gen;
      _ringTimeout?.cancel();
      _connectTimeout?.cancel();
      final wasActive = _state != CallState.idle;
      final peer = _peerId;
      final video = _video;
      _state = CallState.ended;
      _iceConnected = false;
      _pendingOffer = null;
      _earlyCandidates.clear();
      if (_answeredCallIds.length > 64) _answeredCallIds.clear();
      // 重置静音/扬声器并实际应用:轨道即将释放也要先恢复 enabled,
      // 音频路由恢复默认,下一通不残留本通状态。
      _resetControls(applySpeaker: wasActive);
      // 先摘字段再关闭:close 触发的旧 pc 回调按 identical 校验
      // 全部过期,不会重入 teardown 或误伤下一通。
      final pc = _pc;
      _pc = null;
      final stream = _localStream;
      _localStream = null;
      localRenderer.srcObject = null;
      remoteRenderer.srcObject = null;
      if (pc != null) await _closeQuietly(pc);
      if (stream != null) await _disposeQuietly(stream);
      if (wasActive) {
        _stateChanges.add(CallStateChange(CallState.ended,
            peerId: peer, video: video, error: reason));
      }
      _state = CallState.idle;
      _callId = null;
      _peerId = null;
    } finally {
      _tearingDown = false;
    }
  }
}
