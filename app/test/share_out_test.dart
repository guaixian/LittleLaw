import 'package:flutter_test/flutter_test.dart';
import 'package:littlelaw/share_out.dart';

void main() {
  group('normalizeWindowsPath', () {
    test('正斜杠转反斜杠', () {
      expect(
        ShareOut.normalizeWindowsPath('C:/Users/fa/a b.jpg'),
        r'C:\Users\fa\a b.jpg',
      );
    });
    test('去末尾分隔符,盘符根保留', () {
      expect(ShareOut.normalizeWindowsPath(r'C:\Users\fa\'), r'C:\Users\fa');
      expect(ShareOut.normalizeWindowsPath('C:/'), r'C:\');
    });
    test('含空格中文路径原样保留', () {
      expect(
        ShareOut.normalizeWindowsPath(r'D:\我的 文档\报告 1.pdf'),
        r'D:\我的 文档\报告 1.pdf',
      );
    });
  });

  group('revealParentDir', () {
    test('普通文件取父目录', () {
      expect(ShareOut.revealParentDir('/home/fa/docs/a.pdf'), '/home/fa/docs');
      expect(ShareOut.revealParentDir(r'C:\Users\fa\a b.jpg'), r'C:\Users\fa');
    });
    test('末尾分隔符先去掉再取父目录', () {
      expect(ShareOut.revealParentDir('/home/fa/docs/'), '/home/fa');
    });
    test('根目录与盘符根', () {
      expect(ShareOut.revealParentDir('/a.pdf'), '/');
      expect(ShareOut.revealParentDir(r'C:\a.pdf'), r'C:\');
      expect(ShareOut.revealParentDir('/'), '/');
    });
    test('无分隔符返回当前目录', () {
      expect(ShareOut.revealParentDir('a.pdf'), '.');
    });
  });

  group('fileUri', () {
    test('空格与中文编码,斜杠保留', () {
      final uri = ShareOut.fileUri('/home/fa/我的 文档/a b.pdf');
      expect(uri, startsWith('file:///home/fa/'));
      expect(uri, isNot(contains(' ')));
      expect(uri, endsWith('/a%20b.pdf'));
    });
  });
}
