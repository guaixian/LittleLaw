import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' hide Hmac;
import 'package:cryptography/cryptography.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:littlelaw_core/src/crypto/ec_keys.dart' as ec;
import 'package:littlelaw_core/src/crypto/secure_codec.dart';
import 'package:test/test.dart';

/// 原生 llcrypto 与 Dart 实现结果一致性 + 无原生时回退。
/// 原生库由 hook/build.dart 在构建期编译;无 Rust 工具链的环境
/// (如部分 CI)available=false,原生组跳过、回退组照常验证。
void main() {
  group('NativeCrypto', () {
    test('可用性探测不抛', () {
      expect(NativeCrypto.available, isA<bool>());
    });

    test(
      '原生 vs Dart:sha256/aes/pbkdf2/ecdh/ecdsa 一致',
      () async {
        final data = Uint8List.fromList(
          List<int>.generate(100000, (i) => (i * 31) & 0xff),
        );
        expect(
          NativeCrypto.sha256(data),
          sha256.convert(data).bytes,
        );

        final key = Uint8List.fromList(List<int>.generate(32, (i) => i));
        final nonce = Uint8List.fromList(List<int>.generate(12, (i) => i + 1));
        final aad = Uint8List.fromList('ctx'.codeUnits);
        final nativeCt = NativeCrypto.aesGcmEncrypt(
          key: key,
          nonce: nonce,
          aad: aad,
          plaintext: data,
        );
        final box = await AesGcm.with256bits().encrypt(
          data,
          secretKey: SecretKey(key),
          nonce: nonce,
          aad: aad,
        );
        expect(nativeCt, [...box.cipherText, ...box.mac.bytes]);
        expect(
          NativeCrypto.aesGcmDecrypt(
            key: key,
            nonce: nonce,
            aad: aad,
            ctTag: nativeCt,
          ),
          data,
        );
        final tampered = Uint8List.fromList(nativeCt)..[0] ^= 1;
        expect(
          () => NativeCrypto.aesGcmDecrypt(
            key: key,
            nonce: nonce,
            aad: aad,
            ctTag: tampered,
          ),
          throwsStateError,
        );

        final kdf = Pbkdf2(
          macAlgorithm: Hmac.sha256(),
          iterations: 5000,
          bits: 256,
        );
        final dartKey = await kdf.deriveKeyFromPassword(
          password: 'pw-口令',
          nonce: Uint8List(16),
        );
        expect(
          NativeCrypto.pbkdf2(
            password: utf8.encode('pw-口令'),
            salt: Uint8List(16),
            iterations: 5000,
          ),
          await dartKey.extractBytes(),
        );

        // ECDH/ECDSA:临时身份,原生结果与 pointycastle 路径互验。
        final dir = await Directory.systemTemp.createTemp('llnative');
        addTearDown(() => dir.delete(recursive: true));
        final id = await Identity.loadOrCreate(dir.path);
        final der = Identity.derOfCertPem(id.certPem);
        expect(
          NativeCrypto.ecdh(ec.privateScalar32(id.keyPem),
              ec.publicPoint65OfCertDer(der)),
          ec.ecdhSharedSecret(id.keyPem, der),
        );
        final msg = Uint8List.fromList('pair-confirm-v1|test'.codeUnits);
        final nativeSig =
            NativeCrypto.ecdsaSign(ec.privateScalar32(id.keyPem), msg);
        expect(ec.ecdsaVerifyWithCertDer(der, msg, nativeSig), isTrue);
        final dartSig = ec.ecdsaSignMessage(id.keyPem, msg);
        expect(
          NativeCrypto.ecdsaVerify(ec.publicPoint65OfCertDer(der), msg, dartSig),
          isTrue,
        );
        expect(
          NativeCrypto.ecdsaVerify(
            ec.publicPoint65OfCertDer(der),
            Uint8List.fromList('other'.codeUnits),
            nativeSig,
          ),
          isFalse,
        );

        // 文件哈希与随机。
        final f = File('${dir.path}/data.bin');
        await f.writeAsBytes(data);
        expect(
          NativeCrypto.sha256File(f.path),
          sha256.convert(data).bytes,
        );
        expect(NativeCrypto.randomBytes(32), hasLength(32));
        expect(NativeCrypto.randomBytes(32),
            isNot(equals(NativeCrypto.randomBytes(32))));
      },
      skip: NativeCrypto.available ? false : 'llcrypto 原生库不可用',
    );

    test('回退:强制不可用时 CryptoWorker/SecureCodec 仍工作', () async {
      NativeCrypto.debugSetAvailable(false);
      addTearDown(() => NativeCrypto.debugSetAvailable(null));
      final ct = await CryptoWorker.aesGcmEncrypt(
        key: Uint8List(32),
        nonce: Uint8List(12),
        plaintext: Uint8List(1000),
      );
      final pt = await CryptoWorker.aesGcmDecrypt(
        key: Uint8List(32),
        nonce: Uint8List(12),
        cipherTextAndTag: ct,
      );
      expect(pt, Uint8List(1000));
      final codec = SecureCodec('token-abc');
      final packed = await codec.encrypt('hello'.codeUnits, aad: 'a|b'.codeUnits);
      expect(await codec.decrypt(packed, aad: 'a|b'.codeUnits),
          'hello'.codeUnits);
    });

    test('SecureCodec 原生加密可被 Dart 路径解密(格式兼容)', () async {
      final codec = SecureCodec('token-xyz');
      final packed =
          await codec.encrypt(Uint8List(5000), aad: 'x|y'.codeUnits);
      NativeCrypto.debugSetAvailable(false);
      addTearDown(() => NativeCrypto.debugSetAvailable(null));
      final codec2 = SecureCodec('token-xyz');
      expect(await codec2.decrypt(packed, aad: 'x|y'.codeUnits),
          Uint8List(5000));
    });
  });
}

