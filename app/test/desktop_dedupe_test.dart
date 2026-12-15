import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:littlelaw/adaptive_shell.dart';
import 'package:littlelaw/globals.dart';
import 'package:littlelaw/i18n.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('桌面 Telegram 式:会话栏+汉堡菜单,内嵌页无双标题/身份卡', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('ll_dedupe_');
    late LittleLawEngine engine;
    await tester.runAsync(() async {
      engine = await LittleLawEngine.start(
        dataDir: dir.path,
        grpcPort: 0,
        discoveryPort: 0,
        deviceName: 'Desktop',
      );
    });
    activeEngine = engine;
    try {
      await tester.pumpWidget(const MaterialApp(home: AdaptiveHomeShell()));
      await tester.pump();

      // 首页中栏:只有会话区,附近设备/已配对区已删(分别归发现/联系人)。
      expect(find.text('还没有会话'), findsOneWidget);
      expect(find.text(L10n.t('devices.nearby')), findsNothing);
      expect(find.text(L10n.t('devices.paired')), findsNothing);
      // 汉堡菜单 + 搜索胶囊各一份,左侧导航栏常驻。
      expect(find.byIcon(Icons.menu_rounded), findsOneWidget);
      expect(find.byIcon(Icons.search_rounded), findsNWidgets(2));
      expect(find.byIcon(Icons.settings_outlined), findsOneWidget); // 左侧导航栏

      // 发现页:经汉堡菜单进入,标题只出现一次,无身份卡指纹。
      await tester.tap(find.byIcon(Icons.menu_rounded));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text(L10n.t('nav.discovery')).last);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text(L10n.t('nav.discovery')), findsOneWidget);
      expect(find.text(engine.identity.fingerprint), findsNothing);
      expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
      expect(find.byIcon(Icons.add_rounded), findsOneWidget);
      expect(find.byIcon(Icons.search_rounded), findsNothing);

      // 联系人页:返回聊天后经汉堡菜单进入。
      await tester.tap(find.byTooltip('返回聊天'));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.menu_rounded));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text(L10n.t('nav.contacts')).last);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('还没有联系人'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      activeEngine = null;
      await tester.runAsync(() => engine.dispose());
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });
}
