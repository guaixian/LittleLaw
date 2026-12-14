import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:crypto/crypto.dart' hide Hmac;
import 'package:cryptography/cryptography.dart';

import '../crypto/ec_keys.dart';
import '../native/native_crypto.dart';

/// Worker Isolate 池:把 CPU 密集的密码学/哈希计算移出 UI 主线程。
///
/// 背景:此前全仓无 Isolate,文件 SHA-256、备份 PBKDF2(600k 轮)、
/// file_vault 的 AES-GCM 分块、pointycastle ECDSA/ECDH 全在主线程同步
/// 执行——ECDSA 签/验单次 12~16ms 直接吃掉一帧,大文件哈希与备份
/// 派生则是秒级占用。本池提供:
///  - 有界队列 + 背压:排队超过 [WorkerPool.maxQueue] 直接抛
///    [WorkerQueueFullException],调用方自行决定重试/降级,不无限堆积;
///  - 任务可取消:排队中直接移除;运行中 kill 该 isolate 并重生
///    (纯计算无副作用,kill 安全),结果丢弃;
///  - 错误透传:worker 内异常以 [WorkerTaskException] 回到调用方,
///    保留原始类型名与消息;StateError/ArgumentError 还原原类型;
///  - 池大小按核数钳制:移动端保守(≤2),桌面 2~4,懒启动;
///  - 优雅关闭:[WorkerPool.close] 可等在途任务完成再回收。
///
/// 私钥/口令等敏感参数只随任务消息短暂存在于 worker 内存,
/// 不落日志、不缓存;大字节走 [TransferableTypedData] 零拷贝传递。

class WorkerQueueFullException implements Exception {
  WorkerQueueFullException(this.maxQueue);
  final int maxQueue;
  @override
  String toString() => 'WorkerQueueFullException: queue full ($maxQueue)';
}

class WorkerCancelledException implements Exception {
  @override
  String toString() => 'WorkerCancelledException';
}

class WorkerTaskException implements Exception {
  WorkerTaskException(this.type, this.message);
  final String type;
  final String message;
  @override
  String toString() => 'WorkerTaskException($type): $message';
}

/// 一个已提交的任务句柄:await [future] 取结果,[cancel] 取消。
class WorkerJob<T> {
  WorkerJob._(this._task);
  final _Task _task;
  Future<T> get future => _task.completer.future.then((v) => v as T);
  bool get isCancelled => _task.cancelled;
  void cancel() => _task.pool._cancel(_task);
}

class _Task {
  _Task(this.pool, this.id, this.kind, this.payload);
  final WorkerPool pool;
  final int id;
  final String kind;
  final List<Object?> payload;
  final completer = Completer<Object?>();
  bool cancelled = false;
  _Worker? worker;
}

class _Worker {
  ReceivePort? port;
  ReceivePort? errPort;
  Isolate? isolate;
  SendPort? sendPort;
  _Task? current;
  bool get idle => sendPort != null && current == null;
}

class WorkerPool {
  WorkerPool({int? size, this.maxQueue = 64}) : size = size ?? defaultSize();

  /// 池大小:移动端保守,桌面按核数钳制。
  static int defaultSize() {
    final cores = Platform.numberOfProcessors;
    if (Platform.isAndroid || Platform.isIOS) {
      return cores.clamp(1, 2);
    }
    return (cores - 1).clamp(2, 4);
  }

  final int size;
  final int maxQueue;

  final _workers = <_Worker>[];
  final _queue = ListQueue<_Task>();
  var _nextId = 0;
  var _closed = false;
  var _spawning = 0;

  int get pendingCount => _queue.length;
  int get runningCount => _workers.where((w) => w.current != null).length;
  int get workerCount => _workers.length;

  WorkerJob<T> submit<T>(String kind, List<Object?> payload) {
    if (_closed) throw StateError('WorkerPool closed');
    // 背压:系统内任务总数(排队+运行)上限 = maxQueue + size,
    // 即最多 maxQueue 个任务在 worker 之外等待。
    if (_queue.length + runningCount >= maxQueue + size) {
      throw WorkerQueueFullException(maxQueue);
    }
    final task = _Task(this, _nextId++, kind, payload);
    _queue.add(task);
    _pump();
    return WorkerJob<T>._(task);
  }

  // ---------------------------------------------------------- 类型化 API

  /// 文件流式 SHA-256(worker 内读文件,主线程零拷贝)。
  WorkerJob<String> sha256File(String path) =>
      submit<String>('sha256File', [path]);

