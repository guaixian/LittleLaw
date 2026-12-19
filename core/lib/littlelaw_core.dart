/// LittleLaw 核心引擎:局域网 NoServer 端到端加密通讯。
///
/// 架构:
///  - 每个设备 = gRPC Server + Client,固定端口,TLS + 证书指纹 pinning;
///  - 发现:UDP 组播 + 子网扫描;
///  - 配对:TOFU + 6 位 PIN(SAS)人工核对,签发共享会话令牌;
///  - 同步:1:1 会话 ops 日志 + Lamport 时钟,删除双端同步(Telegram 模式);
///  - 文件:元数据走消息通道,数据由接收方拉取,断点续传 + SHA-256 校验。
library littlelaw_core;

import 'dart:async';
import 'dart:io';
import 'package:grpc/grpc.dart';
import 'package:uuid/uuid.dart';

import 'src/discovery/discovery.dart';
import 'src/generated/littlelaw.pb.dart' as pb;
import 'src/crypto/file_vault.dart';
import 'src/identity/identity.dart';
import 'src/net/upnp.dart';
import 'src/oob/blob.dart';
import 'src/oob/lan_oob.dart';
import 'src/pairing/pairing.dart';
import 'src/rendezvous/rendezvous.dart';
import 'src/store/store.dart';
import 'src/sync/sync_engine.dart';
import 'src/transfer/transfer.dart';
import 'src/transport/transport.dart';

export 'src/discovery/discovery.dart' show DiscoveredDevice;
export 'src/identity/identity.dart' show Identity;
export 'src/oob/blob.dart' show OobBlob;
export 'src/oob/base45.dart' show Base45;
export 'src/oob/lan_oob.dart' show LanOobPayload;
export 'src/oob/qr_chunker.dart' show QrChunker, QrReassembler;
export 'src/rendezvous/rendezvous.dart'
    show
        RendezvousClient,
        RendezvousSignal,
        RendezvousMail,
        RendezvousPeerOnline;
export 'src/net/upnp.dart' show UpnpMapper;
export 'src/pairing/pairing.dart' show PairRequestEvent, PairResult;
export 'src/store/store.dart' show Message, Peer, Store, Group, ConvSummary;
export 'src/crypto/backup_codec.dart' show BackupCodec;
export 'src/crypto/file_vault.dart' show FileVault;
export 'src/sync/sync_engine.dart'
    show
        EngineEvent,
        PeerLinkKind,
        MessageAdded,
        MessagesDeleted,
        ClipboardReceived,
        PeerStatusChanged,
        PeerRemoved,
        FileMessageArrived,
        FileCancelled,
        FileFetchRequested,
        FileDataReceived,
        FileDataAcked,
        CallOfferReceived,
        CallAnswerReceived,
        CallCandidateReceived,
        CallEndReceived,
        GroupSynced,
        ReceiptsUpdated,
        ReactionsChanged,
        ProfileUpdated,
        MessageStateChanged;
export 'src/generated/littlelaw.pb.dart'
    show
        Envelope,
        LinkAuth,
        CallOffer,
        CallAnswer,
        CallCandidate,
        CallEnd,
        GroupSync,
        ReadReceipt,
        ReactionUpdate;
export 'src/transport/auth.dart' show Auth;
export 'src/transfer/transfer.dart' show TransferProgress;
export 'src/worker/worker_pool.dart'
    show
        WorkerPool,
        WorkerJob,
        WorkerQueueFullException,
        WorkerCancelledException,
        WorkerTaskException;
export 'src/worker/crypto_worker.dart' show CryptoWorker;
export 'src/native/native_crypto.dart' show NativeCrypto, nativeCryptoStatus;
export 'src/worker/llbench.dart' show BenchResult, runLlBench;

/// 引擎门面:Flutter UI 只与这个类交互。
class LittleLawEngine {
  LittleLawEngine._({
    required this.identity,
    required this.store,
    required this.discovery,
    required this.pairing,
    required this.sync,
    required this.transfer,
    required this.grpcPort,
    required Server server,
    required this.requestedGrpcPort,
    required this.dataDir,
  }) : _server = server;

  /// 固定协议端口(正式部署时全端一致)。
  static const defaultGrpcPort = 47520;

  final Identity identity;
  final Store store;
  final DiscoveryService discovery;
  final PairingManager pairing;
  final SyncEngine sync;
  final TransferManager transfer;

  /// 当前实际监听端口。监听自愈重启后可能变化,发现宣告与配对
  /// myInfo 必须同步到这个值,不能继续广播旧端口。
  int grpcPort;

  /// 启动时请求的端口(正式部署为固定 47520,测试为 0)。
  final int requestedGrpcPort;
  final String dataDir;
  Server _server;
  bool _disposed = false;
  Future<bool>? _listenerRecovery;
  Timer? _listenerWatchdog;

  /// 可选的中转服务器客户端(配置了 rendezvousUrl 才存在)。
  RendezvousClient? rendezvous;

  /// UPnP 映射器(实例化:静态状态在双实例下会互删映射)。
  final UpnpMapper _upnp = UpnpMapper();

  StreamSubscription<DiscoveredDevice>? _discoverySub;
  StreamSubscription<String>? _discoveryExpiredSub;
  StreamSubscription<String>? _peerOfflineSub;
  Timer? _unpairRetryTimer;
  Timer? _unpairInitialTimer;

  // ------------------------------------------------------------ 生命周期

