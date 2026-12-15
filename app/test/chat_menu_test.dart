import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:littlelaw/chat_page.dart';
import 'package:littlelaw/globals.dart';
import 'package:littlelaw/group_info_page.dart';
import 'package:littlelaw/rich_text.dart';
import 'package:littlelaw/theme/app_theme.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('桌面上下文菜单含表情胶囊与动作卡且复制不改变消息', (tester) async {
    await _withChat(tester, (fixture) async {
      final before = fixture.storedMessages;
      await _openMessageMenu(tester);

      final menu = find.byKey(const ValueKey('message-menu'));
      expect(menu, findsOneWidget);
      expect(find.byType(PopupMenuItem<dynamic>), findsNothing);
      expect(find.text('常用操作'), findsNothing);
      expect(find.text('转发与分享'), findsNothing);
      expect(find.text('管理'), findsNothing);
      // iOS 上下文菜单:表情胶囊 + 气泡预览 + 分组动作卡(标签可见)。
      expect(
        find.descendant(of: menu, matching: find.byType(Text)),
        findsNWidgets(15),
      );
      expect(
        find.descendant(of: menu, matching: find.byType(Icon)),
        findsNWidgets(8),
      );
      for (final label in const ['复制', '转发', '分享', '多选', '删除']) {
        expect(
          find.descendant(of: menu, matching: find.text(label)),
          findsOneWidget,
        );
      }
      // 表情回应行恢复：六个 emoji 入口齐全。
      for (final emoji in const ['👍', '❤️', '😂', '😮', '😢', '🙏']) {
        expect(find.byKey(ValueKey('message-reaction-$emoji')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('message-action-copy')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('message-action-forward')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('message-action-share')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('message-action-select')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('message-action-delete')),
        findsOneWidget,
      );
      final menuRect = tester.getRect(
        find.byKey(const ValueKey('message-menu')),
      );
      // 菜单贴着锚点展开且不溢出屏幕。
      expect(menuRect.left, greaterThanOrEqualTo(12));
      expect(menuRect.top, greaterThanOrEqualTo(12));
      expect(menuRect.right, lessThanOrEqualTo(1000 - 12));
      expect(menuRect.bottom, lessThanOrEqualTo(800 - 12));
      expect(menuRect.width, lessThanOrEqualTo(270));
      // 表情胶囊 + 气泡预览 + 分组动作卡。
      expect(menuRect.height, lessThanOrEqualTo(640));
      expect(
        tester.getSize(find.byKey(const ValueKey('message-action-copy'))),
        const Size(240, 42),
      );

      await tester.tap(find.byKey(const ValueKey('message-action-copy')));
      await tester.pumpAndSettle();

      expect(fixture.clipboard, 'menu-target');
      expect(find.byKey(const ValueKey('message-menu')), findsNothing);
      expect(
        fixture.storedMessages.map((m) => m.msgId),
        before.map((m) => m.msgId),
      );
      expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'menu-target'), findsWidgets);
      expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'must-stay'), findsWidgets);

      // 点 👍 回应：菜单关闭、回应落库、气泡出现聚合角标。
      await _openMessageMenu(tester);
      await tester.tap(find.byKey(const ValueKey('message-reaction-👍')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('message-menu')), findsNothing);
      var target = fixture.storedMessages.firstWhere(
        (message) => message.text == 'menu-target',
      );
      expect(target.reactions.values, contains('👍'));
      expect(
        find.byKey(ValueKey('message-reactions-${target.msgId}')),
        findsOneWidget,
      );

      // 再点同一 emoji 取消回应，角标消失。
      await _openMessageMenu(tester);
      await tester.tap(find.byKey(const ValueKey('message-reaction-👍')));
      await tester.pumpAndSettle();
      target = fixture.storedMessages.firstWhere(
        (message) => message.text == 'menu-target',
      );
      expect(target.reactions, isEmpty);
      expect(
        find.byKey(ValueKey('message-reactions-${target.msgId}')),
        findsNothing,
      );
    });
  });

  testWidgets('桌面右键浮层含表情回应行，点击空白不改写回应', (tester) async {
    await _withChat(tester, (fixture) async {
      await tester.tapAt(
        _messageMenuAnchor(tester),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      final menu = find.byKey(const ValueKey('message-menu'));
      expect(menu, findsOneWidget);
      expect(find.byKey(const ValueKey('message-reaction-👍')), findsOneWidget);
      // 表情胶囊 + 气泡预览 + 动作标签。
      expect(
        find.descendant(of: menu, matching: find.byType(Text)),
        findsNWidgets(15),
      );

      // 点击空白关闭浮层，消息与回应都不应被改写。
      await tester.tapAt(const Offset(900, 700));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('message-menu')), findsNothing);
      expect(fixture.storedMessages, hasLength(2));
      expect(fixture.storedMessages.map((m) => m.text), [
        'menu-target',
        'must-stay',
      ]);
      final target = fixture.storedMessages.firstWhere(
        (message) => message.text == 'menu-target',
      );
      expect(target.reactions, isEmpty);
    });
  });

  testWidgets('桌面多选进入选择态但不删除或改写消息', (tester) async {
    await _withChat(tester, (fixture) async {
      final before = fixture.storedMessages.map((m) => m.text).toList();
      await _openMessageMenu(tester);
      await tester.tap(find.byKey(const ValueKey('message-action-select')));
      await tester.pumpAndSettle();

      expect(find.text('已选 1 条'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'menu-target'), findsWidgets);
      expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'must-stay'), findsWidgets);
      expect(fixture.storedMessages.map((m) => m.text), before);
      expect(fixture.storedMessages, hasLength(2));
    });
  });

  testWidgets('桌面删除只移除目标消息并保留其他消息', (tester) async {
    await _withChat(tester, (fixture) async {
      await _openMessageMenu(tester);
      await tester.tap(find.byKey(const ValueKey('message-action-delete')));
      await tester.pumpAndSettle();

      expect(fixture.storedMessages.map((m) => m.text), ['must-stay']);
      expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'menu-target'), findsNothing);
      expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'must-stay'), findsWidgets);
      expect(find.byKey(const ValueKey('message-menu')), findsNothing);
    });
  });

  testWidgets('移动端上下文菜单复制及删除保持正确消息语义', (tester) async {
    await _withChat(tester, platform: TargetPlatform.android, (fixture) async {
      await _openMessageMenu(tester);

      final menu = find.byKey(const ValueKey('message-menu'));
      expect(menu, findsOneWidget);
      // 菜单贴着消息弹出，绝不是从屏幕底部滑出的 Sheet。
      expect(find.byType(BottomSheet), findsNothing);
      final menuRect = tester.getRect(menu);
      expect(menuRect.left, greaterThanOrEqualTo(12));
      expect(menuRect.top, greaterThanOrEqualTo(12));
      expect(menuRect.bottom, lessThan(844 - 12));
      expect(find.text('消息操作'), findsNothing);
      expect(find.text('常用操作'), findsNothing);
      // 表情胶囊 + 气泡预览 + 动作标签。
      expect(
        find.descendant(of: menu, matching: find.byType(Text)),
        findsNWidgets(15),
      );
      expect(
        find.descendant(of: menu, matching: find.byType(Icon)),
        findsNWidgets(8),
      );
      for (final label in const ['复制', '转发', '分享', '多选', '删除']) {
        expect(
          find.descendant(of: menu, matching: find.text(label)),
          findsOneWidget,
        );
      }
      expect(find.byKey(const ValueKey('message-reaction-👍')), findsOneWidget);
      expect(tester.getRect(menu).height, lessThanOrEqualTo(720));
      expect(
        tester.getSize(find.byKey(const ValueKey('message-action-copy'))),
        const Size(272, 48),
      );
      final copyRect = tester.getRect(
        find.byKey(const ValueKey('message-action-copy')),
      );
      final forwardRect = tester.getRect(
        find.byKey(const ValueKey('message-action-forward')),
      );
      final selectRect = tester.getRect(
        find.byKey(const ValueKey('message-action-select')),
      );
      final deleteRect = tester.getRect(
        find.byKey(const ValueKey('message-action-delete')),
      );
      // 分组动作卡纵排:复制 → 转发/分享 → 多选 → 删除。
      expect(copyRect.top, lessThan(forwardRect.top));
      expect(forwardRect.top, lessThan(selectRect.top));
      expect(selectRect.top, lessThan(deleteRect.top));

      await tester.tap(find.byKey(const ValueKey('message-action-copy')));
      await tester.pumpAndSettle();
      expect(fixture.clipboard, 'menu-target');
      expect(fixture.storedMessages, hasLength(2));
      expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'menu-target'), findsWidgets);

      await _openMessageMenu(tester);
      await tester.tap(find.byKey(const ValueKey('message-action-delete')));
      await tester.pumpAndSettle();
      expect(fixture.storedMessages.map((m) => m.text), ['must-stay']);
      expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'menu-target'), findsNothing);
      expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'must-stay'), findsWidgets);
    });
  });

  testWidgets('顶栏更多菜单保留聊天资料和清空确认', (tester) async {
    await _withChat(tester, (fixture) async {
      final moreButton = find.byTooltip('更多');
      final buttonRect = tester.getRect(moreButton);
      await tester.tap(moreButton);
      await tester.pumpAndSettle();
      final menu = find.byKey(const ValueKey('chat-menu'));
      expect(menu, findsOneWidget);
      // 菜单锚定在"更多"按钮右下角，不是底部弹出。
      expect(find.byType(BottomSheet), findsNothing);
      final menuRect = tester.getRect(menu);
      expect(menuRect.top, greaterThanOrEqualTo(buttonRect.bottom - 2));
      expect(menuRect.right, lessThanOrEqualTo(buttonRect.right + 2));
      expect(menuRect.left, greaterThan(0));
      expect(find.byKey(const ValueKey('chat-action-info')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('chat-action-clearAll')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: menu, matching: find.byType(Text)),
        findsNothing,
      );
      expect(
        find.descendant(of: menu, matching: find.byType(Icon)),
        findsNWidgets(4),
      );
      _expectNoVisibleActionLabels(menu, const ['聊天资料', '清空聊天记录(双端)']);
      expect(find.text('聊天资料'), findsNothing);
      expect(tester.getRect(menu).width, lessThanOrEqualTo(230));
      expect(tester.getRect(menu).height, lessThanOrEqualTo(220));

      await tester.tap(find.byKey(const ValueKey('chat-action-info')));
      await tester.pumpAndSettle();
      expect(find.text('设备 ID'), findsOneWidget);
      expect(find.text('端到端加密'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('chat-action-clearAll')));
      await tester.pumpAndSettle();
      expect(find.text('清空聊天记录?'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      expect(fixture.storedMessages, hasLength(2));
      expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'menu-target'), findsWidgets);
      expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'must-stay'), findsWidgets);
    });
  });

  testWidgets('群聊顶栏更多菜单仍可打开群资料', (tester) async {
    await _withChat(tester, asGroup: true, (fixture) async {
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      final menu = find.byKey(const ValueKey('chat-menu'));
      expect(menu, findsOneWidget);
      expect(
        find.descendant(of: menu, matching: find.byType(Text)),
        findsNothing,
      );
      expect(
        find.descendant(of: menu, matching: find.byType(Icon)),
        findsNWidgets(3),
      );
      expect(find.text('群资料'), findsNothing);
      expect(find.text('聊天资料'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('chat-action-info')));
      await tester.pumpAndSettle();

      expect(find.byType(GroupInfoPage), findsOneWidget);
      expect(find.text('Design group'), findsWidgets);
      expect(fixture.storedMessages, hasLength(2));
    });
  });

  testWidgets('搜索定位打开时目标消息可见且高亮后自动熄灭', (tester) async {
    await _withChat(tester, highlightMsgId: 'chat-menu-1', (fixture) async {
      expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'menu-target'), findsWidgets);
      expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'must-stay'), findsWidgets);
      // 高亮 3 秒后熄灭，消息仍在列表中。
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'menu-target'), findsWidgets);
      expect(fixture.storedMessages, hasLength(2));
    });
  });
}

