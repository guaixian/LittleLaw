import 'dart:async';
import 'dart:io';

import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:test/test.dart';

LanOobPayload _payload(List<String> addresses) => LanOobPayload(
  tapToken: 'token',
  addresses: addresses,
  deviceId: 'device',
  deviceName: 'device',
  fingerprint: 'ab' * 32,
);

Future<void> _waitOnline(LittleLawEngine a, LittleLawEngine b) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(deadline)) {
    if (a.isOnline(b.identity.deviceId) && b.isOnline(a.identity.deviceId)) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  throw TimeoutException('paired peers did not connect');
}

void main() {
  test('TCP preflight filters dead QR addresses in parallel', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final serverSub = server.listen((socket) => socket.destroy());
    try {
      final payload = _payload(<String>[
        '192.0.2.1:65000',
        'not-an-address',
        '127.0.0.1:${server.port}',
      ]);
      final attempts = <String>[];
      final watch = Stopwatch()..start();
      final result = await payload.useFirstReachable<String>((
        host,
        port,
      ) async {
        attempts.add('$host:$port');
        return 'paired';
      }, probeTimeout: const Duration(milliseconds: 200));
      watch.stop();
      expect(result, 'paired');
      expect(attempts, <String>['127.0.0.1:${server.port}']);
      expect(
        watch.elapsed,
        lessThan(const Duration(seconds: 3)),
        reason: '不可达地址不能再各自等待一次 15s gRPC 超时',
      );
    } finally {
      await serverSub.cancel();
      await server.close();
    }
  });

  test('all dead QR addresses fail within one probe window', () async {
    final payload = _payload(<String>[
      '192.0.2.1:9',
      '198.51.100.1:9',
      '203.0.113.1:9',
    ]);
    final watch = Stopwatch()..start();
    await expectLater(
      payload.useFirstReachable<void>(
        (host, port) async {},
        probeTimeout: const Duration(milliseconds: 150),
      ),
      throwsStateError,
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test(
    'real QR TLS pairing and immediate connect bypass dead first address',
    () async {
      final dirA = Directory.systemTemp.createTempSync('ll_qr_fast_a_');
      final dirB = Directory.systemTemp.createTempSync('ll_qr_fast_b_');
      final a = await LittleLawEngine.start(
        dataDir: dirA.path,
        grpcPort: 0,
        discoveryPort: 48935,
        deviceName: 'QR-A',
      );
      final b = await LittleLawEngine.start(
        dataDir: dirB.path,
        grpcPort: 0,
        discoveryPort: 48937,
        deviceName: 'QR-B',
      );
      try {
        final original = LanOobPayload.decode(await a.enableTapPairing());
        final qr = LanOobPayload(
          tapToken: original.tapToken,
          addresses: <String>[
            '192.0.2.1:${a.grpcPort}', // 模拟排在物理地址前的虚拟网卡黑洞。
            '127.0.0.1:${a.grpcPort}',
          ],
          deviceId: original.deviceId,
          deviceName: original.deviceName,
          fingerprint: original.fingerprint,
        );
        final watch = Stopwatch()..start();
        final result = await qr.useFirstReachable(
          (host, port) =>
              b.pairing.pairViaTap(host, port, qr.tapToken, qr.fingerprint),
          probeTimeout: const Duration(milliseconds: 200),
        );
        watch.stop();
        expect(result.accepted, isTrue, reason: result.message);
        expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
        expect(a.peerById(b.identity.deviceId), isNotNull);
        expect(b.peerById(a.identity.deviceId), isNotNull);

        // 与 quick_pair/remote_pair 成功路径一致:利用 pairViaTap 保存的
        // lastHost/lastPort 立即建链,不等 UDP 发现。双端发现端口不同且未互指。
        b.sync.ensureSession(b.peerById(a.identity.deviceId)!);
        a.sync.ensureSession(a.peerById(b.identity.deviceId)!);
        await _waitOnline(a, b);
      } finally {
        await a.dispose();
        await b.dispose();
        try {
          dirA.deleteSync(recursive: true);
          dirB.deleteSync(recursive: true);
        } catch (_) {}
      }
    },
    timeout: const Timeout(Duration(seconds: 40)),
  );
}
