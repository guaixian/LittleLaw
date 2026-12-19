import 'dart:io';

import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:test/test.dart';

void main() {
  test('connection refused 识别 Windows/macOS/Linux 文案', () {
    expect(
      LittleLawEngine.isConnectionRefused(
        'gRPC Error UNAVAILABLE SocketException: 远程计算机拒绝网络连接 '
        'errno = 1225',
      ),
      isTrue,
    );
    expect(
      LittleLawEngine.isConnectionRefused('Connection refused errno = 111'),
      isTrue,
    );
    expect(
      LittleLawEngine.isConnectionRefused('errno = 61'),
      isTrue,
    );
    expect(LittleLawEngine.isConnectionRefused('timeout'), isFalse);
  });

  test('监听健康时 recover 只重宣告不换端口', () async {
    final dir = await Directory.systemTemp.createTemp('ll_reach_');
    final engine = await LittleLawEngine.start(
      dataDir: dir.path,
      grpcPort: 0,
      discoveryPort: 48991,
      deviceName: 'reach-test',
    );
    try {
      final port = engine.grpcPort;
      expect(port, greaterThan(0));
      expect(await engine.recoverLanListener(), isTrue);
      expect(engine.grpcPort, port);
      expect(engine.discovery.grpcPort, port);
      expect(engine.pairing.grpcPort, port);
    } finally {
      await engine.dispose();
      await dir.delete(recursive: true);
    }
  });
}
