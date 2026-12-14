import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';
import 'package:pointycastle/random/fortuna_random.dart';
import 'package:pointycastle/signers/ecdsa_signer.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../crypto/secure_codec.dart';
import '../identity/identity.dart';
import '../store/store.dart';
import '../util.dart';

/// 经服务器收到的信令(已解密)。
class RendezvousSignal {
  RendezvousSignal({required this.fromPeerId, required this.payload});
  final String fromPeerId;
  final Map<String, dynamic> payload; // {"sdp":..., "candidates":[...]}
}

/// 经服务器收到的离线信封(已解密,反序列化前)。
class RendezvousMail {
  RendezvousMail({
    required this.id,
    required this.fromPeerId,
    required this.envelopeBytes,
    void Function()? ack,
  }) : _ack = ack;

  final int id;
  final String fromPeerId;
  final Uint8List envelopeBytes;

  final void Function()? _ack;
  bool _ackSent = false;

  /// 确认已成功应用本信封后调用:通知服务器删除邮箱中的这一封。
  ///
  /// ack 后置(P0-11):解密成功投递时【不】立即 ack——应用层落库前
  /// 进程崩溃/应用失败时,服务器仍保留该信封,下次拉取重投(靠应用层
  /// 幂等去重),不再"已删未落库"永久丢失。
  ///
  /// 幂等:多次调用只真正发送一次。ack 经【当前】连接发送(服务器按
  /// 本设备邮箱删信,不绑定投递时的连接代次);调用时无可用连接则
  /// 静默放弃,等下次拉取重投后再 ack。未挂回调时为 null。
  void Function()? get ack => _ack == null ? null : _ackOnce;

  void _ackOnce() {
    if (_ackSent) return;
    _ackSent = true;
    _ack?.call();
  }
}

/// 对端上线事件(可携带公网直连端点)。
class RendezvousPeerOnline {
  RendezvousPeerOnline({required this.id, this.endpoint});
  final String id;
  final String? endpoint; // host:port(对端 UPnP 映射,可空)
}

/// Rendezvous 客户端:连接可选的公网中转服务器。
///
/// 职责:注册(ECDSA 挑战认证)、presence 订阅、信令收发(密文)、
/// 离线邮箱推拉(密文)。服务器只见设备 ID 与密文;
/// 没有配置服务器时本类完全不工作,引擎行为与之前一致。
class RendezvousClient {
  RendezvousClient({
    required this.identity,
    required this.store,
    required this.url,
    this.endpoint,
    this.handshakeTimeout = const Duration(seconds: 15),
  });

  /// 内置公共中转服务器(默认;可在设置中改为自建地址或 off 关闭)。
  static const defaultUrl = 'wss://littlelaw.joywiki.cc/ws';

  final Identity identity;
  final Store store;
  final String url; // ws://host:port/ws 或 wss://domain/ws

  /// 本机公网直连端点(UPnP 映射,注册时上报,可空)。
  String? endpoint;

  /// 建连握手超时:连接后在此时间内没收到 hello_ok(服务器不发
  /// challenge、认证被拒不回帧、半开连接等),主动断开走重连,
  /// 不再无限挂在"已连未认证"状态。
  final Duration handshakeTimeout;

  /// 回退令牌来源:信令来自未入账设备(远程配对的受邀方)时,
  /// 用进行中的邀请令牌尝试解密(典型场景:一扫即成的应答推回)。
  String? Function()? fallbackTokenProvider;

  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  Timer? _reconnectTimer;
  Timer? _handshakeTimer;

  /// 连接代次(P0-10):每次建连递增;stop/_onClosed 时也递增以作废
  /// 当前连接的全部回调。socket 订阅回调(onMessage/onError/onDone)、
  /// 邮箱轮询看门狗、握手超时、重连定时器都捕获建连时的代次,
  /// 过期代次的迟到事件一律忽略——旧连接的 onDone 不得置空新连接
  /// 引用、不得触发 markDown、不得重复排重连。
  int _generation = 0;

  /// 邮箱轮询:链路僵死时兜底(双路投递的接收端),15s 一次。
  Timer? _mailPollTimer;

