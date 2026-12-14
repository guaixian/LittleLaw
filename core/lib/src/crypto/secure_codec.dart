import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' hide Hmac;
import 'package:cryptography/cryptography.dart';

import '../native/native_crypto.dart';
import '../worker/crypto_worker.dart';

/// 应用层端到端加密(经过服务器/中转的载荷专用)。
///
/// 密钥派生:配对时经带外通道建立的关系令牌(注意:配对完成后落库的
/// 是 ECDH 轮换值,二维码上明文的 offer 令牌已不参与派生——肩窥/拍照
/// 拿到 offer 令牌推不出本密钥)→ SHA-256("littlelaw-e2e-v1:" + token)
/// → AES-256-GCM。
/// 输出格式:nonce(12B) || ciphertext || tag(16B)。
/// 服务器/中转只见密文,无法读取亦无法伪造(GCM 认证加密)。
///
/// [aad] 附加认证数据:绑定方向/收发双方/上下文(如 "fromId|toId"),
/// 恶意中转反射密文或跨上下文注入时 AAD 不匹配,认证直接失败。
class SecureCodec {
  SecureCodec(String token)
      : _keyBytes = _deriveKey(token),
        _key = SecretKey(_deriveKey(token));

  static Uint8List _deriveKey(String token) {
    final input = utf8.encode('littlelaw-e2e-v1:$token');
    if (NativeCrypto.available) {
      try {
        return NativeCrypto.sha256(input);
      } catch (_) {
        // 回退 Dart。
      }
    }
    return Uint8List.fromList(sha256.convert(input).bytes);
  }

  static const _nonceLen = 12;
  static const _tagLen = 16;

  final Uint8List _keyBytes;
  final SecretKey _key;
  final AesGcm _cipher = AesGcm.with256bits();

  Future<Uint8List> encrypt(List<int> plaintext, {List<int> aad = const []}) async {
    final nonce = _cipher.newNonce();
    if (NativeCrypto.available) {
      try {
        // 大载荷走 worker(内含原生),小载荷原生同步微秒级。
        final ctTag = plaintext.length >= CryptoWorker.aesThresholdBytes
            ? await CryptoWorker.aesGcmEncrypt(
                key: _keyBytes,
                nonce: nonce,
                plaintext: Uint8List.fromList(plaintext),
                aad: aad,
              )
            : NativeCrypto.aesGcmEncrypt(
                key: _keyBytes,
                nonce: nonce,
                plaintext: plaintext,
                aad: aad,
              );
        final out = BytesBuilder();
        out.add(nonce);
        out.add(ctTag);
        return out.toBytes();
      } catch (_) {
        // 回退 Dart 实现(格式一致)。
      }
    }
    final box = await _cipher.encrypt(
      plaintext,
      secretKey: _key,
      nonce: nonce,
      aad: aad,
    );
    final out = BytesBuilder();
    out.add(nonce);
    out.add(box.cipherText);
    out.add(box.mac.bytes);
    return out.toBytes();
  }

  /// 解密。密文损坏/被篡改/上下文(AAD)不符抛 [StateError]。
  Future<Uint8List> decrypt(List<int> packed, {List<int> aad = const []}) async {
    if (packed.length < _nonceLen + _tagLen) {
      throw StateError('ciphertext too short');
    }
    final nonce = packed.sublist(0, _nonceLen);
    final cipherText = packed.sublist(_nonceLen, packed.length - _tagLen);
    final tag = packed.sublist(packed.length - _tagLen);
    if (NativeCrypto.available) {
      try {
        final ctTag = packed.sublist(_nonceLen);
        return cipherText.length >= CryptoWorker.aesThresholdBytes
            ? await CryptoWorker.aesGcmDecrypt(
                key: _keyBytes,
                nonce: nonce,
                cipherTextAndTag: Uint8List.fromList(ctTag),
                aad: aad,
              )
            : NativeCrypto.aesGcmDecrypt(
                key: _keyBytes,
                nonce: nonce,
                ctTag: ctTag,
                aad: aad,
              );
      } on StateError {
        throw StateError('ciphertext authentication failed (tampered)');
      } catch (_) {
        // 回退 Dart 实现。
      }
    }
    try {
      final plain = await _cipher.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(tag)),
        secretKey: _key,
        aad: aad,
      );
      return Uint8List.fromList(plain);
    } on SecretBoxAuthenticationError {
      throw StateError('ciphertext authentication failed (tampered)');
    }
  }
}
