import 'dart:io';
import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart' hide Hmac;
import 'package:cryptography/cryptography.dart';

import '../crypto/ec_keys.dart' as ec;
import '../native/native_crypto.dart';
import 'worker_pool.dart';

/// 密码学任务门面:决定走 worker 池还是主线程同步执行。
///
/// 阈值原则:isolate 往返有固定开销(消息序列化+调度,约 0.1~1ms),
/// 小数据同步更快;大数据/PBKDF2/ECDSA(单次 12~16ms)走池。
/// 池不可用(队列满/spawn 失败)时降级同步执行——性能退化但功能
/// 不中断,这是通讯工具的正确取舍。取消不降级(调用方明确放弃)。
class CryptoWorker {
  CryptoWorker._();

  static WorkerPool? _pool;
  static WorkerPool get pool => _pool ??= WorkerPool();

  /// 测试注入/替换池。
  static set poolForTest(WorkerPool? p) => _pool = p;

  /// 文件/字节哈希走池的阈值。
  static const hashThresholdBytes = 256 * 1024;

  /// AES-GCM 走池的阈值(vault 分块 1MiB 必然走池)。
  static const aesThresholdBytes = 256 * 1024;

  static Future<T> _withFallback<T>(
    WorkerJob<T> Function() submit,
    Future<T> Function() inline,
  ) async {
    try {
      return await submit().future;
    } on WorkerCancelledException {
      rethrow;
    } on WorkerQueueFullException {
      return inline();
    } on WorkerTaskException catch (e) {
      // spawn 失败/ worker 崩溃才降级;任务本身的错误(已还原类型)
      // 不会走到这里。
      if (e.type == 'SpawnError' || e.type == 'WorkerCrash') {
        return inline();
      }
      rethrow;
    }
  }

  static Future<String> sha256File(String path) async {
    final len = await File(path).length();
    if (len < hashThresholdBytes) return _sha256FileInline(path);
    return _withFallback(
      () => pool.sha256File(path),
      () => _sha256FileInline(path),
    );
  }

  static Future<String> _sha256FileInline(String path) async {
    if (NativeCrypto.available) {
      try {
        return hex.encode(NativeCrypto.sha256File(path));
      } catch (_) {
        // 回退 Dart 流式哈希。
      }
    }
    final acc = AccumulatorSink<Digest>();
    final input = sha256.startChunkedConversion(acc);
    await for (final chunk in File(path).openRead()) {
      input.add(chunk);
    }
    input.close();
    acc.close();
    return acc.events.single.toString();
  }

  /// AES-GCM 加密,返回 cipherText||tag。
  static Future<Uint8List> aesGcmEncrypt({
    required List<int> key,
    required List<int> nonce,
    required Uint8List plaintext,
    List<int> aad = const [],
  }) async {
    Future<Uint8List> inline() async {
      if (NativeCrypto.available) {
        try {
          return NativeCrypto.aesGcmEncrypt(
            key: key,
            nonce: nonce,
            aad: aad,
            plaintext: plaintext,
          );
        } catch (_) {
          // 回退 Dart 实现。
        }
      }
      final box = await AesGcm.with256bits().encrypt(
        plaintext,
        secretKey: SecretKey(key),
        nonce: nonce,
        aad: aad,
      );
      final out = Uint8List(box.cipherText.length + box.mac.bytes.length);
      out.setRange(0, box.cipherText.length, box.cipherText);
      out.setRange(box.cipherText.length, out.length, box.mac.bytes);
      return out;
    }

    if (plaintext.length < aesThresholdBytes) return inline();
    return _withFallback(
      () => pool.aesGcmEncrypt(
        key: key,
        nonce: nonce,
        plaintext: plaintext,
        aad: aad,
      ),
      inline,
    );
  }

