import 'dart:io';

import 'package:fixnum/fixnum.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:littlelaw_core/src/generated/littlelaw.pb.dart' as pb;
import 'package:littlelaw_core/src/sync/sync_engine.dart';
import 'package:littlelaw_core/src/transfer/transfer.dart';
import 'package:test/test.dart';

/// 捕获 TransferManager 经信封发出的帧(带目标 peer,不经真实链路)。
class _CapturingSync extends SyncEngine {
  _CapturingSync({required super.identity, required super.store});

  final sent = <(String, pb.Envelope)>[];

  @override
  bool sendEnvelope(String peerId, pb.Envelope env) {
    sent.add((peerId, env));
    return true;
  }

  List<pb.FileData> framesFor(String peerId) => [
    for (final (p, e) in sent)
      if (p == peerId && e.whichPayload() == pb.Envelope_Payload.fileData)
        e.fileData,
  ];
}

Peer _peer(String id) => Peer(
  deviceId: id,
  deviceName: id,
  platform: 'test',
  certFingerprint: 'fp-$id',
  token: 'token-$id',
  pairedAtMs: 1,
);

Future<void> _waitFor(bool Function() cond, String what) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!cond()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('超时等待: $what');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late Directory dir;
  late Identity identity;
  late Store store;
  late _CapturingSync sync;
  late TransferManager transfer;
  late String inbox;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('ll_batch2_');
    identity = await Identity.loadOrCreate(dir.path);
    store = Store()..open('${dir.path}/chat.db');
    sync = _CapturingSync(identity: identity, store: store);
    inbox = '${dir.path}/inbox';
    transfer = TransferManager(
      identity: identity,
      store: store,
      sync: sync,
      inboxDir: inbox,
    )..start();
  });

  tearDown(() async {
    await transfer.dispose();
    store.dispose();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// 插入一条来自 [sender](无 gRPC 地址 → 信封拉取)的文件消息。
  Message incoming({
    required String fileId,
    required int? fileSize,
    String sender = 'peer-a',
  }) {
    store.upsertPeer(_peer(sender));
    final convId = Store.convIdFor(identity.deviceId, sender);
    store.ensureConversation(convId, sender);
    final msg = Message(
      msgId: 'msg-$fileId',
      convId: convId,
      senderId: sender,
      lamport: 1,
      createdAtMs: 1,
      kind: Message.kindFile,
      fileId: fileId,
      fileName: 'f.bin',
      fileSize: fileSize,
      fileState: Message.fileStatePending,
    );
    store.insertMessage(msg);
    return msg;
  }

  /// 启动信封拉取,返回 (完成 future, 本次 attempt)。
  Future<(Future<void>, int)> startReceive(String peerId, Message msg) async {
    final fut = transfer.receiveFile(peerId, msg);
    await _waitFor(
      () => sync.sent.any(
        (s) => s.$2.whichPayload() == pb.Envelope_Payload.fileFetch,
      ),
      'fileFetch 请求',
    );
    final fetch = sync.sent
        .firstWhere(
          (s) => s.$2.whichPayload() == pb.Envelope_Payload.fileFetch,
        )
        .$2
        .fileFetch;
    return (fut, fetch.attempt);
  }

  void emitFrame(
    String peerId,
    String fileId,
    int offset,
    List<int> data,
    int attempt, {
    bool last = false,
  }) {
    sync.emitLocal(
      FileDataReceived(
        peerId,
        pb.FileData(
          fileId: fileId,
          offset: Int64(offset),
          data: data,
          last: last,
          attempt: attempt,
        ),
      ),
    );
  }

  group('P0-7 接收大小上限(信封路)', () {
    test('累计字节超过声明大小:中止、超限帧不落盘、标记 failed', () async {
      final msg = incoming(fileId: 'file-over', fileSize: 1000);
      final (fut, attempt) = await startReceive('peer-a', msg);
      emitFrame('peer-a', 'file-over', 0, List.filled(600, 1), attempt);
      emitFrame(
        'peer-a',
        'file-over',
        600,
        List.filled(600, 2),
        attempt,
        last: true,
      );
      await fut;
      expect(
        store.getMessage(msg.msgId)?.fileState,
        Message.fileStateFailed,
      );
      // .part 只含第一帧,超限帧未写入(不无限写盘)。
      expect(File('$inbox/file-over.part').lengthSync(), 600);
    });

    test('单帧超过上限:中止且不落盘', () async {
      final msg = incoming(fileId: 'file-bigframe', fileSize: 10 * 1024 * 1024);
      final (fut, attempt) = await startReceive('peer-a', msg);
      emitFrame(
        'peer-a',
        'file-bigframe',
        0,
        List.filled(200 * 1024, 1),
        attempt,
      );
      await fut;
      expect(
        store.getMessage(msg.msgId)?.fileState,
        Message.fileStateFailed,
      );
      final part = File('$inbox/file-bigframe.part');
      expect(part.existsSync() ? part.lengthSync() : 0, 0);
    });

    test('截断(last 提前、无 SHA)不算成功,保留 .part', () async {
      final msg = incoming(fileId: 'file-trunc', fileSize: 1000);
      final (fut, attempt) = await startReceive('peer-a', msg);
      emitFrame(
        'peer-a',
        'file-trunc',
        0,
        List.filled(600, 1),
        attempt,
        last: true,
      );
      await fut;
      expect(
        store.getMessage(msg.msgId)?.fileState,
        Message.fileStateFailed,
      );
      expect(File('$inbox/file-trunc.part').lengthSync(), 600);
    });

    test('已有 .part 超过声明大小:清除并失败(重试可干净重拉)', () async {
      final msg = incoming(fileId: 'file-stale', fileSize: 100);
      Directory(inbox).createSync(recursive: true);
      File('$inbox/file-stale.part').writeAsBytesSync(List.filled(500, 9));
      await transfer.receiveFile('peer-a', msg);
      expect(
        store.getMessage(msg.msgId)?.fileState,
        Message.fileStateFailed,
      );
      expect(File('$inbox/file-stale.part').existsSync(), isFalse);
    });
  });

  test('FileData 来源校验:非当前拉取 peer 的帧被丢弃', () async {
    final good = List<int>.generate(100, (i) => i);
    final msg = incoming(fileId: 'file-src', fileSize: good.length);
    final (fut, attempt) = await startReceive('peer-a', msg);
    // 冒充帧:偏移/attempt 都对,但来源不是正在拉取的 peer-a。
    emitFrame(
      'peer-evil',
      'file-src',
      0,
      List.filled(100, 0xee),
      attempt,
      last: true,
    );
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(
      store.getMessage(msg.msgId)?.fileState,
      Message.fileStateTransferring,
    );
    emitFrame('peer-a', 'file-src', 0, good, attempt, last: true);
    await fut;
    final done = store.getMessage(msg.msgId);
    expect(done?.fileState, Message.fileStateDone);
    expect(File(done!.filePath!).readAsBytesSync(), good);
  });

  group('P0-9 信封供源按 (peerId, fileId) 隔离', () {
    // 5MiB > 1MiB ACK 窗口:供源循环会停在背压等待,便于观察隔离。
    // 窗口 1MiB、帧 48KiB:发满 22 帧(1056KiB)后停在背压等待。
    const total = 5 * 1024 * 1024;
    const windowFrames = 22;

    Future<List<int>> seedSource(String fileId) async {
      final bytes = List<int>.generate(
        total,
        (i) => (i * 31 + i ~/ 251) & 0xff,
      );
      final src = File('${dir.path}/src-$fileId.bin');
      await src.writeAsBytes(bytes);
      final convId = Store.convIdFor(identity.deviceId, 'peer-a');
      store.ensureConversation(convId, 'peer-a');
      store.insertMessage(
        Message(
          msgId: 'msg-$fileId',
          convId: convId,
          senderId: identity.deviceId,
          lamport: 1,
          createdAtMs: 1,
          kind: Message.kindFile,
          fileId: fileId,
          fileName: 'src.bin',
          fileSize: total,
          filePath: src.path,
          fileState: Message.fileStateDone,
        ),
      );
      return bytes;
    }

    List<int> reassemble(List<pb.FileData> frames) {
      final out = <int>[];
      var expectedOffset = 0;
      for (final f in frames) {
        expect(f.offset.toInt(), expectedOffset);
        out.addAll(f.data);
        expectedOffset += f.data.length;
      }
      return out;
    }

    test('双 peer 同 fileId 并发拉取:互不杀死、ACK 不串话', () async {
      final bytes = await seedSource('file-shared');
      sync.emitLocal(FileFetchRequested('peer-a', 'file-shared', 0, 1));
      sync.emitLocal(FileFetchRequested('peer-b', 'file-shared', 0, 1));
      // 两边都应发满窗口后停在背压等待(旧版后到请求会杀死先到循环)。
      await _waitFor(
        () =>
            sync.framesFor('peer-a').length >= windowFrames &&
            sync.framesFor('peer-b').length >= windowFrames,
        '双 peer 发满窗口',
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(sync.framesFor('peer-a'), hasLength(windowFrames));
      expect(sync.framesFor('peer-b'), hasLength(windowFrames));

      // 只 ACK peer-a:a 应完成,b 仍停在窗口(ACK 不串话)。
      sync.emitLocal(FileDataAcked('peer-a', 'file-shared', total));
      await _waitFor(
        () => sync.framesFor('peer-a').last.last,
        'peer-a 收到 last 帧',
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(sync.framesFor('peer-b'), hasLength(windowFrames));
      expect(sync.framesFor('peer-b').last.last, isFalse);
      expect(reassemble(sync.framesFor('peer-a')), bytes);

      // 再 ACK peer-b:b 独立完成,内容完整。
      sync.emitLocal(FileDataAcked('peer-b', 'file-shared', total));
      await _waitFor(
        () => sync.framesFor('peer-b').last.last,
        'peer-b 收到 last 帧',
      );
      expect(reassemble(sync.framesFor('peer-b')), bytes);
    });

    test('一 peer 取消拉取不杀另一 peer 的供源', () async {
      final bytes = await seedSource('file-cancel');
      sync.emitLocal(FileFetchRequested('peer-a', 'file-cancel', 0, 1));
      sync.emitLocal(FileFetchRequested('peer-b', 'file-cancel', 0, 1));
      await _waitFor(
        () =>
            sync.framesFor('peer-a').length >= windowFrames &&
            sync.framesFor('peer-b').length >= windowFrames,
        '双 peer 发满窗口',
      );
      sync.emitLocal(FileCancelled('peer-a', 'file-cancel'));
      sync.emitLocal(FileDataAcked('peer-b', 'file-cancel', total));
      await _waitFor(
        () => sync.framesFor('peer-b').last.last,
        'peer-b 收到 last 帧',
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(reassemble(sync.framesFor('peer-b')), bytes);
      // peer-a 供源已停:无 last 帧,帧数不再增长。
      expect(sync.framesFor('peer-a').last.last, isFalse);
      expect(sync.framesFor('peer-a'), hasLength(windowFrames));
    });
  });
}