  /// 启动引擎:加载身份 → 开库 → 起服务 → 开发现 → 恢复会话。
  ///
  /// [grpcPort] 传 0 时由系统分配(同机多实例测试用),正式部署用固定端口。
  static Future<LittleLawEngine> start({
    required String dataDir,
    int grpcPort = defaultGrpcPort,
    int discoveryPort = DiscoveryService.defaultDiscoveryPort,
    String? deviceName,
    String? deviceModel,
    List<String> discoveryTargets = const [],
    bool includeLoopbackScan = false,
    bool autoAcceptFiles = true,
    String? rendezvousUrl,
    bool upnpEnabled = false,
    bool encryptFilesAtRest = false,
  }) async {
    final identity = await Identity.loadOrCreate(
      dataDir,
      deviceName: deviceName,
      deviceModel: deviceModel,
    );

    final store = Store()..open('$dataDir/littlelaw.db');
    SyncEngine? sync;
    PairingManager? pairing;
    TransferManager? transfer;
    Server? server;
    try {
      // 引擎注入本机 ID(群收件人过滤)。
      store.selfDeviceId = identity.deviceId;
      sync = SyncEngine(identity: identity, store: store);
      pairing = PairingManager(
        identity: identity,
        store: store,
        grpcPort: grpcPort,
      );
      // 落盘加密(可选):收到的文件以密文按设备/类型分目录存放。
      final vault = encryptFilesAtRest ? await FileVault.open(dataDir) : null;
      transfer = TransferManager(
        identity: identity,
        store: store,
        sync: sync,
        inboxDir: '$dataDir/inbox',
        autoAcceptFiles: autoAcceptFiles,
        vault: vault,
      );

      // 固定端口绑定失败先短暂重试:旧进程/旧引擎刚退出时端口可能
      // 还在释放,一失败就退化随机端口会让对端缓存的固定端口失效,
      // 也掩盖真实绑定错误。重试仍失败才退化系统分配端口。
      Object? bindError;
      for (var attempt = 0; attempt < 3 && server == null; attempt++) {
        try {
          server = await serveEngine(
            identity: identity,
            services: [pairing, sync, transfer],
            port: grpcPort,
          );
        } on SocketException catch (e) {
          bindError = e;
          if (grpcPort == 0) rethrow;
          if (attempt < 2) {
            await Future<void>.delayed(
              Duration(milliseconds: 300 * (attempt + 1)),
            );
          }
        }
      }
      if (server == null) {
        print(
          'LittleLaw gRPC bind $grpcPort failed ($bindError), '
          'falling back to ephemeral port',
        );
        server = await serveEngine(
          identity: identity,
          services: [pairing, sync, transfer],
          port: 0,
        );
      }
      final boundPort = server.port ?? grpcPort;
      // 实际绑定端口回填:47520 被占退化为随机端口时,配对广播的 myInfo.port
      // 必须是真实端口(旧版仍指 47520,对端会存错端口导致通知送达错端口)。
      pairing.grpcPort = boundPort;

      final discovery = DiscoveryService(
        identity: identity,
        grpcPort: boundPort,
        discoveryPort: discoveryPort,
        extraTargets: discoveryTargets,
        includeLoopbackScan: includeLoopbackScan,
      );

      final engine = LittleLawEngine._(
        identity: identity,
        store: store,
        discovery: discovery,
        pairing: pairing,
        sync: sync,
        transfer: transfer,
        grpcPort: boundPort,
        server: server,
        requestedGrpcPort: grpcPort,
        dataDir: dataDir,
      );

      // 解绑联动:清会话/信任与收件附件后断开残留链路，发出带上下文的
      // PeerRemoved，让移动端和桌面端立即关闭正在查看的聊天。
      pairing.onPeerDataWipe = (_, messages) {
        transfer?.purgeLocalMessageFiles(messages);
      };
      pairing.onPeerRemoved = (deviceId, deviceName, remote) {
        engine.sync.forceDisconnect(deviceId);
        engine.sync.resetPeerSyncState(deviceId);
        engine.sync.emitLocal(
          PeerRemoved(deviceId, peerName: deviceName, remote: remote),
        );
      };
      // 链路建立时补发挂起的解绑通知(对端当时离线)。
      sync.onSessionUp = engine._flushUnpairOutbox;
      // 收到对端解绑通知:清本地信任/会话并落墓碑(幂等)。
      sync.onUnpairNotice = pairing.applyRemoteUnpair;

      transfer.start();

      // 资料/头像同步接线:会话建立互推 + 变更广播;收到即落盘并通知 UI。
      // 头像双档:me.png = 原图(本机显示,不压缩);me.sync.png = 同步档
      // (≤96KB,传输用)——压缩发生在【设置头像时】(app 层生成 sync 档),
      // 互传时直接读档,接收端展示发送方的 sync 档。
      sync.profileProvider = () {
        try {
          final f = File('${engine.avatarDir}/me.sync.png');
          if (f.existsSync() && f.lengthSync() <= 96 * 1024) {
            return pb.ProfileUpdate(
              deviceName: identity.deviceName,
              avatarPng: f.readAsBytesSync(),
            );
          }
        } catch (_) {}
        return pb.ProfileUpdate(deviceName: identity.deviceName);
      };
      sync.onProfileUpdate = (peerId, profile) {
        if (profile.deviceName.isNotEmpty) {
          store.updatePeerName(peerId, profile.deviceName);
        }
        if (profile.avatarPng.isNotEmpty) {
          try {
            final f = File(engine.peerAvatarPath(peerId));
            f.parent.createSync(recursive: true);
            f.writeAsBytesSync(profile.avatarPng);
          } catch (_) {}
        }
        engine.sync.emitLocal(ProfileUpdated(peerId));
      };
      sync.onGroupAvatar = (groupId, png) {
        try {
          final f = File(engine.groupAvatarPath(groupId));
          f.parent.createSync(recursive: true);
          f.writeAsBytesSync(png);
        } catch (_) {}
      };

      // 可选:挂接中转服务器(离线邮箱兜底 + presence + 信令)。
      if (rendezvousUrl != null && rendezvousUrl.isNotEmpty) {
        // UPnP 端口映射(可选):获得公网直连端点,注册时上报。
        String? endpoint;
        if (upnpEnabled) {
          final mapped = await engine._upnp.mapPort(
            boundPort,
            timeout: const Duration(seconds: 4),
          );
          if (mapped != null) {
            endpoint = '${mapped.host}:${mapped.port}';
          }
        }
        final rc = RendezvousClient(
          identity: identity,
          store: store,
          url: rendezvousUrl,
          endpoint: endpoint,
        );
        sync.attachRendezvous(rc);
        pairing.onPeersChanged = rc.subscribePeers;
        // 受邀方应答经服务器推回:回退用邀请令牌解密,统一走 WebRTC 应用路径。
        // 受邀方侧:应答加密用扫码得到的 offer 令牌(邀请方尚未入账受邀方,
        // 轮换令牌解不开)。
        rc.fallbackTokenProvider = () =>
            engine.pairing.pendingRemoteOfferToken ??
            engine.pairing.pendingDeliveryToken;
        rc.pairAnswers.listen(engine.pairing.noteRemoteAnswer);
        // presence 离线 → 断开半开链路。加 15s 流量护栏:服务器连接抖动
        // (对端重连瞬间)不误杀仍在传数据的链路。
        engine._peerOfflineSub = rc.peerOffline.listen((deviceId) {
          if (store.getPeer(deviceId) != null &&
              engine.sync.peerIdleMs(deviceId) > 15 * 1000) {
            engine.sync.forceDisconnect(deviceId);
          }
        });
        rc.start();
        engine.rendezvous = rc;
      }

      // 发现到可信设备 → 刷新地址并确保会话在线。
      // 已配对设备的宣告指纹必须与本地信任记录一致(防冒充已配对身份:
      // 同 deviceId + 不同证书的报文直接忽略;空指纹同样丢弃——
      // v2 协议宣告必带签名指纹,空值只可能是伪造或损坏)。
      engine._discoverySub = discovery.devices.listen((d) {
        final peer = store.getPeer(d.deviceId);
        if (peer != null) {
          if (d.info.certFingerprint != peer.certFingerprint) {
            return;
          }
          engine.sync.notePeerAddress(peer, d.host, d.port);
        } else if (store.unpairOutbox().any((e) => e.deviceId == d.deviceId)) {
          // 已解绑但通知没送达:用最新地址补发(地址会随 DHCP/换网变化)。
          store.updateUnpairHost(d.deviceId, d.host, d.port);
          unawaited(pairing?.flushUnpairOutbox() ?? Future.value());
        }
      });

      // 设备从局域网消失(报文超时):不在此处拆链——在线判定统一交给
      // 引擎的"半开链路空闲清扫"(40s 无来信才断):组播被限流但 TCP 仍
      // 有流量时不误杀(避免状态横跳),真下线(无任何流量)则及时转离线。
      engine._discoveryExpiredSub = discovery.expiredDevices.listen((_) {});

      // 发现层在引擎与配对服务就绪后启动:UDP 失败只降级发现,
      // 由 discovery 自己持续重试,不阻塞聊天/配对主流程。
      await discovery.start();
      // 接收看门狗的"应有流量"判定:有已配对设备时,发现层 90s 完全
      // 静默即判 socket 聋、主动重建(孤立设备静默属正常,不触发)。
      discovery.expectTraffic = () => store.allPeers().isNotEmpty;
      sync.bootstrapSessions();
      // 解绑出箱:启动后与每 60s 主动补发一次(对方离线时唯一可靠路径)。
      engine._unpairRetryTimer?.cancel();
      engine._unpairInitialTimer?.cancel();
      engine._unpairInitialTimer = Timer(
        const Duration(seconds: 8),
        () => unawaited(pairing?.flushUnpairOutbox() ?? Future.value()),
      );
      engine._unpairRetryTimer = Timer.periodic(
        const Duration(seconds: 60),
        (_) => unawaited(pairing?.flushUnpairOutbox() ?? Future.value()),
      );
      // TCP 监听看门狗:UDP 发现有重绑自愈,gRPC 监听此前没有——
      // iOS 切后台/换网后 SecureServerSocket 可能已关闭,发现却仍
      // 宣告旧端口,对端配对直接 connection refused。定期自检,
      // 失效即重启监听并同步广播新端口。
      engine._listenerWatchdog = Timer.periodic(
        const Duration(seconds: 20),
        (_) => unawaited(engine.recoverLanListener()),
      );
      return engine;
    } catch (e) {
      // 启动失败:统一回收已创建的资源(库句柄/半初始化 server),不留泄漏。
      try {
        await sync?.dispose();
      } catch (_) {}
      try {
        await transfer?.dispose();
      } catch (_) {}
      try {
        await pairing?.dispose();
      } catch (_) {}
      try {
        await server?.shutdown();
      } catch (_) {}
      try {
        store.dispose();
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _listenerWatchdog?.cancel();
    _unpairRetryTimer?.cancel();
    _unpairInitialTimer?.cancel();
    // 每一步都带超时:任一子系统 dispose 挂起(等永不到达的事件/
    // socket 关闭回调)都会让整个进程退不出去——CI core-test 曾
    // 偶发卡数小时。关停是尽力而为,超时就继续下一步。
    Future<void> step(Future<void>? f) async {
      if (f == null) return;
      try {
        await f.timeout(const Duration(seconds: 5));
      } catch (_) {}
    }

    await step(_discoverySub?.cancel());
    await step(_discoveryExpiredSub?.cancel());
    await step(_peerOfflineSub?.cancel());
    await step(rendezvous?.dispose());
    await step(discovery.dispose());
    // 回收 UPnP 端口映射(避免路由器残留)。
    await step(_upnp.unmapPort());
    // 先关闭全部通道(客户端 + 服务端流),再关停 server,避免挂起。
    await step(sync.dispose());
    await step(transfer.dispose());
    // 清理文件解密缓存。
    await step(vault?.clearCache());
    await step(pairing.dispose());
    // shutdown 超时后仍有 in-flight RPC 时,给它们一个短暂的排空窗口,
    // 避免访问已关闭的库(尽力而为;gRPC server 无强制断出接口)。
    var timedOut = false;
    await _server.shutdown().timeout(
      const Duration(seconds: 5),
      onTimeout: () => timedOut = true,
    );
    if (timedOut) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    store.dispose();
  }

  /// 链路建立:补发挂起的解绑通知(解绑时对端离线的场景)。
  /// 对端收到即删除本地信任与会话并落墓碑;发送后立即清箱——
  /// 信封走已建链路,TCP 语义下要么送达要么链路断开(下次重建再补发)。
  void _flushUnpairOutbox(String peerId) {
    final pending = store.unpairOutbox();
    for (final entry in pending) {
      if (entry.deviceId != peerId) continue;
      // 已重新配对的 peer 不发旧解绑通知(清箱即可)。
      if (store.getPeer(peerId) != null) {
        store.clearUnpairNotice(peerId);
        continue;
      }
      sync.sendUnpairNotice(peerId);
      store.clearUnpairNotice(peerId);
    }
  }

  // ------------------------------------------------------------ 事件流

  /// 发现层设备出现/刷新。
  Stream<DiscoveredDevice> get discoveredDevices => discovery.devices;

  /// 待批准的配对请求(弹 PIN 核对框)。
  Stream<PairRequestEvent> get pairRequests => pairing.requests;

  /// 当前挂起的配对请求(UI 补弹用)。
  List<PairRequestEvent> get pendingPairRequests => pairing.pendingRequests;

  /// 聊天/删除/剪贴板/在线状态事件。
  Stream<EngineEvent> get events => sync.events;

  /// 文件传输进度。
  Stream<TransferProgress> get transferProgress => transfer.progress;

  // ------------------------------------------------------------ 配对

  /// 检查本机 gRPC 监听是否还活着,失效则重启并重新宣告。
  ///
  /// iOS 后台挂起/网络切换后,SecureServerSocket 可能被系统关闭,
  /// 但进程与 UDP 发现仍在运行、继续宣告旧端口——对端连接被拒
  /// (errno 1225/111/61)且永远等不到配对弹窗。回前台与看门狗
  /// 都走这里:先 loopback 自连探测,通则只重宣告;不通才重启
  /// 监听(优先固定端口,其次原端口,最后随机),并把新端口同步
  /// 给发现宣告与配对 myInfo 后立即重扫宣告。
  Future<bool> recoverLanListener() {
    if (_disposed) return Future.value(false);
    final running = _listenerRecovery;
    if (running != null) return running;
    final task = _recoverLanListener();
    _listenerRecovery = task;
    return task.whenComplete(() {
      if (identical(_listenerRecovery, task)) _listenerRecovery = null;
    });
  }

  Future<bool> _recoverLanListener() async {
    if (await _probeListener(grpcPort)) {
      await discovery.rescan();
      return true;
    }
    if (_disposed) return false;
    print('LittleLaw gRPC listener on $grpcPort unreachable, restarting');
    try {
      await _server.shutdown().timeout(const Duration(seconds: 2));
    } catch (_) {}
    final candidates = <int>{
      if (requestedGrpcPort != 0) requestedGrpcPort,
      grpcPort,
      0,
    };
    Object? lastError;
    for (final port in candidates) {
      if (_disposed) return false;
      try {
        final server = await serveEngine(
          identity: identity,
          services: [pairing, sync, transfer],
          port: port,
        );
        _server = server;
        grpcPort = server.port ?? port;
        pairing.grpcPort = grpcPort;
        discovery.grpcPort = grpcPort;
        print('LittleLaw gRPC listener restarted on $grpcPort');
        await discovery.rescan();
        return true;
      } catch (e) {
        lastError = e;
      }
    }
    print('LittleLaw gRPC listener restart failed: $lastError');
    return false;
  }

  Future<bool> _probeListener(int port) async {
    Socket? socket;
    try {
      socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 1200),
      );
      return true;
    } catch (_) {
      return false;
    } finally {
      socket?.destroy();
    }
  }

