/// llbench:内嵌性能基准的命令行入口。
/// 用法: cd core && dart run tool/llbench.dart
import 'package:littlelaw_core/littlelaw_core.dart';

Future<void> main() async {
  print('LittleLaw llbench(生产路径:worker 池)');
  final results = await runLlBench();
  for (final r in results) {
    print('  $r');
  }
  await CryptoWorker.shutdown();
}
