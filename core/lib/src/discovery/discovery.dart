import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fixnum/fixnum.dart';

import '../generated/littlelaw.pb.dart' as pb;
import '../identity/identity.dart';
import '../util.dart';

/// 发现到的局域网设备。
class DiscoveredDevice {
  DiscoveredDevice({
    required this.info,
    required this.host,
    required this.port,
    required this.lastSeenMs,
  });

  final pb.DeviceInfo info;
  final String host;
  final int port;
  int lastSeenMs;

  String get deviceId => info.deviceId;
}

/// 设备发现服务:UDP 组播为主,子网扫描兜底。
///
/// 报文 = protobuf 序列化的 DiscoveryPacket,带 magic 指纹与协议版本,
/// 不匹配的一律丢弃。收到陌生设备的报文会立即单播回执,使扫描方
/// 也能看到被扫描方(双向可见)。
class DiscoveryService {
  DiscoveryService({
    required this.identity,
    required this.grpcPort,
    this.discoveryPort = defaultDiscoveryPort,
    this.multicastGroup = defaultMulticastGroup,
    this.announceInterval = const Duration(seconds: 3),
    this.scanInterval = const Duration(seconds: 15),
    this.extraTargets = const [],
    this.includeLoopbackScan = false,
  });

  /// 固定协议常量。
  static const defaultDiscoveryPort = 47521;
  static const defaultMulticastGroup = '239.255.42.99';
  static const magic = 0x4C4C4157; // "LLAW"
  /// v2:宣告报文必须携带证书 DER + ECDSA 签名。
  /// v1(明文无签名)已弃用:可伪造、可重放。
  static const protocolVersion = '2';

  /// 发现报文不使用本机 wall-clock 做新鲜度硬门槛:手机热点/无网环境
  /// 时钟可能相差数分钟,合法签名包不应因此被静默丢弃。重放由"同一
  /// 身份的时间戳必须递增"抑制,在线状态仍由本机 lastSeen + TTL 判定。

  final Identity identity;
  /// gRPC 监听端口。引擎自愈重启监听后端口可能变化,必须同步更新,
  /// 否则宣告仍指向已失效的旧端口(对端连接被拒)。
  int grpcPort;
  final int discoveryPort;
  final String multicastGroup;
  final Duration announceInterval;
  final Duration scanInterval;

  /// 额外发现目标(host:port 字符串),用于手动添加与同机测试。
  final List<String> extraTargets;

  /// 是否扫描 127.0.0.1(测试用)。
  final bool includeLoopbackScan;

  RawDatagramSocket? _socket;
  StreamSubscription<RawSocketEvent>? _socketSub;

  /// 独立发送端：扫描/宣告的目标权限错误不能关闭固定监听 socket。
  /// 对端回执发往此临时端口，同样进入完整签名验证与 nearby 列表。
  RawDatagramSocket? _sendSocket;
  StreamSubscription<RawSocketEvent>? _sendSocketSub;
  bool _sendBinding = false;
  Timer? _announceTimer;
  Timer? _scanTimer;
  Timer? _expiryTimer;
  Timer? _netWatchTimer;

  /// 最近一次收到任何合法发现报文的时刻(接收看门狗依据)。
  int _lastRecvAnyMs = 0;

  /// 组播是否加入成功(false = 当前网络组播被禁,发现依赖子网扫描)。
  bool multicastJoined = false;

  /// 组播状态变化事件(UI 提示"当前网络组播被禁"用)。
  Stream<bool> get multicastHealth => _mcastHealth.stream;
  final _mcastHealth = StreamController<bool>.broadcast();

  /// 接收看门狗的"应有流量"判定(引擎注入:存在已配对设备时,静默
  /// 90s 属异常;一台孤立设备长期静默是正常的,不该反复重建 socket)。
  bool Function()? expectTraffic;

  final _devices = <String, DiscoveredDevice>{};

