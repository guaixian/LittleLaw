import 'dart:async';
import 'dart:io';

import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:littlelaw_core/src/discovery/discovery.dart';
import 'package:littlelaw_core/src/identity/identity.dart';
import 'package:test/test.dart';

Future<void> main() async {
  test('discovery survives first bind failure and recovers', () async {
    final dir = Directory.systemTemp.createTempSync('ll_discovery_');
    final id = await Identity.loadOrCreate(dir.path);
    final blocker = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4, 47521,
        reuseAddress: false);
    final discovery = DiscoveryService(identity: id, grpcPort: 47520);
    await discovery.start();
    await Future<void>.delayed(const Duration(seconds: 12));
    blocker.close();
    await Future<void>.delayed(const Duration(seconds: 12));
    expect(discovery.multicastJoined, isTrue);
    await discovery.dispose();
    await dir.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
