import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:littlelaw/adaptive_shell.dart';
import 'package:littlelaw/globals.dart';
import 'package:littlelaw/message_notifications.dart';
import 'package:littlelaw/widgets/glass.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Windows 桌面会话行显示 99 条未读', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final dirA = Directory.systemTemp.createTempSync('ll_badge_a_');
    final dirB = Directory.systemTemp.createTempSync('ll_badge_b_');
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
    var sounds = 0;
    final center = MessageNotificationCenter(
      soundPlayerForTest: () async => sounds++,
    );
    activeEngine = b;
    activeChatKey = null;
    unreadCount.value = 0;
    try {
      final token = a.beginRemoteOffer();
      b.acceptRemoteOffer(
        OobBlob(
          type: OobBlob.typeOffer,
          deviceId: a.identity.deviceId,
          deviceName: 'Peer A',
          platform: 'windows',
          fingerprint: a.identity.fingerprint,
          certDer: Identity.derOfCertPem(a.identity.certPem),
          token: token,
        ),
      );
      final peerId = a.identity.deviceId;
      final convId = Store.convIdFor(b.identity.deviceId, peerId);
      b.store.ensureConversation(convId, peerId);
      Message? latest;
      for (var i = 1; i <= 99; i++) {
        latest = Message(
          msgId: 'unread-$i',
          convId: convId,
          senderId: peerId,
          lamport: i,
          createdAtMs: i,
          kind: Message.kindText,
          text: 'message $i',
        );
        expect(b.store.insertMessage(latest), isTrue);
      }
      center.start(b);
      expect(center.totalUnread, 99);
      expect(unreadCount.value, 99);

      await tester.pumpWidget(const MaterialApp(home: AdaptiveHomeShell()));
      await tester.pump();
      b.sync.emitLocal(MessageAdded(peerId, latest!));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final badges = tester
          .widgetList<GlassBadge>(find.byType(GlassBadge))
          .where((badge) => badge.count == 99)
          .toList();
      expect(badges.length, 1, reason: '会话行未读蓝胶囊');
      // 文件夹标签已删,只剩会话行胶囊一处 99。
      expect(find.text('99'), findsOneWidget);
      expect(find.text('全部'), findsNothing);
      expect(sounds, 1);
    } finally {
      await tester.runAsync(() => center.stop());
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      activeEngine = null;
      activeChatKey = null;
      unreadCount.value = 0;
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
