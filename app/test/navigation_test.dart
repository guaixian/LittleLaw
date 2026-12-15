import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:littlelaw/adaptive_shell.dart';
import 'package:littlelaw/i18n.dart';
import 'package:littlelaw/globals.dart';
import 'package:littlelaw/main.dart';
import 'package:littlelaw/messages_page.dart';
import 'package:littlelaw/webrtc_link.dart';
import 'package:littlelaw/widgets/glass.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('主导航为首页、发现、联系人、设置，未读数只在首页入口', () {
    final items = mainNavItems(7);
    expect(items.map((item) => item.label), ['首页', '发现', '联系人', '设置']);
    expect(items[0].count, 7);
    expect(items.where((item) => item.count != 0).length, 1);
    expect(items.any((item) => item.label == L10n.t('nav.connect')), isFalse);
  });

  testWidgets('首页从空态进入联系人，并显示最新消息与未读角标', (tester) async {
    final dirA = Directory.systemTemp.createTempSync('ll_messages_a_');
    final dirB = Directory.systemTemp.createTempSync('ll_messages_b_');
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
    var openedContacts = 0;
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
      tester.view.physicalSize = const Size(780, 2400);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MessagesPage(
              engine: b,
              onOpenContacts: () => openedContacts++,
            ),
          ),
        ),
      );
      await tester.pump();
      // 首页个人卡 + 最近会话。
      expect(find.text('最近会话'), findsOneWidget);
      expect(find.text(L10n.t('messages.emptyTitle')), findsOneWidget);
      await tester.tap(find.text(L10n.t('messages.openContacts')));
      expect(openedContacts, 1);

      final peerId = a.identity.deviceId;
      final message = Message(
        msgId: 'latest-message',
        convId: Store.convIdFor(b.identity.deviceId, peerId),
        senderId: peerId,
        lamport: 1,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
        kind: Message.kindText,
        text: 'latest hello',
      );
      b.store.insertMessage(message);
      b.sync.emitLocal(MessageAdded(peerId, message));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Peer A 出现在会话行。
      expect(find.text('Peer A'), findsWidgets);
      expect(find.text('latest hello'), findsOneWidget);
      expect(
        tester.widgetList<GlassBadge>(find.byType(GlassBadge)).single.count,
        1,
      );
    } finally {
      await tester.pumpWidget(const SizedBox());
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

  testWidgets('发现页右上角加号打开原连接功能二级页', (tester) async {
    final dir = Directory.systemTemp.createTempSync('ll_contacts_');
    late LittleLawEngine engine;
    await tester.runAsync(() async {
      engine = await LittleLawEngine.start(
        dataDir: dir.path,
        grpcPort: 0,
        discoveryPort: 0,
        deviceName: 'Contacts test',
      );
    });
    rtcManager = WebRtcLinkManager(engine: engine);
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: DevicesPage(engine: engine)),
        ),
      );
      await tester.pump();
      expect(find.text(L10n.t('nav.discovery')), findsOneWidget);
      await tester.tap(find.byTooltip(L10n.t('contacts.add')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(ConnectPage), findsOneWidget);
      expect(find.text('添加连接'), findsOneWidget);
      expect(find.text(L10n.t('connect.qr')), findsOneWidget);
      expect(find.text(L10n.t('connect.hotspot')), findsOneWidget);
      expect(find.text(L10n.t('connect.remote')), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
      final rtc = rtcManager;
      rtcManager = null;
      await tester.runAsync(() async {
        await rtc?.dispose();
        await engine.dispose();
      });
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  testWidgets('长按会话在触点旁弹出浮动菜单,而不是底部动作面板', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final dirA = Directory.systemTemp.createTempSync('ll_conv_menu_a_');
    final dirB = Directory.systemTemp.createTempSync('ll_conv_menu_b_');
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
      final message = Message(
        msgId: 'conv-menu-message',
        convId: Store.convIdFor(b.identity.deviceId, peerId),
        senderId: peerId,
        lamport: 1,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
        kind: Message.kindText,
        text: 'conv menu hello',
      );
      b.store.insertMessage(message);
      b.sync.emitLocal(MessageAdded(peerId, message));

      await tester.pumpWidget(const MaterialApp(home: AdaptiveHomeShell()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // 首页头(个人卡+宫格)在左栏上方,先滚动露出会话行。
      await tester.drag(
        find.byType(CustomScrollView).first,
        const Offset(0, -520),
      );
      await tester.pumpAndSettle();
      // 左栏会话行标题(排除设备条与右栏顶栏的同名文字)。
      final centers = tester
          .widgetList(find.text('Peer A'))
          .map((w) => tester.getCenter(find.byWidget(w)))
          .where((c) => c.dx < 400)
          .toList()
        ..sort((a, b) => a.dy.compareTo(b.dy));
      final anchor = centers.last;
      await tester.longPressAt(anchor);
      await tester.pumpAndSettle();

      final menu = find.byKey(const ValueKey('glass-popover-menu'));
      expect(menu, findsOneWidget);
      // 关键回归:菜单是锚定浮层,不是从底部滑出的 Sheet/动作面板。
      expect(find.byType(BottomSheet), findsNothing);
      final rect = tester.getRect(menu);
      expect(rect.left, greaterThanOrEqualTo(anchor.dx));
      // 锚定在触点附近(贴近底部时向上钳位,不出屏)。
      expect(rect.top, lessThan(anchor.dy + 80));
      expect(rect.bottom, greaterThan(anchor.dy - 80));
      expect(rect.right, lessThanOrEqualTo(1280 - 12));
      expect(rect.bottom, lessThanOrEqualTo(800 - 12));
      expect(find.text(L10n.t('chat.clearAll')), findsOneWidget);

      await tester.tapAt(const Offset(700, 40));
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox());
      activeEngine = null;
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

  testWidgets('桌面汉堡菜单分别进入发现与联系人，设置在菜单里', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('ll_desktop_contacts_');
    late LittleLawEngine engine;
    await tester.runAsync(() async {
      engine = await LittleLawEngine.start(
        dataDir: dir.path,
        grpcPort: 0,
        discoveryPort: 0,
        deviceName: 'Desktop contacts',
      );
    });
    activeEngine = engine;
    try {
      await tester.pumpWidget(const MaterialApp(home: AdaptiveHomeShell()));
      // 左侧导航栏常驻,汉堡菜单同为导航入口。
      expect(find.byIcon(Icons.menu_rounded), findsOneWidget);
      expect(find.byIcon(Icons.settings_outlined), findsOneWidget); // 左侧导航栏

      await tester.tap(find.byIcon(Icons.menu_rounded));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text(L10n.t('nav.settings')), findsOneWidget);
      await tester.tap(find.text(L10n.t('nav.discovery')).last);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(DevicesPage), findsOneWidget);
      expect(find.byType(ContactsPage), findsNothing);
      expect(find.byType(ConnectPage), findsNothing);

      await tester.tap(find.byTooltip('返回聊天'));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.menu_rounded));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text(L10n.t('nav.contacts')).last);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(ContactsPage), findsOneWidget);
      expect(find.text(L10n.t('devices.nearby')), findsNothing);
      expect(find.byType(ConnectPage), findsNothing);
      expect(find.byTooltip(L10n.t('nav.connect')), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox());
      activeEngine = null;
      await tester.runAsync(() => engine.dispose());
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });
}
