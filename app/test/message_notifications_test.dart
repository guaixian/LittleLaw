import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:littlelaw/globals.dart';
import 'package:littlelaw/message_notifications.dart';
import 'package:littlelaw/widgets/glass.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('未读总数随入向消息增加、markRead 归零且只提醒一次', () async {
    final dirA = Directory.systemTemp.createTempSync('ll_notify_a_');
    final dirB = Directory.systemTemp.createTempSync('ll_notify_b_');
    final a = await LittleLawEngine.start(
      dataDir: dirA.path,
      grpcPort: 0,
      discoveryPort: 0,
      deviceName: 'A',
    );
    final b = await LittleLawEngine.start(
      dataDir: dirB.path,
      grpcPort: 0,
      discoveryPort: 0,
      deviceName: 'B',
    );
    var sounds = 0;
    final center = MessageNotificationCenter(
      soundPlayerForTest: () async => sounds++,
    );
    activeChatKey = null;
    unreadCount.value = 0;
    try {
      final token = a.beginRemoteOffer();
      b.acceptRemoteOffer(
        OobBlob(
          type: OobBlob.typeOffer,
          deviceId: a.identity.deviceId,
          deviceName: 'A',
          platform: 'test',
          fingerprint: a.identity.fingerprint,
          certDer: Identity.derOfCertPem(a.identity.certPem),
          token: token,
        ),
      );
      final peerId = a.identity.deviceId;
      final convId = Store.convIdFor(b.identity.deviceId, peerId);
      b.store.ensureConversation(convId, peerId);
      center.start(b);
      expect(unreadCount.value, 0);

      final incoming = Message(
        msgId: 'incoming-unread',
        convId: convId,
        senderId: peerId,
        lamport: 1,
        createdAtMs: 1,
        kind: Message.kindText,
        text: 'hello',
      );
      expect(b.store.insertMessage(incoming), isTrue);
      b.sync.emitLocal(MessageAdded(peerId, incoming));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(unreadCount.value, 1);
      expect(sounds, 1);

      activeChatKey = peerId;
      b.markRead(peerId);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(unreadCount.value, 0);

      // 本机发送的消息既不响铃，也不计入自己的未读。
      final own = Message(
        msgId: 'own-message',
        convId: convId,
        senderId: b.identity.deviceId,
        lamport: 2,
        createdAtMs: 2,
        kind: Message.kindText,
        text: 'mine',
        read: true,
      );
      b.store.insertMessage(own);
      activeChatKey = null;
      b.sync.emitLocal(MessageAdded(peerId, own));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(unreadCount.value, 0);
      expect(sounds, 1);
    } finally {
      await center.stop();
      activeChatKey = null;
      unreadCount.value = 0;
      await a.dispose();
      await b.dispose();
      try {
        dirA.deleteSync(recursive: true);
        dirB.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  testWidgets('外层底部导航显示红色未读数字', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              child: GlassNavBar(
                items: [
                  GlassNavItem(icon: Icons.chat, label: 'Chats', count: 7),
                  GlassNavItem(icon: Icons.settings, label: 'Settings'),
                ],
                index: 0,
                onChanged: _ignoreIndex,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('7'), findsOneWidget);
    expect(find.byType(GlassBadge), findsOneWidget);
  });

  test('提示音资产是有效非空 WAV', () async {
    final file = File('assets/audio/message.wav');
    expect(await file.exists(), isTrue);
    final bytes = await file.readAsBytes();
    expect(bytes.length, greaterThan(44100));
    expect(String.fromCharCodes(bytes.take(4)), 'RIFF');
    expect(String.fromCharCodes(bytes.skip(8).take(4)), 'WAVE');
  });
}

void _ignoreIndex(int _) {}
