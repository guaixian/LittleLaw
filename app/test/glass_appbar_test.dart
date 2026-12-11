import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:littlelaw/widgets/glass.dart';
import 'package:littlelaw/theme/app_theme.dart';

void main() {
  testWidgets('GlassAppBar keeps back button below iOS status bar', (tester) async {
    final previous = debugDefaultTargetPlatformOverride;
    // 测试使用桌面回退路径,不依赖真机 GPU。
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = previous);

    const statusBar = 59.0;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(padding: EdgeInsets.only(top: statusBar)),
        child: MaterialApp(
          theme: GlassThemeFactory.build(Skins.melon, Brightness.light),
          home: GlassScaffold(
            title: '设置',
            showBack: true,
            onBack: () {},
            body: const Text('content'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final back = find.byIcon(Icons.chevron_left_rounded);
    expect(back, findsOneWidget);
    final backTop = tester.getTopLeft(back).dy;
    expect(backTop, greaterThanOrEqualTo(statusBar),
        reason: '返回按钮不能落在 iOS 状态栏区域');

    final contentTop = tester.getTopLeft(find.text('content')).dy;
    expect(contentTop, greaterThanOrEqualTo(statusBar + kToolbarHeight),
        reason: '正文应在完整导航栏下方');
  });
}
