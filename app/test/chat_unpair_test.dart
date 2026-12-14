import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:littlelaw/chat_page.dart';
import 'package:littlelaw/globals.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('对端解绑只移除聊天路由并保留其上方页面', (tester) async {
    const recordChannel = MethodChannel('com.llfbandit.record/messages');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      recordChannel,
      (_) async => null,
    );
    final dirA = Directory.systemTemp.createTempSync('ll_chat_unpair_a_');
    final dirB = Directory.systemTemp.createTempSync('ll_chat_unpair_b_');
    late LittleLawEngine a;
    late LittleLawEngine b;
    await tester.runAsync(() async {
      a = await LittleLawEngine.start(
        dataDir: dirA.path,
        grpcPort: 0,
        discoveryPort: 0,
        deviceName: 'Peer A',
      );
      b = await LittleLawEngine.start(
        dataDir: dirB.path,
        grpcPort: 0,
        discoveryPort: 0,
        deviceName: 'Peer B',
      );
    });
    activeEngine = b;
    final navigatorKey = GlobalKey<NavigatorState>();

    try {
      final token = a.beginRemoteOffer();
      b.acceptRemoteOffer(
        OobBlob(
          type: OobBlob.typeOffer,
          deviceId: a.identity.deviceId,
          deviceName: 'Peer A',
          platform: 'test',
          fingerprint: a.identity.fingerprint,
          certDer: Identity.derOfCertPem(a.identity.certPem),
          token: token,
        ),
      );
      final peer = b.peerById(a.identity.deviceId)!;
      await b.sendText(peer.deviceId, 'will be cleared');

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          home: const Scaffold(body: Text('home')),
        ),
      );
      ModalRoute<void>? chatRoute;
      navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (context) {
            chatRoute = ModalRoute.of(context);
            return ChatPage(peer: peer, engine: b);
          },
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(ChatPage), findsOneWidget);
      expect(activeChatKey, peer.deviceId);

      // 模拟聊天上方的通话/媒体页，解绑时不能误把它 pop 掉。
      navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('call overlay')),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('call overlay'), findsOneWidget);

      b.pairing.applyRemoteUnpair(peer.deviceId);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(b.peerById(peer.deviceId), isNull);
      expect(b.loadMessages(peer.deviceId), isEmpty);
      expect(find.text('call overlay'), findsOneWidget);
      expect(chatRoute!.isActive, isFalse);
      expect(activeChatKey, isNull);

      navigatorKey.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('home'), findsOneWidget);
      expect(find.byType(ChatPage), findsNothing);
    } finally {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        recordChannel,
        null,
      );
      activeEngine = null;
      activeChatKey = null;
      await tester.runAsync(() async {
        await a.dispose();
        await b.dispose();
      });
      try {
        dirA.deleteSync(recursive: true);
        dirB.deleteSync(recursive: true);
      } catch (_) {}
    }
  });
}
