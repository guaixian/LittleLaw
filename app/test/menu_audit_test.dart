import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:littlelaw/adaptive_shell.dart';
import 'package:littlelaw/feature_pages.dart';
import 'package:littlelaw/globals.dart';
import 'package:littlelaw/i18n.dart';
import 'package:littlelaw/main.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('桌面导航栏每项点击都打开对应页', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('ll_menu_audit_');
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

      Future<void> tapNav(String tooltip, Type page) async {
        await tester.tap(find.byTooltip(tooltip));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(page), findsWidgets, reason: '$tooltip 应打开 $page');
      }

      await tapNav('文件中心', FileCenterPage);
      await tapNav('收藏', FavoritesPage);
      await tapNav('剪贴板', ClipboardHistoryPage);
      await tapNav('设备中心', DeviceCenterPage);
      await tapNav(L10n.t('nav.settings'), ProfilePage);
      await tapNav(L10n.t('nav.discovery'), DevicesPage);
      await tapNav(L10n.t('nav.contacts'), ContactsPage);
      // 回会话列:搜索+新建群聊按钮在。
      await tester.tap(find.byTooltip('会话'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byTooltip('新建群聊'), findsOneWidget);
      expect(find.byIcon(Icons.search_rounded), findsWidgets);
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