  /// 验签串行链:验签走 worker 池后仍保持报文处理顺序
  /// (重放判定依赖 ts 单调,乱序会误杀/误放)。
  Future<void> _datagramChain = Future.value();
  int _datagramPending = 0;

  /// 未认证报文排队上限:UDP 洪泛时丢弃超出部分,
  /// 不让验签队列成为 DoS 放大器(合法宣告 3s 一次,64 绰绰有余)。
  static const _maxPendingDatagrams = 64;
  final _lastPacketTimestampMs = <String, int>{};
  final _replyCache = <String, int>{};
  bool _scanning = false;
  int _scanGeneration = 0;
  final _controller = StreamController<DiscoveredDevice>.broadcast();
  final _expiredController = StreamController<String>.broadcast();

  /// 设备出现/刷新事件。
  Stream<DiscoveredDevice> get devices => _controller.stream;

  /// 设备消失事件(连续超时未收到其报文,判定为离开局域网)。
  /// 携带 deviceId。UI 应从发现列表移除;引擎应将对应设备标记离线。
  Stream<String> get expiredDevices => _expiredController.stream;

  /// 当前在线设备快照。
  List<DiscoveredDevice> get current => _devices.values.toList(growable: false);

  bool _started = false;
  bool _rebinding = false;
  String _bindSignature = '';

  /// Apple 沙盒/个人团队环境不依赖受限或易失效的广播、组播能力；
  /// 签名 UDP 单播扫描与回执提供同等的 nearby 发现路径。
  bool get _unicastOnly => Platform.isIOS || Platform.isMacOS;

