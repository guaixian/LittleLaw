import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'llcrypto_bindings.dart' as ll;

/// Rust 原生密码学核心(llcrypto)的 Dart 门面。
///
/// 可用性在首次访问时探测一次(ABI 版本必须为 1):构建期 hook 未能
/// 编译原生库的平台上 [available] 为 false,调用方应回退 Dart 实现。
/// 本类方法均为同步 FFI 调用:大块数据请在 worker isolate 内调用
/// (CryptoWorker 已如此),小块/ECDSA 可直接调用。
/// 私钥/口令 buffer 用后清零再释放。
class NativeCrypto {
  NativeCrypto._();

  static bool? _available;

  static bool get available {
    _available ??= _probe();
    return _available!;
  }

  static bool _probe() {
    try {
      return ll.llAbiVersion() == 1;
    } catch (_) {
      return false;
    }
  }

  /// 测试用:强制开关(模拟无原生库平台验证回退路径)。
  static void debugSetAvailable(bool? value) => _available = value;

  static Uint8List sha256(List<int> data) {
    return _withBytes(data, (ptr) {
      final out = calloc<Uint8>(32);
      try {
        _check(ll.llSha256(ptr, data.length, out), 'sha256');
        return Uint8List.fromList(out.asTypedList(32));
      } finally {
        calloc.free(out);
      }
    });
  }

  /// 文件流式哈希(Rust 侧分块读)。IO 失败抛 [StateError]。
  static Uint8List sha256File(String path) {
    final pathPtr = path.toNativeUtf8();
    final out = calloc<Uint8>(32);
    try {
      final rc = ll.llSha256File(pathPtr.cast<Char>(), out);
      if (rc == -3) throw StateError('sha256File: cannot read $path');
      _check(rc, 'sha256File');
      return Uint8List.fromList(out.asTypedList(32));
    } finally {
      calloc.free(pathPtr);
      calloc.free(out);
    }
  }

  /// AES-256-GCM 加密,返回 密文||tag。
  static Uint8List aesGcmEncrypt({
    required List<int> key,
    required List<int> nonce,
    required List<int> plaintext,
    List<int> aad = const [],
  }) {
    return _withSecret(key, (keyPtr) {
      return _withBytes(nonce, (noncePtr) {
        return _withBytes(aad, (aadPtr) {
          return _withBytes(plaintext, (ptPtr) {
            final out = calloc<Uint8>(plaintext.length + 16);
            try {
              _check(
                ll.llAes256GcmEncrypt(
                  keyPtr,
                  noncePtr,
                  aadPtr,
                  aad.length,
                  ptPtr,
                  plaintext.length,
                  out,
                ),
                'aesGcmEncrypt',
              );
              return Uint8List.fromList(
                out.asTypedList(plaintext.length + 16),
              );
            } finally {
              calloc.free(out);
            }
          });
        });
      });
    });
  }

  /// AES-256-GCM 解密(输入 密文||tag)。认证失败抛
  /// StateError('aes-gcm authentication failed'),与 Dart 路径一致。
  static Uint8List aesGcmDecrypt({
    required List<int> key,
    required List<int> nonce,
    required List<int> ctTag,
    List<int> aad = const [],
  }) {
    if (ctTag.length < 16) {
      throw StateError('aes-gcm authentication failed');
    }
    return _withSecret(key, (keyPtr) {
      return _withBytes(nonce, (noncePtr) {
        return _withBytes(aad, (aadPtr) {
          return _withBytes(ctTag, (ctPtr) {
            final outLen = ctTag.length - 16;
            final out = calloc<Uint8>(outLen == 0 ? 1 : outLen);
            try {
              final rc = ll.llAes256GcmDecrypt(
                keyPtr,
                noncePtr,
                aadPtr,
                aad.length,
                ctPtr,
                ctTag.length,
                out,
              );
              if (rc == -2) {
                throw StateError('aes-gcm authentication failed');
              }
              _check(rc, 'aesGcmDecrypt');
              return Uint8List.fromList(out.asTypedList(outLen));
            } finally {
              calloc.free(out);
            }
          });
        });
      });
    });
  }

