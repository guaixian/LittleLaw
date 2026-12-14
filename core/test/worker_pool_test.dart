import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:littlelaw_core/littlelaw_core.dart';

void main() {
  group('WorkerPool', () {
    late WorkerPool pool;
    setUp(() => pool = WorkerPool(size: 2, maxQueue: 4));
    tearDown(() => pool.close());

    test('结果与同步版一致:sha256/aes/pbkdf2/ecdsa/ecdh', () async {
      final data = Uint8List.fromList(List.generate(100000, (i) => i % 251));
      expect(
        await pool.sha256Bytes(data).future,
        sha256.convert(data).toString(),
      );

      final key = Uint8List(32);
      final nonce = Uint8List(12);
      final ct = await pool
          .aesGcmEncrypt(key: key, nonce: nonce, plaintext: data)
          .future;
      final pt = await pool
          .aesGcmDecrypt(key: key, nonce: nonce, cipherTextAndTag: ct)
          .future;
      expect(pt, equals(data));
      // 篡改密文 → 认证失败 StateError 透传。
      final bad = Uint8List.fromList(ct)..[0] ^= 1;
      await expectLater(
        pool
            .aesGcmDecrypt(key: key, nonce: nonce, cipherTextAndTag: bad)
            .future,
        throwsStateError,
      );

      final derived = await pool
          .pbkdf2(password: 'pw', salt: List.filled(16, 3), iterations: 5000)
          .future;
      final derived2 = await pool
          .pbkdf2(password: 'pw', salt: List.filled(16, 3), iterations: 5000)
          .future;
      expect(derived, equals(derived2));
      expect(derived.length, 32);

      final dir = await Directory.systemTemp.createTemp('worker_id');
      addTearDown(() => dir.delete(recursive: true));
      final id = await Identity.loadOrCreate(dir.path);
      final der = Identity.derOfCertPem(id.certPem);
      final msg = List<int>.filled(64, 9);
      final sig = await pool.ecdsaSign(id.keyPem, msg).future;
      expect(sig.length, 64);
      expect(await pool.ecdsaVerify(der, msg, sig).future, isTrue);
      expect(Identity.verifyWithCertDer(der, msg, sig), isTrue);
      final shared = await pool.ecdh(id.keyPem, der).future;
      expect(shared.length, 32);
    });

    test('文件流式哈希与同步一致', () async {
      final dir = await Directory.systemTemp.createTemp('worker_hash');
      addTearDown(() => dir.delete(recursive: true));
      final f = File('${dir.path}/x.bin');
      final data = Uint8List.fromList(List.generate(300000, (i) => i % 253));
      await f.writeAsBytes(data);
      expect(
        await pool.sha256File(f.path).future,
        sha256.convert(data).toString(),
      );
      expect(
        await CryptoWorker.sha256File(f.path),
        sha256.convert(data).toString(),
      );
    });

    test('并发:多任务并行完成且结果正确', () async {
      final jobs = [
        for (var i = 0; i < 6; i++)
          pool.sha256Bytes(Uint8List.fromList(List.filled(50000, i))),
      ];
      final results = await Future.wait(jobs.map((j) => j.future));
      for (var i = 0; i < 6; i++) {
        expect(results[i], sha256.convert(List.filled(50000, i)).toString());
      }
    });

    test('背压:队列满抛 WorkerQueueFullException', () async {
      // size=2:先占满 2 个 worker(长任务),再填满队列 4 个。
      final running = [
        pool.submit<int>('debugSleep', [800]),
        pool.submit<int>('debugSleep', [800]),
      ];
      // 等 worker 真正接单(否则任务还在队列里计数不同)。
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final queued = [
        for (var i = 0; i < 4; i++) pool.submit<int>('debugSleep', [10]),
      ];
      expect(
        () => pool.submit<int>('debugSleep', [10]),
        throwsA(isA<WorkerQueueFullException>()),
      );
      for (final j in queued) {
        j.cancel();
        await expectLater(
            j.future, throwsA(isA<WorkerCancelledException>()));
      }
      await Future.wait(running.map((j) => j.future));
    });

    test('取消排队任务与运行中任务,池可继续用', () async {
      final running = pool.submit<int>('debugSleep', [5000]);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      running.cancel();
      await expectLater(
        running.future,
        throwsA(isA<WorkerCancelledException>()),
      );
      // kill 重生后池仍可用。
      final after = await pool
          .sha256Bytes(Uint8List.fromList([1, 2, 3]))
          .future;
      expect(after, sha256.convert([1, 2, 3]).toString());
    });

    test('错误透传:StateError 还原,未知任务 ArgumentError', () async {
      await expectLater(
        pool.submit<Object?>('debugThrow', ['boom']).future,
        throwsA(predicate((e) => e is StateError && '$e'.contains('boom'))),
      );
      await expectLater(
        pool.submit<Object?>('noSuchKind', []).future,
        throwsArgumentError,
      );
    });

    test('优雅关闭:wait 等在途完成,关闭后提交报错', () async {
      final job = pool.submit<int>('debugSleep', [200]);
      final closing = pool.close(wait: true);
      expect(await job.future, 200);
      await closing;
      expect(() => pool.sha256Bytes(Uint8List(1)), throwsStateError);
    });
  });
}
