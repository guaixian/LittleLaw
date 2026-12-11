// 视觉验收脚本（不是单元测试）：生成"菜单贴着触发点弹出"的截图。
//
// 运行（会覆盖写入 app/tool/goldens/*.png）：
//   flutter test tool/menu_screenshots.dart --update-goldens
//
// 说明：widget 测试默认字体是方块，这里加载系统中文 TTF 覆盖 Roboto，
// 让截图能看清菜单标题/按钮文字。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:littlelaw/chat_page.dart';
import 'package:littlelaw/globals.dart';
import 'package:littlelaw/theme/app_theme.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _loadFont('ShotFont', const [
      r'C:\Windows\Fonts\Deng.ttf',
      r'C:\Windows\Fonts\simhei.ttf',
    ]);
    await _loadFont('ShotEmoji', const [r'C:\Windows\Fonts\seguiemj.ttf']);
    await _loadFont('MaterialIcons', const [
      r'C:\apps\flutter_3.50.2-stable\bin\cache\artifacts\material_fonts\MaterialIcons-Regular.otf',
    ]);
  });

  testWidgets('移动端消息菜单贴着气泡弹出', (tester) async {
    await _withChat(tester, platform: TargetPlatform.android, (fixture) async {
      await tester.longPressAt(_anchor(tester));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/message_menu_mobile.png'),
      );
    });
  });

  testWidgets('桌面消息菜单跟随光标弹出', (tester) async {
    await _withChat(tester, platform: TargetPlatform.windows, (fixture) async {
      await tester.longPressAt(_anchor(tester));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/message_menu_desktop.png'),
      );
    });
  });

  testWidgets('顶栏更多菜单锚定按钮', (tester) async {
    await _withChat(tester, platform: TargetPlatform.android, (fixture) async {
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/chat_more_menu.png'),
      );
    });
  });

  testWidgets('消息之间的间距', (tester) async {
    await _withChat(tester, platform: TargetPlatform.android, (fixture) async {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/message_spacing.png'),
      );
    });
  });
}

Offset _anchor(WidgetTester tester) {
  final textRect = tester.getRect(find.text('menu-target'));
  return Offset(textRect.left - 8, textRect.top - 5);
}

/// 把系统字体注册成测试可用的字体族；找不到文件时跳过（截图里会是方块）。
Future<void> _loadFont(String family, List<String> candidates) async {
  for (final path in candidates) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final bytes = file.readAsBytesSync();
    final loader = FontLoader(family)
      ..addFont(
        Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
      );
    await loader.load();
    return;
  }
}

Future<void> _withChat(
  WidgetTester tester,
  Future<void> Function(_Fixture fixture) body, {
  required TargetPlatform platform,
}) async {
  final fixture = _Fixture();
  await fixture.create(tester);
  try {
    await fixture.pumpChat(tester, platform: platform);
    await body(fixture);
  } finally {
    await fixture.dispose(tester);
  }
}

class _Fixture {
  static const _recordChannel = MethodChannel('com.llfbandit.record/messages');

  late final Directory _dirA;
  late final Directory _dirB;
  late final LittleLawEngine _a;
  late final LittleLawEngine engine;
  late final Peer peer;

  Future<void> create(WidgetTester tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_recordChannel, (_) async => null);
    _dirA = Directory.systemTemp.createTempSync('ll_shot_a_');
    _dirB = Directory.systemTemp.createTempSync('ll_shot_b_');
    await tester.runAsync(() async {
      _a = await LittleLawEngine.start(
        dataDir: _dirA.path,
        grpcPort: 0,
        discoveryPort: 0,
        deviceName: 'Peer A',
      );
      engine = await LittleLawEngine.start(
        dataDir: _dirB.path,
        grpcPort: 0,
        discoveryPort: 0,
        deviceName: 'Peer B',
      );
    });
    final token = _a.beginRemoteOffer();
    engine.acceptRemoteOffer(
      OobBlob(
        type: OobBlob.typeOffer,
        deviceId: _a.identity.deviceId,
        deviceName: 'Peer A',
        platform: 'test',
        fingerprint: _a.identity.fingerprint,
        token: token,
      ),
    );
    peer = engine.peerById(_a.identity.deviceId)!;
    final convId = Store.convIdFor(engine.identity.deviceId, peer.deviceId);
    final mineId = engine.identity.deviceId;
    final seed = <(String, int, bool)>[
      ('menu-target', 1, false),
      ('must-stay', 2, false),
      ('下午三点评审，记得带上设计稿', 3, true),
      ('好的，我准时到', 4, false),
    ];
    for (final entry in seed) {
      engine.store.insertMessage(
        Message(
          msgId: 'shot-${entry.$2}',
          convId: convId,
          senderId: entry.$3 ? mineId : peer.deviceId,
          lamport: entry.$2,
          createdAtMs: entry.$2 * 1000,
          kind: Message.kindText,
          text: entry.$1,
          reactions: entry.$2 == 1 ? {peer.deviceId: '👍'} : null,
        ),
      );
    }
    activeEngine = engine;
    activeChatKey = null;
  }

  Future<void> pumpChat(
    WidgetTester tester, {
    required TargetPlatform platform,
  }) async {
    final mobile = platform == TargetPlatform.android;
    tester.view.physicalSize = mobile
        ? const Size(390, 844)
        : const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    final theme = GlassThemeFactory.build(
      Skins.melon,
      Brightness.light,
    ).copyWith(platform: platform);
    // 测试环境默认字体是方块，这里把整套文字换成本机中文字体。
    final shotTheme = theme.copyWith(
      textTheme: theme.textTheme.apply(
        fontFamily: 'ShotFont',
        fontFamilyFallback: const ['ShotEmoji'],
      ),
      primaryTextTheme: theme.primaryTextTheme.apply(
        fontFamily: 'ShotFont',
        fontFamilyFallback: const ['ShotEmoji'],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: shotTheme,
        home: ChatPage(peer: peer, engine: engine),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    tester.view.reset();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _recordChannel,
      null,
    );
    activeEngine = null;
    activeChatKey = null;
    await tester.runAsync(() async {
      await _a.dispose();
      await engine.dispose();
    });
    try {
      _dirA.deleteSync(recursive: true);
      _dirB.deleteSync(recursive: true);
    } catch (_) {}
  }
}
