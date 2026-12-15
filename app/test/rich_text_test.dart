import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:littlelaw/rich_text.dart';

RichEntity? entityOf(List<RichEntity> es, RichEntityType t) {
  for (final e in es) {
    if (e.type == t) return e;
  }
  return null;
}

String slice(String text, RichEntity e) =>
    text.substring(e.offset, e.offset + e.length);

List<TextSpan> allSpans(WidgetTester tester) {
  final spans = <TextSpan>[];
  void walk(InlineSpan s) {
    if (s is TextSpan) {
      spans.add(s);
      s.children?.forEach(walk);
    }
  }

  for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
    walk(rich.text);
  }
  return spans;
}

Widget host(Widget child) => MaterialApp(
  home: Scaffold(
    body: Padding(padding: const EdgeInsets.all(16), child: child),
  ),
);

void main() {
  group('parseMarkdown 行内格式', () {
    test('粗/斜/下划线/删除线/等宽/剧透', () {
      final (text, es) = parseMarkdown('**粗** *斜* __下__ ~~删~~ `码` ||透||');
      expect(text, '粗 斜 下 删 码 透');
      expect(slice(text, entityOf(es, RichEntityType.bold)!), '粗');
      expect(slice(text, entityOf(es, RichEntityType.italic)!), '斜');
      expect(slice(text, entityOf(es, RichEntityType.underline)!), '下');
      expect(slice(text, entityOf(es, RichEntityType.strikethrough)!), '删');
      expect(slice(text, entityOf(es, RichEntityType.code)!), '码');
      expect(slice(text, entityOf(es, RichEntityType.spoiler)!), '透');
    });

    test('嵌套 **粗 *斜*** 与 ***粗斜***', () {
      final (text, es) = parseMarkdown('**粗 *斜***');
      expect(text, '粗 斜');
      expect(slice(text, entityOf(es, RichEntityType.bold)!), '粗 斜');
      expect(slice(text, entityOf(es, RichEntityType.italic)!), '斜');

      final (text2, es2) = parseMarkdown('***粗斜***');
      expect(text2, '粗斜');
      expect(entityOf(es2, RichEntityType.bold), isNotNull);
      expect(entityOf(es2, RichEntityType.italic), isNotNull);
    });

    test('斜体内嵌粗体 *斜 **粗** 斜*', () {
      final (text, es) = parseMarkdown('*斜 **粗** 斜*');
      expect(text, '斜 粗 斜');
      expect(slice(text, entityOf(es, RichEntityType.italic)!), '斜 粗 斜');
      expect(slice(text, entityOf(es, RichEntityType.bold)!), '粗');
    });

    test('未闭合标记按纯文本,不吞字', () {
      for (final src in [
        '**abc',
        '*abc',
        '__abc',
        '~~abc',
        '`abc',
        '||abc',
        '[文](https://x',
      ]) {
        final (text, es) = parseMarkdown(src);
        expect(text, src, reason: src);
        expect(
          es.where((e) => e.type != RichEntityType.link),
          isEmpty,
          reason: src,
        );
      }
    });

    test('转义', () {
      final (text, es) = parseMarkdown(r'\*不是斜体\* 与 \\ 反斜杠');
      expect(text, '*不是斜体* 与 \\ 反斜杠');
      expect(entityOf(es, RichEntityType.italic), isNull);
    });

    test('算式与 snake_case 不误判', () {
      final (text, es) = parseMarkdown('2 * 3 * 4, snake_case_name');
      expect(text, '2 * 3 * 4, snake_case_name');
      expect(es, isEmpty);
    });

    test('emoji 偏移按 UTF-16 计', () {
      final (text, es) = parseMarkdown('😀**粗**');
      final bold = entityOf(es, RichEntityType.bold)!;
      expect(bold.offset, 2);
      expect(slice(text, bold), '粗');
    });

    test('等宽内不解析、不识别链接', () {
      final (text, es) = parseMarkdown('`**粗** https://a.com`');
      expect(text, '**粗** https://a.com');
      expect(entityOf(es, RichEntityType.bold), isNull);
      expect(entityOf(es, RichEntityType.link), isNull);
      expect(entityOf(es, RichEntityType.code), isNotNull);
    });
  });

  group('parseMarkdown 块级与链接', () {
    test('代码块带语言,内容不解析', () {
      final (text, es) = parseMarkdown(
        '前\n```dart\nvoid main() { **x** }\n```\n后',
      );
      expect(text, '前\nvoid main() { **x** }\n后');
      final block = entityOf(es, RichEntityType.codeBlock)!;
      expect(block.data, 'dart');
      expect(slice(text, block), 'void main() { **x** }');
      expect(entityOf(es, RichEntityType.bold), isNull);
    });

    test('未闭合代码块按纯文本', () {
      final (text, es) = parseMarkdown('```dart\ncode **x**');
      expect(text, '```dart\ncode **x**');
      expect(entityOf(es, RichEntityType.codeBlock), isNull);
    });

    test('多行引用合并,内层格式保留', () {
      final (text, es) = parseMarkdown('> 第一行 **粗**\n> 第二行\n正文');
      expect(text, '第一行 粗\n第二行\n正文');
      expect(slice(text, entityOf(es, RichEntityType.quote)!), '第一行 粗\n第二行');
      expect(slice(text, entityOf(es, RichEntityType.bold)!), '粗');
    });

    test('Markdown 链接', () {
      final (text, es) = parseMarkdown('看[官网](https://example.com/a)吧');
      expect(text, '看官网吧');
      final link = entityOf(es, RichEntityType.link)!;
      expect(slice(text, link), '官网');
      expect(link.data, 'https://example.com/a');
    });

    test('裸 URL 自动识别并修剪句尾标点', () {
      final (text, es) = parseMarkdown('见 https://a.com/b?x=1。还有 www.b.com/c,');
      final links = es.where((e) => e.type == RichEntityType.link).toList();
      expect(links, hasLength(2));
      expect(slice(text, links[0]), 'https://a.com/b?x=1');
      expect(links[1].data, 'https://www.b.com/c');
    });

    test('@提及与 #话题,邮箱与纯数字话题不识别', () {
      final (text, es) = parseMarkdown('@小明 看 #日常分享 和 a@b.com 与 #123');
      final mention = entityOf(es, RichEntityType.mention)!;
      expect(slice(text, mention), '@小明');
      expect(mention.data, '小明');
      final tags = es.where((e) => e.type == RichEntityType.hashtag).toList();
      expect(tags, hasLength(1));
      expect(tags.single.data, '日常分享');
      expect(es.where((e) => e.type == RichEntityType.mention), hasLength(1));
    });
  });

  group('entities JSON', () {
    test('往返一致', () {
      const original = [
        RichEntity(RichEntityType.bold, 0, 3),
        RichEntity(RichEntityType.link, 5, 4, 'https://x.com'),
        RichEntity(RichEntityType.codeBlock, 10, 20, 'dart'),
        RichEntity(RichEntityType.spoiler, 1, 2),
      ];
      final encoded = jsonEncode(entitiesToJson(original));
      expect(entitiesFromJson(encoded), original);
      expect(entitiesFromJson(entitiesToJson(original)), original);
      // 紧凑格式确认
      expect(entitiesToJson(original).first, ['bold', 0, 3]);
    });

    test('map 形式也可解析', () {
      final es = entitiesFromJson([
        {'type': 'italic', 'offset': 2, 'length': 1},
      ]);
      expect(es, [const RichEntity(RichEntityType.italic, 2, 1)]);
    });

    test('坏数据返回空,坏条目跳过', () {
      expect(entitiesFromJson(null), isEmpty);
      expect(entitiesFromJson('not json'), isEmpty);
      expect(entitiesFromJson(42), isEmpty);
      expect(entitiesFromJson(''), isEmpty);
      final es = entitiesFromJson([
        ['bold', 'x', 1],
        ['nope', 0, 1],
        ['bold', -1, 2],
        ['bold', 0, 0],
        ['italic', 0, 2],
      ]);
      expect(es, [const RichEntity(RichEntityType.italic, 0, 2)]);
    });
  });

  group('RichMessageText 渲染', () {
    testWidgets('粗体 span 与纯文本自动识别链接可点', (tester) async {
      String? tapped;
      final (text, es) = parseMarkdown('**重要** 通知');
      await tester.pumpWidget(host(RichMessageText(text: text, entities: es)));
      final boldSpan = allSpans(tester).firstWhere((s) => s.text == '重要');
      expect(boldSpan.style?.fontWeight, FontWeight.bold);

      await tester.pumpWidget(
        host(
          RichMessageText(
            text: '去 https://a.com 看看 @小明',
            onLinkTap: (url) => tapped = url,
            onMentionTap: (name) => tapped = '@$name',
          ),
        ),
      );
      await tester.tapOnText(find.textRange.ofSubstring('https://a.com'));
      expect(tapped, 'https://a.com');
      await tester.tapOnText(find.textRange.ofSubstring('@小明'));
      expect(tapped, '@小明');
    });

    testWidgets('spoiler 点击显现', (tester) async {
      final (text, es) = parseMarkdown('结局是||主角没死||哦');
      await tester.pumpWidget(host(RichMessageText(text: text, entities: es)));
      TextSpan spoilerSpan() =>
          allSpans(tester).firstWhere((s) => s.text == '主角没死');
      expect(spoilerSpan().style?.color, Colors.transparent);

      await tester.tapOnText(find.textRange.ofSubstring('主角没死'));
      await tester.pump();
      expect(spoilerSpan().style?.color, isNot(Colors.transparent));
    });

    testWidgets('代码块语言标签与复制按钮', (tester) async {
      String? clipboard;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      String? copied;
      final (text, es) = parseMarkdown('```dart\nvoid main() {}\n```');
      await tester.pumpWidget(
        host(
          RichMessageText(
            text: text,
            entities: es,
            onCopyCode: (code) => copied = code,
          ),
        ),
      );
      expect(find.text('dart'), findsOneWidget);
      expect(
        find.textContaining('void main', findRichText: true),
        findsOneWidget,
      );

      await tester.tap(find.bySemanticsLabel('复制代码'));
      await tester.pump();
      expect(copied, 'void main() {}');
      expect(clipboard, 'void main() {}');
    });

    testWidgets('引用块渲染不带 > 前缀', (tester) async {
      final (text, es) = parseMarkdown('> 引言 **粗**\n正文');
      await tester.pumpWidget(host(RichMessageText(text: text, entities: es)));
      expect(find.textContaining('引言', findRichText: true), findsOneWidget);
      expect(find.textContaining('>', findRichText: true), findsNothing);
      expect(find.textContaining('正文', findRichText: true), findsOneWidget);
    });
  });

  group('FormatToolbar', () {
    testWidgets('包裹选区并保持内层选中,再次点击去包裹', (tester) async {
      final controller = TextEditingController(text: 'hello world');
      controller.selection = const TextSelection(
        baseOffset: 6,
        extentOffset: 11,
      );
      var changed = 0;
      await tester.pumpWidget(
        host(FormatToolbar(controller: controller, onChanged: () => changed++)),
      );

      await tester.tap(find.byTooltip('粗体'));
      expect(controller.text, 'hello **world**');
      expect(
        controller.selection,
        const TextSelection(baseOffset: 8, extentOffset: 13),
      );
      expect(changed, 1);

      await tester.tap(find.byTooltip('粗体'));
      expect(controller.text, 'hello world');
      expect(
        controller.selection,
        const TextSelection(baseOffset: 6, extentOffset: 11),
      );
    });

    testWidgets('无选区插入占位并选中', (tester) async {
      final controller = TextEditingController();
      await tester.pumpWidget(host(FormatToolbar(controller: controller)));
      await tester.tap(find.byTooltip('斜体'));
      expect(controller.text, '*斜体*');
      expect(controller.selection.textInside(controller.text), '斜体');
    });

    testWidgets('链接:有选区选中 url 部分', (tester) async {
      final controller = TextEditingController(text: '官网');
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 2,
      );
      await tester.pumpWidget(host(FormatToolbar(controller: controller)));
      await tester.tap(find.byTooltip('链接'));
      expect(controller.text, '[官网](https://)');
      expect(controller.selection.textInside(controller.text), 'https://');
    });

    testWidgets('引用与代码块', (tester) async {
      final controller = TextEditingController(text: '第一行\n第二行');
      controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: controller.text.length,
      );
      await tester.pumpWidget(host(FormatToolbar(controller: controller)));
      await tester.tap(find.byTooltip('引用'));
      expect(controller.text, '> 第一行\n> 第二行');

      final c2 = TextEditingController(text: 'x = 1');
      c2.selection = const TextSelection(baseOffset: 0, extentOffset: 5);
      await tester.pumpWidget(host(FormatToolbar(controller: c2)));
      await tester.tap(find.byTooltip('代码块'));
      expect(c2.text, '```\nx = 1\n```');
      expect(c2.selection.textInside(c2.text), 'x = 1');
      // 工具条产物可被解析器读回
      final (plain, es) = parseMarkdown(c2.text);
      expect(plain, 'x = 1');
      expect(entityOf(es, RichEntityType.codeBlock), isNotNull);
    });
  });
}
