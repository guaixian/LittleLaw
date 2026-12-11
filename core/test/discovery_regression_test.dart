import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:littlelaw_core/src/discovery/discovery.dart';
import 'package:littlelaw_core/src/generated/littlelaw.pb.dart' as pb;
import 'package:test/test.dart';

Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  throw TimeoutException('condition not met');
}

Future<int> _unusedUdpPort() async {
  final socket = await RawDatagramSocket.bind(
    InternetAddress.anyIPv4,
    0,
    reuseAddress: false,
  );
  final port = socket.port;
  socket.close();
  return port;
}

pb.DiscoveryPacket _signedPacket(
  Identity identity, {
  required int timestampMs,
  int grpcPort = 47520,
  String? claimedFingerprint,
}) {
  final device = pb.DeviceInfo(
    deviceId: identity.deviceId,
    deviceName: 'signed-peer',
    certFingerprint: claimedFingerprint ?? identity.fingerprint,
    port: grpcPort,
    protocolVersion: DiscoveryService.protocolVersion,
  );
  final ts8 = Uint8List(8);
  ByteData.view(ts8.buffer).setInt64(0, timestampMs, Endian.big);
  final deviceBytes = device.writeToBuffer();
  return pb.DiscoveryPacket(
    magic: DiscoveryService.magic,
    timestampMs: Int64(timestampMs),
    device: device,
    certDer: Uint8List.fromList(Identity.derOfCertPem(identity.certPem)),
    signature: identity.signMessage(<int>[...ts8, ...deviceBytes]),
  );
}

void main() {
  test(
    'signed discovery accepts clock skew, deduplicates and refreshes port',
    () async {
      final dirA = Directory.systemTemp.createTempSync('ll_dsc_a_');
      final dirB = Directory.systemTemp.createTempSync('ll_dsc_b_');
      final local = await Identity.loadOrCreate(dirA.path);
      final remote = await Identity.loadOrCreate(dirB.path);
      final port = await _unusedUdpPort();
      final service = DiscoveryService(
        identity: local,
        grpcPort: 47520,
        discoveryPort: port,
        announceInterval: const Duration(seconds: 1),
      );
      RawDatagramSocket? sender;
      StreamSubscription<DiscoveredDevice>? sub;
      try {
        await service.start();
        sender = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
        final events = <DiscoveredDevice>[];
        sub = service.devices.listen(events.add);

        // 手机热点/离线环境不保证 NTP 同步;合法 ECDSA 签名不应因本机
        // wall-clock 差 10 分钟而整台设备消失。
        final oldTs = DateTime.now()
            .subtract(const Duration(minutes: 10))
            .millisecondsSinceEpoch;
        final first = _signedPacket(
          remote,
          timestampMs: oldTs,
          grpcPort: 41001,
        );
        final bytes = first.writeToBuffer();
        sender.send(bytes, InternetAddress.loopbackIPv4, port);
        await _waitFor(() => events.length == 1);
        expect(events.single.deviceId, remote.deviceId);
        expect(events.single.port, 41001);
        final firstSeen = events.single.lastSeenMs;

        // 同一签名包从组播/广播/扫描重复到达,或被攻击者重放,不能刷新 TTL。
        sender.send(bytes, InternetAddress.loopbackIPv4, port);
        sender.send(bytes, InternetAddress.loopbackIPv4, port);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(events, hasLength(1));
        expect(service.current.single.lastSeenMs, firstSeen);

        // 新宣告仍是完整验签,并立即刷新可用 gRPC 端口。
        final second = _signedPacket(
          remote,
          timestampMs: oldTs + 1,
          grpcPort: 41002,
        );
        sender.send(second.writeToBuffer(), InternetAddress.loopbackIPv4, port);
        await _waitFor(() => events.length == 2);
        expect(service.current.single.port, 41002);
      } finally {
        await sub?.cancel();
        sender?.close();
        await service.dispose();
        try {
          dirA.deleteSync(recursive: true);
          dirB.deleteSync(recursive: true);
        } catch (_) {}
      }
    },
  );

  test(
    'bad signatures and empty fingerprint do not poison UDP receive',
    () async {
      final dirA = Directory.systemTemp.createTempSync('ll_dsv_a_');
      final dirB = Directory.systemTemp.createTempSync('ll_dsv_b_');
      final local = await Identity.loadOrCreate(dirA.path);
      final remote = await Identity.loadOrCreate(dirB.path);
      final port = await _unusedUdpPort();
      final service = DiscoveryService(
        identity: local,
        grpcPort: 47520,
        discoveryPort: port,
        announceInterval: const Duration(seconds: 1),
      );
      RawDatagramSocket? sender;
      try {
        await service.start();
        sender = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
        final now = DateTime.now().millisecondsSinceEpoch;
        final bad = _signedPacket(remote, timestampMs: now);
        bad.signature[0] = bad.signature[0] ^ 0x01;
        sender.send(bad.writeToBuffer(), InternetAddress.loopbackIPv4, port);
        final emptyFpr = _signedPacket(
          remote,
          timestampMs: now + 1,
          claimedFingerprint: '',
        );
        sender.send(
          emptyFpr.writeToBuffer(),
          InternetAddress.loopbackIPv4,
          port,
        );
        sender.send(<int>[1, 2, 3, 4], InternetAddress.loopbackIPv4, port);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(service.current, isEmpty);

        // 坏包之后无需重启/重绑,下一份合法签名报文仍可立即 emit。
        final good = _signedPacket(remote, timestampMs: now + 2);
        final eventFuture = service.devices.first;
        sender.send(good.writeToBuffer(), InternetAddress.loopbackIPv4, port);
        final event = await eventFuture.timeout(const Duration(seconds: 2));
        expect(event.info.certFingerprint, remote.fingerprint);
      } finally {
        sender?.close();
        await service.dispose();
        try {
          dirA.deleteSync(recursive: true);
          dirB.deleteSync(recursive: true);
        } catch (_) {}
      }
    },
  );

  test('large subnet scan uses the local /22 window', () {
    final result = DiscoveryService.scanRangeForAddress('192.168.32.197', 20);
    const expectedBase = (192 << 24) | (168 << 16) | (32 << 8);
    const local = (192 << 24) | (168 << 16) | (32 << 8) | 197;
    expect(result.$2, 10);
    expect(result.$1, expectedBase);
    expect(local, greaterThanOrEqualTo(result.$1));
    expect(local, lessThan(result.$1 + (1 << result.$2)));

    final small = DiscoveryService.scanRangeForAddress('10.20.30.40', 23);
    expect(small.$2, 9);
    expect(small.$1, (10 << 24) | (20 << 16) | (30 << 8));

    // 无 Multicast entitlement 的 iOS 使用纯单播，允许覆盖完整本机 /20。
    final iosUnicast = DiscoveryService.scanRangeForAddress(
      '192.168.32.197',
      20,
      maxHostBits: 12,
    );
    expect(iosUnicast.$2, 12);
    expect(iosUnicast.$1, expectedBase);
    expect(
      (192 << 24) | (168 << 16) | (47 << 8) | 250,
      lessThan(iosUnicast.$1 + (1 << iosUnicast.$2)),
    );
  });
}
