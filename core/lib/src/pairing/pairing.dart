import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:grpc/grpc.dart';
import 'package:uuid/uuid.dart';

import '../generated/littlelaw.pb.dart' as pb;
import '../generated/littlelaw.pbgrpc.dart' as pbg;
import '../crypto/ec_keys.dart' as ec;
import '../identity/identity.dart';
import '../worker/crypto_worker.dart';
import '../oob/blob.dart';
import '../store/store.dart';
import '../transport/auth.dart';
import '../transport/transport.dart';

/// 待用户批准的配对请求(UI 弹出 PIN 核对框)。
class PairRequestEvent {
  PairRequestEvent({
    required this.requestId,
    required this.requester,
    required this.pin,
    required this.host,
    required this.completer,
  });

  final String requestId;
  final pb.DeviceInfo requester;
  final String pin;
  final String host;
  final Completer<bool> completer;
}

/// 主动发起配对的结果。
class PairResult {
  PairResult.accepted({
    required this.peerInfo,
    required this.token,
    required this.observedFingerprint,
  }) : accepted = true,
       message = '';

  PairResult.rejected(this.message)
    : accepted = false,
      peerInfo = null,
      token = null,
      observedFingerprint = null;

  final bool accepted;
  final pb.DeviceInfo? peerInfo;
  final String? token;
  final String? observedFingerprint;
  final String message;
}

/// 两阶段提交的暂存条目:用户已同意、令牌已签发,等发起方签名确认。
class _StagedPairing {
  _StagedPairing({
    required this.peer,
    required this.token,
    required this.nonce,
    required this.expiresAt,
  });
  final Peer peer;
  final String token;
  final String nonce;
  final DateTime expiresAt;
}

/// 配对管理:实现 PairingService 服务端,同时提供主动配对客户端。
///
/// 信任模型:TOFU + SAS。双方各自用对方指纹算同一个 6 位 PIN 并肉眼核对,
/// 通过后两阶段提交:响应方先暂存,发起方核验 TLS 观测指纹与宣称一致后
/// 回发身份私钥签名确认,响应方验签通过才落库——发起方发现中间人而放弃时,
/// 响应方不会留下可被冒充的信任条目。
class PairingManager extends pbg.PairingServiceBase {
  PairingManager({
    required this.identity,
    required this.store,
    required this.grpcPort,
    this.requestTimeout = const Duration(seconds: 60),
  });

  final Identity identity;
  final Store store;
  final Duration requestTimeout;

  /// gRPC 服务端口。final 改可变:47520 被占退化随机端口时,
  /// 引擎在 serveEngine 成功后回填实际绑定端口(配对广播用)。
  int grpcPort;

  /// 配对关系变化回调(引擎用于同步中转服务器的订阅列表)。
  void Function()? onPeersChanged;

  /// 解绑完成回调（设备 ID、名称、是否由对端发起）。
  void Function(String deviceId, String deviceName, bool remote)? onPeerRemoved;

  /// 会话落库删除后回调，用于仅清理引擎收件目录内的附件。
  void Function(String deviceId, List<Message> messages)? onPeerDataWipe;

  void _notifyPeersChanged() => onPeersChanged?.call();

  /// 配对成功入库前清理上次解绑留下的墓碑系统消息
  /// (旧墓碑残留会在新会话顶部冒出"已与 X 解除配对…")。
  void _purgeTombstoneFor(String deviceId) {
    store.purgeTombstones(Store.convIdFor(identity.deviceId, deviceId));
  }

  /// 入账前统一校验(四条主动/带外入账路径共用):返回拒绝原因,null=通过。
  ///
  /// - deviceId 非空、非本机,且与预期目标一致(调用方有预期时);
  /// - 证书必须携带且 sha256(certDer)==宣称指纹(无证书旧包/旧版本
  ///   明确拒绝并提示升级重配,不再静默退化令牌派生);
  /// - 已有同 deviceId 的 peer 指纹不同则拒绝覆盖(与服务端
  ///   requestPair/pairWithTap 的 'fingerprint changed; unpair first'
  ///   同语义;指纹相同允许幂等重配)。
  String? _ingressRejection({
    required String deviceId,
    required String certFingerprint,
    required List<int> certDer,
    String? expectedDeviceId,
  }) {
    if (deviceId.isEmpty || deviceId == identity.deviceId) {
      return 'invalid peer device id';
    }
    if (expectedDeviceId != null &&
        expectedDeviceId.isNotEmpty &&
        deviceId != expectedDeviceId) {
      return 'peer device id mismatch';
    }
    if (certFingerprint.length != 64) {
      return 'invalid peer fingerprint';
    }
    if (certDer.isEmpty) {
      return 'peer cert missing; upgrade the other device and re-pair';
    }
    if (sha256.convert(certDer).toString() != certFingerprint) {
      return 'peer cert invalid';
    }
    final existing = store.getPeer(deviceId);
    if (existing != null && existing.certFingerprint != certFingerprint) {
      return 'fingerprint changed; unpair first';
    }
    return null;
  }

  static const _maxPending = 3;

  final _pending = <String, PairRequestEvent>{};
  final _staged = <String, _StagedPairing>{};
  final _requestsController = StreamController<PairRequestEvent>.broadcast();

  /// 每来源主机的请求频次(弹窗骚扰/槽位占满 DoS 防护)。
  final _requestRates = <String, List<int>>{};

