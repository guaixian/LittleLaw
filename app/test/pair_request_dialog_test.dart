import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:littlelaw/main.dart';
import 'package:littlelaw/theme/app_theme.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:littlelaw_core/src/generated/littlelaw.pb.dart' as pb;
import 'package:material_ui/material_ui.dart';

PairRequestEvent _event() => PairRequestEvent(
  requestId: 'req-1',
  requester: pb.DeviceInfo(
    deviceId: 'dev-1',
    deviceName: '小法的 MacBook Pro',
    platform: 'macos',
    deviceModel: 'MacBook Pro 14',
    certFingerprint: 'a' * 64,
  ),
  pin: '482913',
  host: '192.168.1.20',
  completer: Completer<bool>(),
);

void main() {
  testWidgets('配对请求窗口显示设备信息/安全码/接受拒绝,点击关闭', (tester) async {
    // 离线截图加载 CJK 字体,避免中文方框。
    final fontFile = File('/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc');
    if (fontFile.existsSync()) {
      final loader = FontLoader('NotoSansCJK')
        ..addFont(
          Future.value(
            ByteData.sublistView(fontFile.readAsBytesSync()),
          ),
        );
      await loader.load();
      final icons = File(
        '${Platform.environment['HOME']}/workspace/tools/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      );
      if (icons.existsSync()) {
        final iconLoader = FontLoader('MaterialIcons')
          ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
        await iconLoader.load();
      }
    }
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final boundaryKey = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: themeController.light().copyWith(
          textTheme: themeController.light().textTheme.apply(fontFamily: 'NotoSansCJK'),
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              textStyle: const TextStyle(fontFamily: 'NotoSansCJK', fontSize: 15),
            ),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              textStyle: const TextStyle(fontFamily: 'NotoSansCJK', fontSize: 15),
            ),
          ),
        ),
        home: DefaultTextStyle(
          style: const TextStyle(fontFamily: 'NotoSansCJK'),
          child: RepaintBoundary(
          key: boundaryKey,
          child: Scaffold(
            body: Stack(
              children: [
                const Positioned.fill(child: ColoredBox(color: Color(0xFFEAF2FB))),
                Center(child: PairRequestDialog(event: _event())),
              ],
            ),
          ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('pair-request-dialog')), findsOneWidget);
    expect(find.text('小法的 MacBook Pro'), findsOneWidget);
    expect(find.textContaining('MacBook Pro 14'), findsOneWidget);
    expect(find.text('482913'), findsOneWidget);
    expect(find.byKey(const ValueKey('pair-accept')), findsOneWidget);
    expect(find.byKey(const ValueKey('pair-reject')), findsOneWidget);

    // 截图留档(本地预览)。
    await tester.runAsync(() async {
      final boundary =
          boundaryKey.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final out = File(
        '${Platform.environment['HOME']}/workspace/your_files/littlelaw-ui18-pairing-request.png',
      );
      out.parent.createSync(recursive: true);
      out.writeAsBytesSync(bytes!.buffer.asUint8List());
    });

    await tester.tap(find.byKey(const ValueKey('pair-reject')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pair-request-dialog')), findsNothing);
  });
}