void _expectNoVisibleActionLabels(Finder menu, List<String> labels) {
  for (final label in labels) {
    expect(find.descendant(of: menu, matching: find.text(label)), findsNothing);
  }
}

Offset _messageMenuAnchor(WidgetTester tester) {
  // SelectableText 的文字区域保留原生选择手势；长按气泡 padding 打开消息菜单。
  final textRect = tester.getRect(find.byWidgetPredicate(
      (w) => w is RichMessageText && w.text == 'menu-target'));
  return Offset(textRect.left - 8, textRect.top - 5);
}

Future<Offset> _openMessageMenu(WidgetTester tester) async {
  final anchor = _messageMenuAnchor(tester);
  await tester.longPressAt(anchor);
  await tester.pumpAndSettle();
  return anchor;
}

Future<void> _withChat(
  WidgetTester tester,
  Future<void> Function(_ChatFixture fixture) body, {
  TargetPlatform platform = TargetPlatform.windows,
  bool asGroup = false,
  String? highlightMsgId,
}) async {
  final fixture = _ChatFixture();
  await fixture.create(tester, asGroup: asGroup);
  try {
    await fixture.pumpChat(
      tester,
      platform: platform,
      highlightMsgId: highlightMsgId,
    );
    await body(fixture);
  } finally {
    await fixture.dispose(tester);
  }
}