  /// 配对请求事件(UI 监听并弹窗)。
  ///
  /// 订阅时先回放当前挂起的请求:broadcast 流不回放,UI 订阅晚于
  /// 请求到达(引擎重启/页面重建/弹窗监听重挂)时请求会静默丢失,
  /// 对方等到超时也看不到弹窗——桌面发起、对方不弹即此类。
  Stream<PairRequestEvent> get requests => Stream.multi((controller) {
    for (final event in _pending.values) {
      if (!event.completer.isCompleted) controller.add(event);
    }
    final sub = _requestsController.stream.listen(
      controller.add,
      onError: controller.addError,
    );
    controller.onCancel = () => sub.cancel();
  });

  /// 当前挂起的配对请求快照(UI 补弹/对账用)。
  List<PairRequestEvent> get pendingRequests => _pending.values
      .where((e) => !e.completer.isCompleted)
      .toList(growable: false);

  pb.DeviceInfo get myInfo => pb.DeviceInfo(
    deviceId: identity.deviceId,
    deviceName: identity.deviceName,
    platform: Identity.platformName(),
    certFingerprint: identity.fingerprint,
    port: grpcPort,
    protocolVersion: DiscoveryProtocol.version,
    deviceModel: identity.deviceModel,
    certDer: Identity.derOfCertPem(identity.certPem),
  );

  // ---------------------------------------------------------- 服务端

