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
  test('配对取消:A 取消请求后 B 再点同意,双方都不入账', () async {
    final dirA = Directory.systemTemp.createTempSync('ll_ca_');
    final dirB = Directory.systemTemp.createTempSync('ll_cb_');
    final a = await LittleLawEngine.start(
      dataDir: dirA.path,
      grpcPort: 0,
      discoveryPort: 48951,
      deviceName: 'A',
      discoveryTargets: ['127.0.0.1:48952'],
    );
    final b = await LittleLawEngine.start(
      dataDir: dirB.path,
      grpcPort: 0,
      discoveryPort: 48952,
      deviceName: 'B',
      discoveryTargets: ['127.0.0.1:48951'],
    );
    try {
      await waitFor(
        () => a.discovery.current.any((d) => d.deviceId == b.identity.deviceId),
        description: 'A 发现 B',
      );
      final bSeen = a.discovery.current.firstWhere(
        (d) => d.deviceId == b.identity.deviceId,
      );

      // B 收到请求后先记下 requestId,不立即同意。
      PairRequestEvent? pending;
      final sub = b.pairRequests.listen((e) => pending = e);
      final future = a.requestPair(bSeen);
      await waitFor(() => pending != null, description: 'B 收到配对请求');

      // A 取消。
      await a.cancelPairRequest(b.identity.deviceId);

      // B 之后(用户手慢)才点同意 → 应无效。
      b.respondPair(pending!.requestId, true);
      final result = await future;
      await sub.cancel();

      expect(result.accepted, isFalse, reason: '取消后 B 的同意必须无效');
      expect(a.peerById(b.identity.deviceId), isNull, reason: 'A 侧不得入账');
      expect(b.peerById(a.identity.deviceId), isNull, reason: 'B 侧不得入账');

      // 取消不能终止 UDP 或让设备从发现快照永久消失;必须等到取消后的
      // 新宣告,再用这份最新地址重新发起并成功配对。
      expect(
        a.discovery.current.any((d) => d.deviceId == b.identity.deviceId),
        isTrue,
        reason: '取消配对不应清空 discovery.current',
      );
      final rediscovered = await a.discoveredDevices
          .firstWhere((d) => d.deviceId == b.identity.deviceId)
          .timeout(const Duration(seconds: 20));

      PairRequestEvent? secondPending;
      final secondSub = b.pairRequests.listen((e) => secondPending = e);
      final secondFuture = a.requestPair(rediscovered);
      await waitFor(() => secondPending != null, description: '取消后能再次发起配对');
      b.respondPair(secondPending!.requestId, true);
      final secondResult = await secondFuture.timeout(
        const Duration(seconds: 15),
      );
      await secondSub.cancel();
      expect(secondResult.accepted, isTrue, reason: secondResult.message);
      expect(a.peerById(b.identity.deviceId), isNotNull);
      expect(b.peerById(a.identity.deviceId), isNotNull);
    } finally {
      await a.dispose();
      await b.dispose();
      try {
        dirA.deleteSync(recursive: true);
        dirB.deleteSync(recursive: true);
      } catch (_) {}
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('取消后立即重试:旧请求清理不能吃掉新请求,第二次仍可取消', () async {
    final dirA = Directory.systemTemp.createTempSync('ll_cr_a_');
    final dirB = Directory.systemTemp.createTempSync('ll_cr_b_');
    final a = await LittleLawEngine.start(
      dataDir: dirA.path,
      grpcPort: 0,
      discoveryPort: 48953,
      deviceName: 'retry-A',
      discoveryTargets: ['127.0.0.1:48954'],
    );
    final b = await LittleLawEngine.start(
      dataDir: dirB.path,
      grpcPort: 0,
      discoveryPort: 48954,
      deviceName: 'retry-B',
      discoveryTargets: ['127.0.0.1:48953'],
    );
    StreamSubscription<PairRequestEvent>? sub;
    try {
      await waitFor(
        () => a.discovery.current.any((d) => d.deviceId == b.identity.deviceId),
        description: '重试测试发现 B',
      );
      final seen = a.discovery.current.firstWhere(
        (d) => d.deviceId == b.identity.deviceId,
      );
      PairRequestEvent? firstPending;
      PairRequestEvent? secondPending;
      sub = b.pairRequests.listen((e) {
        if (firstPending == null) {
          firstPending = e;
        } else {
          secondPending = e;
        }
      });
      final firstFuture = a.requestPair(seen);
      await waitFor(() => firstPending != null, description: '第一请求挂起');

      // 与 UI 一致:取消按钮 unawaited(cancel),用户随即再次点击配对。
      // requestPairWith 在第一次 await 前同步登记新 requestId,因此旧请求
      // 随后的 finally 必须只清自己的条目。
      final firstCancel = a.cancelPairRequest(b.identity.deviceId);
      final secondFuture = a.requestPair(seen);
      await firstCancel.timeout(const Duration(seconds: 5));
      final firstResult = await firstFuture.timeout(const Duration(seconds: 5));
      expect(firstResult.accepted, isFalse);
      await waitFor(() => secondPending != null, description: '第二请求挂起');

      await a
          .cancelPairRequest(b.identity.deviceId)
          .timeout(const Duration(seconds: 5));
      final secondResult = await secondFuture.timeout(
        const Duration(seconds: 3),
        onTimeout: () =>
            throw StateError('第二次取消失效:旧请求 finally 删除了新 outgoing 条目'),
      );
      expect(secondResult.accepted, isFalse);
      expect(a.peerById(b.identity.deviceId), isNull);
      expect(b.peerById(a.identity.deviceId), isNull);

      // 两次取消后仍应收到新 UDP 宣告,第三次可正常配对。
      final latest = await a.discoveredDevices
          .firstWhere((d) => d.deviceId == b.identity.deviceId)
          .timeout(const Duration(seconds: 20));
      PairRequestEvent? thirdPending;
      await sub.cancel();
      sub = b.pairRequests.listen((e) => thirdPending = e);
      final thirdFuture = a.requestPair(latest);
      await waitFor(() => thirdPending != null, description: '第三请求挂起');
      b.respondPair(thirdPending!.requestId, true);
      final thirdResult = await thirdFuture.timeout(
        const Duration(seconds: 15),
      );
      expect(thirdResult.accepted, isTrue, reason: thirdResult.message);
    } finally {
      await sub?.cancel();
      await a.dispose();
      await b.dispose();
      try {
        dirA.deleteSync(recursive: true);
        dirB.deleteSync(recursive: true);
      } catch (_) {}
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
