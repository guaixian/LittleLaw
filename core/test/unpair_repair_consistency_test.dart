import 'dart:io';

import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:test/test.dart';

DiscoveredDevice seen(LittleLawEngine e) => DiscoveredDevice(
  info: e.pairing.myInfo,
  host: '127.0.0.1',
  port: e.grpcPort,
  lastSeenMs: DateTime.now().millisecondsSinceEpoch,
);

void main() {
  test('离线解除→本地立即清→重连补发→重新配对不被旧通知误杀', () async {
    final dirA = Directory.systemTemp.createTempSync('ll_ur_a_');
    final dirB = Directory.systemTemp.createTempSync('ll_ur_b_');
    var a = await LittleLawEngine.start(
      dataDir: dirA.path,
      grpcPort: 0,
      discoveryPort: 49241,
      deviceName: 'Windows',
    );
    var b = await LittleLawEngine.start(
      dataDir: dirB.path,
      grpcPort: 0,
      discoveryPort: 49243,
      deviceName: 'Phone',
    );
    final bPort = b.grpcPort;
    try {
      // 首次配对(手工发现结果,不依赖 UDP)。
      final sub1 = b.pairRequests.listen(
        (e) => b.respondPair(e.requestId, true),
      );
      final r1 = await a.requestPair(seen(b));
      await sub1.cancel();
      expect(r1.accepted, isTrue, reason: r1.message);
      final aId = a.identity.deviceId;
      final bId = b.identity.deviceId;
      expect(a.peerById(bId), isNotNull);
      expect(b.peerById(aId), isNotNull);
      a.store.updatePeerSeen(
        bId,
        '127.0.0.1',
        bPort,
        DateTime.now().millisecondsSinceEpoch,
      );

      // 手机离线(关 Wi-Fi 模拟),Windows 解除:本地必须立即清,
      // 不能等对方重连;通知进 outbox。
      await b.dispose();
      final sw = Stopwatch()..start();
      await a.unpair(bId);
      sw.stop();
      expect(a.peerById(bId), isNull, reason: '本地会话/联系人应立即移除');
      expect(sw.elapsed, lessThan(const Duration(seconds: 20)));
      expect(a.store.unpairOutbox().map((e) => e.deviceId), contains(bId));

      // 手机重连:补发旧解绑通知,手机侧清掉。
      b = await LittleLawEngine.start(
        dataDir: dirB.path,
        grpcPort: bPort,
        discoveryPort: 49243,
        deviceName: 'Phone',
      );
      expect(b.peerById(aId), isNotNull);
      await a.pairing.flushUnpairOutbox();
      expect(b.peerById(aId), isNull, reason: '补发后对方应清除');
      expect(a.store.unpairOutbox(), isEmpty);

      // 重新配对前人为塞一条旧解绑通知(模拟双方都离线解除的残留),
      // 配对成功后必须作废,补发不能误杀新配对。
      a.store.queueUnpairNotice(
        Peer(
          deviceId: bId,
          deviceName: 'Phone',
          platform: 'ios',
          certFingerprint: b.identity.fingerprint,
          token: 'stale-token',
          pairedAtMs: 1,
          lastHost: '127.0.0.1',
          lastPort: bPort,
        ),
      );
      final sub2 = b.pairRequests.listen(
        (e) => b.respondPair(e.requestId, true),
      );
      final r2 = await a.requestPair(seen(b));
      await sub2.cancel();
      expect(r2.accepted, isTrue, reason: r2.message);
      expect(a.peerById(bId), isNotNull);
      expect(b.peerById(aId), isNotNull);
      expect(
        a.store.unpairOutbox(),
        isEmpty,
        reason: '重新配对成功应清掉旧解绑出箱',
      );
      await a.pairing.flushUnpairOutbox();
      expect(a.peerById(bId), isNotNull, reason: '旧通知不能误杀新配对(A)');
      expect(b.peerById(aId), isNotNull, reason: '旧通知不能误杀新配对(B)');
    } finally {
      await a.dispose();
      await b.dispose();
      try {
        dirA.deleteSync(recursive: true);
        dirB.deleteSync(recursive: true);
      } catch (_) {}
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
