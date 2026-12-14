import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' hide Hmac;
import 'package:cryptography/cryptography.dart';

import '../crypto/backup_codec.dart';
import '../crypto/ec_keys.dart' as ec;
import '../identity/identity.dart';
import '../native/native_crypto.dart';
import 'crypto_worker.dart';
import 'worker_pool.dart';

/// 内嵌性能基准:量化密码学/哈希吞吐与主线程阻塞。
///
/// 用途:① 设置页「性能诊断」让用户/开发者一眼看出本机瓶颈;
/// ② 回归对比——改 worker 池/换算法前后跑同一套数字。
/// 全部走真实生产路径(CryptoWorker/BackupCodec/Identity),
/// 不是合成微基准。耗时约 5~10 秒,应在用户主动触发时运行。

class BenchResult {
  BenchResult(this.name, this.detail, this.elapsedMs, this.maxTimerLagMs);
  final String name;
  final String detail;
  final int elapsedMs;

  /// 运行期间 5ms 定时器的最大延迟 ≈ 主线程最长阻塞。
  final int maxTimerLagMs;

  @override
  String toString() =>
      '$name: $detail (${elapsedMs}ms, 主线程最大阻塞 ${maxTimerLagMs}ms)';
}

Future<(int, int)> _measure(Future<void> Function() fn) async {
  var maxLag = 0;
  var last = DateTime.now();
  final timer = Timer.periodic(const Duration(milliseconds: 5), (_) {
    final now = DateTime.now();
    final lag = now.difference(last).inMilliseconds - 5;
    if (lag > maxLag) maxLag = lag;
    last = now;
  });
  final sw = Stopwatch()..start();
  try {
    await fn();
  } finally {
    sw.stop();
    timer.cancel();
  }
  return (sw.elapsedMilliseconds, maxLag);
}

String _rate(double mib, int ms) =>
    ms <= 0 ? '∞' : (mib / (ms / 1000)).toStringAsFixed(1);

