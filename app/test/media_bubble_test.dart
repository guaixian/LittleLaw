import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:littlelaw/media_bubble.dart';
import 'package:littlelaw/theme/glass_tokens.dart';

Widget _wrap(Widget child, {Brightness brightness = Brightness.light}) {
  return MaterialApp(
    theme: ThemeData(
      brightness: brightness,
      extensions: [
        brightness == Brightness.dark
            ? GlassPalette.dark(
                const Color(0xFF0EBB9C),
                const Color(0xFF5EE7C8),
              )
            : GlassPalette.light(
                const Color(0xFF0EBB9C),
                const Color(0xFF5EE7C8),
              ),
      ],
    ),
    home: Scaffold(body: Center(child: child)),
  );
}

/// 不存在路径:走 errorBuilder 兜底,不应抛异常。
List<String> _paths(int n) => [for (var i = 0; i < n; i++) '/nope/$i.jpg'];

void main() {
  group('formatBytes / formatDurationMs', () {
    test('formatBytes 各量级', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(-5), '0 B');
      expect(formatBytes(512), '512 B');
      expect(formatBytes(1024), '1 KB');
      expect(formatBytes(1536), '1.5 KB');
      expect(formatBytes(1024 * 1024), '1 MB');
      expect(formatBytes((1.5 * 1024 * 1024).round()), '1.5 MB');
      expect(formatBytes(1024 * 1024 * 1024), '1 GB');
      expect(formatBytes(250 * 1024 * 1024), '250 MB');
    });

    test('formatDurationMs', () {
      expect(formatDurationMs(0), '0:00');
      expect(formatDurationMs(-100), '0:00');
      expect(formatDurationMs(7000), '0:07');
      expect(formatDurationMs(65000), '1:05');
      expect(formatDurationMs(599999), '9:59');
      expect(formatDurationMs(3661000), '1:01:01');
    });

    test('fileTypeStyleFor 按扩展名分类', () {
      expect(fileTypeStyleFor('a.pdf').label, 'PDF');
      expect(fileTypeStyleFor('a.JPG').label, '图片');
      expect(fileTypeStyleFor('a.mp4').label, '视频');
      expect(fileTypeStyleFor('a.mp3').label, '音频');
      expect(fileTypeStyleFor('a.zip').label, '压缩包');
      expect(fileTypeStyleFor('a.docx').label, '文档');
      expect(fileTypeStyleFor('main.dart').label, '代码');
      expect(fileTypeStyleFor('noext').label, '文件');
      expect(fileTypeStyleFor('trailing.').label, '文件');
    });
  });

  group('MediaAlbumGrid', () {
    testWidgets('1 张:单图,点击回调 0', (tester) async {
      int? tapped;
      await tester.pumpWidget(
        _wrap(MediaAlbumGrid(paths: _paths(1), onTap: (i) => tapped = i)),
      );
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('media-album-cell-0')));
      expect(tapped, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('2 张并排 / 3 张左大右二 / 4 张田字', (tester) async {
      for (final n in [2, 3, 4]) {
        await tester.pumpWidget(_wrap(MediaAlbumGrid(paths: _paths(n))));
        await tester.pump();
        expect(find.byType(Image), findsNWidgets(n), reason: '$n 张应渲染 $n 格');
        expect(find.textContaining('+'), findsNothing);
      }
      // 3 张布局:左格比右格宽。
      await tester.pumpWidget(_wrap(MediaAlbumGrid(paths: _paths(3))));
      await tester.pump();
      final left = tester.getSize(
        find.byKey(const ValueKey('media-album-cell-0')),
      );
      final right = tester.getSize(
        find.byKey(const ValueKey('media-album-cell-1')),
      );
      expect(left.width, greaterThan(right.width));
      expect(left.height, greaterThan(right.height));
    });

    testWidgets('6 张:田字 + 「+2」角标,点角标回调 3', (tester) async {
      int? tapped;
      await tester.pumpWidget(
        _wrap(MediaAlbumGrid(paths: _paths(6), onTap: (i) => tapped = i)),
      );
      await tester.pump();
      expect(find.byType(Image), findsNWidgets(4));
      expect(find.text('+2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('media-album-cell-3')));
      expect(tapped, 3);
    });

    testWidgets('空 paths 不占位;spoiler 先遮后显', (tester) async {
      await tester.pumpWidget(_wrap(const MediaAlbumGrid(paths: [])));
      expect(find.byType(Image), findsNothing);

      int? tapped;
      await tester.pumpWidget(
        _wrap(
          MediaAlbumGrid(
            paths: _paths(2),
            spoiler: true,
            onTap: (i) => tapped = i,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('点击查看'), findsOneWidget);
      // 第一次点击只显现,不透传到图片。
      await tester.tap(find.text('点击查看'));
      await tester.pump();
      expect(find.text('点击查看'), findsNothing);
      expect(tapped, isNull);
      await tester.tap(find.byKey(const ValueKey('media-album-cell-1')));
      expect(tapped, 1);
    });
  });

  group('InlineVideoBubble', () {
    testWidgets('无封面:渐变 + 播放钮 + 时长胶囊,点击回调', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _wrap(
          InlineVideoBubble(
            path: '/nope/v.mp4',
            durationMs: 65000,
            onTap: () => taps++,
          ),
        ),
      );
      await tester.pump();
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
      expect(find.text('1:05'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('inline-video-play')));
      expect(taps, 1);
    });

    testWidgets('封面路径不存在走兜底;时长 0 不显示胶囊', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const InlineVideoBubble(
            path: '/nope/v.mp4',
            coverPath: '/nope/cover.jpg',
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
      expect(find.text('0:00'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('FileCardBubble', () {
    testWidgets('done:文件名 + 大小 + 类型,整卡点击', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _wrap(
          FileCardBubble(
            fileName: '季度报告.pdf',
            fileSize: (1.5 * 1024 * 1024).round(),
            onTap: () => taps++,
          ),
        ),
      );
      expect(find.text('季度报告.pdf'), findsOneWidget);
      expect(find.text('1.5 MB · PDF'), findsOneWidget);
      expect(find.byKey(const ValueKey('file-retry')), findsNothing);
      await tester.tap(find.text('季度报告.pdf'));
      expect(taps, 1);
    });

    testWidgets('pending:等待中 + 不定环形进度', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const FileCardBubble(
            fileName: 'a.zip',
            fileSize: 2048,
            state: FileTransferState.pending,
          ),
        ),
      );
      expect(find.text('2 KB · 等待中'), findsOneWidget);
      final ring = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator),
      );
      expect(ring.value, isNull);
    });

    testWidgets('transferring:百分比 + 速度 + 进度条 + 暂停钮回调', (tester) async {
      var pauseTaps = 0;
      await tester.pumpWidget(
        _wrap(
          FileCardBubble(
            fileName: 'movie.mp4',
            fileSize: 100 * 1024 * 1024,
            state: FileTransferState.transferring,
            progress: 0.45,
            speedLabel: '2.3 MB/s',
            onPauseResume: () => pauseTaps++,
          ),
        ),
      );
      expect(find.text('100 MB · 45% · 2.3 MB/s'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('file-pause-resume')));
      expect(pauseTaps, 1);
    });

    testWidgets('transferring 已暂停:文案 + 继续钮', (tester) async {
      await tester.pumpWidget(
        _wrap(
          FileCardBubble(
            fileName: 'movie.mp4',
            fileSize: 1024,
            state: FileTransferState.transferring,
            progress: 0.5,
            paused: true,
            speedLabel: '2.3 MB/s',
            onPauseResume: () {},
          ),
        ),
      );
      expect(find.text('1 KB · 已暂停 · 50%'), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    });

    testWidgets('failed:传输失败文案 + 重试钮回调', (tester) async {
      var retries = 0;
      await tester.pumpWidget(
        _wrap(
          FileCardBubble(
            fileName: 'a.docx',
            fileSize: 512,
            state: FileTransferState.failed,
            onRetry: () => retries++,
          ),
        ),
      );
      expect(find.text('512 B · 传输失败'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('file-retry')));
      expect(retries, 1);
    });

    testWidgets('长文件名两行省略不溢出;深色 + mine 可渲染', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const FileCardBubble(
            fileName: '这是一个非常非常长的文件名用来验证两行省略不会溢出气泡边界的测试文件名称最终版v3.zip',
            fileSize: 123456789,
            mine: true,
          ),
          brightness: Brightness.dark,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      final name = tester.widget<Text>(find.textContaining('非常非常长'));
      expect(name.maxLines, 2);
      expect(name.overflow, TextOverflow.ellipsis);
    });
  });

  group('SpoilerMedia', () {
    testWidgets('点击显现后不再遮;spoiler=false 透传', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const SpoilerMedia(
            child: SizedBox(
              width: 200,
              height: 120,
              child: ColoredBox(color: Colors.blue, child: Text('secret')),
            ),
          ),
        ),
      );
      expect(find.text('点击查看'), findsOneWidget);
      expect(find.byIcon(Icons.visibility_rounded), findsOneWidget);
      await tester.tap(find.text('点击查看'));
      await tester.pump();
      expect(find.text('点击查看'), findsNothing);
      expect(find.text('secret'), findsOneWidget);

      await tester.pumpWidget(
        _wrap(const SpoilerMedia(spoiler: false, child: Text('plain'))),
      );
      expect(find.text('点击查看'), findsNothing);
      expect(find.text('plain'), findsOneWidget);
    });
  });

  group('MediaCaptionBubble', () {
    testWidgets('媒体在上 caption 在下 + 时间', (tester) async {
      await tester.pumpWidget(
        _wrap(
          MediaCaptionBubble(
            media: MediaAlbumGrid(paths: _paths(1)),
            caption: '看这张图',
            timeLabel: '12:30',
            mine: true,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('看这张图'), findsOneWidget);
      expect(find.text('12:30'), findsOneWidget);
      final mediaY = tester.getTopLeft(find.byType(MediaAlbumGrid)).dy;
      final captionY = tester.getTopLeft(find.text('看这张图')).dy;
      expect(captionY, greaterThan(mediaY));
    });

    testWidgets('captionWidget 优先于 caption', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const MediaCaptionBubble(
            media: SizedBox(width: 200, height: 100),
            caption: '纯文本',
            captionWidget: Text('富文本'),
            timeLabel: '09:41',
          ),
        ),
      );
      expect(find.text('富文本'), findsOneWidget);
      expect(find.text('纯文本'), findsNothing);
    });

    testWidgets('无 caption 时时间浮在媒体上', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const MediaCaptionBubble(
            media: SizedBox(width: 200, height: 100),
            timeLabel: '23:59',
          ),
        ),
      );
      expect(find.text('23:59'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