  static Uint8List pbkdf2({
    required List<int> password,
    required List<int> salt,
    required int iterations,
    int outLen = 32,
  }) {
    return _withSecret(password, (pwPtr) {
      return _withBytes(salt, (saltPtr) {
        final out = calloc<Uint8>(outLen);
        try {
          _check(
            ll.llPbkdf2HmacSha256(
              pwPtr,
              password.length,
              saltPtr,
              salt.length,
              iterations,
              out,
              outLen,
            ),
            'pbkdf2',
          );
          return Uint8List.fromList(out.asTypedList(outLen));
        } finally {
          calloc.free(out);
        }
      });
    });
  }

  /// P-256 ECDH:私钥标量 32B + 对方未压缩公钥 65B → 共享秘密 32B。
  static Uint8List ecdh(List<int> privScalar32, List<int> peerPub65) {
    return _withSecret(privScalar32, (privPtr) {
      return _withBytes(peerPub65, (pubPtr) {
        final out = calloc<Uint8>(32);
        try {
          _check(ll.llP256Ecdh(privPtr, pubPtr, out), 'ecdh');
          return Uint8List.fromList(out.asTypedList(32));
        } finally {
          calloc.free(out);
        }
      });
    });
  }

  /// ECDSA-P256(SHA-256)签名,返回 r||s 64B。
  static Uint8List ecdsaSign(List<int> privScalar32, List<int> message) {
    return _withSecret(privScalar32, (privPtr) {
      return _withBytes(message, (msgPtr) {
        final out = calloc<Uint8>(64);
        try {
          _check(
            ll.llP256Sign(privPtr, msgPtr, message.length, out),
            'ecdsaSign',
          );
          return Uint8List.fromList(out.asTypedList(64));
        } finally {
          calloc.free(out);
        }
      });
    });
  }

  /// 对 32B 摘要直接签名,返回 r||s 64B。
  static Uint8List ecdsaSignDigest(List<int> privScalar32, List<int> digest32) {
    return _withSecret(privScalar32, (privPtr) {
      return _withBytes(digest32, (digestPtr) {
        final out = calloc<Uint8>(64);
        try {
          _check(ll.llP256SignDigest(privPtr, digestPtr, out), 'signDigest');
          return Uint8List.fromList(out.asTypedList(64));
        } finally {
          calloc.free(out);
        }
      });
    });
  }

  /// ECDSA-P256 验签。无效签名/坏公钥返回 false,不抛。
  static bool ecdsaVerify(List<int> pub65, List<int> message, List<int> sig64) {
    if (pub65.length != 65 || sig64.length != 64) return false;
    return _withBytes(pub65, (pubPtr) {
      return _withBytes(message, (msgPtr) {
        return _withBytes(sig64, (sigPtr) {
          return ll.llP256Verify(pubPtr, msgPtr, message.length, sigPtr) == 0;
        });
      });
    });
  }

  static Uint8List randomBytes(int len) {
    final out = calloc<Uint8>(len == 0 ? 1 : len);
    try {
      _check(ll.llRandomBytes(out, len), 'randomBytes');
      return Uint8List.fromList(out.asTypedList(len));
    } finally {
      calloc.free(out);
    }
  }

  static void _check(int rc, String op) {
    if (rc != 0) throw StateError('llcrypto $op failed (rc=$rc)');
  }

  static T _withBytes<T>(List<int> data, T Function(Pointer<Uint8>) body) {
    final ptr = calloc<Uint8>(data.isEmpty ? 1 : data.length);
    try {
      if (data.isNotEmpty) ptr.asTypedList(data.length).setAll(0, data);
      return body(ptr);
    } finally {
      calloc.free(ptr);
    }
  }

  /// 密钥材料:释放前清零。
  static T _withSecret<T>(List<int> data, T Function(Pointer<Uint8>) body) {
    final ptr = calloc<Uint8>(data.isEmpty ? 1 : data.length);
    try {
      if (data.isNotEmpty) ptr.asTypedList(data.length).setAll(0, data);
      return body(ptr);
    } finally {
      if (data.isNotEmpty) ptr.asTypedList(data.length).fillRange(0, data.length, 0);
      calloc.free(ptr);
    }
  }
}

/// 供 llbench/诊断展示的原生可用性描述。
String nativeCryptoStatus() =>
    NativeCrypto.available ? 'llcrypto ABI v1' : 'unavailable (Dart fallback)';

/// UTF-8 字节(口令派生等)。
Uint8List utf8Bytes(String s) => Uint8List.fromList(utf8.encode(s));