  WorkerJob<String> sha256Bytes(Uint8List bytes) =>
      submit<String>('sha256Bytes', [
        TransferableTypedData.fromList([bytes]),
      ]);

  /// AES-256-GCM 加密,返回 cipherText||tag。
  WorkerJob<Uint8List> aesGcmEncrypt({
    required List<int> key,
    required List<int> nonce,
    required Uint8List plaintext,
    List<int> aad = const [],
  }) => submit<Uint8List>('aesGcmEncrypt', [
    Uint8List.fromList(key),
    Uint8List.fromList(nonce),
    Uint8List.fromList(aad),
    TransferableTypedData.fromList([plaintext]),
  ]);

  /// AES-256-GCM 解密([cipherTextAndTag] = 密文||16B tag)。
  /// 认证失败抛 StateError('aes-gcm authentication failed')。
  WorkerJob<Uint8List> aesGcmDecrypt({
    required List<int> key,
    required List<int> nonce,
    required Uint8List cipherTextAndTag,
    List<int> aad = const [],
  }) => submit<Uint8List>('aesGcmDecrypt', [
    Uint8List.fromList(key),
    Uint8List.fromList(nonce),
    Uint8List.fromList(aad),
    TransferableTypedData.fromList([cipherTextAndTag]),
  ]);

  WorkerJob<Uint8List> pbkdf2({
    required String password,
    required List<int> salt,
    required int iterations,
    int bits = 256,
  }) => submit<Uint8List>('pbkdf2', [
    password,
    Uint8List.fromList(salt),
    iterations,
    bits,
  ]);

  /// ECDSA-P256(SHA-256) 签名 r||s。
  WorkerJob<Uint8List> ecdsaSign(String keyPem, List<int> message) =>
      submit<Uint8List>('ecdsaSign', [keyPem, Uint8List.fromList(message)]);

  /// 对 32B 摘要直接签名(不二次哈希),r||s。
  WorkerJob<Uint8List> ecdsaSignDigest(String keyPem, List<int> digest32) =>
      submit<Uint8List>('ecdsaSignDigest', [
        keyPem,
        Uint8List.fromList(digest32),
      ]);

  WorkerJob<bool> ecdsaVerify(
    List<int> certDer,
    List<int> message,
    List<int> sig64,
  ) => submit<bool>('ecdsaVerify', [
    Uint8List.fromList(certDer),
    Uint8List.fromList(message),
    Uint8List.fromList(sig64),
  ]);

  /// ECDH 共享秘密 32B。
  WorkerJob<Uint8List> ecdh(String keyPem, List<int> peerCertDer) =>
      submit<Uint8List>('ecdh', [keyPem, Uint8List.fromList(peerCertDer)]);

  // ---------------------------------------------------------- 池调度

  void _pump() {
    if (_closed) return;
    // 分配空闲 worker。
    for (final w in _workers) {
      if (_queue.isEmpty) break;
      if (w.idle) _dispatch(w, _queue.removeFirst());
    }
    // 按需扩容(懒启动,上限 size)。
    while (_queue.isNotEmpty &&
        _workers.length + _spawning < size &&
        !_workers.any((w) => w.idle)) {
      _spawn();
    }
  }

  void _dispatch(_Worker w, _Task task) {
    w.current = task;
    task.worker = w;
    w.sendPort!.send([task.id, task.kind, task.payload]);
  }

  Future<void> _spawn() async {
    _spawning++;
    final w = _Worker();
    final port = ReceivePort();
    w.port = port;
    _workers.add(w);
    port.listen((msg) {
      if (msg is SendPort) {
        w.sendPort = msg;
        _pump();
        return;
      }
      final list = msg as List;
      final task = w.current;
      w.current = null;
      if (task != null && !task.cancelled && !task.completer.isCompleted) {
        final ok = list[1] as bool;
        if (ok) {
          var result = list[2];
          if (result is TransferableTypedData) {
            result = result.materialize().asUint8List();
          }
          task.completer.complete(result);
        } else {
          task.completer.completeError(
            _restoreError(list[2] as String, list[3] as String),
          );
        }
      }
      _pump();
    });
    final errPort = ReceivePort();
    w.errPort = errPort;
    errPort.listen((msg) {
      // worker 未捕获异常:当前任务报错并重生 worker,不拖死全池。
      final task = w.current;
      w.current = null;
      _workers.remove(w);
      w.isolate?.kill(priority: Isolate.immediate);
      port.close();
      errPort.close();
      if (task != null && !task.completer.isCompleted) {
        task.completer.completeError(
          WorkerTaskException('WorkerCrash', '${(msg as List).first}'),
        );
      }
      _pump();
    });
    try {
      w.isolate = await Isolate.spawn(
        _workerMain,
        port.sendPort,
        errorsAreFatal: false,
      );
      w.isolate!.addErrorListener(errPort.sendPort);
    } catch (e) {
      _workers.remove(w);
      port.close();
      // spawn 失败:排队任务全部报错,避免调用方永久挂起。
      while (_queue.isNotEmpty) {
        final t = _queue.removeFirst();
        if (!t.completer.isCompleted) {
          t.completer.completeError(WorkerTaskException('SpawnError', '$e'));
        }
      }
    } finally {
      _spawning--;
    }
  }

