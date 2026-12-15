import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:littlelaw_core/littlelaw_core.dart';

Future<void> waitFor(
  bool Function() cond, {
  Duration timeout = const Duration(seconds: 15),
  String description = 'condition',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (cond()) return;
    await Future.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('waitFor timeout: $description');
}

void main() {
  test('配对请求回放:订阅晚于请求到达也能收到挂起请求并同意', () async {
    final dirA = Directory.systemTemp.createTempSync('ll_rp_a_');
    final dirB = Directory.systemTemp.createTempSync('ll_rp_b_');
    final a = await LittleLawEngine.start(
      dataDir: dirA.path,
      grpcPort: 0,
      discoveryPort: 48961,
      deviceName: 'Desktop A',
      discoveryTargets: ['127.0.0.1:48962'],
    );
    final b = await LittleLawEngine.start(
      dataDir: dirB.path,
      grpcPort: 0,
      discoveryPort: 48962,
      deviceName: 'Phone B',
      discoveryTargets: ['127.0.0.1:48961'],
    );
    try {
      // 手工构造发现结果(本机 UDP loopback 环境不可靠,不依赖发现层)。
      final bSeen = DiscoveredDevice(
        info: b.pairing.myInfo,
        host: '127.0.0.1',
        port: b.grpcPort,
        lastSeenMs: DateTime.now().millisecondsSinceEpoch,
      );

      // B 先不订阅(UI 弹窗监听晚挂):请求到达后挂起。
      final future = a.requestPair(bSeen);
      await waitFor(
        () => b.pendingPairRequests.isNotEmpty,
        description: 'B 挂起配对请求',
      );

      // 晚订阅必须回放挂起请求,否则弹窗永远不出现。
      final event = await b.pairRequests.first.timeout(
        const Duration(seconds: 5),
      );
      expect(event.requester.deviceName, 'Desktop A');
      expect(event.pin, a.pinFor(b.identity.fingerprint));

      b.respondPair(event.requestId, true);
      final result = await future;
      expect(result.accepted, isTrue, reason: result.message);
      expect(b.pendingPairRequests, isEmpty);
    } finally {
      await a.dispose();
      await b.dispose();
      dirA.deleteSync(recursive: true);
      dirB.deleteSync(recursive: true);
    }
  });
}