  bool _rateLimited(String host) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final list = (_requestRates[host] ??= <int>[])..add(now);
    list.removeWhere((t) => now - t > 30000); // 30s 窗口
    return list.length > 8;
  }

  @override
  Future<pb.PairResponse> requestPair(
    ServiceCall call,
    pb.PairRequest request,
  ) async {
    final requester = request.requester;
    final host = _remoteHost(call);
    // 基础校验。
    if (requester.deviceId.isEmpty ||
        requester.certFingerprint.length != 64 ||
        requester.deviceId == identity.deviceId) {
      return pb.PairResponse(accepted: false, message: 'invalid request');
    }
    if (requester.protocolVersion != DiscoveryProtocol.version) {
      return pb.PairResponse(
        accepted: false,
        message: 'protocol version mismatch',
      );
    }
    // 请求方证书必须携带且与宣称指纹一致(两阶段提交的验签依据)。
    final certDer = requester.certDer;
    if (certDer.isEmpty ||
        sha256.convert(certDer).toString() != requester.certFingerprint) {
      return pb.PairResponse(
        accepted: false,
        message: 'requester cert invalid',
      );
    }
    if (_rateLimited(host)) {
      return pb.PairResponse(accepted: false, message: 'too many requests');
    }

    _sweepStaged();
    // 先淘汰过期挂起,再查容量(顺序颠倒会让 stale 占据槽位)。
    _pending.removeWhere((_, e) => e.completer.isCompleted);
    if (_pending.length >= _maxPending) {
      return pb.PairResponse(accepted: false, message: 'too many pending');
    }
    // 同一设备重复请求:踢掉旧的,以新的为准。
    // 必须同时匹配证书指纹:否则任意未配对主机只要自报他人 deviceId 就能
    // 顶掉正在进行的配对(请求方被踢 → 配对被拒),而指纹校验在下面才做。
    final stale = _pending.entries
        .where(
          (e) =>
              e.value.requester.deviceId == requester.deviceId &&
              e.value.requester.certFingerprint == requester.certFingerprint,
        )
        .map((e) => e.key)
        .toList();
    for (final key in stale) {
      _pending.remove(key)?.completer.complete(false);
    }
    // requestId 冲突防护:同 ID 不同设备 → 拒绝,防"覆盖他人挂起请求 /
    // respond() 批准了覆盖者"的混乱代理。
    final conflict = _pending[request.requestId];
    if (request.requestId.isNotEmpty &&
        conflict != null &&
        conflict.requester.deviceId != requester.deviceId) {
      return pb.PairResponse(accepted: false, message: 'request id conflict');
    }
    // 已配对设备重新配对:指纹一致允许(幂等重配),指纹变化必须先解绑
    // (一次误点同意就静默替换指纹 = 身份劫持)。
    final existing = store.getPeer(requester.deviceId);
    if (existing != null &&
        existing.certFingerprint != requester.certFingerprint) {
      return pb.PairResponse(
        accepted: false,
        message: 'fingerprint changed; unpair first',
      );
    }

    final pin = Identity.computeSasPin(
      identity.fingerprint,
      requester.certFingerprint,
    );
    final event = PairRequestEvent(
      requestId: request.requestId.isNotEmpty
          ? request.requestId
          : const Uuid().v4(),
      requester: requester,
      pin: pin,
      host: host,
      completer: Completer<bool>(),
    );
    _pending[event.requestId] = event;
    _requestsController.add(event);

    var accepted = false;
    try {
      accepted = await event.completer.future.timeout(
        requestTimeout,
        onTimeout: () => false,
      );
    } finally {
      _pending.remove(event.requestId);
    }
    if (!accepted) {
      return pb.PairResponse(accepted: false, message: 'rejected or timeout');
    }

    // 批准:签发令牌并【暂存】(不落库)——等发起方 ConfirmPair 签名确认。
    final token = Auth.newToken();
    final nonce = Auth.newToken().substring(0, 32);
    _staged[event.requestId] = _StagedPairing(
      peer: Peer(
        deviceId: requester.deviceId,
        deviceName: requester.deviceName,
        platform: requester.platform,
        certFingerprint: requester.certFingerprint,
        token: token,
        deviceModel: requester.deviceModel,
        certDerBase64: base64Encode(certDer),
        lastHost: host,
        lastPort: requester.port,
        pairedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
      token: token,
      nonce: nonce,
      expiresAt: DateTime.now().add(const Duration(seconds: 30)),
    );
    return pb.PairResponse(
      accepted: true,
      responder: myInfo,
      sessionToken: token.codeUnits,
      confirmNonce: nonce,
    );
  }

  void _sweepStaged() {
    final now = DateTime.now();
    _staged.removeWhere((_, s) => s.expiresAt.isBefore(now));
  }

  /// 两阶段提交第二阶段:验签通过才落库。
  /// 签名内容 "pair-confirm-v1|requestId|nonce|responderFingerprint",
  /// 用请求时携带的证书公钥验——纯转发者没有发起方私钥,无法伪造。
  @override
  Future<pb.PairConfirmResponse> confirmPair(
    ServiceCall call,
    pb.PairConfirmRequest request,
  ) async {
    final staged = _staged[request.requestId];
    if (staged == null) {
      return pb.PairConfirmResponse(ok: false, message: 'no staged pairing');
    }
    if (request.requesterId != staged.peer.deviceId) {
      return pb.PairConfirmResponse(ok: false, message: 'requester mismatch');
    }
    final certDer = base64Decode(staged.peer.certDerBase64);
    final msg = ascii.encode(
      'pair-confirm-v1|${request.requestId}|${staged.nonce}|${identity.fingerprint}',
    );
    if (!await Identity.verifyWithCertDerAsync(
      certDer,
      msg,
      request.signature,
    )) {
      return pb.PairConfirmResponse(ok: false, message: 'bad signature');
    }
    // requestPair 时查过指纹变化,暂存窗口内仍可能被其他路径抢先入账
    // 同 deviceId 的异指纹条目——落库前复查,异指纹拒绝覆盖。
    final existing = store.getPeer(staged.peer.deviceId);
    if (existing != null &&
        existing.certFingerprint != staged.peer.certFingerprint) {
      return pb.PairConfirmResponse(
        ok: false,
        message: 'fingerprint changed; unpair first',
      );
    }
    // 落库令牌 = 轮换值(ECDH 派生),配对会话令牌不再兼任长期凭据。
    // 先轮换再移除暂存:轮换抛错时暂存仍在有效期内可重试。
    final rotated = await rotateSessionTokenAsync(staged.token, certDer);
    _staged.remove(request.requestId);
    final p = staged.peer;
    _purgeTombstoneFor(p.deviceId);
    store.upsertPeer(
      Peer(
        deviceId: p.deviceId,
        deviceName: p.deviceName,
        platform: p.platform,
        certFingerprint: p.certFingerprint,
        token: rotated,
        deviceModel: p.deviceModel,
        certDerBase64: p.certDerBase64,
        lastHost: p.lastHost,
        lastPort: p.lastPort,
        pairedAtMs: p.pairedAtMs,
      ),
    );
    _notifyPeersChanged();
    return pb.PairConfirmResponse(ok: true);
  }

  /// 发起方取消挂起的配对请求:完成对应的 completer 为拒绝。
  /// 未认证接口:只允许取消 requester_id 与挂起请求发起方一致的条目。
  @override
  Future<pb.PairCancelResponse> cancelPair(
    ServiceCall call,
    pb.PairCancelRequest request,
  ) async {
    final event = _pending[request.requestId];
    if (event != null && event.requester.deviceId == request.requesterId) {
      _pending.remove(request.requestId);
      event.completer.complete(false);
      return pb.PairCancelResponse(ok: true);
    }
    return pb.PairCancelResponse(ok: false);
  }

  @override
  Future<pb.UnpairResponse> unpair(
    ServiceCall call,
    pb.UnpairRequest request,
  ) async {
    final peer = Auth.verify(call, store);
    if (peer.deviceId != request.deviceId) {
      throw GrpcError.permissionDenied('device mismatch');
    }
    _wipePeer(peer.deviceId, remote: true);
    return pb.UnpairResponse(ok: true);
  }

  /// 本地信任、消息、会话水位与附件引用全部归零。不要在数据库里保留
  /// “解绑墓碑会话”：用户要求退出聊天并清空数据，提示由 PeerRemoved 事件
  /// 以 toast/对话框展示，而不是伪装成一条聊天消息。
  void _wipePeer(
    String deviceId, {
    bool queueNotice = false,
    bool remote = false,
  }) {
    final peer = store.getPeer(deviceId);
    final convId = Store.convIdFor(identity.deviceId, deviceId);
    final name = peer?.deviceName ?? deviceId.substring(0, 8);
    if (queueNotice && peer != null) {
      // 对端离线没收到通知:进 outbox,链路恢复后引擎补发 UnpairNotice。
      store.queueUnpairNotice(peer);
    }
    final removedMessages = store.deleteConversation(
      convId,
      purgeTombstones: true,
    );
    store.compactOps(deviceId, 1 << 62);
    store.removePeer(deviceId);
    store.removeFromAllGroups(deviceId);
    onPeerDataWipe?.call(deviceId, removedMessages);
    onPeerRemoved?.call(deviceId, name, remote);
  }

  /// 补发离线期间排队的解绑通知。
  ///
  /// 对方离线时 `unpairWith` 只能入箱;但本地随即删除了 peer 行,对方
  /// 连进来会被 `Auth.verify` 拒绝,`onSessionUp` 永远不会为该 peer 触发
  /// ——旧实现的"链路恢复后补发"是死代码。这里用出箱里保存的地址 +
  /// 指纹 pin + 旧令牌【主动拨回去】调用 Unpair,成功才清箱。
  Future<void> flushUnpairOutbox() async {
    if (_disposed) return;
    for (final entry in store.unpairOutbox()) {
      if (_disposed) return;
      // 已重新配对:旧解绑通知作废,清箱不发。
      if (store.getPeer(entry.deviceId) != null) {
        store.clearUnpairNotice(entry.deviceId);
        continue;
      }
      final host = entry.lastHost;
      final port = entry.lastPort;
      if (host == null || host.isEmpty || port == null) continue;
      final ch = PeerChannel.connect(
        host: host,
        port: port,
        pinnedFingerprint: entry.certFingerprint,
        selfCertPem: identity.certPem,
      );
      try {
        final client = pbg.PairingServiceClient(ch.channel);
        await client
            .unpair(
              pb.UnpairRequest(deviceId: identity.deviceId),
              options: CallOptions(
                metadata: Auth.metadata(identity.deviceId, entry.token),
                timeout: const Duration(seconds: 10),
              ),
            )
            .timeout(const Duration(seconds: 15));
        if (_disposed) return;
        store.clearUnpairNotice(entry.deviceId);
      } catch (_) {
        // 仍不可达:留在箱里,下个周期再试(地址会被发现层刷新)。
      } finally {
        await ch.shutdown();
      }
    }
  }

  /// 应用对端经信封送达的解绑通知(幂等:对端已不在 peers 表时跳过)。
  void applyRemoteUnpair(String peerId) {
    if (store.getPeer(peerId) == null) return;
    _wipePeer(peerId, queueNotice: false, remote: true);
  }

  /// 解除配对(双端):本地立即清除 + 通知对方(离线进 outbox 补发)。
  ///
  /// 顺序不能反:旧版先拨对方再本地清,且 RPC 无超时——对方离线
  /// (手机关 Wi-Fi)时连接长时间挂起,本地会话窗口一直不移除,
  /// 直到对方重连才突然消失。先入箱+本地清,再限时通知,成功清箱。
  Future<void> unpairWith(Peer peer) async {
    _wipePeer(peer.deviceId, queueNotice: true);
    final ch = PeerChannel.connect(
      host: peer.lastHost ?? '',
      port: peer.lastPort ?? grpcPort,
      pinnedFingerprint: peer.certFingerprint,
      selfCertPem: identity.certPem,
    );
    try {
      final client = pbg.PairingServiceClient(ch.channel);
      await client
          .unpair(
            pb.UnpairRequest(deviceId: identity.deviceId),
            options: CallOptions(
              metadata: Auth.metadata(identity.deviceId, peer.token),
              timeout: const Duration(seconds: 5),
            ),
          )
          .timeout(const Duration(seconds: 8));
      store.clearUnpairNotice(peer.deviceId);
    } catch (_) {
      // 对方不在线:留在 outbox,发现/定时补发。
    } finally {
      await ch.shutdown();
    }
  }

  // ---------------------------------------------------------- 客户端

  /// 用户响应配对请求(UI 调用)。
  void respond(String requestId, bool accept) {
    final event = _pending.remove(requestId);
    event?.completer.complete(accept);
  }

  /// 挂起的主动配对请求:目标设备 ID → (requestId, host, port)。
  final _outgoingRequests = <String, (String, String, int)>{};

  /// 主动向发现的设备发起配对。
  ///
  /// 返回的 PIN 需展示给用户,与对端弹窗中的 PIN 核对一致后再让对方点同意。
  Future<PairResult> requestPairWith(
    String host,
    int port, {
    String? targetDeviceId,
    String? expectedFingerprint,
  }) async {
    final requestId = const Uuid().v4();
    if (targetDeviceId != null && targetDeviceId.isNotEmpty) {
      _outgoingRequests[targetDeviceId] = (requestId, host, port);
    }
    try {
      final ch = PeerChannel.connect(
        host: host,
        port: port,
        selfCertPem: identity.certPem,
      );
      try {
        final client = pbg.PairingServiceClient(ch.channel);
        final resp = await client.requestPair(
          pb.PairRequest(requester: myInfo, requestId: requestId),
          options: CallOptions(
            timeout: requestTimeout + const Duration(seconds: 5),
          ),
        );
        final observed = ch.observedFingerprint;
        if (!resp.accepted) {
          return PairResult.rejected(resp.message);
        }
        // 发现层(签名宣告)给出的指纹才是信任锚:TLS 观测值必须与它一致。
        // 只比对响应体自报的 responder.certFingerprint 会形成循环自证——
        // ARP 欺骗的中间人可以把自己的指纹塞进响应体,同时让两端的 PIN
        // 仍由真实指纹算出并显示一致。
        if (expectedFingerprint != null &&
            expectedFingerprint.isNotEmpty &&
            observed != expectedFingerprint) {
          return PairResult.rejected(
            'peer certificate does not match discovery, possible MITM',
          );
        }
        if (observed == null || observed != resp.responder.certFingerprint) {
          // TLS 观测指纹与宣称指纹不一致:中间人嫌疑,拒绝并【不确认】,
          // 响应方暂存条目超时作废,不会单边入账。
          return PairResult.rejected('fingerprint mismatch, possible MITM');
        }
        // 入账校验(deviceId 与发现目标绑定 / 证书与指纹自洽 / 已有
        // 同 ID 异指纹拒绝覆盖)必须在 ConfirmPair 之前:确认后响应方
        // 即落库,本地再拒绝会留下单边信任条目。
        final rejection = _ingressRejection(
          deviceId: resp.responder.deviceId,
          certFingerprint: resp.responder.certFingerprint,
          certDer: resp.responder.certDer,
          expectedDeviceId: targetDeviceId,
        );
        if (rejection != null) {
          return PairResult.rejected(rejection);
        }
        // 指纹核验通过:两阶段提交第二阶段——签名确认。
        final msg = ascii.encode(
          'pair-confirm-v1|$requestId|${resp.confirmNonce}|${resp.responder.certFingerprint}',
        );
        final sig = await identity.signMessageAsync(msg);
        final confirm = await client.confirmPair(
          pb.PairConfirmRequest(
            requestId: requestId,
            requesterId: identity.deviceId,
            signature: sig,
          ),
          options: CallOptions(timeout: const Duration(seconds: 10)),
        );
        if (!confirm.ok) {
          return PairResult.rejected('confirm failed: ${confirm.message}');
        }
        final offerToken = String.fromCharCodes(resp.sessionToken);
        // 本地入账:令牌轮换为 ECDH 派生值(与响应方落库值一致)。
        final rotated = await rotateSessionTokenAsync(
          offerToken,
          resp.responder.certDer,
        );
        final r = resp.responder;
        _purgeTombstoneFor(r.deviceId);
        store.upsertPeer(
          Peer(
            deviceId: r.deviceId,
            deviceName: r.deviceName,
            platform: r.platform,
            certFingerprint: r.certFingerprint,
            token: rotated,
            deviceModel: r.deviceModel,
            certDerBase64: base64Encode(r.certDer),
            lastHost: host,
            lastPort: port,
            pairedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        _notifyPeersChanged();
        return PairResult.accepted(
          peerInfo: r,
          token: rotated,
          observedFingerprint: observed,
        );
      } finally {
        await ch.shutdown();
      }
    } finally {
      // 取消后用户可能立即重试:旧请求的 finally 只能清理它自己登记的
      // requestId。若无条件按 deviceId 删除,会把第二次请求刚写入的条目
      // 吃掉,导致第二次 cancelOutgoingRequest 找不到目标并一直等 RPC 超时。
      if (targetDeviceId != null) {
        final active = _outgoingRequests[targetDeviceId];
        if (active != null && active.$1 == requestId) {
          _outgoingRequests.remove(targetDeviceId);
        }
      }
    }
  }

  /// 主动方取消挂起的配对请求:通知对端完成挂起的 requestPair 为拒绝。
  /// 若对端恰好刚同意(竞态),调用方应再执行一次解绑回滚。
  Future<void> cancelOutgoingRequest(String targetDeviceId) async {
    final active = _outgoingRequests.remove(targetDeviceId);
    if (active == null) return;
    final (requestId, host, port) = active;
    final ch = PeerChannel.connect(
      host: host,
      port: port,
      selfCertPem: identity.certPem,
    );
    try {
      final client = pbg.PairingServiceClient(ch.channel);
      await client.cancelPair(
        pb.PairCancelRequest(
          requestId: requestId,
          requesterId: identity.deviceId,
        ),
        options: CallOptions(timeout: const Duration(seconds: 8)),
      );
    } catch (_) {
      // 对方不可达:其挂起请求最终会随超时作废,双方都不会入账。
    } finally {
      await ch.shutdown();
    }
  }

  /// 主动方在配对界面展示的 PIN(与对端弹窗同源)。
  String pinFor(String peerFingerprint) =>
      Identity.computeSasPin(identity.fingerprint, peerFingerprint);

  // ---------------------------------------------------------- OOB 引导包配对

  String? _pendingOfferToken;
  DateTime? _pendingOfferAt;

  /// (邀请方)开始一次远程邀请:生成共享令牌,由 app 层组装 offer 引导包
  /// (经二维码/NFC/复制粘贴带外传递)。令牌内存暂存,10 分钟有效。
  String beginRemoteOffer() {
    _pendingOfferToken = Auth.newToken();
    _pendingOfferAt = DateTime.now();
    return _pendingOfferToken!;
  }

  /// (受邀方)应用对方的 offer 引导包:信任对方并入账。
  /// 引导包经带外通道到达,指纹即为信任锚,无需 PIN。
  Peer acceptRemoteOffer(
    OobBlob blob, {
    Duration maxAge = const Duration(minutes: 10),
  }) {
    if (!blob.isOffer) throw ArgumentError('不是 offer 引导包');
    if (blob.age > maxAge) throw StateError('引导包已过期,请对方重新生成');
    if (blob.deviceId == identity.deviceId) {
      throw StateError('不能与本机配对');
    }
    // 入账校验:证书必须携带且与指纹自洽(旧包无证书明确失败,请对方
    // 升级后重新生成);已有同 ID 异指纹拒绝覆盖。校验不过不暂存令牌。
    final rejection = _ingressRejection(
      deviceId: blob.deviceId,
      certFingerprint: blob.fingerprint,
      certDer: blob.certDer,
    );
    if (rejection != null) throw StateError(rejection);
    return _finishAcceptOffer(
      blob,
      rotateSessionToken(blob.token, blob.certDer),
    );
  }

  /// 异步版(worker 池 ECDH):生产路径用这个。
  Future<Peer> acceptRemoteOfferAsync(
    OobBlob blob, {
    Duration maxAge = const Duration(minutes: 10),
  }) async {
    if (!blob.isOffer) throw ArgumentError('不是 offer 引导包');
    if (blob.age > maxAge) throw StateError('引导包已过期,请对方重新生成');
    if (blob.deviceId == identity.deviceId) {
      throw StateError('不能与本机配对');
    }
    final rejection = _ingressRejection(
      deviceId: blob.deviceId,
      certFingerprint: blob.fingerprint,
      certDer: blob.certDer,
    );
    if (rejection != null) throw StateError(rejection);
    final rotated = await rotateSessionTokenAsync(blob.token, blob.certDer);
    return _finishAcceptOffer(blob, rotated);
  }

  Peer _finishAcceptOffer(OobBlob blob, String rotatedToken) {
    final peer = _peerFromBlob(blob, rotatedToken);
    // 受邀方记住 offer 令牌:若邀请方地址可达,用它自动回传应答。
    _pendingOfferTokenForDelivery = blob.token;
    _purgeTombstoneFor(peer.deviceId);
    store.upsertPeer(peer);
    _notifyPeersChanged();
    return peer;
  }

  Peer _peerFromBlob(OobBlob blob, String rotatedToken) => Peer(
    deviceId: blob.deviceId,
    deviceName: blob.deviceName,
    platform: blob.platform,
    certFingerprint: blob.fingerprint,
    token: rotatedToken,
    deviceModel: blob.deviceModel,
    certDerBase64: base64Encode(blob.certDer),
    pairedAtMs: DateTime.now().millisecondsSinceEpoch,
  );

  /// (邀请方)应用对方的 answer 引导包:校验令牌回显后入账。
  Peer acceptRemoteAnswer(OobBlob blob) {
    _validateAnswer(blob);
    return _finishAcceptAnswer(
      blob,
      rotateSessionToken(blob.token, blob.certDer),
    );
  }

  /// 异步版(worker 池 ECDH):生产路径用这个。
  Future<Peer> acceptRemoteAnswerAsync(OobBlob blob) async {
    _validateAnswer(blob);
    final rotated = await rotateSessionTokenAsync(blob.token, blob.certDer);
    return _finishAcceptAnswer(blob, rotated);
  }

  void _validateAnswer(OobBlob blob) {
    if (!blob.isAnswer) throw ArgumentError('不是 answer 引导包');
    if (blob.deviceId == identity.deviceId) {
      throw StateError('不能与本机配对');
    }
    final pending = _pendingOfferToken;
    final at = _pendingOfferAt;
    if (pending == null || at == null) {
      throw StateError('没有进行中的邀请,请先生成 offer');
    }
    if (DateTime.now().difference(at) > const Duration(minutes: 10)) {
      _pendingOfferToken = null;
      throw StateError('邀请已过期,请重新生成');
    }
    // 令牌原样回显 = 对方确实持有了我们的 offer(带外往返证明)。常量时间比较。
    if (!Auth.constantTimeEquals(blob.token, pending)) {
      throw StateError('令牌回显不匹配,这不是本次邀请的应答');
    }
    // 入账校验在消费邀请令牌之前:校验失败(如指纹变更需先解绑、
    // 旧包无证书)不烧掉本次邀请,处理后可用同一应答重试。
    final rejection = _ingressRejection(
      deviceId: blob.deviceId,
      certFingerprint: blob.fingerprint,
      certDer: blob.certDer,
    );
    if (rejection != null) throw StateError(rejection);
  }

  Peer _finishAcceptAnswer(OobBlob blob, String rotatedToken) {
    final peer = _peerFromBlob(blob, rotatedToken);
    _pendingOfferToken = null;
    _pendingOfferAt = null;
    _purgeTombstoneFor(peer.deviceId);
    store.upsertPeer(peer);
    _notifyPeersChanged();
    return peer;
  }

  /// 放弃进行中的邀请。
  void cancelRemoteOffer() {
    _pendingOfferToken = null;
    _pendingOfferAt = null;
  }

  // ---------------------------------------------------------- 一碰/一扫配对

  String? _tapToken;
  DateTime? _tapTokenAt;

  /// 有效窗口内的一次性物理通道令牌。
  static const _tapTokenTtl = Duration(minutes: 2);

  /// 开启免 PIN 配对窗口:生成 tap 令牌(随二维码/NFC 载荷带外传递)。
  /// 窗口期(2 分钟)内对方凭此令牌可完成配对;超时自动失效。
  String generateTapToken() {
    _tapToken = Auth.newToken();
    _tapTokenAt = DateTime.now();
    return _tapToken!;
  }

  /// 关闭免 PIN 配对窗口:撤销当前 tap 令牌,已展示载荷立即失效。
  void revokeTapToken() {
    _tapToken = null;
    _tapTokenAt = null;
  }

  bool _checkTapToken(String token) {
    final t = _tapToken;
    final at = _tapTokenAt;
    if (t == null || at == null) return false;
    if (DateTime.now().difference(at) > _tapTokenTtl) return false;
    return Auth.constantTimeEquals(token, t);
  }

  @override
  Future<pb.TapPairResponse> pairWithTap(
    ServiceCall call,
    pb.TapPairRequest request,
  ) async {
    final requester = request.requester;
    if (requester.deviceId.isEmpty ||
        requester.certFingerprint.length != 64 ||
        requester.deviceId == identity.deviceId ||
        requester.protocolVersion != DiscoveryProtocol.version) {
      return pb.TapPairResponse(accepted: false, message: 'invalid request');
    }
    // 证书 DER 必须与宣称指纹一致:否则持有 tap 令牌的人可以填受害设备的
    // deviceId/指纹、配自己的证书,覆盖已有 peer 的令牌 = 身份劫持。
    final tapCertDer = requester.certDer;
    if (tapCertDer.isEmpty ||
        sha256.convert(tapCertDer).toString() != requester.certFingerprint) {
      return pb.TapPairResponse(
        accepted: false,
        message: 'requester cert invalid',
      );
    }
    if (!_checkTapToken(request.tapToken)) {
      return pb.TapPairResponse(
        accepted: false,
        message: 'tap token invalid or expired',
      );
    }
    // 指纹变化防护:已配对 deviceId 重新 tap 必须先解绑。
    final existing = store.getPeer(requester.deviceId);
    if (existing != null &&
        existing.certFingerprint != requester.certFingerprint) {
      return pb.TapPairResponse(
        accepted: false,
        message: 'fingerprint changed; unpair first',
      );
    }
    final offerToken = Auth.newToken();
    // 先轮换再作废一次性令牌:轮换抛错时窗口未被烧掉。
    final rotated = await rotateSessionTokenAsync(
      offerToken,
      requester.certDer,
    );
    // 一次性:用后立即作废。
    _tapToken = null;
    _tapTokenAt = null;

    // 落库令牌 = ECDH 轮换值;响应里仍回原始 offer 令牌,对方轮换后一致。
    _purgeTombstoneFor(requester.deviceId);
    store.upsertPeer(
      Peer(
        deviceId: requester.deviceId,
        deviceName: requester.deviceName,
        platform: requester.platform,
        certFingerprint: requester.certFingerprint,
        token: rotated,
        deviceModel: requester.deviceModel,
        certDerBase64: base64Encode(requester.certDer),
        lastHost: _remoteHost(call),
        lastPort: requester.port,
        pairedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    _notifyPeersChanged();
    return pb.TapPairResponse(
      accepted: true,
      responder: myInfo,
      sessionToken: offerToken.codeUnits,
    );
  }

  /// (读取方)一碰/一扫配对:连接载荷中的地址,出示 tap 令牌。
  /// [expectedFingerprint] 来自二维码/NFC 载荷(展示方证书指纹):
  /// 连接直接 pin 到该指纹——中间人无法在免 PIN 通道里冒充展示方。
  /// [expectedDeviceId] 同样来自载荷:响应 deviceId 必须与之一致,
  /// 防展示方(或持有其证书者)把入账条目写到他人 deviceId 名下。
  Future<PairResult> pairViaTap(
    String host,
    int port,
    String tapToken,
    String expectedFingerprint, {
    String? expectedDeviceId,
  }) async {
    final ch = PeerChannel.connect(
      host: host,
      port: port,
      pinnedFingerprint: expectedFingerprint,
      selfCertPem: identity.certPem,
    );
    try {
      final client = pbg.PairingServiceClient(ch.channel);
      final resp = await client.pairWithTap(
        pb.TapPairRequest(requester: myInfo, tapToken: tapToken),
        options: CallOptions(timeout: const Duration(seconds: 15)),
      );
      final observed = ch.observedFingerprint;
      if (!resp.accepted) return PairResult.rejected(resp.message);
      if (observed == null || observed != resp.responder.certFingerprint) {
        return PairResult.rejected('fingerprint mismatch, possible MITM');
      }
      if (expectedFingerprint.isNotEmpty &&
          resp.responder.certFingerprint != expectedFingerprint) {
        return PairResult.rejected('fingerprint mismatch, possible MITM');
      }
      // 入账校验:deviceId 与载荷绑定 / 证书与指纹自洽 / 已有同 ID
      // 异指纹拒绝覆盖。注意 tap 为单阶段:展示方此时已落库,本地
      // 拒绝只能防本机条目被覆盖,无法回滚对方(其窗口本就是同意)。
      final rejection = _ingressRejection(
        deviceId: resp.responder.deviceId,
        certFingerprint: resp.responder.certFingerprint,
        certDer: resp.responder.certDer,
        expectedDeviceId: expectedDeviceId,
      );
      if (rejection != null) return PairResult.rejected(rejection);
      final offerToken = String.fromCharCodes(resp.sessionToken);
      final rotated = await rotateSessionTokenAsync(
        offerToken,
        resp.responder.certDer,
      );
      final r = resp.responder;
      _purgeTombstoneFor(r.deviceId);
      store.upsertPeer(
        Peer(
          deviceId: r.deviceId,
          deviceName: r.deviceName,
          platform: r.platform,
          certFingerprint: r.certFingerprint,
          token: rotated,
          deviceModel: r.deviceModel,
          certDerBase64: base64Encode(r.certDer),
          lastHost: host,
          lastPort: port,
          pairedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      _notifyPeersChanged();
      return PairResult.accepted(
        peerInfo: r,
        token: rotated,
        observedFingerprint: observed,
      );
    } finally {
      await ch.shutdown();
    }
  }

  // ---------------------------------------------------- 应答自动回传

  /// 收到的远程应答(answer 引导包编码串),由 app 层应用到 WebRTC。
  final _answerDeliveries = StreamController<String>.broadcast();
  Stream<String> get answerDeliveries => _answerDeliveries.stream;

  /// 当前进行中的远程邀请令牌(供中转服务器回退解密受邀方应答)。
  String? get pendingRemoteOfferToken => _pendingOfferToken;

  /// 受邀方暂存的 offer 令牌(应答回传加密用;暴露给中转客户端)。
  String? get pendingDeliveryToken => _pendingOfferTokenForDelivery;

  /// 注入一份经任意通道到达的远程应答(统一走 WebRTC 应用路径)。
  void noteRemoteAnswer(String answerBlob) => _answerDeliveries.add(answerBlob);

  @override
  Future<pb.DeliverAnswerResponse> deliverAnswer(
    ServiceCall call,
    pb.DeliverAnswerRequest request,
  ) async {
    final pending = _pendingOfferToken;
    final at = _pendingOfferAt;
    if (pending == null ||
        at == null ||
        DateTime.now().difference(at) > const Duration(minutes: 10)) {
      return pb.DeliverAnswerResponse(
        ok: false,
        message: 'no pending invite or expired',
      );
    }
    // offer_token = 持有邀请二维码的物理证明。
    if (!Auth.constantTimeEquals(request.offerToken, pending)) {
      return pb.DeliverAnswerResponse(ok: false, message: 'token mismatch');
    }
    // 只验证应答包格式合法,不做入账/消费——入账与链路建立统一由
    // WebRTC 层经 answerDeliveries 事件一次性完成(避免双重消费令牌)。
    try {
      OobBlob.decode(request.answerBlob);
    } catch (e) {
      return pb.DeliverAnswerResponse(ok: false, message: '$e');
    }
    _answerDeliveries.add(request.answerBlob);
    return pb.DeliverAnswerResponse(ok: true);
  }

  /// (受邀方)把 answer 引导包自动回传给邀请方。
  /// [inviterFingerprint] 邀请方证书指纹(来自 offer 引导包):回传连接
  /// 必须 pin 到它——offer 令牌是共享秘密,发给任意 TLS 终结者会被截获
  /// 并注入伪造 answer。
  Future<void> deliverAnswerTo(
    String host,
    int port,
    String answerBlob,
    String inviterFingerprint,
  ) async {
    final ch = PeerChannel.connect(
      host: host,
      port: port,
      pinnedFingerprint: inviterFingerprint.isEmpty ? null : inviterFingerprint,
      selfCertPem: identity.certPem,
    );
    try {
      final client = pbg.PairingServiceClient(ch.channel);
      final pending = _pendingOfferTokenForDelivery ?? '';
      final resp = await client.deliverAnswer(
        pb.DeliverAnswerRequest(
          requester: myInfo,
          offerToken: pending,
          answerBlob: answerBlob,
        ),
        options: CallOptions(timeout: const Duration(seconds: 15)),
      );
      if (!resp.ok) throw StateError(resp.message);
    } finally {
      await ch.shutdown();
    }
  }

  /// 受邀方侧暂存:加入邀请时收到的 offer 令牌(deliverAnswerTo 出示用)。
  String? _pendingOfferTokenForDelivery;

  String _remoteHost(ServiceCall call) {
    // 真实调用方地址(用于限流键与 lastHost)。`:authority` 是客户端拨号
    // 的目标地址(即本机自己),拿它做限流键会让所有来源共用一个桶,
    // 任意主机 9 个请求即可锁死全设备配对。
    final remote = call.remoteAddress;
    if (remote != null) return remote.address;
    final authority = call.clientMetadata?[':authority'];
    if (authority == null) return '';
    final idx = authority.lastIndexOf(':');
    return idx > 0 ? authority.substring(0, idx) : authority;
  }

  bool _disposed = false;

  Future<void> dispose() async {
    _disposed = true;
    for (final e in _pending.values) {
      e.completer.complete(false);
    }
    _pending.clear();
    await _answerDeliveries.close();
    await _requestsController.close();
  }

  // ---------------------------------------------------- 令牌轮换

  /// 配对令牌轮换:sha256("ll-token-v2|" + ECDH(我方私钥, 对方证书公钥)
  /// + "|" + 原令牌)。双方各自独立计算结果一致(对称 ECDH),
  /// 纯截获 QR/令牌的攻击者没有身份私钥,推不出轮换值——
  /// 带外泄露的令牌不再等于长期会话凭据。
  ///
  /// 对方证书缺失或解析失败时【抛错】,绝不退化为
  /// sha256("ll-token-v2|"+原令牌):退化值可由任何截获带外令牌者
  /// 独立算出,等于把长期凭据直接交给截获者。旧版无证书引导包/
  /// 旧版本对端必须升级后重新配对,失败须对用户可见。
  String rotateSessionToken(String offerToken, List<int> peerCertDer) {
    if (peerCertDer.isEmpty) {
      throw ArgumentError(
        'peer cert missing; upgrade the other device and re-pair',
      );
    }
    final Uint8List shared;
    try {
      shared = ec.ecdhSharedSecret(identity.keyPem, peerCertDer);
    } catch (e) {
      throw StateError('peer cert invalid; cannot derive session token: $e');
    }
    return _rotatedToken(offerToken, shared);
  }

  /// 异步版:ECDH 在 worker 池执行,结果与同步版逐字节一致。
  Future<String> rotateSessionTokenAsync(
    String offerToken,
    List<int> peerCertDer,
  ) async {
    if (peerCertDer.isEmpty) {
      throw ArgumentError(
        'peer cert missing; upgrade the other device and re-pair',
      );
    }
    final Uint8List shared;
    try {
      shared = await CryptoWorker.ecdh(identity.keyPem, peerCertDer);
    } catch (e) {
      throw StateError('peer cert invalid; cannot derive session token: $e');
    }
    return _rotatedToken(offerToken, shared);
  }

  String _rotatedToken(String offerToken, Uint8List shared32) {
    final material = [...shared32, ...utf8.encode('|$offerToken')];
    return sha256.convert(utf8.encode('ll-token-v2|') + material).toString();
  }
}

/// 大整数转定长字节(高位补零)。
Uint8List bigToFixedBytes(BigInt v, int length) {
  var hex = v.toRadixString(16);
  if (hex.length.isOdd) hex = '0$hex';
  final raw = Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
  if (raw.length > length) {
    return Uint8List.fromList(raw.sublist(raw.length - length));
  }
  final out = Uint8List(length);
  out.setRange(length - raw.length, length, raw);
  return out;
}

/// 发现层协议常量(避免循环依赖)。
class DiscoveryProtocol {
  /// v2:发现层宣告强制签名 + 时间戳新鲜度校验(v1 明文已弃用)。
  static const version = '2';
}