  /// AES-GCM 解密(cipherText||tag)。认证失败抛
  /// StateError('aes-gcm authentication failed'),调用方映射自己的错误。
  static Future<Uint8List> aesGcmDecrypt({
    required List<int> key,
    required List<int> nonce,
    required Uint8List cipherTextAndTag,
    List<int> aad = const [],
  }) async {
    Future<Uint8List> inline() async {
      if (NativeCrypto.available) {
        try {
          return NativeCrypto.aesGcmDecrypt(
            key: key,
            nonce: nonce,
            aad: aad,
            ctTag: cipherTextAndTag,
          );
        } on StateError catch (e) {
          if (e.message == 'aes-gcm authentication failed') rethrow;
        } catch (_) {
          // 回退 Dart 实现。
        }
      }
      if (cipherTextAndTag.length < 16) {
        throw StateError('aes-gcm authentication failed');
      }
      try {
        final plain = await AesGcm.with256bits().decrypt(
          SecretBox(
            cipherTextAndTag.sublist(0, cipherTextAndTag.length - 16),
            nonce: nonce,
            mac: Mac(cipherTextAndTag.sublist(cipherTextAndTag.length - 16)),
          ),
          secretKey: SecretKey(key),
          aad: aad,
        );
        return Uint8List.fromList(plain);
      } on SecretBoxAuthenticationError {
        throw StateError('aes-gcm authentication failed');
      }
    }

    if (cipherTextAndTag.length < aesThresholdBytes) return inline();
    return _withFallback(
      () => pool.aesGcmDecrypt(
        key: key,
        nonce: nonce,
        cipherTextAndTag: cipherTextAndTag,
        aad: aad,
      ),
      inline,
    );
  }

  /// PBKDF2 永远走池(600k 轮是秒级 CPU,无小数据情形)。
  static Future<Uint8List> pbkdf2({
    required String password,
    required List<int> salt,
    required int iterations,
    int bits = 256,
  }) {
    Future<Uint8List> inline() async {
      if (NativeCrypto.available) {
        try {
          return NativeCrypto.pbkdf2(
            password: utf8Bytes(password),
            salt: salt,
            iterations: iterations,
            outLen: bits ~/ 8,
          );
        } catch (_) {
          // 回退 Dart 实现。
        }
      }
      final kdf = Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: iterations,
        bits: bits,
      );
      final key = await kdf.deriveKeyFromPassword(
        password: password,
        nonce: salt,
      );
      return Uint8List.fromList(await key.extractBytes());
    }

    return _withFallback(
      () => pool.pbkdf2(
        password: password,
        salt: salt,
        iterations: iterations,
        bits: bits,
      ),
      inline,
    );
  }

  /// ECDSA 签名:单次 12ms 级,永远走池。
  static Future<Uint8List> ecdsaSign(String keyPem, List<int> message) =>
      _withFallback(
        () => pool.ecdsaSign(keyPem, message),
        () async => _ecdsaSignInline(keyPem, message),
      );

  static Future<Uint8List> ecdsaSignDigest(String keyPem, List<int> digest32) =>
      _withFallback(
        () => pool.ecdsaSignDigest(keyPem, digest32),
        () async => _ecdsaSignDigestInline(keyPem, digest32),
      );

  static Future<bool> ecdsaVerify(
    List<int> certDer,
    List<int> message,
    List<int> sig64,
  ) => _withFallback(
    () => pool.ecdsaVerify(certDer, message, sig64),
    () async => _ecdsaVerifyInline(certDer, message, sig64),
  );

  static Future<Uint8List> ecdh(String keyPem, List<int> peerCertDer) =>
      _withFallback(
        () => pool.ecdh(keyPem, peerCertDer),
        () async => _ecdhInline(keyPem, peerCertDer),
      );

  static Uint8List _ecdsaSignInline(String keyPem, List<int> message) {
    if (NativeCrypto.available) {
      try {
        return NativeCrypto.ecdsaSign(ec.privateScalar32(keyPem), message);
      } catch (_) {}
    }
    return ec.ecdsaSignMessage(keyPem, message);
  }

  static Uint8List _ecdsaSignDigestInline(String keyPem, List<int> digest32) {
    if (NativeCrypto.available) {
      try {
        return NativeCrypto.ecdsaSignDigest(
          ec.privateScalar32(keyPem),
          digest32,
        );
      } catch (_) {}
    }
    return ec.ecdsaSignDigest(keyPem, digest32);
  }

  static bool _ecdsaVerifyInline(
    List<int> certDer,
    List<int> message,
    List<int> sig64,
  ) {
    if (NativeCrypto.available) {
      try {
        return NativeCrypto.ecdsaVerify(
          ec.publicPoint65OfCertDer(certDer),
          message,
          sig64,
        );
      } catch (_) {}
    }
    return ec.ecdsaVerifyWithCertDer(certDer, message, sig64);
  }

  static Uint8List _ecdhInline(String keyPem, List<int> peerCertDer) {
    if (NativeCrypto.available) {
      try {
        return NativeCrypto.ecdh(
          ec.privateScalar32(keyPem),
          ec.publicPoint65OfCertDer(peerCertDer),
        );
      } catch (_) {}
    }
    return ec.ecdhSharedSecret(keyPem, peerCertDer);
  }

  static Future<void> shutdown() async {
    await _pool?.close();
    _pool = null;
  }
}
