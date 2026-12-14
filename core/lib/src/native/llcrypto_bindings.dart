/// llcrypto C ABI 的 dart:ffi 绑定(手写,无代码生成依赖)。
///
/// asset 由 hook/build.dart 在构建期用 cargo 编译 native/llcrypto 后注册;
/// 若构建环境无 Rust 工具链/交叉链接失败,asset 不存在,调用这些函数会抛
/// 异常——上层 NativeCrypto 探测后自动回退 Dart 实现,不要直接调用本文件。
import 'dart:ffi';

const _assetId = 'package:littlelaw_core/src/native/llcrypto_bindings.dart';

@Native<Uint32 Function()>(assetId: _assetId, symbol: 'll_abi_version')
external int llAbiVersion();

@Native<Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>)>(
  assetId: _assetId,
  symbol: 'll_sha256',
)
external int llSha256(Pointer<Uint8> data, int len, Pointer<Uint8> out);

@Native<Int32 Function(Pointer<Char>, Pointer<Uint8>)>(
  assetId: _assetId,
  symbol: 'll_sha256_file',
)
external int llSha256File(Pointer<Char> path, Pointer<Uint8> out);

@Native<
  Int32 Function(
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
  )
>(assetId: _assetId, symbol: 'll_aes256_gcm_encrypt')
external int llAes256GcmEncrypt(
  Pointer<Uint8> key,
  Pointer<Uint8> nonce,
  Pointer<Uint8> aad,
  int aadLen,
  Pointer<Uint8> plaintext,
  int ptLen,
  Pointer<Uint8> out,
);

@Native<
  Int32 Function(
    Pointer<Uint8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
  )
>(assetId: _assetId, symbol: 'll_aes256_gcm_decrypt')
external int llAes256GcmDecrypt(
  Pointer<Uint8> key,
  Pointer<Uint8> nonce,
  Pointer<Uint8> aad,
  int aadLen,
  Pointer<Uint8> ctTag,
  int ctTagLen,
  Pointer<Uint8> out,
);

@Native<
  Int32 Function(
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Uint32,
    Pointer<Uint8>,
    Size,
  )
>(assetId: _assetId, symbol: 'll_pbkdf2_hmac_sha256')
external int llPbkdf2HmacSha256(
  Pointer<Uint8> password,
  int pwLen,
  Pointer<Uint8> salt,
  int saltLen,
  int iterations,
  Pointer<Uint8> out,
  int outLen,
);

@Native<Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>)>(
  assetId: _assetId,
  symbol: 'll_p256_ecdh',
)
external int llP256Ecdh(
  Pointer<Uint8> privScalar,
  Pointer<Uint8> peerPub65,
  Pointer<Uint8> out,
);

@Native<Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Size, Pointer<Uint8>)>(
  assetId: _assetId,
  symbol: 'll_p256_sign',
)
external int llP256Sign(
  Pointer<Uint8> privScalar,
  Pointer<Uint8> msg,
  int msgLen,
  Pointer<Uint8> out,
);

@Native<Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>)>(
  assetId: _assetId,
  symbol: 'll_p256_sign_digest',
)
external int llP256SignDigest(
  Pointer<Uint8> privScalar,
  Pointer<Uint8> digest32,
  Pointer<Uint8> out,
);

@Native<Int32 Function(Pointer<Uint8>, Pointer<Uint8>, Size, Pointer<Uint8>)>(
  assetId: _assetId,
  symbol: 'll_p256_verify',
)
external int llP256Verify(
  Pointer<Uint8> pub65,
  Pointer<Uint8> msg,
  int msgLen,
  Pointer<Uint8> sig64,
);

@Native<Int32 Function(Pointer<Uint8>, Size)>(
  assetId: _assetId,
  symbol: 'll_random_bytes',
)
external int llRandomBytes(Pointer<Uint8> out, int len);
