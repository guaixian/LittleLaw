import 'dart:convert';
import 'dart:io';

/// 局域网 OOB 载荷(二维码 / NFC NDEF 文本):读取方拿到地址与一次性
/// tap 令牌后,直连对方 gRPC 并调 PairWithTap 完成免 PIN 配对。
class LanOobPayload {
  LanOobPayload({
    required this.tapToken,
    required this.addresses,
    required this.deviceId,
    required this.deviceName,
    required this.fingerprint,
    int? createdAtMs,
  }) : createdAtMs = createdAtMs ?? DateTime.now().millisecondsSinceEpoch;

  static const currentVersion = 1;

  final String tapToken;
  final List<String> addresses; // host:port 候选
  final String deviceId;
  final String deviceName;
  final String fingerprint;
  final int createdAtMs;

  /// 并行探测载荷地址的 TCP 可达性,再按顺序执行真正的配对动作。
  ///
  /// 桌面端常把 Hyper-V/VMware/WSL 地址排在物理网卡前。旧调用直接逐个
  /// pairViaTap,每个黑洞地址都要等 10~15 秒;这里只做轻量 TCP 探测,
  /// 不发送令牌或应用数据,成功后才调用 [action](TLS 指纹 pinning 不变)。
  /// 真正的配对仍串行,避免多个 RPC 同时消费展示方的一次性 tap 令牌。
  Future<T> useFirstReachable<T>(
    Future<T> Function(String host, int port) action, {
    Duration probeTimeout = const Duration(milliseconds: 1200),
  }) async {
    final candidates = <String, ({String host, int port})>{};
    for (final address in addresses) {
      final idx = address.lastIndexOf(':');
      if (idx <= 0) continue;
      final host = address.substring(0, idx);
      final port = int.tryParse(address.substring(idx + 1));
      if (host.isEmpty || port == null || port <= 0 || port > 65535) continue;
      candidates[address] = (host: host, port: port);
    }
    if (candidates.isEmpty) {
      throw StateError('配对载荷没有有效地址候选');
    }

    Future<({String host, int port})?> probe(
      ({String host, int port}) endpoint,
    ) async {
      try {
        final socket = await Socket.connect(
          endpoint.host,
          endpoint.port,
          timeout: probeTimeout,
        );
        socket.destroy();
        return endpoint;
      } catch (_) {
        return null;
      }
    }

    // Future.wait 等待的是并行探测,最坏耗时是单次 probeTimeout,而不是
    // addresses.length × 15s。保留 QR 原始顺序作为确定性 tie-breaker。
    final probed = await Future.wait(candidates.values.map(probe));
    final reachable = probed.whereType<({String host, int port})>().toList();
    if (reachable.isEmpty) {
      throw StateError('所有地址候选均不可达(TCP 连接失败)');
    }

    Object? lastError;
    for (final endpoint in reachable) {
      try {
        return await action(endpoint.host, endpoint.port);
      } catch (e) {
        lastError = e; // TCP 可达不代表 TLS/身份正确,继续尝试其他地址。
      }
    }
    throw StateError('所有可达地址配对失败: $lastError');
  }

  String encode() {
    return 'LLT1.${base64UrlEncode(utf8.encode(jsonEncode({'v': currentVersion, 'tap': tapToken, 'addr': addresses, 'id': deviceId, 'name': deviceName, 'fpr': fingerprint, 'ts': createdAtMs})))}';
  }

  static LanOobPayload decode(String encoded) {
    // base45 载荷可能含空格,只剥换行类空白。
    final text = encoded.replaceAll(RegExp(r'[\r\n\t]'), '');
    if (!text.startsWith('LLT1.')) {
      throw const FormatException('不是 LittleLaw 局域网载荷(缺少 LLT1 前缀)');
    }
    Map<String, dynamic> json;
    try {
      json =
          jsonDecode(utf8.decode(base64Url.decode(text.substring(5))))
              as Map<String, dynamic>;
    } catch (_) {
      throw const FormatException('载荷内容损坏');
    }
    if (json['v'] != currentVersion) {
      throw FormatException('载荷版本不兼容: ${json['v']}');
    }
    final tap = json['tap'];
    final addrs = (json['addr'] as List?)?.cast<String>();
    if (tap is! String || tap.isEmpty || addrs == null || addrs.isEmpty) {
      throw const FormatException('载荷缺少令牌或地址');
    }
    // 指纹必须存在且为 64-hex:一碰配对连接 pin 到它(MITM 防护),
    // 缺失时静默降级为空串会让免 PIN 通道裸奔。
    final fpr = json['fpr'];
    if (fpr is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(fpr)) {
      throw const FormatException('载荷缺少有效证书指纹');
    }
    return LanOobPayload(
      tapToken: tap,
      addresses: addrs,
      deviceId: json['id'] as String? ?? '',
      deviceName: json['name'] as String? ?? '未知设备',
      fingerprint: fpr,
      createdAtMs: json['ts'] as int? ?? 0,
    );
  }
}