/// 跑完整基准。临时文件写系统临时目录并清理;
/// 身份在临时目录生成,不碰真实数据。
Future<List<BenchResult>> runLlBench({
  int fileMiB = 32,
  int aesMiB = 8,
  int signRounds = 10,
}) async {
  final results = <BenchResult>[];
  final dir = await Directory.systemTemp.createTemp('llbench');
  try {
    // 文件哈希(worker 路径)
    final f = File('${dir.path}/big.bin');
    final chunk = Uint8List(1024 * 1024);
    for (var i = 0; i < chunk.length; i++) {
      chunk[i] = i & 0xff;
    }
    final sink = f.openWrite();
    for (var i = 0; i < fileMiB; i++) {
      sink.add(chunk);
    }
    await sink.close();
    var (ms, lag) = await _measure(() async {
      await CryptoWorker.sha256File(f.path);
    });
    results.add(
      BenchResult(
        '文件 SHA-256',
        '$fileMiB MiB, ${_rate(fileMiB.toDouble(), ms)} MiB/s',
        ms,
        lag,
      ),
    );

    // AES-GCM 大块(worker 路径)
    final plain = Uint8List(aesMiB * 1024 * 1024);
    (ms, lag) = await _measure(() async {
      await CryptoWorker.aesGcmEncrypt(
        key: Uint8List(32),
        nonce: Uint8List(12),
        plaintext: plain,
      );
    });
    results.add(
      BenchResult(
        'AES-256-GCM 加密',
        '$aesMiB MiB, ${_rate(aesMiB.toDouble(), ms)} MiB/s',
        ms,
        lag,
      ),
    );

    // PBKDF2(备份真实轮数,经 BackupCodec 全路径)
    (ms, lag) = await _measure(() async {
      await BackupCodec.encrypt(Uint8List(1024), 'llbench-passphrase');
    });
    results.add(
      BenchResult('备份加密 PBKDF2', '${BackupCodec.kdfIterations} 轮', ms, lag),
    );

    // ECDSA 签/验 + ECDH(临时身份)
    final idDir = Directory('${dir.path}/id')..createSync();
    final id = await Identity.loadOrCreate(idDir.path);
    final der = Identity.derOfCertPem(id.certPem);
    final msg = List<int>.filled(100, 7);
    late Uint8List sig;
    (ms, lag) = await _measure(() async {
      for (var i = 0; i < signRounds; i++) {
        sig = await CryptoWorker.ecdsaSign(id.keyPem, msg);
      }
    });
    results.add(
      BenchResult(
        'ECDSA 签名',
        '$signRounds 次, 平均 ${(ms / signRounds).toStringAsFixed(1)}ms',
        ms,
        lag,
      ),
    );
    (ms, lag) = await _measure(() async {
      for (var i = 0; i < signRounds; i++) {
        await CryptoWorker.ecdsaVerify(der, msg, sig);
      }
    });
    results.add(
      BenchResult(
        'ECDSA 验签',
        '$signRounds 次, 平均 ${(ms / signRounds).toStringAsFixed(1)}ms',
        ms,
        lag,
      ),
    );
    (ms, lag) = await _measure(() async {
      for (var i = 0; i < signRounds; i++) {
        await CryptoWorker.ecdh(id.keyPem, der);
      }
    });
    results.add(
      BenchResult(
        'ECDH 派生',
        '$signRounds 次, 平均 ${(ms / signRounds).toStringAsFixed(1)}ms',
        ms,
        lag,
      ),
    );

    // 原生 llcrypto vs Dart 同步实现对比(同数据、同轮数)。
    results.add(
      BenchResult('原生核心', nativeCryptoStatus(), 0, 0),
    );
    if (NativeCrypto.available) {
      final data = Uint8List(8 * 1024 * 1024);
      var (dartMs, _) = await _measure(() async {
        sha256.convert(data);
      });
      var (nativeMs, _) = await _measure(() async {
        NativeCrypto.sha256(data);
      });
      results.add(BenchResult(
        '对比 SHA-256 8MiB',
        'Dart ${dartMs}ms vs 原生 ${nativeMs}ms',
        nativeMs,
        0,
      ));
      (dartMs, _) = await _measure(() async {
        await AesGcm.with256bits().encrypt(
          data,
          secretKey: SecretKey(Uint8List(32)),
          nonce: Uint8List(12),
        );
      });
      (nativeMs, _) = await _measure(() async {
        NativeCrypto.aesGcmEncrypt(
          key: Uint8List(32),
          nonce: Uint8List(12),
          plaintext: data,
        );
      });
      results.add(BenchResult(
        '对比 AES-GCM 8MiB',
        'Dart ${dartMs}ms vs 原生 ${nativeMs}ms',
        nativeMs,
        0,
      ));
      (dartMs, _) = await _measure(() async {
        final kdf = Pbkdf2(
          macAlgorithm: Hmac.sha256(),
          iterations: 100000,
          bits: 256,
        );
        await kdf.deriveKeyFromPassword(
          password: 'llbench',
          nonce: Uint8List(16),
        );
      });
      (nativeMs, _) = await _measure(() async {
        NativeCrypto.pbkdf2(
          password: utf8Bytes('llbench'),
          salt: Uint8List(16),
          iterations: 100000,
        );
      });
      results.add(BenchResult(
        '对比 PBKDF2 100k',
        'Dart ${dartMs}ms vs 原生 ${nativeMs}ms',
        nativeMs,
        0,
      ));
      (dartMs, _) = await _measure(() async {
        for (var i = 0; i < signRounds; i++) {
          ec.ecdsaSignMessage(id.keyPem, msg);
        }
      });
      final scalar = ec.privateScalar32(id.keyPem);
      (nativeMs, _) = await _measure(() async {
        for (var i = 0; i < signRounds; i++) {
          NativeCrypto.ecdsaSign(scalar, msg);
        }
      });
      results.add(BenchResult(
        '对比 ECDSA 签名 x$signRounds',
        'Dart ${dartMs}ms vs 原生 ${nativeMs}ms',
        nativeMs,
        0,
      ));
    }

    results.add(
      BenchResult(
        'Worker 池',
        '${WorkerPool.defaultSize()} 个 isolate, 队列上限 ${CryptoWorker.pool.maxQueue}',
        0,
        0,
      ),
    );
    return results;
  } finally {
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  }
}
