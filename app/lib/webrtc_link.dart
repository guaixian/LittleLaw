import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:littlelaw_core/littlelaw_core.dart';

/// WebRTC 链路管理:跨互联网/跨网段的 P2P 通道。
///
/// 角色:RTCPeerConnection + 可靠有序 DataChannel 承载与 gRPC 相同的
/// Envelope 流;建连信令(SDP/ICE)经 OOB 引导包(二维码/粘贴)带外交换;
/// 通道打开后先过 LinkAuth 鉴权,再挂载进 SyncEngine 统一同步。
class WebRtcLinkManager {
  WebRtcLinkManager({required this.engine, List<String>? iceServers})
      : iceServers = iceServers ?? defaultIceServers;

  /// 默认 STUN 列表(国内外混合,全部无状态"照妖镜"服务)。
  /// 可在设置页自行增删;打洞失败时配置 TURN 中继兜底。
  static const defaultIceServers = [
    'stun:stun.l.google.com:19302',
    'stun:stun.miwifi.com:3478',
    'stun:stun.chat.bilibili.com:3478',
  ];

  final LittleLawEngine engine;
  List<String> iceServers;

  static const _gatherWindow = Duration(seconds: 3);
  static const _authTimeout = Duration(seconds: 10);

  _PendingOffer? _pendingOffer;
  final _links = <String, _ActiveLink>{};
  final _linkEvents = StreamController<WebRtcLinkEvent>.broadcast();
  StreamSubscription<String>? _answerSub;

  /// 最近一次成功配对的设备(UI 直接跳转用)。
  Peer? lastPairedPeer;

  /// 链路状态事件(UI 提示用)。
  Stream<WebRtcLinkEvent> get linkEvents => _linkEvents.stream;

  bool isLinked(String peerId) => _links.containsKey(peerId);

  /// 初始化:监听对方自动回传的应答,自动完成链路建立。
  void start() {
    _answerSub?.cancel();
    _answerSub = engine.answerDeliveries.listen((blobText) async {
      try {
        // 仅入账/应用,不广播"链路已建立"——acceptAnswer 只做了
        // setRemoteDescription + 注册回调,ICE/DTLS/LinkAuth 均未发生。
        // "已建立"的唯一权威时刻是 _armChannel 里 LinkAuth 通过之时
        //(旧版这里假触发一次,数秒后真触发再来一次:toast 迟到 +
        // 聊天页被重复 push 重建)。
        await acceptAnswer(blobText);
      } catch (e) {
        // 入账/应用失败(如重复回传):上报断开,UI 提示。
        _linkEvents.add(WebRtcLinkEvent('', false, error: '$e'));
      }
    });

    // 中转服务器(可选):presence 触发自动 WebRTC 重连,信令经服务器。
    final rc = engine.rendezvous;
    if (rc != null) {
      _presenceSub?.cancel();
      _presenceSub = rc.peerOnlineEx.listen((event) {
        final peerId = event.id;
        final peer = engine.peerById(peerId);
        if (peer == null) return;
        // 竞速建连:对端有公网端点(UPnP)时并行尝试 gRPC 直连。
        final endpoint = event.endpoint;
        if (endpoint != null) {
          final idx = endpoint.lastIndexOf(':');
          if (idx > 0) {
            final host = endpoint.substring(0, idx);
            final port = int.tryParse(endpoint.substring(idx + 1));
            if (port != null) {
              engine.sync.notePeerAddress(peer, host, port);
            }
          }
        }
        if (engine.isOnline(peerId) || isLinked(peerId)) return;
        // 防眩光:deviceId 字典序小的一方发 offer,另一方等 offer。
        if (engine.identity.deviceId.compareTo(peerId) < 0) {
          unawaited(_offerViaRendezvous(peerId));
        }
      });
      _signalSub?.cancel();
      _signalSub = rc.signals.listen((sig) {
        unawaited(_onRendezvousSignal(sig));
      });
      _rcStateSub?.cancel();
      _rcStateSub = rc.connectionState.listen((up) {
        if (up) {
          // 重连成功:presence 订阅会带回快照,但快照可能丢帧
          // (服务器重启窗口内的事件)。兜底:对已配对且未连接的设备
          // 主动触发一轮 offer 尝试,链路才能自动恢复。
          unawaited(_retryOffersAfterReconnect());
        }
      });
    }
  }