  static bool isConnectionRefused(Object error) {
    final text = error.toString().toLowerCase();
    return text.contains('connection refused') ||
        text.contains('远程计算机拒绝') ||
        text.contains('econnrefused') ||
        text.contains('errno = 1225') ||
        text.contains('errno = 111') ||
        text.contains('errno = 61');
  }

  /// 向发现的设备发起配对。返回结果含 PIN,需与对端弹窗核对。
  ///
  /// 连接被拒通常意味着宣告端口已失效(对端引擎重启换了随机端口、
  /// 本地缓存的是旧宣告):重新发现等新宣告,拿到新端点后重试一次;
  /// 宣告是随机端口时再兜底试固定端口。只对"连接被拒"重试——
  /// 请求根本没送达,不会在对方弹两次窗。
  Future<PairResult> requestPair(DiscoveredDevice device) async {
    try {
      return await pairing.requestPairWith(
        device.host,
        device.port,
        targetDeviceId: device.info.deviceId,
        expectedFingerprint: device.info.certFingerprint,
      );
    } catch (e) {
      if (!isConnectionRefused(e)) rethrow;
      final endpoints = <(String, int)>[];
      // 触发对端回执最新宣告(其监听自愈后端口可能已变)。
      await discovery.rescan();
      await discovery.probe(device.host);
      final deadline = DateTime.now().add(const Duration(seconds: 6));
      while (DateTime.now().isBefore(deadline)) {
        for (final d in discovery.current) {
          if (d.deviceId == device.deviceId &&
              (d.host != device.host || d.port != device.port)) {
            endpoints.add((d.host, d.port));
          }
        }
        if (endpoints.isNotEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await discovery.probe(device.host);
      }
      if (device.port != defaultGrpcPort) {
        endpoints.add((device.host, defaultGrpcPort));
      }
      Object? lastError = e;
      for (final (host, port) in endpoints) {
        try {
          return await pairing.requestPairWith(
            host,
            port,
            targetDeviceId: device.info.deviceId,
            expectedFingerprint: device.info.certFingerprint,
          );
        } catch (retryError) {
          if (!isConnectionRefused(retryError)) rethrow;
          lastError = retryError;
        }
      }
      throw lastError!;
    }
  }

  /// 取消挂起的配对请求(发起方主动取消;对方会收到"拒绝",双方不入账)。
  Future<void> cancelPairRequest(String targetDeviceId) =>
      pairing.cancelOutgoingRequest(targetDeviceId);

  /// 响应配对请求(UI 用户点击)。
  void respondPair(String requestId, bool accept) =>
      pairing.respond(requestId, accept);

  /// 主动方展示的 PIN(与对端弹窗同源算法)。
  String pinFor(String peerFingerprint) => pairing.pinFor(peerFingerprint);

  /// 解除配对(双端数据同步清除)。
  Future<void> unpair(String deviceId) async {
    final peer = store.getPeer(deviceId);
    if (peer == null) return;
    await pairing.unpairWith(peer);
  }

  // ------------------------------------------------------------ OOB 远程配对

  /// (邀请方)开始远程邀请,返回共享令牌(由 app 层组装 offer 引导包)。
  String beginRemoteOffer() => pairing.beginRemoteOffer();

  /// (受邀方)应用 offer 引导包,完成配对入账。
  Peer acceptRemoteOffer(OobBlob blob) => pairing.acceptRemoteOffer(blob);

  /// 异步版(ECDH 走 worker 池):生产路径用这个。
  Future<Peer> acceptRemoteOfferAsync(OobBlob blob) =>
      pairing.acceptRemoteOfferAsync(blob);

  /// (邀请方)应用 answer 引导包(校验令牌回显),完成配对入账。
  Peer acceptRemoteAnswer(OobBlob blob) => pairing.acceptRemoteAnswer(blob);

  /// 异步版(ECDH 走 worker 池):生产路径用这个。
  Future<Peer> acceptRemoteAnswerAsync(OobBlob blob) =>
      pairing.acceptRemoteAnswerAsync(blob);

  /// 放弃进行中的邀请。
  void cancelRemoteOffer() => pairing.cancelRemoteOffer();

  /// 本机全部局域网 gRPC 地址候选(host:port)。
  Future<List<String>> localGrpcAddresses() async {
    final addresses = <String>[];
    try {
      for (final iface in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      )) {
        for (final addr in iface.addresses) {
          if (addr.isLoopback) continue;
          addresses.add('${addr.address}:$grpcPort');
        }
      }
    } catch (_) {}
    return addresses;
  }

