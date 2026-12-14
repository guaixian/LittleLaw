import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:pointycastle/export.dart';

/// EC P-256 密钥解析与签名原语(纯函数,无状态)。
///
/// 独立成文件的原因:worker isolate 入口与 Identity 都需要这些原语,
/// 若 worker 直接 import identity.dart 会形成循环依赖。
/// 私钥材料只在调用栈内短暂存在,不落日志、不缓存。

/// 从证书 DER 提取 EC 公钥(ECDH/验签用)。失败抛异常。
ECPublicKey ecPublicKeyOfCertDer(List<int> certDer) {
  final b64 = base64Encode(certDer);
  final pem =
      '-----BEGIN CERTIFICATE-----\n$b64\n'
      '-----END CERTIFICATE-----\n';
  final parsed = X509Utils.x509CertificateFromPem(pem);
  final spkiHex = parsed.tbsCertificate?.subjectPublicKeyInfo.bytes;
  if (spkiHex == null || spkiHex.isEmpty) {
    throw const FormatException('cert has no SPKI');
  }
  final spki = Uint8List.fromList([
    for (var i = 0; i + 1 < spkiHex.length; i += 2)
      int.parse(spkiHex.substring(i, i + 2), radix: 16),
  ]);
  return CryptoUtils.ecPublicKeyFromDerBytes(spki);
}

/// 私钥 PEM → ECPrivateKey。
ECPrivateKey ecPrivateKeyOfPem(String keyPem) =>
    CryptoUtils.ecPrivateKeyFromPem(keyPem);

Uint8List fixed32(BigInt v) {
  var hex = v.toRadixString(16);
  if (hex.length.isOdd) hex = '0$hex';
  final raw = Uint8List.fromList(
    List<int>.generate(
      hex.length ~/ 2,
      (i) => int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16),
    ),
  );
  final out = Uint8List(32);
  out.setRange(32 - raw.length, 32, raw);
  return out;
}

BigInt bigFromBytes(List<int> bytes) {
  var v = BigInt.zero;
  for (final b in bytes) {
    v = (v << 8) | BigInt.from(b);
  }
  return v;
}

ECDSASigner _signer(String keyPem, {required bool hashMessage}) {
  final priv = ecPrivateKeyOfPem(keyPem);
  // pointycastle 无默认随机源,必须显式注入。
  final rng = math.Random.secure();
  final seed = Uint8List.fromList(
    List<int>.generate(32, (_) => rng.nextInt(256)),
  );
  return (hashMessage
        ? ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))
        : ECDSASigner())
    ..init(
      true,
      ParametersWithRandom(
        PrivateKeyParameter<ECPrivateKey>(priv),
        FortunaRandom()..seed(KeyParameter(seed)),
      ),
    );
}

Uint8List _sig64(ECSignature sig) {
  final out = Uint8List(64);
  out.setRange(0, 32, fixed32(sig.r));
  out.setRange(32, 64, fixed32(sig.s));
  return out;
}

/// ECDSA-P256(SHA-256) 签名,返回 r||s 各 32 字节。
Uint8List ecdsaSignMessage(String keyPem, List<int> message) {
  final sig =
      _signer(
            keyPem,
            hashMessage: true,
          ).generateSignature(Uint8List.fromList(message))
          as ECSignature;
  return _sig64(sig);
}

/// 对已算好的 32 字节摘要直接签名(不二次哈希),返回 r||s。
/// rendezvous 挑战协议:摘要已做域分隔,服务器按裸摘要验签。
Uint8List ecdsaSignDigest(String keyPem, List<int> digest32) {
  final sig =
      _signer(
            keyPem,
            hashMessage: false,
          ).generateSignature(Uint8List.fromList(digest32))
          as ECSignature;
  return _sig64(sig);
}

/// 用证书公钥验证 ECDSA 签名(r||s 64B)。任何异常都返回 false。
bool ecdsaVerifyWithCertDer(
  List<int> certDer,
  List<int> message,
  List<int> sig64,
) {
  if (sig64.length != 64 || certDer.isEmpty) return false;
  try {
    final pub = ecPublicKeyOfCertDer(certDer);
    final r = bigFromBytes(sig64.sublist(0, 32));
    final s = bigFromBytes(sig64.sublist(32));
    final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))
      ..init(false, PublicKeyParameter<ECPublicKey>(pub));
    return signer.verifySignature(
      Uint8List.fromList(message),
      ECSignature(r, s),
    );
  } catch (_) {
    return false;
  }
}

/// ECDH 共享秘密(32 字节定长)。证书无效抛异常。
Uint8List ecdhSharedSecret(String keyPem, List<int> peerCertDer) {
  final pub = ecPublicKeyOfCertDer(peerCertDer);
  final priv = ecPrivateKeyOfPem(keyPem);
  final agreement = ECDHBasicAgreement()..init(priv);
  final shared = agreement.calculateAgreement(pub);
  // 定长 32B:与历史 bigToFixedBytes(shared, 32) 逐字节一致。
  var hex = shared.toRadixString(16);
  if (hex.length.isOdd) hex = '0$hex';
  final raw = Uint8List.fromList(
    List<int>.generate(
      hex.length ~/ 2,
      (i) => int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16),
    ),
  );
  if (raw.length > 32) return Uint8List.fromList(raw.sublist(raw.length - 32));
  final out = Uint8List(32);
  out.setRange(32 - raw.length, 32, raw);
  return out;
}

/// 私钥标量 32B(原生 llcrypto 入参)。只在调用栈短暂存在。
Uint8List privateScalar32(String keyPem) {
  final d = ecPrivateKeyOfPem(keyPem).d;
  if (d == null) throw const FormatException('private key has no scalar');
  return fixed32(d);
}

/// 证书公钥未压缩点 65B(0x04||X||Y,原生 llcrypto 入参)。
Uint8List publicPoint65OfCertDer(List<int> certDer) {
  final q = ecPublicKeyOfCertDer(certDer).Q;
  if (q == null) throw const FormatException('cert public key has no point');
  return q.getEncoded(false);
}
