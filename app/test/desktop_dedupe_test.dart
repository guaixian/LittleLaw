import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:littlelaw/adaptive_shell.dart';
import 'package:littlelaw/globals.dart';
import 'package:littlelaw/i18n.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('桌面三栏去重:中栏只有会话,入口各一份,内嵌页无双标题/身份卡', (tester) async {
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
      // 搜索/建群入口各一份;设置齿轮已删(底部头像即设置入口)。
      expect(find.byIcon(Icons.search_rounded), findsOneWidget);
      expect(find.byIcon(Icons.group_add_outlined), findsOneWidget);
      expect(find.byIcon(Icons.settings_outlined), findsNothing);

      // 发现页:标题只出现一次,无身份卡指纹,刷新+添加连接入口在。
      await tester.tap(find.byTooltip(L10n.t('nav.discovery')));
      await tester.pump();
      expect(find.text(L10n.t('nav.discovery')), findsOneWidget);
      expect(find.text(engine.identity.fingerprint), findsNothing);
      expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
      expect(find.byIcon(Icons.add_rounded), findsOneWidget);
      expect(find.byIcon(Icons.search_rounded), findsNothing);

      // 联系人页:空状态有说明,无重复建群行/搜索。
      await tester.tap(find.byTooltip(L10n.t('nav.contacts')));
      await tester.pump();
      expect(find.text('还没有联系人'), findsOneWidget);
      expect(find.byIcon(Icons.group_add_outlined), findsNothing);
      expect(find.byIcon(Icons.search_rounded), findsNothing);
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