  void _startMailPolling(int generation) {
    _mailPollTimer?.cancel();
    late final Timer timer;
    timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (generation != _generation) {
        timer.cancel(); // 过期代次看门狗:自取消,不碰新连接状态。
        return;
      }
      if (!_up) return;
      // 半开连接看门狗:TCP 已死但 FIN 到不了时,_send 仍"成功",
      // 信令/邮箱投递会静默蒸发。45s 没收到服务器任何帧即主动判死重连。
      final now = DateTime.now().millisecondsSinceEpoch;
      if (_lastFrameAt > 0 && now - _lastFrameAt > 45000) {
        _onClosed(generation);
        return;
      }
      fetchMailbox();
    });
    _mailPollTimer = timer;
  }

  Duration _backoff = const Duration(seconds: 1);
  bool _stopping = false;

  final _peerOnline = StreamController<String>.broadcast();
  final _peerOnlineEx = StreamController<RendezvousPeerOnline>.broadcast();
  final _peerOffline = StreamController<String>.broadcast();
  final _signals = StreamController<RendezvousSignal>.broadcast();
  final _mail = StreamController<RendezvousMail>.broadcast();
  final _connected = StreamController<bool>.broadcast();
  final _pairAnswers = StreamController<String>.broadcast();
  final _errors = StreamController<String>.broadcast();
  final _onlinePeers = <String, RendezvousPeerOnline>{};

  Stream<String> get peerOnline =>
      _withSnapshot(_peerOnline.stream, () => _onlinePeers.keys);

  /// 对端上线(含公网端点,如有)。新监听者先收到当前在线快照,
  /// 避免 WebRtcLinkManager 晚于 hello_ok 挂接时永久错过初始 presence。
  Stream<RendezvousPeerOnline> get peerOnlineEx =>
      _withSnapshot(_peerOnlineEx.stream, () => _onlinePeers.values);
  Stream<String> get peerOffline => _peerOffline.stream;
  Stream<RendezvousSignal> get signals => _signals.stream;
  Stream<RendezvousMail> get mail => _mail.stream;

  /// 每位新监听者先收到当前值,再收到后续变化;firstWhere 不必赌订阅
  /// 是否恰好赶在异步 hello_ok 之前。
  Stream<bool> get connectionState =>
      _withSnapshot(_connected.stream, () => <bool>[_up]);

  /// 经服务器到达的"配对应答"引导包(受邀方一扫即成的推回)。
  Stream<String> get pairAnswers => _pairAnswers.stream;

  /// 服务器 error 帧(认证失败/邮箱满等)。旧版全部静默吞掉:
  /// 认证失败 → 无限静默重连;邮箱满 → 发送方毫不知情,活链路僵死时
  /// 消息静默丢。UI 可订阅提示。
  Stream<String> get errors => _errors.stream;

  /// 发送配对应答(受邀方把 answer 引导包推回给邀请方,密文)。
  ///
  /// 加密用【offer 原始令牌】而非入账后的轮换令牌:邀请方此时还没把
  /// 受邀方入账,只能靠邀请令牌解密(fallback 路径)。
  Future<void> sendPairAnswer(String toPeerId, String answerBlob) async {
    if (!_up) throw StateError('rendezvous not connected');
    final offerToken = fallbackTokenProvider?.call();
    final codec = offerToken != null
        ? SecureCodec(offerToken)
        : _codecFor(toPeerId);
    if (codec == null) throw StateError('unknown peer $toPeerId');
    final aad = _aad(identity.deviceId, toPeerId);
    final packed = await codec.encrypt(
      utf8.encode(jsonEncode({'kind': 'pair_answer', 'blob': answerBlob})),
      aad: aad,
    );
    _send({'type': 'signal', 'to': toPeerId, 'data': base64Encode(packed)});
  }

  /// 一次性连接回传配对应答(受邀方未配置服务器时,
  /// 临时连到邀请方所用的服务器完成推回)。
  /// [offerToken] 扫码得到的邀请令牌:邀请方尚未入账受邀方,
  /// 只能用它加密(轮换令牌解不开)。
  static Future<void> deliverPairAnswerOnce({
    required Identity identity,
    required Store store,
    required String rendezvousUrl,
    required String toPeerId,
    required String answerBlob,
    String? offerToken,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final rc = RendezvousClient(
      identity: identity,
      store: store,
      url: rendezvousUrl,
    );
    if (offerToken != null) {
      rc.fallbackTokenProvider = () => offerToken;
    }
    try {
      rc.start();
      await rc.connectionState.firstWhere((up) => up).timeout(timeout);
      await rc.sendPairAnswer(toPeerId, answerBlob);
      // 给服务器转发留出窗口再关闭。
      await Future.delayed(const Duration(milliseconds: 500));
    } finally {
      await rc.dispose();
    }
  }

  bool _up = false;
  bool get connected => _up;

  // ------------------------------------------------------------ 生命周期

  void start() {
    _stopping = false;
    _backoff = const Duration(seconds: 1); // 重启复位退避
    // 重复 start:先拆旧连接(作废其代次、cancel 订阅、close sink、
    // 取消待触发的重连/握手定时器),再建新连接,避免双连接并存、
    // 旧连接迟到事件干扰新连接。
    _generation++;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _teardownConnection();
    _markDown();
    unawaited(_connect());
  }

  Future<void> stop() async {
    _stopping = true;
    _generation++; // 作废当前连接全部回调/定时器,迟到事件直接忽略。
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _handshakeTimer?.cancel();
    _handshakeTimer = null;
    final sub = _sub;
    _sub = null;
    final channel = _channel;
    _channel = null;
    _markDown();
    try {
      await sub?.cancel();
    } catch (_) {}
    try {
      await channel?.sink.close();
    } catch (_) {}
  }

  /// 拆掉当前连接引用:cancel 订阅 + close sink(不等待,错误吞掉)。
  /// 调用方须先作废代次或紧接着建新连接,保证迟到回调被代次守卫挡下。
  void _teardownConnection() {
    _handshakeTimer?.cancel();
    _handshakeTimer = null;
    final sub = _sub;
    _sub = null;
    final channel = _channel;
    _channel = null;
    if (sub != null) {
      unawaited(sub.cancel().then((_) {}, onError: (_) {}));
    }
    if (channel != null) {
      unawaited(channel.sink.close().then((_) {}, onError: (_) {}));
    }
  }

  void _markDown() {
    _mailPollTimer?.cancel();
    _mailPollTimer = null;
    _onlinePeers.clear(); // 重连后以新的 presence 快照为准,不回放陈旧状态。
    if (_up) {
      _up = false;
      _connected.add(false);
    }
  }

  Future<void> _connect() async {
    if (_stopping) return;
    final generation = ++_generation;
    // 防御:上一连接若未被拆干净(不应发生),先拆再建,杜绝双订阅。
    _teardownConnection();
    try {
      final channel = WebSocketChannel.connect(Uri.parse(url));
      _channel = channel;
      _sub = channel.stream.listen(
        (raw) => unawaited(_onMessage(raw, generation)),
        onError: (_) => _onClosed(generation),
        onDone: () => _onClosed(generation),
      );
      // 建连失败也可能只经 ready 报告;与 stream onError 重复触发时
      // 由代次守卫去重(首个 _onClosed 已作废本代次)。
      unawaited(
        channel.ready.then((_) {}, onError: (_) => _onClosed(generation)),
      );
      // 握手超时:长时间无 challenge/hello_ok 主动断开走重连。
      _handshakeTimer = Timer(handshakeTimeout, () {
        if (generation != _generation || _stopping) return;
        if (!_up) _onClosed(generation);
      });
      // 等服务器挑战帧驱动认证(见 _onMessage)。
    } catch (_) {
      _scheduleReconnect(generation);
    }
  }

  /// 当前代次连接已死(对端关闭/出错/看门狗判死/握手超时)。
  /// 过期代次的迟到事件直接忽略,不动新连接的任何状态。
  void _onClosed(int generation) {
    if (generation != _generation || _stopping) return;
    _generation++; // 作废本连接剩余回调(onError 后紧跟的 onDone 等)。
    _teardownConnection();
    _markDown();
    _scheduleReconnect(_generation);
  }

  void _scheduleReconnect(int generation) {
    if (_stopping || generation != _generation) return;
    if (_reconnectTimer?.isActive ?? false) return;
    // ±50% 抖动:公共服务器重启时全体客户端不会齐连(thundering herd)。
    final jitterMs =
        _backoff.inMilliseconds +
        (Random().nextInt(_backoff.inMilliseconds + 1) -
            _backoff.inMilliseconds ~/ 2);
    _reconnectTimer = Timer(Duration(milliseconds: jitterMs), () {
      if (generation != _generation || _stopping) return; // 已被 start/stop 取代
      _reconnectTimer = null;
      _backoff = _backoff * 2 > const Duration(seconds: 30)
          ? const Duration(seconds: 30)
          : _backoff * 2;
      unawaited(_connect());
    });
  }

  void _send(Map<String, dynamic> frame) {
    try {
      _channel?.sink.add(jsonEncode(frame));
    } catch (_) {}
  }

  // ------------------------------------------------------------ 消息处理

  /// 最后一次收到服务器任何帧的时刻(ms):用于半开连接看门狗。
  int _lastFrameAt = 0;

  Future<void> _onMessage(dynamic raw, int generation) async {
    if (generation != _generation) return; // 旧连接迟到帧:忽略
    if (raw is! String) return;
    _lastFrameAt = DateTime.now().millisecondsSinceEpoch;
    final decoded = _tryJsonMap(raw);
    if (decoded == null) return; // 畸形帧不毒化连接,直接丢弃
    final f = decoded;
    // 全程类型安全取值:服务器/中间人发畸形帧(字段类型不对、列表
    // 元素类型不对)只丢该帧,不得抛 TypeError 毒化消息处理。
    switch (f['type']) {
      case 'challenge':
        final nonce = f['nonce'];
        if (nonce is String && nonce.isNotEmpty) {
          await _answerChallenge(nonce, generation);
        }
      case 'hello_ok':
        _handshakeTimer?.cancel();
        _handshakeTimer = null;
        _up = true;
        _lastFrameAt = DateTime.now().millisecondsSinceEpoch;
        _backoff = const Duration(seconds: 1);
        _connected.add(true);
        subscribePeers();
        fetchMailbox();
        _startMailPolling(generation);
      case 'presence':
        final online = f['online'];
        if (online is List) {
          for (final raw in online) {
            String id;
            String? endpoint;
            if (raw is String) {
              id = raw; // 旧格式(纯 id 字符串)
              endpoint = null;
            } else if (raw is Map) {
              final rawId = raw['id'];
              id = rawId is String ? rawId : '';
              final ep = raw['endpoint'];
              endpoint = (ep is String && ep.isNotEmpty) ? ep : null;
            } else {
              continue; // 畸形条目跳过,不影响其余 presence
            }
            if (id.isEmpty) continue;
            final event = RendezvousPeerOnline(id: id, endpoint: endpoint);
            _onlinePeers[id] = event;
            _peerOnline.add(id);
            _peerOnlineEx.add(event);
          }
        }
        final offline = f['offline'];
        if (offline is List) {
          for (final rawId in offline) {
            if (rawId is! String || rawId.isEmpty) continue;
            _onlinePeers.remove(rawId);
            _peerOffline.add(rawId);
          }
        }
      case 'peer_online':
        final rawId = f['id'];
        final id = rawId is String ? rawId : '';
        if (id.isEmpty) break;
        final ep = f['endpoint'];
        final event = RendezvousPeerOnline(
          id: id,
          endpoint: (ep is String && ep.isNotEmpty) ? ep : null,
        );
        _onlinePeers[id] = event;
        _peerOnline.add(id);
        _peerOnlineEx.add(event);
      case 'peer_offline':
        final rawId = f['id'];
        if (rawId is! String || rawId.isEmpty) break;
        _onlinePeers.remove(rawId);
        _peerOffline.add(rawId);
      case 'signal':
        await _handleSignal(f, generation);
      case 'mailbox':
        await _handleMailbox(f, generation);
      case 'error':
        final msg = f['message'];
        if (msg is String && msg.isNotEmpty) _errors.add(msg);
        break;
    }
  }

  /// JSON 解码为 Map,失败/非 Map 返回 null(畸形帧统一入口)。
  Map<String, dynamic>? _tryJsonMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// 日志/报错用短 id:短于 8 字符不抛 RangeError。
  String _shortId(String id) => id.length <= 8 ? id : '${id.substring(0, 8)}…';

  /// 用身份证书私钥对挑战签名,完成认证。
  /// 摘要做域分隔 + 长度前缀(与服务器 authDigest 一致,签名协议卫生)。
  Future<void> _answerChallenge(String nonce, int generation) async {
    final deviceId = identity.deviceId;
    final fingerprint = identity.fingerprint;
    String lenPrefixed(String s) => '${s.length}:$s';
    final material =
        'littlelaw-hello-v1|'
        '${lenPrefixed(deviceId)}'
        '${lenPrefixed(fingerprint)}'
        '${lenPrefixed(nonce)}';
    final digest = sha256.convert(utf8.encode(material)).bytes;
    final sig = _ecSign(digest);
    if (generation != _generation) return; // 连接已换代,不往新连接发旧 hello
    _send({
      'type': 'hello',
      'deviceId': deviceId,
      'fingerprint': fingerprint,
      'cert': identity.certPem,
      'sig': sig,
      if (endpoint != null && endpoint!.isNotEmpty) 'endpoint': endpoint,
    });
  }

  String _ecSign(List<int> digest32) {
    final priv = CryptoUtils.ecPrivateKeyFromPem(identity.keyPem);
    // ECDSA 需要显式随机源(pointycastle 4.x 无默认注册)。
    final rng = Random.secure();
    final seed = List<int>.generate(32, (_) => rng.nextInt(256));
    final secureRandom = FortunaRandom()
      ..seed(KeyParameter(Uint8List.fromList(seed)));
    final signer = ECDSASigner();
    signer.init(
      true,
      ParametersWithRandom(
        PrivateKeyParameter<ECPrivateKey>(priv),
        secureRandom,
      ),
    );
    final sig =
        signer.generateSignature(Uint8List.fromList(digest32)) as ECSignature;
    final r = _pad32(sig.r);
    final s = _pad32(sig.s);
    final out = StringBuffer();
    for (final b in r) {
      out.write(b.toRadixString(16).padLeft(2, '0'));
    }
    for (final b in s) {
      out.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return out.toString();
  }

  List<int> _pad32(BigInt v) {
    final bytes = v.toRadixString(16).padLeft(64, '0');
    return [
      for (var i = 0; i < 64; i += 2)
        int.parse(bytes.substring(i, i + 2), radix: 16),
    ];
  }

  /// 候选密钥:已配对令牌 + 进行中的邀请令牌(应对令牌轮换/未入账来源)。
  /// 返回 (codecs, 是否已知对端, 是否有 fallback 令牌)——邮箱 ack
  /// 分支需要区分"未知对端"(保留重试)与"已知对端解不开"(毒丸丢弃)。
  (List<SecureCodec>, bool, bool) _candidateCodecs(String from) {
    final known = _codecFor(from);
    String? fallback;
    try {
      fallback = fallbackTokenProvider?.call();
    } catch (_) {
      fallback = null; // provider 异常不毒化消息处理
    }
    return (
      <SecureCodec>[
        if (known != null) known,
        if (fallback != null) SecureCodec(fallback),
      ],
      known != null,
      fallback != null,
    );
  }

  Future<void> _handleSignal(Map<String, dynamic> f, int generation) async {
    final rawFrom = f['from'];
    final rawData = f['data'];
    final from = rawFrom is String ? rawFrom : '';
    final data = rawData is String ? rawData : '';
    if (from.isEmpty || data.isEmpty) return;
    // 反射防护:声称来自自己的信令直接丢弃。
    if (from == identity.deviceId) return;

    final (codecs, _, _) = _candidateCodecs(from);
    if (codecs.isEmpty) return;

    final Uint8List packed;
    try {
      packed = base64Decode(data);
    } catch (_) {
      return; // 畸形 base64:丢弃,不毒化连接
    }
    final aad = _aad(from, identity.deviceId);
    for (final codec in codecs) {
      try {
        final plain = await codec.decrypt(packed, aad: aad);
        if (generation != _generation) return; // 旧连接迟到信令:忽略
        final payload = _tryJsonMap(utf8.decode(plain));
        if (payload == null) return; // 解密成功但载荷畸形:丢弃
        if (payload['kind'] == 'pair_answer') {
          final blob = payload['blob'];
          if (blob is String && blob.isNotEmpty) _pairAnswers.add(blob);
          return;
        }
        _signals.add(RendezvousSignal(fromPeerId: from, payload: payload));
        return;
      } catch (_) {
        continue; // 换下一个候选密钥
      }
    }
    // 全部解密失败(伪造/损坏),丢弃
  }

  Future<void> _handleMailbox(Map<String, dynamic> f, int generation) async {
    final rawItems = f['items'];
    if (rawItems is! List) return;
    // 立即 ack 的 id:反射/伪造、畸形不可解、已知对端毒丸。
    // 解密成功的不在此列——ack 后置到应用成功后(见 RendezvousMail.ack)。
    final ackIds = <int>[];
    for (final raw in rawItems) {
      if (generation != _generation) return; // 连接已换代:剩余未 ack,下次拉取重投
      if (raw is! Map) continue; // 畸形条目:无 id 可 ack,跳过
      final rawFrom = raw['from'];
      final rawData = raw['data'];
      final rawId = raw['id'];
      final from = rawFrom is String ? rawFrom : '';
      final data = rawData is String ? rawData : '';
      final id = rawId is num ? rawId.toInt() : 0;
      if (from == identity.deviceId) {
        if (id > 0) ackIds.add(id); // 反射/伪造:ack 丢弃
        continue;
      }
      if (from.isEmpty || data.isEmpty) {
        if (id > 0) ackIds.add(id); // 畸形条目永不可解:ack 丢弃防堵队
        continue;
      }
      final Uint8List packed;
      try {
        packed = base64Decode(data);
      } catch (_) {
        if (id > 0) ackIds.add(id); // 畸形 base64 永不可解:ack 丢弃
        continue;
      }
      final aad = _aad(from, identity.deviceId);
      final (codecs, knownPeer, _) = _candidateCodecs(from);
      Uint8List? plain;
      for (final codec in codecs) {
        try {
          plain = await codec.decrypt(packed, aad: aad);
          break;
        } catch (_) {
          continue;
        }
      }
      if (generation != _generation) return; // 解密期间换代:不投递不 ack,重投
      if (plain != null) {
        // 解密成功:投递 + 挂 ack 回调,不立即 ack。应用层成功落库后
        // 调用 mail.ack() 才删服务器副本;崩溃/应用失败则下次重投。
        // ack 经当前连接发送(不捕获投递代次——服务器按本设备邮箱删);
        // 调用时未连接/未认证则静默放弃,靠重投 + 幂等去重兜底。
        _mail.add(
          RendezvousMail(
            id: id,
            fromPeerId: from,
            envelopeBytes: plain,
            ack: () {
              if (!_up) return;
              ackMailbox([id]);
            },
          ),
        );
      } else if (!knownPeer) {
        // 对端未知(未配对/未入账):无论有无 fallback 令牌都【不 ack】。
        // 无 fallback 时根本没密钥可试;有 fallback 但解不开,可能是
        // 对方已用轮换令牌加密、配对入账后才解得开。保留在服务器,
        // 配对完成后下次拉取重试;若入账后仍解不开,走下面毒丸分支清理。
        // 静默保留(有无 fallback 策略一致):轮询每 15s 会再见到,
        // 报错只会刷屏。
        continue;
      } else {
        // 已知对端但令牌(含 fallback)全解不开:旧令牌邮件永不可解的
        // 毒丸。ack 丢弃防堵队/占邮箱配额,并报错让用户可见。
        _errors.add('邮箱消息解密失败(来自 ${_shortId(from)})');
        if (id > 0) ackIds.add(id);
      }
    }
    if (ackIds.isNotEmpty && generation == _generation) {
      ackMailbox(ackIds);
    }
  }

  /// E2E 上下文绑定:sender|recipient 进 AAD,密文被反射/重定向到
  /// 其他上下文时认证失败。
  List<int> _aad(String from, String to) => utf8.encode('ll-rc-v1|$from|$to');

  SecureCodec? _codecFor(String peerId) {
    final peer = store.getPeer(peerId);
    if (peer == null) return null;
    return SecureCodec(peer.token);
  }

  // ------------------------------------------------------------ 公共 API

  /// 订阅全部已配对设备的在线状态(配对变化后重新调用)。
  void subscribePeers() {
    if (!_up) return;
    _send({
      'type': 'subscribe',
      'ids': [for (final p in store.allPeers()) p.deviceId],
    });
  }

  /// 发送信令(内部加密,AAD 绑定收发双方)。
  Future<void> sendSignal(String toPeerId, Map<String, dynamic> payload) async {
    if (!_up) throw StateError('rendezvous not connected');
    final codec = _codecFor(toPeerId);
    if (codec == null) throw StateError('unknown peer $toPeerId');
    final packed = await codec.encrypt(
      utf8.encode(jsonEncode(payload)),
      aad: _aad(identity.deviceId, toPeerId),
    );
    _send({'type': 'signal', 'to': toPeerId, 'data': base64Encode(packed)});
  }

  /// 投递离线信封(内部加密,AAD 绑定收发双方)。
  /// 失败(未连接/未知对端)重试一次:旧版直接丢弃,邮箱满 + 链路僵死
  /// 叠加时消息会静默丢失。
  Future<void> pushMailbox(String toPeerId, List<int> envelopeBytes) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      if (!_up) {
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      final codec = _codecFor(toPeerId);
      if (codec == null) return;
      final packed = await codec.encrypt(
        envelopeBytes,
        aad: _aad(identity.deviceId, toPeerId),
      );
      _send({
        'type': 'mailbox_push',
        'to': toPeerId,
        'data': base64Encode(packed),
      });
      return;
    }
    _errors.add('离线邮箱投递失败(目标 $toPeerId)');
  }

  /// 拉取离线信封(mail 事件逐封到达;应用成功后调 mail.ack() 确认,
  /// 未 ack 的信封下次拉取会重投,应用层须幂等去重)。
  void fetchMailbox() {
    if (!_up) return;
    _send({'type': 'mailbox_fetch'});
  }

  void ackMailbox(List<int> ids) {
    _send({'type': 'mailbox_ack', 'ids': ids});
  }

  /// 注册移动推送令牌(FCM;服务器在收到发给本设备的离线信封时
  /// 代发唤醒通知,通知只含唤醒信号不含任何内容)。
  void registerPushToken(String token, String platform) {
    if (!_up) return;
    _send({'type': 'push_register', 'token': token, 'platform': platform});
  }

  Future<void> dispose() async {
    await stop();
    await _peerOnline.close();
    await _peerOnlineEx.close();
    await _peerOffline.close();
    await _signals.close();
    await _mail.close();
    await _connected.close();
    await _pairAnswers.close();
    await _errors.close();
  }
}

/// 为广播流补上"每位监听者各自的当前快照",但不把快照误发给已有监听者。
Stream<T> _withSnapshot<T>(Stream<T> source, Iterable<T> Function() snapshot) {
  return Stream<T>.multi((listener) {
    final sub = source.listen(
      listener.add,
      onError: listener.addError,
      onDone: listener.close,
    );
    listener.onCancel = sub.cancel;
    for (final value in List<T>.of(snapshot())) {
      listener.add(value);
    }
  }, isBroadcast: true);
}
