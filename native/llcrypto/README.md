# llcrypto — LittleLaw 原生密码学核心

Rust 实现的粗粒度 C ABI 动态库,供 Dart 经 `dart:ffi` 调用。
算法全部来自 RustCrypto 系审计过的 crate(sha2 / aes-gcm / pbkdf2 /
hmac / p256 / getrandom),本 crate 只做参数校验与 FFI 边界,
不自研密码算法。

## ABI(v1)

整块 buffer 进出,错误码:0 成功,1 验签无效,负数错误
(-1 参数,-2 GCM 认证失败,-3 IO,-4 密钥/点无效)。

- `ll_abi_version()`
- `ll_sha256(data, len, out32)` / `ll_sha256_file(path, out32)`(流式)
- `ll_aes256_gcm_encrypt/decrypt(key32, nonce12, aad, ..., out)`(密文||tag)
- `ll_pbkdf2_hmac_sha256(pw, salt, iterations, out)`
- `ll_p256_ecdh(priv_scalar32, peer_pub65, out32)`
- `ll_p256_sign / ll_p256_sign_digest / ll_p256_verify`(r||s 64B)
- `ll_random_bytes(out, len)`

## 构建集成

`core/hook/build.dart`(Dart native assets)在构建期用 cargo 编译本
crate 并注册为 code asset;无 Rust 工具链/交叉链接失败时不注册,
Dart 侧自动回退纯 Dart/Isolate 实现。预编译二进制不入库。

本地开发:安装 stable Rust(rustup),`cargo test --release` 跑向量测试。
