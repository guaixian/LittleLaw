// 把 tool/icon_assets/**/*.b64 解码还原为五端 app icon 二进制文件。
//
// 背景:GitHub App 推送通道只支持 UTF-8 文本,二进制 icon 无法直接入库,
// 故 icon 以 base64 文本存放,各平台构建前由本脚本解码覆盖:
// - Android: android/app/build.gradle.kts 的 decodeAppIcons 任务(preBuild 前)
// - iOS/macOS: Runner target 的 "Decode App Icons" Shell Script 阶段
// - Windows/Linux: CMake configure 时 execute_process
// 手动运行: dart tool/decode_icons.dart (在 app/ 目录或任意目录均可)
import 'dart:convert';
import 'dart:io';

void main() {
  final scriptDir = File(Platform.script.toFilePath()).parent; // app/tool
  final appDir = scriptDir.parent; // app/
  final assetsDir = Directory('${scriptDir.path}/icon_assets');
  if (!assetsDir.existsSync()) {
    stderr.writeln('decode_icons: 未找到 ${assetsDir.path}');
    exit(1);
  }
  var written = 0;
  var unchanged = 0;
  for (final entity in assetsDir.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.b64')) continue;
    final rel = entity.path
        .substring(assetsDir.path.length + 1)
        .replaceAll(Platform.pathSeparator, '/');
    final targetRel = rel.substring(0, rel.length - '.b64'.length);
    final bytes = base64Decode(
      entity.readAsStringSync().replaceAll(RegExp(r'\s'), ''),
    );
    final target = File('${appDir.path}/$targetRel');
    if (target.existsSync()) {
      final existing = target.readAsBytesSync();
      if (existing.length == bytes.length &&
          List.generate(bytes.length, (i) => existing[i] == bytes[i])
              .every((e) => e)) {
        unchanged++;
        continue;
      }
    }
    target.parent.createSync(recursive: true);
    target.writeAsBytesSync(bytes, flush: true);
    written++;
  }
  stdout.writeln('decode_icons: $written written, $unchanged unchanged');
}