class _ChatFixture {
  static const _recordChannel = MethodChannel('com.llfbandit.record/messages');

  late final Directory _dirA;
  late final Directory _dirB;
  late final LittleLawEngine _a;
  late final LittleLawEngine engine;
  late final Peer peer;
  Group? group;
  String? clipboard;

  Future<void> create(WidgetTester tester, {required bool asGroup}) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_recordChannel, (_) async => null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String?;
      }
      if (call.method == 'Clipboard.getData') {
        return <String, dynamic>{'text': clipboard};
      }
      return null;
    });
    _dirA = Directory.systemTemp.createTempSync('ll_chat_menu_a_');
    _dirB = Directory.systemTemp.createTempSync('ll_chat_menu_b_');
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
        certDer: Identity.derOfCertPem(_a.identity.certPem),
        token: token,
      ),
    );
    peer = engine.peerById(_a.identity.deviceId)!;
    if (asGroup) {
      group = engine.createGroup('Design group', [peer.deviceId]);
    }
    final peerId = peer.deviceId;
    final convId = group != null
        ? Group.convIdOf(group!.id)
        : Store.convIdFor(engine.identity.deviceId, peerId);
    for (final entry in const [('menu-target', 1), ('must-stay', 2)]) {
      final inserted = engine.store.insertMessage(
        Message(
          msgId: 'chat-menu-${entry.$2}',
          convId: convId,
          senderId: peerId,
          lamport: entry.$2,
          createdAtMs: entry.$2 * 1000,
          kind: Message.kindText,
          text: entry.$1,
        ),
      );
      expect(inserted, isTrue);
    }
    activeEngine = engine;
    activeChatKey = null;
  }

  Future<void> pumpChat(
    WidgetTester tester, {
    required TargetPlatform platform,
    String? highlightMsgId,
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
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: ChatPage(
          peer: peer,
          engine: engine,
          group: group,
          highlightMsgId: highlightMsgId,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'menu-target'), findsWidgets);
    expect(find.byWidgetPredicate((w) => w is RichMessageText && w.text == 'must-stay'), findsWidgets);
  }

  List<Message> get storedMessages => group != null
      ? engine.loadGroupMessages(group!.id)
      : engine.loadMessages(peer.deviceId);

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    tester.view.reset();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _recordChannel,
      null,
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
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