  /// 当前 IPv4 网卡签名(WiFi 漫游/DHCP 变化 → 签名变化 → 重建 socket)。
  Future<String> _currentSignature() async {
    final addrs = <String>[];
    try {
      for (final iface in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      )) {
        for (final a in iface.addresses) {
          if (!a.isLoopback) addrs.add(a.address);
        }
      }
    } catch (_) {}
    addrs.sort();
    return addrs.join(',');
  }

  Future<void> start() async {
    if (_started) return;
    _started = true;
    print('LittleLaw discovery starting on UDP $discoveryPort');
    try {
      await _bindSocket();
    } catch (e) {
      // UDP 在 macOS 沙盒/受限网络里可能被拒绝。发现失败不能阻塞整个
      // 引擎启动(否则手机/桌面端打开后一直停在启动页);5s 后自动重试,
      // 恢复后组播/广播/扫描照常工作。
      // 错误保留在启动日志中(不引入 Flutter 依赖,core 仍是纯 Dart)。
      print('LittleLaw discovery bind failed: $e');
      Future.delayed(const Duration(seconds: 5), () {
        if (!_started) return;
        if (_socket != null) return;
        unawaited(_rebindSocket());
      });
    }
    _lastRecvAnyMs = DateTime.now().millisecondsSinceEpoch;

    // 固定 3s 宣告(不做空闲退避:曾实测长时间空闲后互发现退化,
    // 可靠性优先;移动端耗电优化改由平台侧处理)。
    _announceTimer = Timer.periodic(
      announceInterval,
      (_) => unawaited(_announce()),
    );
    _scanTimer = Timer.periodic(scanInterval, (_) => unawaited(_scanSubnet()));
    // 过期检测频率 = 宣告间隔,保证离线判定延迟稳定在 TTL±interval。
    _expiryTimer = Timer.periodic(announceInterval, (_) => _expireStale());
    // 网卡监测 + 接收看门狗:漫游/换网后组播成员资格失效要重建 socket;
    // 长时间收不到【任何】报文说明 socket 已聋(驱动/组播状态丢失等,
    // 重启 App 才能恢复的那类故障),主动重建 socket 自愈。
    _netWatchTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      unawaited(_checkNetworkChanged());
      _watchdogSweep();
    });

    // 首次启动立即宣告并扫一轮:旧版要等第一个 scanInterval 才扫,
    // 组播被 AP 拦时"附近设备"要等很久才出现。
    if (_socket != null) {
      await _announce();
      unawaited(_scanSubnet());
    }
  }

  /// 接收看门狗:已运行且"应有流量"(有已配对设备),但 90s 内一个包
  /// 都没收到——正常网络里配对设备的宣告/回复远比这密集,判定 socket
  /// 已聋(驱动/组播状态丢失等"重启 App 才能恢复"类故障),
  /// 主动重建 socket 自愈。
  void _watchdogSweep() {
    if (!_started || _rebinding) return;
    if (_lastRecvAnyMs <= 0) return;
    if (!(expectTraffic?.call() ?? true)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastRecvAnyMs > 90 * 1000) {
      _lastRecvAnyMs = now; // 防止重建期间重复触发
      unawaited(_rebindSocket());
    }
  }

  Future<void> _checkNetworkChanged() async {
    if (!_started || _rebinding) return;
    // UDP 绑定失败后没有任何报文可收:不能只靠一次性的定时重试,
    // 每次网络检查都负责把发现层拉回来(成功则 _socket 非空)。
    if (_socket == null) {
      unawaited(_rebindSocket());
      return;
    }
    final sig = await _currentSignature();
    if (sig != _bindSignature) {
      if (_unicastOnly) {
        // Apple 纯单播 socket 绑定 anyIPv4，DHCP/VPN/utun 地址变化不影响
        // 已有监听句柄。动态虚拟网卡抖动时绝不能反复重绑；直接在新地址
        // 上宣告并扫描即可。组播 membership 需要刷新时才值得重建 socket。
        _bindSignature = sig;
        unawaited(_announce());
        unawaited(_scanSubnet());
      } else if (_bindSignature.isNotEmpty) {
        await _rebindSocket();
      }
    }
  }

  Future<void> _bindSocket() async {
    final socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      discoveryPort,
      reuseAddress: true,
    );
    _socket = socket;
    // Apple 个人团队/沙盒不启用广播或组播，改用下方签名 UDP 单播扫描，
    // 避免系统权限或 membership 操作关闭 socket；Windows/Linux/Android
    // 仍保留完整组播与广播能力。
    if (!_unicastOnly) socket.broadcastEnabled = true;
    print('LittleLaw discovery bound on UDP $discoveryPort');
    var joined = false;
    if (!_unicastOnly) {
      // Windows/Linux 多网卡逐接口 join，避免默认路由落在 Hyper-V/VPN。
      try {
        socket.joinMulticast(InternetAddress(multicastGroup));
        joined = true;
      } catch (_) {}
      if (Platform.isWindows || Platform.isLinux) {
        try {
          final interfaces = await NetworkInterface.list(
            type: InternetAddressType.IPv4,
            includeLinkLocal: false,
          );
          for (final iface in interfaces) {
            if (iface.addresses.every((a) => a.isLoopback)) continue;
            try {
              socket.joinMulticast(InternetAddress(multicastGroup), iface);
              joined = true;
            } catch (_) {
              // 单个网卡不支持组播不影响其他网卡及广播/扫描兜底。
            }
          }
        } catch (_) {}
      }
    }
    // 某些平台/网卡不支持组播,降级为广播+扫描,不致命;
    // 状态上报给 UI 提示("当前网络组播被禁,发现依赖子网扫描")。
    if (joined != multicastJoined) {
      multicastJoined = joined;
      if (!_mcastHealth.isClosed) _mcastHealth.add(joined);
    }
    // 不可达单播引发的 ICMP reset 在读取处逐包忽略；真正的流错误/关闭
    // 才重绑，避免扫描大量候选地址时反复拆掉健康监听。
    _socketSub = socket.listen(
      (event) => _onSocketEvent(socket, event),
      // 只有当前 socket 的错误/关闭才触发重绑:旧 socket 的回调不能
      // 把新 socket 拆掉(否则启动/重建竞态会让 UDP 句柄不断消失)。
      // UDP send 的权限/不可达错误会异步进入 onError（例如沙盒拒绝某个
      // 扫描目标）。它只是单个目标失败，订阅也不会自动关闭；不能拆监听。
      // 真正的 socket 关闭由 onDone 处理。
      onError: (Object error) {},
      onDone: () => _onSocketClosed(socket),
    );
    _bindSignature = await _currentSignature();
    await _ensureSendSocket();
  }

  Future<RawDatagramSocket?> _ensureSendSocket() async {
    if (_sendSocket != null) return _sendSocket;
    if (!_started || _sendBinding) return null;
    _sendBinding = true;
    try {
      final sender = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        0,
        reuseAddress: true,
      );
      if (!_started) {
        sender.close();
        return null;
      }
      if (!_unicastOnly) sender.broadcastEnabled = true;
      _sendSocket = sender;
      _sendSocketSub = sender.listen(
        (event) => _onSocketEvent(sender, event),
        onError: (Object error) {},
        onDone: () {
          if (identical(sender, _sendSocket)) {
            _sendSocket = null;
            _sendSocketSub = null;
          }
        },
      );
      return sender;
    } catch (_) {
      return null;
    } finally {
      _sendBinding = false;
    }
  }

  void _onSocketClosed(RawDatagramSocket socket) {
    if (!identical(socket, _socket)) return;
    unawaited(_rebindSocket());
  }

  Future<void> _rebindSocket() async {
    if (!_started || _rebinding) return;
    // 首次绑定失败后没有 _rebinding 状态,这里允许恢复;后续正常重绑
    // 仍由标志位串行化,避免多个定时器并发创建 socket。
    _rebinding = true;
    try {
      await _socketSub?.cancel();
      _socketSub = null;
      _scanGeneration++;
      _scanning = false;
      _socket?.close();
      _socket = null;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      // 等待期间可能已经 stop()/dispose():此时再 bind 会留下一个
      // 脱离 stop 管控、仍占用端口的 socket 与订阅。
      if (!_started) return;
      await _bindSocket();
      if (!_started) return;
      await _announce(); // 重建后立即宣告
      unawaited(_scanSubnet()); // 新网段组播不可用时无需再等 15s
    } catch (_) {
      // 再失败:5s 后重试。
      Future.delayed(const Duration(seconds: 5), () {
        _rebinding = false;
        if (_started) unawaited(_rebindSocket());
      });
      return;
    } finally {
      _rebinding = false;
    }
  }

  /// 手动重扫(下拉刷新触发):立即宣告一次 + 子网扫描。
  Future<void> rescan() async {
    if (!_started) return;
    await _announce();
    unawaited(_scanSubnet());
  }

  Future<void> stop() async {
    _started = false;
    _announceTimer?.cancel();
    _scanTimer?.cancel();
    _expiryTimer?.cancel();
    _netWatchTimer?.cancel();
    _lastRecvAnyMs = 0;
    // 先停订阅再关 socket,防止在途报文写入已关闭的流。
    await _socketSub?.cancel();
    _socketSub = null;
    _socket?.close();
    _socket = null;
    await _sendSocketSub?.cancel();
    _sendSocketSub = null;
    _sendSocket?.close();
    _sendSocket = null;
    _sendBinding = false;
    _rebinding = false;
    _devices.clear();
    _lastPacketTimestampMs.clear();
    _replyCache.clear();
    _scanGeneration++;
    _scanning = false;
    // 控制器保留,stop 后可重新 start。
  }

  /// 彻底销毁(不可再 start)。引擎退出时调用。
  Future<void> dispose() async {
    await stop();
    if (!_expiredController.isClosed) await _expiredController.close();
    if (!_controller.isClosed) await _controller.close();
    if (!_mcastHealth.isClosed) await _mcastHealth.close();
  }

  // ------------------------------------------------------------ 发送

  Future<Uint8List> _buildPacket() async {
    final ts = DateTime.now().millisecondsSinceEpoch;
    // 精简披露:宣告只带配对必需字段。platform/deviceModel 属于隐私元数据,
    // 仅在配对(经 TLS 的 requestPair)或已成为可信设备后交换。
    final device = pb.DeviceInfo(
      deviceId: identity.deviceId,
      deviceName: identity.deviceName,
      platform: '',
      certFingerprint: identity.fingerprint,
      port: grpcPort,
      protocolVersion: protocolVersion,
      deviceModel: '',
    );
    final packet = pb.DiscoveryPacket(
      magic: magic,
      timestampMs: Int64(ts),
      device: device,
      certDer: Uint8List.fromList(Identity.derOfCertPem(identity.certPem)),
      // 签名覆盖 timestamp + 全部 DeviceInfo:改任何字段即失效。
      signature: await identity.signMessageAsync(
        _announceMessage(ts, device.writeToBuffer()),
      ),
    );
    return packet.writeToBuffer();
  }

  /// 验签摘要输入:8 字节大端时间戳 + DeviceInfo 序列化。
  static List<int> _announceMessage(int tsMs, List<int> deviceBytes) {
    final ts8 = Uint8List(8);
    ByteData.view(ts8.buffer).setInt64(0, tsMs, Endian.big);
    return [...ts8, ...deviceBytes];
  }

  Future<void> _announce() async {
    final socket = await _ensureSendSocket();
    if (socket == null) return;
    final data = await _buildPacket();

    if (!_unicastOnly) {
      // 1) 组播
      try {
        socket.send(data, InternetAddress(multicastGroup), discoveryPort);
      } catch (_) {}

      // 2) 定向广播(路由器不转发组播时兜底)
      for (final bcast in await _broadcastAddresses()) {
        try {
          socket.send(data, bcast, discoveryPort);
        } catch (_) {}
      }
    }

    // 3) 手动目标（iOS 也使用纯单播，无受限 entitlement）。
    for (final target in extraTargets) {
      final idx = target.lastIndexOf(':');
      if (idx <= 0) continue;
      final host = target.substring(0, idx);
      final port = int.tryParse(target.substring(idx + 1)) ?? discoveryPort;
      try {
        socket.send(data, InternetAddress(host), port);
      } catch (_) {}
    }
  }

  /// 子网扫描:按接口【真实子网掩码】计算网段单播探测
  /// (旧版硬编码 /24,/20 等大子网跨段设备互相发现不到,
  /// 组播再被企业 AP 禁掉就彻底失明)。掩码不可得时回退本机所在 /22。
  /// 扫描量上限:大于 /22 的网段只扫本机地址所在 /22。
  Future<void> _scanSubnet() async {
    if (_scanning) return; // 定时/手动/启动扫描不叠加形成 UDP 风暴
    final receiver = _socket;
    if (receiver == null) return;
    final socket = await _ensureSendSocket();
    if (socket == null) return;
    _scanning = true;
    final generation = ++_scanGeneration;
    try {
      final data = await _buildPacket();
      final ranges = await _localScanRanges();
      if (!identical(receiver, _socket)) return;
      for (final (base, hostBits) in ranges) {
        final total = 1 << hostBits;
        final start = base + 1; // 排除网络地址
        final end = base + total - 1; // 排除广播地址(for 用 < end)
        for (var raw = start, i = 0; raw < end; raw++, i++) {
          if (!identical(receiver, _socket) || !_started) return;
          final target = InternetAddress(_intToAddr(raw));
          try {
            socket.send(data, target, discoveryPort);
          } catch (_) {}
          // 小步快走,避免瞬时突发被交换机丢弃。
          if (i % 32 == 31) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
        }
      }
    } finally {
      if (generation == _scanGeneration) _scanning = false;
    }
  }

  /// 本机各 IPv4 地址所在的 (网络基址, 主机位数的较小值) 列表。
  Future<List<(int base, int hostBits)>> _localScanRanges() async {
    final out = <(int, int)>{};
    if (includeLoopbackScan) {
      out.add((_addrToInt('127.0.0.0'), 8));
    }
    final addrs = <String>[];
    try {
      for (final iface in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      )) {
        for (final a in iface.addresses) {
          if (!a.isLoopback) addrs.add(a.address);
        }
      }
    } catch (_) {}
    final masks = await _interfaceMasks();
    // iOS 无广播/组播受限能力时完全依赖单播扫描，允许覆盖本机所在
    // /20（4094 地址）；其他平台保持 /22 上限，因为还有组播/广播兜底。
    final maxHostBits = _unicastOnly ? 12 : 10;
    for (final a in addrs) {
      final mask = masks[a];
      if (mask != null) {
        final prefix = _maskToPrefix(mask);
        if (prefix >= 8 && prefix <= 32) {
          out.add(scanRangeForAddress(a, prefix, maxHostBits: maxHostBits));
          continue;
        }
      }
      // iOS/Android/macOS 无掩码 API:iOS 单播回退本机 /20，其余平台
      // 回退本机 /22，兼顾常见大子网与扫描上限。
      out.add(
        scanRangeForAddress(
          a,
          _unicastOnly ? 20 : 22,
          maxHostBits: maxHostBits,
        ),
      );
    }
    return out.toList();
  }

  /// 平台相关的 地址→掩码 表(best effort;失败返回空表走本机 /22 回退)。
  Future<Map<String, String>> _interfaceMasks() async {
    try {
      if (Platform.isWindows) {
        // ipconfig 输出按语言本地化,但"地址行 + 掩码行"顺序不变:
        // 非 255 开头的点分四段行是地址,其后最近的 255 开头行是掩码。
        final r = await Process.run('ipconfig', []);
        final text = r.stdout as String;
        final lines = text.split('\n');
        final quad = RegExp(r'\b(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})\b');
        String? pendingAddr;
        final out = <String, String>{};
        for (final raw in lines) {
          final m = quad.firstMatch(raw);
          if (m == null) continue;
          final v = m.group(1)!;
          if (v.startsWith('255.')) {
            if (pendingAddr != null) {
              out[pendingAddr] = v;
              pendingAddr = null;
            }
          } else {
            pendingAddr = v;
          }
        }
        return out;
      }
      if (Platform.isLinux) {
        // /proc/net/route:Iface Destination ... Mask(hex LE)。
        final route = await File('/proc/net/route').readAsString();
        final ifaces = <String>{};
        for (final line in route.split('\n').skip(1)) {
          final c = line.trim().split(RegExp(r'\s+'));
          if (c.length >= 8) ifaces.add(c[0]);
        }
        final nameToAddr = <String, String>{};
        for (final iface in await NetworkInterface.list(
          type: InternetAddressType.IPv4,
          includeLinkLocal: false,
        )) {
          for (final a in iface.addresses) {
            if (!a.isLoopback) nameToAddr[iface.name] = a.address;
          }
        }
        final out = <String, String>{};
        for (final line in route.split('\n').skip(1)) {
          final c = line.trim().split(RegExp(r'\s+'));
          if (c.length < 8) continue;
          final addr = nameToAddr[c[0]];
          if (addr == null) continue;
          final maskHex = c[7];
          if (maskHex.length != 8) continue;
          // 小端十六进制 → 点分掩码。
          final b = [
            int.parse(maskHex.substring(6, 8), radix: 16),
            int.parse(maskHex.substring(4, 6), radix: 16),
            int.parse(maskHex.substring(2, 4), radix: 16),
            int.parse(maskHex.substring(0, 2), radix: 16),
          ];
          if (b.every((x) => x == 0)) continue;
          out[addr] = b.join('.');
        }
        return out;
      }
    } catch (_) {}
    return const {};
  }

  /// 计算单个接口的扫描范围。大于 /22 的网段只扫描【本机地址所在】
  /// /22,而不是整个大网段的中间窗口;旧实现例如本机 192.168.32.197/20
  /// 会扫 192.168.38.1 起的一千个地址,恰好漏掉本机所在的 192.168.32/22。
  /// 内部公开以便纯 Dart 回归测试直接验证边界。
  static (int base, int hostBits) scanRangeForAddress(
    String address,
    int prefix, {
    int maxHostBits = 10,
  }) {
    final ip = _addrToInt(address);
    final cap = maxHostBits.clamp(2, 12);
    var hostBits = (32 - prefix).clamp(2, 32);
    var base = ip & ((0xFFFFFFFF << hostBits) & 0xFFFFFFFF);
    if (hostBits > cap) {
      hostBits = cap;
      base = ip & ((0xFFFFFFFF << hostBits) & 0xFFFFFFFF);
    }
    return (base, hostBits);
  }

  static int _addrToInt(String s) {
    final p = s.split('.');
    if (p.length != 4) return 0;
    return (int.parse(p[0]) << 24) |
        (int.parse(p[1]) << 16) |
        (int.parse(p[2]) << 8) |
        int.parse(p[3]);
  }

  static int _maskToInt(String mask) => _addrToInt(mask);

  static int _maskToPrefix(String mask) {
    var v = _addrToInt(mask);
    var n = 0;
    for (var i = 31; i >= 0; i--) {
      if ((v & (1 << i)) != 0) {
        n++;
      } else if (n > 0) {
        break; // 非连续掩码按前缀长度计
      }
    }
    return n;
  }

  static String _intToAddr(int v) =>
      '${(v >> 24) & 0xFF}.${(v >> 16) & 0xFF}.${(v >> 8) & 0xFF}.${v & 0xFF}';

  Future<List<InternetAddress>> _broadcastAddresses() async {
    final result = <InternetAddress>[];
    final masks = await _interfaceMasks();
    try {
      for (final iface in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      )) {
        for (final addr in iface.addresses) {
          if (addr.isLoopback) continue;
          final mask = masks[addr.address];
          if (mask != null && _maskToPrefix(mask) >= 8) {
            // 按真实掩码计算定向广播地址(旧版 /24 假定)。
            final bcast =
                _addrToInt(addr.address) | (~_maskToInt(mask) & 0xFFFFFFFF);
            result.add(InternetAddress(_intToAddr(bcast)));
            continue;
          }
          final parts = addr.address.split('.');
          if (parts.length != 4) continue;
          result.add(
            InternetAddress('${parts[0]}.${parts[1]}.${parts[2]}.255'),
          );
        }
      }
    } catch (_) {}
    // 受限广播与定向广播都发:部分 AP/防火墙只放行其中一种。
    if (result.every((a) => a.address != '255.255.255.255')) {
      result.add(InternetAddress('255.255.255.255'));
    }
    return result;
  }

  // ------------------------------------------------------------ 接收

  void _onSocketEvent(RawDatagramSocket source, RawSocketEvent event) {
    final receiveSide = identical(source, _socket);
    final sendSide = identical(source, _sendSocket);
    if (!receiveSide && !sendSide) return;
    if (event == RawSocketEvent.closed) {
      if (receiveSide) {
        unawaited(_rebindSocket());
      } else {
        _sendSocket = null;
        _sendSocketSub = null;
      }
      return;
    }
    if (event != RawSocketEvent.read) return;
    try {
      while (true) {
        final dg = source.receive();
        if (dg == null) break;
        if (_datagramPending >= _maxPendingDatagrams) continue;
        _datagramPending++;
        final data = dg.data;
        final host = dg.address.address;
        final srcPort = dg.port;
        _datagramChain = _datagramChain.then((_) async {
          try {
            await _handleDatagram(data, host, srcPort);
          } catch (_) {
            // 单个报文处理异常不毒化串行链。
          } finally {
            _datagramPending--;
          }
        });
      }
    } catch (_) {
      // 子网单播扫描不可达地址时，Windows/macOS 都可能把 ICMP
      // unreachable/reset 表面化为 receive() 异常。它只是某一个探测目标
      // 不可达，并不代表监听 socket 死亡。真正关闭由 onDone 处理，
      // 罕见失聪由 90s 看门狗兜底。
    }
  }

  Future<void> _handleDatagram(Uint8List data, String host, int srcPort) async {
    if (_controller.isClosed) return; // 已销毁
    pb.DiscoveryPacket packet;
    try {
      packet = pb.DiscoveryPacket.fromBuffer(data);
    } catch (_) {
      return; // 无法解析,丢弃
    }
    // 协议指纹校验:magic、版本(v2 起)、非自身、ID/端口合法。
    if (packet.magic != magic) return;
    if (packet.device.protocolVersion != protocolVersion) return;
    final id = packet.device.deviceId;
    if (id.isEmpty || id == identity.deviceId) return;
    if (packet.device.port <= 0 || packet.device.port > 65535) return;

    // ---- v2 安全校验 ----
    final now = DateTime.now().millisecondsSinceEpoch;
    final ts = packet.timestampMs.toInt();
    if (ts <= 0) return;
    final certDer = packet.certDer;
    if (certDer.isEmpty || packet.signature.isEmpty) return;
    // 指纹必须存在且等于证书 DER 哈希;空指纹不能作为降级通道。
    final certFpr = sha256.convert(certDer).toString();
    if (packet.device.certFingerprint != certFpr) return;
    final existing = _devices[id];
    // deviceId 绑定首次可信指纹:不一致的宣告丢弃且不刷新 lastSeen,
    // 否则冒名者可以长期占据该条目、让真实设备永远进不来。
    if (existing != null && existing.info.certFingerprint != certFpr) return;
    // ECDSA 覆盖 timestamp + 全部 DeviceInfo:改任何字段即失效。
    final msg = _announceMessage(ts, packet.device.writeToBuffer());
    if (!await Identity.verifyWithCertDerAsync(
      certDer,
      msg,
      packet.signature,
    )) {
      return;
    }
    // 同一签名报文可能经组播、广播、扫描重复到达,只处理一次;旧报文
    // 也不能刷新在线状态。不要要求两端 wall-clock 相同(热点常无 NTP)。
    final lastTimestamp = _lastPacketTimestampMs[id];
    if (lastTimestamp != null && ts <= lastTimestamp) return;

    _lastPacketTimestampMs[id] = ts;
    // 只有通过完整验签且非重放的报文才刷新接收看门狗;伪造/损坏流量
    // 不能掩盖 socket 已经失聪的事实。
    _lastRecvAnyMs = now;
    // 重复宣告必须刷新 host/port/DeviceInfo:端口退化、DHCP/换网后
    // 已配对链路才能立即改用新地址,而不是继续拨旧地址。
    final device = DiscoveredDevice(
      info: packet.device,
      host: host,
      port: packet.device.port,
      lastSeenMs: now,
    );
    _devices[id] = device;
    _controller.add(device);

    // 对来源端点回执一次,保证扫描方/被扫方互相可见(限频防回环风暴)。
    // key 含源端口:同机多实例/ NAT 后多个端点不会互相吞掉回执。
    final replyKey = '$host:$srcPort';
    final lastReply = _replyCache[replyKey] ?? 0;
    if (now - lastReply > announceInterval.inMilliseconds) {
      _replyCache[replyKey] = now;
      try {
        _sendSocket?.send(await _buildPacket(), InternetAddress(host), srcPort);
      } catch (_) {}
    }
  }

  void _expireStale() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final ttl = announceInterval.inMilliseconds * 4;
    final expired = <String>[];
    _devices.removeWhere((id, d) {
      final stale = now - d.lastSeenMs > ttl;
      if (stale) expired.add(id);
      return stale;
    });
    for (final id in expired) {
      _lastPacketTimestampMs.remove(id);
      _expiredController.add(id);
    }
  }

  /// 手动指定地址添加设备(输入 IP,直接发探测)。
  Future<void> probe(String host, {int? port}) async {
    try {
      final sender = await _ensureSendSocket();
      sender?.send(
        await _buildPacket(),
        InternetAddress(host),
        port ?? discoveryPort,
      );
    } catch (_) {}
  }
}