  Object _restoreError(String type, String message) {
    switch (type) {
      case 'StateError':
        return StateError(message);
      case 'ArgumentError':
        return ArgumentError(message);
      case 'FormatException':
        return FormatException(message);
      default:
        return WorkerTaskException(type, message);
    }
  }

  void _cancel(_Task task) {
    if (task.cancelled || task.completer.isCompleted) return;
    task.cancelled = true;
    if (_queue.remove(task)) {
      task.completer.completeError(WorkerCancelledException());
      return;
    }
    final w = task.worker;
    if (w != null && w.current == task) {
      // 运行中:纯计算无副作用,kill 并重生一个干净 worker。
      w.current = null;
      _workers.remove(w);
      w.isolate?.kill(priority: Isolate.immediate);
      w.port?.close();
      w.errPort?.close();
      task.completer.completeError(WorkerCancelledException());
      _pump();
    }
  }

  /// 关闭池:[wait] 为 true 时等在途+排队任务完成再回收;
  /// 否则排队任务以取消报错,在途 worker 直接 kill。
  Future<void> close({bool wait = false}) async {
    if (_closed) return;
    if (wait) {
      while (_queue.isNotEmpty || runningCount > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }
    _closed = true;
    while (_queue.isNotEmpty) {
      final t = _queue.removeFirst();
      if (!t.completer.isCompleted) {
        t.completer.completeError(WorkerCancelledException());
      }
    }
    for (final w in _workers) {
      final t = w.current;
      if (t != null && !t.completer.isCompleted) {
        t.completer.completeError(WorkerCancelledException());
      }
      w.isolate?.kill(priority: Isolate.immediate);
      w.port?.close();
      w.errPort?.close();
    }
    _workers.clear();
  }
}

// ------------------------------------------------------------ worker 侧

void _workerMain(SendPort mainPort) {
  final port = ReceivePort();
  mainPort.send(port.sendPort);
  port.listen((msg) async {
    final list = msg as List;
    final id = list[0] as int;
    final kind = list[1] as String;
    final payload = (list[2] as List).cast<Object?>();
    try {
      final result = await _runTask(kind, payload);
      mainPort.send([id, true, result]);
    } catch (e) {
      mainPort.send([id, false, e.runtimeType.toString(), '$e']);
    }
  });
}

Uint8List _bytes(Object? v) {
  if (v is TransferableTypedData) return v.materialize().asUint8List();
  return v as Uint8List;
}

/// 原生 llcrypto 可用则走原生(在 worker 内同步 FFI,不阻塞主线程),
/// 不可用或原生异常时回退 Dart 实现。认证失败(StateError)不回退,
/// 避免掩盖篡改信号——原生与 Dart 的认证错误语义一致。
T _nativeOr<T>(T Function() native, T Function() dart) {
  if (!NativeCrypto.available) return dart();
  try {
    return native();
  } on StateError catch (e) {
    if (e.message == 'aes-gcm authentication failed') rethrow;
    return dart();
  } catch (_) {
    return dart();
  }
}

Future<Object?> _runTask(String kind, List<Object?> p) async {
  switch (kind) {
    case 'sha256File':
      if (NativeCrypto.available) {
        try {
          return hex.encode(NativeCrypto.sha256File(p[0] as String));
        } catch (_) {
          // 回退 Dart 流式哈希(文件不存在时由 Dart 路径抛原始异常)。
        }
      }
      final acc = AccumulatorSink<Digest>();
      final input = sha256.startChunkedConversion(acc);
      await for (final chunk in File(p[0] as String).openRead()) {
        input.add(chunk);
      }
      input.close();
      acc.close();
      return acc.events.single.toString();
    case 'sha256Bytes':
      return _nativeOr(
        () => hex.encode(NativeCrypto.sha256(_bytes(p[0]))),
        () => sha256.convert(_bytes(p[0])).toString(),
      );
    case 'aesGcmEncrypt':
      if (NativeCrypto.available) {
        try {
          return TransferableTypedData.fromList([
            NativeCrypto.aesGcmEncrypt(
              key: p[0] as Uint8List,
              nonce: p[1] as Uint8List,
              aad: p[2] as Uint8List,
              plaintext: _bytes(p[3]),
            ),
          ]);
        } catch (_) {
          // 回退 Dart 实现。
        }
      }
      final box = await AesGcm.with256bits().encrypt(
        _bytes(p[3]),
        secretKey: SecretKey(p[0] as Uint8List),
        nonce: p[1] as Uint8List,
        aad: p[2] as Uint8List,
      );
      final out = Uint8List(box.cipherText.length + box.mac.bytes.length);
      out.setRange(0, box.cipherText.length, box.cipherText);
      out.setRange(box.cipherText.length, out.length, box.mac.bytes);
      return TransferableTypedData.fromList([out]);
    case 'aesGcmDecrypt':
      if (NativeCrypto.available) {
        try {
          return TransferableTypedData.fromList([
            NativeCrypto.aesGcmDecrypt(
              key: p[0] as Uint8List,
              nonce: p[1] as Uint8List,
              aad: p[2] as Uint8List,
              ctTag: _bytes(p[3]),
            ),
          ]);
        } on StateError catch (e) {
          if (e.message == 'aes-gcm authentication failed') rethrow;
          // 其他原生错误回退 Dart。
        } catch (_) {
          // 回退 Dart 实现。
        }
      }
      final ctTag = _bytes(p[3]);
      if (ctTag.length < 16) {
        throw StateError('aes-gcm authentication failed');
      }
      try {
        final plain = await AesGcm.with256bits().decrypt(
          SecretBox(
            ctTag.sublist(0, ctTag.length - 16),
            nonce: p[1] as Uint8List,
            mac: Mac(ctTag.sublist(ctTag.length - 16)),
          ),
          secretKey: SecretKey(p[0] as Uint8List),
          aad: p[2] as Uint8List,
        );
        return TransferableTypedData.fromList([Uint8List.fromList(plain)]);
      } on SecretBoxAuthenticationError {
        throw StateError('aes-gcm authentication failed');
      }
    case 'pbkdf2':
      if (NativeCrypto.available) {
        try {
          return NativeCrypto.pbkdf2(
            password: utf8Bytes(p[0] as String),
            salt: p[1] as Uint8List,
            iterations: p[2] as int,
            outLen: (p[3] as int) ~/ 8,
          );
        } catch (_) {
          // 回退 Dart 实现。
        }
      }
      final kdf = Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: p[2] as int,
        bits: p[3] as int,
      );
      final key = await kdf.deriveKeyFromPassword(
        password: p[0] as String,
        nonce: p[1] as Uint8List,
      );
      return Uint8List.fromList(await key.extractBytes());
    case 'ecdsaSign':
      return _nativeOr(
        () => NativeCrypto.ecdsaSign(
          privateScalar32(p[0] as String),
          p[1] as Uint8List,
        ),
        () => ecdsaSignMessage(p[0] as String, p[1] as Uint8List),
      );
    case 'ecdsaSignDigest':
      return _nativeOr(
        () => NativeCrypto.ecdsaSignDigest(
          privateScalar32(p[0] as String),
          p[1] as Uint8List,
        ),
        () => ecdsaSignDigest(p[0] as String, p[1] as Uint8List),
      );
    case 'ecdsaVerify':
      return _nativeOr(
        () => NativeCrypto.ecdsaVerify(
          publicPoint65OfCertDer(p[0] as Uint8List),
          p[1] as Uint8List,
          p[2] as Uint8List,
        ),
        () => ecdsaVerifyWithCertDer(
          p[0] as Uint8List,
          p[1] as Uint8List,
          p[2] as Uint8List,
        ),
      );
    case 'ecdh':
      return _nativeOr(
        () => NativeCrypto.ecdh(
          privateScalar32(p[0] as String),
          publicPoint65OfCertDer(p[1] as Uint8List),
        ),
        () => ecdhSharedSecret(p[0] as String, p[1] as Uint8List),
      );
    case 'debugSleep':
      // 测试专用:模拟长任务(取消/背压/并发验证)。
      final ms = p[0] as int;
      final sw = Stopwatch()..start();
      while (sw.elapsedMilliseconds < ms) {
        // 忙等模拟 CPU 任务,不让出事件循环。
      }
      return ms;
    case 'debugThrow':
      throw StateError(p[0] as String);
    default:
      throw ArgumentError('unknown worker task: $kind');
  }
}