  /// 收到的远程应答(app 层应用到 WebRTC 完成链路)。
  Stream<String> get answerDeliveries => pairing.answerDeliveries;

  /// (受邀方)把 answer 引导包自动回传给邀请方(地址可达时免手动粘贴)。
  /// [inviterFingerprint] 来自 offer 引导包,回传连接 pin 到它。
  Future<void> deliverAnswerTo(
    String host,
    int port,
    String answerBlob,
    String inviterFingerprint,
  ) => pairing.deliverAnswerTo(host, port, answerBlob, inviterFingerprint);

  /// (受邀方)经指定中转服务器一次性回传配对应答(本机未配置服务器时用)。
  Future<void> deliverPairAnswerOnce(
    String rendezvousUrl,
    String toPeerId,
    String answerBlob,
  ) => RendezvousClient.deliverPairAnswerOnce(
    identity: identity,
    store: store,
    rendezvousUrl: rendezvousUrl,
    toPeerId: toPeerId,
    answerBlob: answerBlob,
    offerToken: pairing.pendingDeliveryToken,
  );

  /// 开启免 PIN 配对窗口,返回二维码/NFC 用的局域网载荷字符串(2 分钟有效)。
  /// 载荷内含本机全部局域网地址候选与一次性 tap 令牌。
  Future<String> enableTapPairing() async {
    final tapToken = pairing.generateTapToken();
    final addresses = <String>[];
    try {
      for (final iface in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      )) {
        for (final addr in iface.addresses) {
          if (addr.isLoopback) continue;
          addresses.add('${addr.address}:$grpcPort');
        }
      }
    } catch (_) {}
    return LanOobPayload(
      tapToken: tapToken,
      addresses: addresses,
      deviceId: identity.deviceId,
      deviceName: identity.deviceName,
      fingerprint: identity.fingerprint,
    ).encode();
  }

  /// (读取方)凭二维码/NFC 载荷完成免 PIN 配对。
  Future<PairResult> pairViaLanOob(String encoded) async {
    final payload = LanOobPayload.decode(encoded);
    Object? lastError;
    for (final addr in payload.addresses) {
      final idx = addr.lastIndexOf(':');
      if (idx <= 0) continue;
      final host = addr.substring(0, idx);
      final port = int.tryParse(addr.substring(idx + 1));
      if (port == null) continue;
      try {
        return await pairing.pairViaTap(
          host,
          port,
          payload.tapToken,
          payload.fingerprint,
          expectedDeviceId: payload.deviceId,
        );
      } catch (e) {
        lastError = e; // 尝试下一个地址候选
      }
    }
    throw StateError('所有地址候选均不可达: $lastError');
  }

  /// 注册外部传输链路(WebRTC DataChannel 等,由 app 层建立并鉴权后挂载)。
  /// 返回的 sink 用于向对端发送信封。
  StreamController<pb.Envelope> attachExternalTransport(
    String peerId,
    Stream<pb.Envelope> incoming,
  ) => sync.attachExternalTransport(peerId, incoming);

  /// 断开外部传输链路。
  void detachExternalTransport(
    String peerId,
    StreamController<pb.Envelope> sink,
  ) => sync.detachExternalTransport(peerId, sink);

  // ------------------------------------------------------------ 聊天

  Future<Message> sendText(
    String peerId,
    String text, {
    String entities = '',
    int expireAfterSec = 0,
  }) => sync.sendText(
    peerId,
    text,
    entities: entities,
    expireAfterSec: expireAfterSec,
  );

  Future<bool> editMessage(Message m, String text, {String entities = ''}) =>
      sync.editMessage(m, text, entities: entities);

  Future<Message> sendFile(
    String peerId,
    String filePath, {
    int? kind,
    String caption = '',
    String entities = '',
    String albumId = '',
    bool spoiler = false,
    int expireAfterSec = 0,
  }) => transfer.sendFileTo(
    peerId,
    filePath,
    kind: kind,
    caption: caption,
    entities: entities,
    albumId: albumId,
    spoiler: spoiler,
    expireAfterSec: expireAfterSec,
  );

  Future<void> deleteMessages(
    String peerId,
    List<String> msgIds, {
    bool clearAll = false,
  }) => sync.deleteMessages(peerId, msgIds, clearAll: clearAll);

  /// 彻底移除 1:1 会话(含墓碑会话):删除消息与会话行,列表不再显示。
  Future<void> removeConversation(String peerId) async {
    final convId = convIdOf(peerId);
    store.deleteConversation(convId);
    sync.emitLocal(MessagesDeleted(peerId, const [], true));
  }

  void sendClipboard(String peerId, String text) =>
      sync.sendClipboard(peerId, text);

  /// 拉取/续传文件(autoAcceptFiles 关闭时由 UI 触发)。
  Future<void> receiveFile(String peerId, Message msg) =>
      transfer.receiveFile(peerId, msg);

  void cancelReceive(String fileId) => transfer.cancelReceive(fileId);

  // ------------------------------------------------------------ 查询

  List<Peer> get peers => store.allPeers();

  Peer? peerById(String deviceId) => store.getPeer(deviceId);

  bool isOnline(String peerId) => sync.isOnline(peerId);

  PeerLinkKind linkKind(String peerId) => sync.linkKind(peerId);

  bool get rendezvousConnected => sync.rendezvousConnected;

  List<Message> listFileMessages({int limit = 500}) =>
      store.listFileMessages(limit: limit);

  List<Message> listMediaMessages(String convId, {int limit = 500}) =>
      store.listMediaMessages(convId, limit: limit);

  ({int count, int bytes}) fileStorageStats() => store.fileStorageStats();

  String convIdOf(String peerId) => Store.convIdFor(identity.deviceId, peerId);

  List<Message> loadMessages(
    String peerId, {
    int limit = 200,
    int? beforeLamport,
    Message? beforeMessage,
  }) {
    return store.listMessages(
      convIdOf(peerId),
      limit: limit,
      beforeLamport: beforeLamport,
      beforeMessage: beforeMessage,
    );
  }

  /// 手动添加设备(输入 IP 直接探测)。
  Future<void> probeDevice(String host) => discovery.probe(host);

  /// 设备改名(同步到发现层后续 announce)。
  Future<void> renameDevice(String newName) =>
      identity.rename(dataDir, newName);

  /// 标记/取消"我的设备"(多设备镜像)。
  void setSelfDevice(String deviceId, bool isSelf) =>
      store.setSelfDevice(deviceId, isSelf);

  bool isSelfDevice(String deviceId) => store.isSelfDevice(deviceId);

  /// 判定消息气泡归属:"我"= 本机或我的设备发出。
  bool isFromMe(String senderId) =>
      senderId == identity.deviceId || isSelfDevice(senderId);

  /// 本机收件箱目录。
  String get inboxDir => '$dataDir/inbox';

  /// SQLite WAL 落盘(备份前调用)。
  void checkpointDb() => store.checkpoint();

  // ------------------------------------------------------------ 头像 / 资料

  /// 头像目录:<dataDir>/avatars/{me,peer_<id>,group_<id>}.png
  String get avatarDir => '$dataDir/avatars';

  String myAvatarPath() => '$avatarDir/me.png';

  /// 我的头像同步档(≤96KB,互传用;原图保留在 me.png 仅供本机显示)。
  String myAvatarSyncPath() => '$avatarDir/me.sync.png';
  String peerAvatarPath(String deviceId) => '$avatarDir/peer_$deviceId.png';
  String groupAvatarPath(String groupId) => '$avatarDir/group_$groupId.png';

  /// 群头像同步档(扇出用;原图保留在 group_<id>.png)。
  String groupAvatarSyncPath(String groupId) =>
      '$avatarDir/group_$groupId.sync.png';

  /// 设置我的头像:原图落 me.png(本机显示),[syncBytes] 落 me.sync.png
  /// (互传档,由 app 层在设置时压缩生成;缺省原样落档)。
  Future<void> setMyAvatar(List<int> pngBytes, {List<int>? syncBytes}) async {
    if (pngBytes.length > 8 * 1024 * 1024) {
      throw StateError(
        '头像原图过大(${(pngBytes.length / 1048576).toStringAsFixed(1)}MB)',
      );
    }
    final dir0 = File(myAvatarPath()).parent;
    if (!dir0.existsSync()) await dir0.create(recursive: true);
    await File(myAvatarPath()).writeAsBytes(pngBytes);
    await File(myAvatarSyncPath()).writeAsBytes(syncBytes ?? pngBytes);
    sync.broadcastProfile();
    // 本地事件:自己的头像变更也让 UI 各处(左栏/会话列表)立即重建
    //(旧版只广播不发事件,左栏要重启才更新)。
    sync.emitLocal(ProfileUpdated(identity.deviceId));
  }

  /// 移除我的头像(广播空头像,协议已支持)。
  Future<void> removeMyAvatar() async {
    final f = File(myAvatarPath());
    if (await f.exists()) await f.delete();
    final fs = File(myAvatarSyncPath());
    if (await fs.exists()) await fs.delete();
    sync.broadcastProfile();
    sync.emitLocal(ProfileUpdated(identity.deviceId));
  }

  /// 设置群头像:原图落 group_<id>.png,[syncBytes] 为扇出档
  /// (设置时压缩生成)。
  Future<void> setGroupAvatar(
    String groupId,
    List<int> pngBytes, {
    List<int>? syncBytes,
  }) async {
    final g = store.getGroup(groupId);
    if (g == null) return;
    final dir0 = File(groupAvatarPath(groupId)).parent;
    if (!dir0.existsSync()) await dir0.create(recursive: true);
    await File(groupAvatarPath(groupId)).writeAsBytes(pngBytes);
    await File(
      groupAvatarSyncPath(groupId),
    ).writeAsBytes(syncBytes ?? pngBytes);
    sync.broadcastGroupSync(g, avatarPng: syncBytes ?? pngBytes);
  }

  /// 群头像扇出字节(同步档),无则 null。
  List<int>? _groupAvatarBytes(String groupId) {
    try {
      final f = File(groupAvatarSyncPath(groupId));
      if (f.existsSync() && f.lengthSync() <= 96 * 1024) {
        return f.readAsBytesSync();
      }
    } catch (_) {}
    return null;
  }

  /// 文件落盘加密(encryptFilesAtRest 开启时非空)。
  FileVault? get vault => transfer.vault;

  /// 解密消息附件到缓存并返回明文路径(查看/打开/分享用)。
  /// 未启用加密时直接返回原路径。
  /// 缓存文件名去掉 .llenc 后缀:分享/打开时的扩展名与 MIME 保持正确。
  Future<String> plaintextPathFor(Message msg) async {
    final p = msg.filePath;
    final v = vault;
    if (p == null) throw StateError('file not downloaded');
    if (v == null || !p.endsWith(FileVault.encExt)) return p;
    final base = p
        .split(Platform.pathSeparator)
        .last
        .replaceAll(FileVault.encExt, '');
    return v.decryptToCache(p, 'msg-${msg.msgId}-$base');
  }

  /// 解锁回执计数入口(UI 刷新会话未读徽标用)。
  List<ConvSummary> conversationSummaries() =>
      store.conversationSummaries(identity.deviceId);

  // ------------------------------------------------------------ 群聊

  /// 创建群(成员含本机自动加入)并扇出群定义给全体成员。
  Group createGroup(String name, List<String> memberDeviceIds) {
    final id = const Uuid().v4();
    final group = Group(
      id: id,
      name: name,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      memberIds: [identity.deviceId, ...memberDeviceIds],
    );
    store.insertGroup(group);
    sync.broadcastGroupSync(group);
    return group;
  }

  /// 改群名并扇出。
  void renameGroup(String groupId, String newName) {
    final g = store.getGroup(groupId);
    if (g == null) return;
    final updated = Group(
      id: groupId,
      name: newName,
      createdAtMs: g.createdAtMs,
      memberIds: g.memberIds,
    );
    store.insertGroup(updated);
    sync.broadcastGroupSync(updated, avatarPng: _groupAvatarBytes(groupId));
  }

  /// 拉人入群:更新定义并扇出(新成员额外直推)。
  void addGroupMembers(String groupId, List<String> ids) {
    final g = store.getGroup(groupId);
    if (g == null) return;
    final next = <String>{...g.memberIds, ...ids}.toList();
    final updated = Group(
      id: groupId,
      name: g.name,
      createdAtMs: g.createdAtMs,
      memberIds: next,
    );
    store.insertGroup(updated);
    sync.broadcastGroupSync(
      updated,
      extraTargets: ids.toSet(),
      avatarPng: _groupAvatarBytes(groupId),
    );
  }

  /// 踢人:被移出者收到"不含自己"的定义后删除本地群与消息。
  void removeGroupMembers(String groupId, List<String> ids) {
    final g = store.getGroup(groupId);
    if (g == null) return;
    final removed = ids.where((id) => id != identity.deviceId).toSet();
    if (removed.isEmpty) return;
    final next = g.memberIds.where((id) => !removed.contains(id)).toList();
    final updated = Group(
      id: groupId,
      name: g.name,
      createdAtMs: g.createdAtMs,
      memberIds: next,
    );
    store.insertGroup(updated);
    sync.broadcastGroupSync(
      updated,
      extraTargets: removed,
      avatarPng: _groupAvatarBytes(groupId),
    );
  }

  /// 退群:本地删定义保留历史,其余成员收到更新。
  void leaveGroup(String groupId) {
    final g = store.getGroup(groupId);
    if (g == null) return;
    final next = g.memberIds.where((id) => id != identity.deviceId).toList();
    if (next.isEmpty) {
      dissolveGroup(groupId); // 只剩自己:直接解散
      return;
    }
    final updated = Group(
      id: groupId,
      name: g.name,
      createdAtMs: g.createdAtMs,
      memberIds: next,
    );
    store.deleteGroup(groupId, keepMessages: true);
    sync.broadcastGroupSync(updated);
    sync.emitLocal(GroupSynced(groupId));
  }

  /// 解散群:通知全体成员 + 我的设备,各端删除群与消息。
  void dissolveGroup(String groupId) {
    final g = store.getGroup(groupId);
    if (g == null) return;
    sync.broadcastGroupSync(g, dissolve: true);
    store.deleteGroup(groupId);
    sync.emitLocal(GroupSynced(groupId));
  }

  // ------------------------------------------------ 已读回执 / 表情回应

  /// 标记会话已读(convKey:群 ID 或对方设备 ID)。
  void markRead(String convKey) => sync.markRead(convKey);

  /// 设置/取消表情回应(emoji 空串=取消)。
  void setReaction(String convKey, String msgId, String emoji) =>
      sync.setReaction(convKey, msgId, emoji);

  /// 重发消息:文本/自己发的文件重推元数据;收到的文件消息触发重新拉取。
  Future<void> resendMessage(String msgId) async {
    final m = store.getMessage(msgId);
    if (m == null) return;
    final mine = m.senderId == identity.deviceId || isSelfDevice(m.senderId);
    if (!mine) {
      if (Message.hasFilePayload(m.kind) && m.fileId != null) {
        final convKey = m.convId.startsWith('g:')
            ? m.convId.substring(2)
            : m.convId
                  .split(':')
                  .firstWhere(
                    (p) => p != identity.deviceId,
                    orElse: () => m.convId.split(':').first,
                  );
        await transfer.receiveFile(convKey, m);
      }
      return;
    }
    sync.repushMessage(m);
  }

  /// 全库消息搜索(文本 + 文件名)。
  List<Message> searchMessages(String query, {int limit = 200}) =>
      store.searchMessages(query, limit: limit);

  /// 发送语音消息(1:1)。
  Future<Message> sendVoice(String peerId, String filePath, int durationMs) =>
      transfer.sendFileTo(
        peerId,
        filePath,
        kind: Message.kindVoice,
        durationMs: durationMs,
      );

  /// 发送语音消息(群)。
  Future<Message> sendGroupVoice(
    String groupId,
    String filePath,
    int durationMs,
  ) => transfer.sendGroupFileTo(
    groupId,
    filePath,
    kind: Message.kindVoice,
    durationMs: durationMs,
  );

  /// 群剪贴板同步(扇出)。
  void sendGroupClipboard(String groupId, String text) =>
      sync.sendGroupClipboard(groupId, text);

  List<Group> get groups => store.allGroups();

  Group? groupById(String groupId) => store.getGroup(groupId);

  Future<Message> sendGroupText(
    String groupId,
    String text, {
    String entities = '',
    int expireAfterSec = 0,
  }) => sync.sendGroupText(
    groupId,
    text,
    entities: entities,
    expireAfterSec: expireAfterSec,
  );

  Future<Message> sendGroupFile(
    String groupId,
    String filePath, {
    String caption = '',
    String entities = '',
    String albumId = '',
    bool spoiler = false,
    int expireAfterSec = 0,
  }) => transfer.sendGroupFileTo(
    groupId,
    filePath,
    caption: caption,
    entities: entities,
    albumId: albumId,
    spoiler: spoiler,
    expireAfterSec: expireAfterSec,
  );

  Future<Message> sendGroupFileAs(
    String groupId,
    String filePath, {
    required int kind,
    int durationMs = 0,
  }) => transfer.sendGroupFileTo(
    groupId,
    filePath,
    kind: kind,
    durationMs: durationMs,
  );

  Future<void> deleteGroupMessages(
    String groupId,
    List<String> msgIds, {
    bool clearAll = false,
  }) => sync.deleteGroupMessages(groupId, msgIds, clearAll: clearAll);

  List<Message> loadGroupMessages(
    String groupId, {
    int limit = 200,
    int? beforeLamport,
    Message? beforeMessage,
  }) => store.listMessages(
    Group.convIdOf(groupId),
    limit: limit,
    beforeLamport: beforeLamport,
    beforeMessage: beforeMessage,
  );

  String groupConvId(String groupId) => Group.convIdOf(groupId);
}