  // ---------------------------------------------------- 服务器信令重连

  StreamSubscription<RendezvousPeerOnline>? _presenceSub;
  StreamSubscription<RendezvousSignal>? _signalSub;
  StreamSubscription<bool>? _rcStateSub;

  /// 服务器重连兜底:等 presence 快照落地后,对可 offer 的已配对设备
  /// 补一轮连接尝试。
  Future<void> _retryOffersAfterReconnect() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    final myId = engine.identity.deviceId;
    for (final peer in engine.peers) {
      if (engine.isOnline(peer.deviceId) || isLinked(peer.deviceId)) continue;
      if (myId.compareTo(peer.deviceId) < 0) {
        unawaited(_offerViaRendezvous(peer.deviceId));
      }
    }
  }

  /// 我方作为 offerer 发出的待应答连接(peerId → 连接状态)。
  final _pendingRtc = <String, _PendingOffer>{};

  Future<void> _offerViaRendezvous(String peerId) async {
    final rc = engine.rendezvous;
    final peer = engine.peerById(peerId);
    if (rc == null || peer == null || _pendingRtc.containsKey(peerId)) return;

    try {
      final pc = await createPeerConnection(_rtcConfig())
          .timeout(const Duration(seconds: 10));
      final dc = await pc
          .createDataChannel('littlelaw', RTCDataChannelInit()..ordered = true)
          .timeout(const Duration(seconds: 10));

      // Trickle ICE:offer 秒发,候选边收集边批量补发(建连快 1~2 秒)。
      final trickle = <String>[];
      Timer? flushTimer;
      Future<void> flush() async {
        if (trickle.isEmpty) return;
        final batch = trickle.toList();
        trickle.clear();
        try {
          await rc.sendSignal(peerId, {
            'kind': 'ice',
            'candidates': [for (final c in batch) _compactCandidate(c)],
          });
        } catch (_) {}
      }

      pc.onIceCandidate = (c) {
        if (c.candidate != null && c.candidate!.isNotEmpty) {
          trickle.add(jsonEncode(c.toMap()));
        }
      };
      pc.onIceGatheringState = (s) {
        if (s == RTCIceGatheringState.RTCIceGatheringStateComplete) {
          unawaited(flush());
          flushTimer?.cancel();
        }
      };

      final pending = _PendingOffer(pc: pc, dc: dc, token: peer.token);
      _pendingRtc[peerId] = pending;
      // 应答超时:对方离线时 offer 永远等不到 answer。旧版没有清理路径,
      // _pendingRtc 里的记录永久残留,`_pendingRtc.containsKey` 早退会让
      // 该设备此后**再也不会**尝试重连(只能重启 App)。这里到期释放,
      // 下一次 presence/重连事件可以重新发起。
      pending.expiryTimer = Timer(const Duration(seconds: 30), () {
        if (!identical(_pendingRtc[peerId], pending)) return;
        _pendingRtc.remove(peerId);
        pending.trickleTimer?.cancel();
        unawaited(pc.close());
      });

      final offer = await pc.createOffer();
      await pc.setLocalDescription(offer);
      // 不等收集:立即把本地描述发出去(候选走 ice 帧后补)。
      final local = await pc.getLocalDescription();
      if (local?.sdp == null) {
        pending.expiryTimer?.cancel();
        _pendingRtc.remove(peerId);
        await pc.close();
        return;
      }
      await rc.sendSignal(peerId, {
        'kind': 'offer',
        'sdp': _stripInlineCandidates(local!.sdp!),
        'candidates': const [],
      });
      // offer 发出后才开始补发候选:否则 ice 帧可能先于 offer 到达,
      // 对端在没有 SessionDescription 时 addCandidate 会抛错并丢整批。
      flushTimer = Timer.periodic(
          const Duration(milliseconds: 250), (_) => unawaited(flush()));
      pending.trickleTimer = flushTimer;
    } catch (_) {
      // 建连/发信令失败:清掉在途记录,否则同样会永久阻塞后续重试。
      final pending = _pendingRtc.remove(peerId);
      pending?.trickleTimer?.cancel();
      pending?.expiryTimer?.cancel();
      if (pending != null) unawaited(pending.pc.close());
    }
  }

  Future<void> _onRendezvousSignal(RendezvousSignal sig) async {
    final peerId = sig.fromPeerId;
    final peer = engine.peerById(peerId);
    if (peer == null) return;
    final kind = sig.payload['kind'] as String? ?? '';
    final sdp = sig.payload['sdp'] as String? ?? '';
    final candidates =
        (sig.payload['candidates'] as List? ?? const []).cast<List>();

    if (kind == 'offer') {
      // 我是 answerer(或字典序大的一方):创建应答。
      if (engine.identity.deviceId.compareTo(peerId) < 0) {
        // 我更小,应由我发 offer;对方重复 offer 时忽略(防眩光)。
        return;
      }
      await _answerViaRendezvous(peer, sdp, candidates);
    } else if (kind == 'answer') {
      // 不 remove:LinkAuth 通过/链路拆除之前,后续到达的 answerer
      // trickle ICE 帧还需要在 _pendingRtc 里找到这条 pc
      //(旧版 answer 即 remove,之后所有 'ice' 帧两处路由表都查不到,
      // 候选被静默丢弃 → 远程模式链路 100% 无法建立)。
      final pending = _pendingRtc[peerId];
      if (pending == null) return;
      // 不 cancel trickleTimer:收到 answer ≠ 己方候选收集完成
      //(公网 STUN 慢是常态),取消会让后续收集到的候选永远不再发送。
      // 定时器由 onIceGatheringState=complete 与 teardown 清理。
      await pending.pc.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));
      for (final c in candidates) {
        await pending.pc.addCandidate(_candidateFromCompact(c));
      }
      // offerer 侧早到的候选:SRD(answer)之后才能落到 pc 上。
      await _flushEarlyIce(peerId, pending.pc);
      _armChannel(pending.dc, pending.pc, peer);
    } else if (kind == 'ice') {
      // 候选落点按生命周期查:在途 offer(_pendingRtc,answer 后、
      // LinkAuth 前仍保留)→ 在途 answer(_rendezvousAnswerers,DC
      // 打开前)→ 已建链路(_links,LinkAuth 后)。旧版只查 _links:
      // answer 后、鉴权前到达的 trickle 候选全部进 _pendingIce
      // 缓冲且无人再 flush,远程链路因此建不起来。
      final active = _pendingRtc[peerId]?.pc ??
          _rendezvousAnswerers[peerId] ??
          _links[peerId]?.pc;
      if (active == null) {
        await _bufferIce(peerId, candidates);
        return;
      }
      for (final c in candidates) {
        try {
          await active.addCandidate(_candidateFromCompact(c));
        } catch (_) {
          await _bufferIce(peerId, [c]);
        }
      }
    }
  }

  /// answerer 侧在途连接(trickle 候选落点)。
  final _rendezvousAnswerers = <String, RTCPeerConnection>{};

  Future<void> _answerViaRendezvous(
      Peer peer, String sdp, List<List<dynamic>> candidates) async {
    final rc = engine.rendezvous;
    if (rc == null) return;
    final peerId = peer.deviceId;
    RTCPeerConnection? pc;
    Timer? flushTimer;
    Timer? timeoutTimer;
    void cleanup({bool closePc = false}) {
      flushTimer?.cancel();
      timeoutTimer?.cancel();
      if (identical(_rendezvousAnswerers[peerId], pc)) {
        _rendezvousAnswerers.remove(peerId);
      }
      _pendingIce.remove(peerId);
      if (closePc && pc != null) unawaited(pc.close());
    }

    try {
      pc = await createPeerConnection(_rtcConfig())
          .timeout(const Duration(seconds: 10));
      _rendezvousAnswerers[peerId] = pc;
      // 本地别名:pc 是可空捕获变量,闭包内无法类型提升,
      // 用非空别名消除 unnecessary_non_null_assertion 且更安全。
      final pcLocal = pc;

      // Trickle ICE:answer 秒发,候选边收集边批量补发。
      final trickle = <String>[];
      Future<void> flush() async {
        if (trickle.isEmpty) return;
        final batch = trickle.toList();
        trickle.clear();
        try {
          await rc.sendSignal(peerId, {
            'kind': 'ice',
            'candidates': [for (final c in batch) _compactCandidate(c)],
          });
        } catch (_) {}
      }

      pcLocal.onIceCandidate = (c) {
        if (c.candidate != null && c.candidate!.isNotEmpty) {
          trickle.add(jsonEncode(c.toMap()));
        }
      };
      pcLocal.onIceGatheringState = (s) {
        if (s == RTCIceGatheringState.RTCIceGatheringStateComplete) {
          unawaited(flush());
          flushTimer?.cancel();
        }
      };
      pcLocal.onDataChannel = (dc) {
        flushTimer?.cancel();
        timeoutTimer?.cancel();
        _rendezvousAnswerers.remove(peerId);
        // 缓冲的早到候选补投到 pc(旧版直接丢弃)。
        unawaited(_flushEarlyIce(peerId, pcLocal));
        _armChannel(dc, pcLocal, peer);
      };
      // 建连失败/对端放弃:30s 后释放 pc 与定时器(旧版只删本地 SDP
      // 失败分支,失败/放弃的 pc 与 250ms 定时器会永久泄漏)。
      timeoutTimer = Timer(const Duration(seconds: 30), () {
        if (!identical(_rendezvousAnswerers[peerId], pc)) return;
        cleanup(closePc: true);
      });

      await pc.setRemoteDescription(RTCSessionDescription(sdp, 'offer'));
      for (final c in candidates) {
        await pc.addCandidate(_candidateFromCompact(c));
      }
      await _flushEarlyIce(peerId, pc);
      final answer = await pc.createAnswer();
      await pc.setLocalDescription(answer);
      final local = await pc.getLocalDescription();
      if (local?.sdp == null) {
        cleanup(closePc: true);
        return;
      }
      await rc.sendSignal(peerId, {
        'kind': 'answer',
        'sdp': _stripInlineCandidates(local!.sdp!),
        'candidates': const [],
      });
      flushTimer = Timer.periodic(
          const Duration(milliseconds: 250), (_) => unawaited(flush()));
    } catch (_) {
      cleanup(closePc: true);
    }
  }

  /// 早到的 trickle 候选:对端可能先发 ice 帧再发 offer/answer,
  /// 此时还没有 SessionDescription,直接 addCandidate 会抛错并丢整批。
  final _pendingIce = <String, List<RTCIceCandidate>>{};

  Future<void> _bufferIce(String peerId, List<dynamic> candidates) async {
    if (candidates.isEmpty) return;
    final list = _pendingIce.putIfAbsent(peerId, () => <RTCIceCandidate>[]);
    for (final c in candidates) {
      if (list.length < 256) list.add(_candidateFromCompact(c));
    }
  }

  Future<void> _flushEarlyIce(String peerId, RTCPeerConnection pc) async {
    final list = _pendingIce.remove(peerId);
    if (list == null) return;
    for (final c in list) {
      try {
        await pc.addCandidate(c);
      } catch (_) {}
    }
  }

  List<dynamic> _compactCandidate(String json) {
    try {
      final map = jsonDecode(json) as Map<String, dynamic>;
      return [map['candidate'] ?? '', map['sdpMid'] ?? '', map['sdpMLineIndex'] ?? 0];
    } catch (_) {
      return [json, '', 0];
    }
  }

  RTCIceCandidate _candidateFromCompact(List<dynamic> c) {
    return RTCIceCandidate(
      c.isNotEmpty ? c[0] as String? : '',
      c.length > 1 ? c[1] as String? : '',
      c.length > 2 ? (c[2] as num?)?.toInt() : 0,
    );
  }

  // ------------------------------------------------------------ 邀请方

  /// 创建远程邀请:建立 PeerConnection + DataChannel,收集 ICE 候选,
  /// 返回可展示(二维码)/可粘贴的 offer 引导包字符串。
  /// 每个阶段独立报错并带超时,失败原因精确定位。
  Future<String> createInvite() async {
    await closePendingOffer();
    final token = engine.beginRemoteOffer();

    RTCPeerConnection pc;
    try {
      pc = await createPeerConnection(_rtcConfig())
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      throw StateError('WebRTC 初始化失败(libwebrtc): $e');
    }

    RTCDataChannel dc;
    try {
      dc = await pc
          .createDataChannel('littlelaw', RTCDataChannelInit()..ordered = true)
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      await pc.close();
      throw StateError('创建数据通道失败: $e');
    }

    final candidates = <String>[];
    final gathered = Completer<void>();
    pc.onIceCandidate = (c) {
      if (c.candidate != null && c.candidate!.isNotEmpty) {
        candidates.add(jsonEncode(c.toMap()));
      }
    };
    pc.onIceGatheringState = (s) {
      if (s == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !gathered.isCompleted) {
        gathered.complete();
      }
    };

    try {
      final offer = await pc.createOffer().timeout(const Duration(seconds: 10));
      await pc
          .setLocalDescription(offer)
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      await pc.close();
      throw StateError('生成/设置 offer 失败: $e');
    }

    // ICE 候选收集窗口(超时照常继续,可能只有 host 候选)。
    await gathered.future.timeout(_gatherWindow, onTimeout: () {});

    RTCSessionDescription? local;
    try {
      local = await pc.getLocalDescription().timeout(const Duration(seconds: 5));
    } catch (_) {}
    if (local?.sdp == null || local!.sdp!.isEmpty) {
      await pc.close();
      throw StateError('未生成本地描述(网络候选收集失败,检查网络/防火墙)');
    }

    _pendingOffer = _PendingOffer(pc: pc, dc: dc, token: token);
    return OobBlob(
      type: OobBlob.typeOffer,
      deviceId: engine.identity.deviceId,
      deviceName: engine.identity.deviceName,
      platform: Identity.platformName(),
      fingerprint: engine.identity.fingerprint,
      certDer: Identity.derOfCertPem(engine.identity.certPem),
      token: token,
      deviceModel: engine.identity.deviceModel,
      sdp: _stripInlineCandidates(local.sdp!),
      candidates: _pickCandidates(candidates),
      // 声明我方中转服务器:受邀方可经信令推回应答,一扫即成。
      rendezvousUrl:
          engine.rendezvous?.connected == true ? engine.rendezvous!.url : null,
      addresses: await engine.localGrpcAddresses(), // 供对方自动回传应答
    ).encode();
  }

  /// 粘贴/扫描对方的 answer 引导包,完成配对并建立链路。
  Future<Peer> acceptAnswer(String blobText) async {
    final blob = OobBlob.decode(blobText);
    final pending = _pendingOffer;
    if (pending == null) {
      throw StateError('没有进行中的邀请,请先"创建邀请"');
    }
    // 入账(校验令牌回显,失败抛异常)。
    final peer = await engine.acceptRemoteAnswerAsync(blob);
    lastPairedPeer = peer;

    if (blob.hasRtc) {
      await pending.pc.setRemoteDescription(
          RTCSessionDescription(blob.sdp, 'answer'));
      for (final c in blob.candidates) {
        await pending.pc.addCandidate(_candidateFromJson(c));
      }
      _armChannel(pending.dc, pending.pc, peer);
      _pendingOffer = null;
    } else {
      // 对方无 WebRTC 数据(近场扫码直连局域网):尝试 gRPC 直连。
      _tryDirectGrpc(peer, blob);
      _pendingOffer = null;
    }
    return peer;
  }

  /// 放弃进行中的邀请。
  Future<void> closePendingOffer() async {
    final p = _pendingOffer;
    _pendingOffer = null;
    if (p != null) {
      await p.dc.close();
      await p.pc.close();
    }
    engine.cancelRemoteOffer();
  }

  // ------------------------------------------------------------ 受邀方

  /// 加入对方的邀请:应用 offer 引导包(入账),生成 answer 引导包字符串
  /// (需回传给邀请方)。
  Future<String> joinInvite(String blobText) async {
    final blob = OobBlob.decode(blobText);
    if (!blob.isOffer) throw ArgumentError('这是应答包,请使用"粘贴应答"');
    final peer = await engine.acceptRemoteOfferAsync(blob); // 入账(带外信任锚)
    lastPairedPeer = peer;

    if (!blob.hasRtc) {
      // 对端纯局域网引导包:直连其 gRPC 地址候选,无 answer 需回传。
      _tryDirectGrpc(peer, blob);
      return '';
    }

    RTCPeerConnection pc;
    try {
      pc = await createPeerConnection(_rtcConfig())
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      throw StateError('WebRTC 初始化失败(libwebrtc): $e');
    }
    final candidates = <String>[];
    final gathered = Completer<void>();
    pc.onIceCandidate = (c) {
      if (c.candidate != null && c.candidate!.isNotEmpty) {
        candidates.add(jsonEncode(c.toMap()));
      }
    };
    pc.onIceGatheringState = (s) {
      if (s == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !gathered.isCompleted) {
        gathered.complete();
      }
    };
    // 受邀方的 DataChannel 由对端创建,经回调到达。
    pc.onDataChannel = (dc) => _armChannel(dc, pc, peer);

    try {
      await pc
          .setRemoteDescription(RTCSessionDescription(blob.sdp, 'offer'))
          .timeout(const Duration(seconds: 10));
      for (final c in blob.candidates) {
        await pc.addCandidate(_candidateFromJson(c));
      }
      final answer = await pc.createAnswer().timeout(const Duration(seconds: 10));
      await pc
          .setLocalDescription(answer)
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      await pc.close();
      throw StateError('生成应答失败: $e');
    }
    await gathered.future.timeout(_gatherWindow, onTimeout: () {});

    final local = await pc.getLocalDescription().timeout(
        const Duration(seconds: 5),
        onTimeout: () => null);
    final answer = OobBlob(
      type: OobBlob.typeAnswer,
      deviceId: engine.identity.deviceId,
      deviceName: engine.identity.deviceName,
      platform: Identity.platformName(),
      fingerprint: engine.identity.fingerprint,
      certDer: Identity.derOfCertPem(engine.identity.certPem),
      token: blob.token, // 令牌原样回显
      deviceModel: engine.identity.deviceModel,
      sdp: local?.sdp == null ? null : _stripInlineCandidates(local!.sdp!),
      candidates: _pickCandidates(candidates),
    ).encode();

    // 1) 邀请方声明了中转服务器:应答经信令推回(一扫即成,无需人工)。
    final rvu = blob.rendezvousUrl;
    if (rvu != null && rvu.isNotEmpty) {
      try {
        final rc = engine.rendezvous;
        if (rc != null && rc.connected && rc.url == rvu) {
          await rc.sendPairAnswer(blob.deviceId, answer);
        } else {
          // 本机未配置(或不是同一台):临时连上去推回。
          await engine.deliverPairAnswerOnce(rvu, blob.deviceId, answer);
        }
        return '';
      } catch (_) {
        // 推回失败,继续尝试直连/人工回传
      }
    }

    // 2) 邀请方局域网地址可达 → gRPC 直连回传。
    if (blob.addresses.isNotEmpty) {
      for (final addr in blob.addresses) {
        final idx = addr.lastIndexOf(':');
        if (idx <= 0) continue;
        try {
          await engine.deliverAnswerTo(addr.substring(0, idx),
              int.parse(addr.substring(idx + 1)), answer, blob.fingerprint);
          return ''; // 已自动回传,无需展示 answer
        } catch (_) {
          // 尝试下一个地址;全部失败则走人工回传
        }
      }
    }
    return answer;
  }

  /// 裁剪 ICE 候选,控制引导包体积(二维码容量有限)。
  /// 优先级:IPv6 srflx/host(中国移动网络多有公网 v6,可绕 CGNAT 直连)
  /// > IPv4 srflx > IPv4 host > 其他,最多 5 条。
  List<String> _pickCandidates(List<String> all, {int max = 5}) {
    bool isV6(String c) {
      // 候选行第 5 段是地址;含 ':' 即 IPv6。
      final parts = c.split(' ');
      if (parts.length < 5) return false;
      return parts[4].contains(':');
    }

    final v6Srflx =
        all.where((c) => c.contains(' typ srflx') && isV6(c)).toList();
    final v6Host =
        all.where((c) => c.contains(' typ host') && isV6(c)).toList();
    final v4Srflx =
        all.where((c) => c.contains(' typ srflx') && !isV6(c)).toList();
    final v4Host =
        all.where((c) => c.contains(' typ host') && !isV6(c)).toList();
    final rest = all
        .where((c) => !c.contains(' typ srflx') && !c.contains(' typ host'))
        .toList();
    final picked = <String>[
      ...v6Srflx.take(2),
      ...v6Host.take(1),
      ...v4Srflx.take(2),
      ...v4Host.take(1),
      ...rest.take(1),
    ];
    return picked.take(max).toList();
  }

  /// 剥离 SDP 中内联的候选行:候选已通过 candidates 字段单独携带,
  /// 内联属于重复传输,剥掉可显著缩小引导包(对端用 addCandidate 恢复)。
  String _stripInlineCandidates(String sdp) {
    return sdp
        .split('\r\n')
        .where((line) =>
            !line.startsWith('a=candidate') &&
            !line.startsWith('a=end-of-candidates'))
        .join('\r\n');
  }

  // ------------------------------------------------------------ 通道武装

  /// DataChannel 打开 → 互发 LinkAuth → 校验通过 → 挂载进同步引擎。
  void _armChannel(RTCDataChannel dc, RTCPeerConnection pc, Peer peer) {
    final incoming = StreamController<Envelope>();
    StreamController<Envelope>? sink;
    var authed = false;
    var opened = false;

    var tornDown = false;
    void teardown() {
      if (tornDown) return;
      tornDown = true;
      if (sink != null) {
        engine.detachExternalTransport(peer.deviceId, sink!);
        sink = null;
      }
      // 同一条 pc 的在途 offer 记录一并退役(trickle 定时器停)。
      final pending = _pendingRtc.remove(peer.deviceId);
      pending?.trickleTimer?.cancel();
      pending?.expiryTimer?.cancel();
      _rendezvousAnswerers.remove(peer.deviceId);
      unawaited(incoming.close());
      unawaited(pc.close());
      _links.remove(peer.deviceId);
      _linkEvents.add(WebRtcLinkEvent(peer.deviceId, false));
    }

    dc.onMessage = (msg) {
      if (!msg.isBinary) return;
      Envelope env;
      try {
        env = Envelope.fromBuffer(msg.binary);
      } catch (_) {
        return;
      }
      if (!authed) {
        // 第一个信封必须是 LinkAuth,且身份/令牌与入账记录一致。
        if (!env.hasLinkAuth() ||
            env.linkAuth.deviceId != peer.deviceId ||
            !Auth.constantTimeEquals(env.linkAuth.token, peer.token)) {
          unawaited(dc.close());
          return;
        }
        authed = true;
        // LinkAuth 通过 = 链路权威建立时刻:在途 offer 记录退役。
        final pending = _pendingRtc.remove(peer.deviceId);
        pending?.trickleTimer?.cancel();
        pending?.expiryTimer?.cancel();
        _rendezvousAnswerers.remove(peer.deviceId);
        sink = engine.attachExternalTransport(peer.deviceId, incoming.stream);
        sink!.stream.listen((e) {
          try {
            dc.send(RTCDataChannelMessage.fromBinary(e.writeToBuffer()));
          } catch (err) {
            // 发送抛错(消息超限/通道已关)旧版被吞,文件帧静默丢失后
            // 接收方干等超时。拆除链路触发重连,传输层会断点重试。
            debugPrint('LittleLaw DataChannel send failed: $err');
            teardown();
          }
        });
        _links[peer.deviceId] =
            _ActiveLink(pc: pc, dc: dc, incoming: incoming);
        // 兜底补投仍在缓冲的候选(如与 SRD 并发抛错被缓冲的条目);
        // 此后 ice 帧经 _links 直达。缓冲为空时无操作。
        unawaited(_flushEarlyIce(peer.deviceId, pc));
        _linkEvents.add(WebRtcLinkEvent(peer.deviceId, true));
        return;
      }
      incoming.add(env);
    };

    dc.onDataChannelState = (state) {
      if (state == RTCDataChannelState.RTCDataChannelOpen && !opened) {
        opened = true;
        // 发送我方 LinkAuth(对端验明正身的依据)。
        dc.send(RTCDataChannelMessage.fromBinary(Envelope(
          id: 'auth-${DateTime.now().microsecondsSinceEpoch}',
          linkAuth: LinkAuth(
            deviceId: engine.identity.deviceId,
            token: peer.token,
          ),
        ).writeToBuffer()));
        // 鉴权超时保护。
        Timer(_authTimeout, () {
          if (!authed) unawaited(dc.close());
        });
      } else if (state == RTCDataChannelState.RTCDataChannelClosed ||
          state == RTCDataChannelState.RTCDataChannelClosing) {
        teardown();
      }
    };

    // 快速路径:注册回调前通道可能已经 Open(状态回调只在【变化】时
    // 触发),不检查会导致我方 LinkAuth 永不发 → 双方 10s 鉴权超时拆除。
    if (dc.state == RTCDataChannelState.RTCDataChannelOpen && !opened) {
      opened = true;
      dc.send(RTCDataChannelMessage.fromBinary(Envelope(
        id: 'auth-${DateTime.now().microsecondsSinceEpoch}',
        linkAuth: LinkAuth(
          deviceId: engine.identity.deviceId,
          token: peer.token,
        ),
      ).writeToBuffer()));
      Timer(_authTimeout, () {
        if (!authed) unawaited(dc.close());
      });
    }

    pc.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        teardown();
      }
    };
  }

  /// 近场扫码直连:引导包携带局域网地址时直接走 gRPC(无需 WebRTC)。
  void _tryDirectGrpc(Peer peer, OobBlob blob) {
    for (final addr in blob.addresses) {
      final idx = addr.lastIndexOf(':');
      if (idx <= 0) continue;
      final host = addr.substring(0, idx);
      final port = int.tryParse(addr.substring(idx + 1));
      if (port == null) continue;
      engine.sync.notePeerAddress(peer, host, port);
      break; // 先用第一个候选,失败由会话重连机制兜底
    }
  }

  /// 主动断开某对端的 WebRTC 链路。
  Future<void> disconnect(String peerId) async {
    final link = _links.remove(peerId);
    if (link != null) {
      await link.dc.close();
      await link.pc.close();
      unawaited(link.incoming.close());
    }
    _linkEvents.add(WebRtcLinkEvent(peerId, false));
  }

  Map<String, dynamic> _rtcConfig() => {
        'iceServers': [
          for (final s in iceServers)
            s.startsWith('turn')
                ? {'urls': s, 'username': _turnUsername, 'credential': _turnCredential}
                : {'urls': s},
        ],
        'sdpSemantics': 'unified-plan',
      };

  // TURN 凭据(设置页配置)。
  String? _turnUsername;
  String? _turnCredential;
  void configureTurn({String? username, String? credential}) {
    _turnUsername = username;
    _turnCredential = credential;
  }

  RTCIceCandidate _candidateFromJson(String json) {
    final map = jsonDecode(json) as Map<String, dynamic>;
    return RTCIceCandidate(
        map['candidate'] as String?, map['sdpMid'] as String?,
        map['sdpMLineIndex'] as int?);
  }

  Future<void> dispose() async {
    await _answerSub?.cancel();
    await _presenceSub?.cancel();
    await _signalSub?.cancel();
    await _rcStateSub?.cancel();
    for (final p in _pendingRtc.values) {
      p.trickleTimer?.cancel();
      p.expiryTimer?.cancel();
      await p.dc.close();
      await p.pc.close();
    }
    _pendingRtc.clear();
    for (final pc in _rendezvousAnswerers.values) {
      await pc.close();
    }
    _rendezvousAnswerers.clear();
    await closePendingOffer();
    for (final id in _links.keys.toList()) {
      await disconnect(id);
    }
    await _linkEvents.close();
  }
}

class WebRtcLinkEvent {
  WebRtcLinkEvent(this.peerId, this.connected, {this.error});
  final String peerId;
  final bool connected;
  final String? error;
}

class _PendingOffer {
  _PendingOffer({required this.pc, required this.dc, required this.token});
  final RTCPeerConnection pc;
  final RTCDataChannel dc;
  final String token;
  Timer? trickleTimer; // Trickle ICE 补发定时器
  Timer? expiryTimer; // 应答超时释放(防在途记录永久残留)
}

class _ActiveLink {
  _ActiveLink({required this.pc, required this.dc, required this.incoming});
  final RTCPeerConnection pc;
  final RTCDataChannel dc;
  final StreamController<Envelope> incoming;
}
