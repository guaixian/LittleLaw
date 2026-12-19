import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:littlelaw/widgets/glass.dart';

Widget _host({
  required bool shrunk,
  required int index,
  ValueChanged<int>? onChanged,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: GlassNavBar(
            items: const [
              GlassNavItem(icon: Icons.home_outlined, label: '首页'),
              GlassNavItem(icon: Icons.explore_outlined, label: '发现'),
              GlassNavItem(icon: Icons.person_outline, label: '联系人'),
              GlassNavItem(icon: Icons.settings_outlined, label: '设置'),
            ],
            index: index,
            shrunk: shrunk,
            onExpand: () {},
            onChanged: onChanged ?? (_) {},
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('展开/收缩共用同一玻璃层,不重建 GlassContainer', (tester) async {
    await tester.pumpWidget(_host(shrunk: false, index: 0));
    await tester.pumpAndSettle();
    final before = tester.element(find.byType(GlassContainer));
    expect(find.byType(GlassContainer), findsOneWidget);

    await tester.pumpWidget(_host(shrunk: true, index: 0));
    await tester.pump(const Duration(milliseconds: 100));
    // morph 进行中也只能有一层玻璃,不能两层交叉淡入。
    expect(find.byType(GlassContainer), findsOneWidget);
    expect(tester.element(find.byType(GlassContainer)), same(before));
    await tester.pumpAndSettle();
    expect(find.text('首页'), findsOneWidget);
    expect(find.text('发现'), findsNothing);

    await tester.pumpWidget(_host(shrunk: false, index: 0));
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(GlassContainer)), same(before));
    expect(find.text('发现'), findsOneWidget);
  });

  testWidgets('选中滑块只做 transform,不用 AnimatedPositioned 逐帧布局', (tester) async {
    var selected = 0;
    await tester.pumpWidget(
      _host(shrunk: false, index: selected, onChanged: (i) => selected = i),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AnimatedPositioned), findsNothing);
    expect(find.byType(AnimatedContainer), findsOneWidget);

    await tester.tap(find.text('联系人'));
    expect(selected, 2);
    await tester.pumpWidget(_host(shrunk: false, index: selected));
    await tester.pump(const Duration(milliseconds: 130));
    final slider = tester.widget<AnimatedContainer>(
      find.byType(AnimatedContainer),
    );
    // 动画中途 transform 已离开原点(在滑动),且玻璃层仍只有一层。
    expect(slider.transform!.getTranslation().x, greaterThan(0));
    expect(find.byType(GlassContainer), findsOneWidget);
    await tester.pumpAndSettle();
  });
}
