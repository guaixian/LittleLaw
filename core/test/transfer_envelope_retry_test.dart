import 'dart:io';

import 'package:fixnum/fixnum.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:littlelaw_core/src/generated/littlelaw.pb.dart' as pb;
import 'package:littlelaw_core/src/sync/sync_engine.dart';
import 'package:littlelaw_core/src/transfer/transfer.dart';
import 'package:test/test.dart';

/// 可控制投递成败的信封捕获:前 [dropFetches] 次拉取请求模拟
/// 无活链路未投递(sendEnvelope 返回 false),之后正常投递。
class _FlakySync extends SyncEngine {
  _FlakySync({required super.identity, required super.store});

  final sent = <(String, pb.Envelope)>[];
  int dropFetches = 0;

  @override
  bool sendEnvelope(String peerId, pb.Envelope env) {
    if (env.whichPayload() == pb.Envelope_Payload.fileFetch &&
        dropFetches > 0) {
      dropFetches--;
      return false;
    }
    sent.add((peerId, env));
    return true;
  }

  List<pb.FileFetchRequest> get fetches => [
    for (final (_, e) in sent)
      if (e.whichPayload() == pb.Envelope_Payload.fileFetch) e.fileFetch,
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
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late Directory dir;
  late Identity identity;
  late Store store;
  late _FlakySync sync;
  late TransferManager transfer;
  late String inbox;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('ll_env_retry_');
    identity = await Identity.loadOrCreate(dir.path);
    store = Store()..open('${dir.path}/chat.db');
    sync = _FlakySync(identity: identity, store: store);
    inbox = '${dir.path}/inbox';
    transfer = TransferManager(
      identity: identity,
      store: store,
      sync: sync,
      inboxDir: inbox,
      envelopeStallTimeout: const Duration(milliseconds: 120),
      envelopeMaxRetries: 2,
      envelopeRetryDelay: const Duration(milliseconds: 10),
    )..start();
  });

  tearDown(() async {
    await transfer.dispose();
    store.dispose();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Message incoming(String fileId, int fileSize) {
    store.upsertPeer(_peer('peer-a'));
    final convId = Store.convIdFor(identity.deviceId, 'peer-a');
    store.ensureConversation(convId, 'peer-a');
    final msg = Message(
      msgId: 'msg-$fileId',
      convId: convId,
      senderId: 'peer-a',
      lamport: 1,
      createdAtMs: 1,
      kind: Message.kindVideo,
      fileId: fileId,
      fileName: 'v.mp4',
      fileSize: fileSize,
      fileState: Message.fileStatePending,
    );
    store.insertMessage(msg);
    return msg;
  }

  void emitFrame(
    String fileId,
    int offset,
    List<int> data,
    int attempt, {
    bool last = false,
  }) {
    sync.emitLocal(
      FileDataReceived(
        'peer-a',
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

  test('信封整帧小于 WebRTC DataChannel 64KiB 上限', () {
    final env = pb.Envelope(
      id: '123e4567-e89b-12d3-a456-426614174000',
      fileData: pb.FileData(
        fileId: '123e4567-e89b-12d3-a456-426614174001',
        offset: Int64(123456789),
        data: List.filled(TransferManager.envelopeChunkSize, 7),
        last: true,
        attempt: 9,
      ),
    );
    expect(env.writeToBuffer().length, lessThan(64 * 1024));
  });

  test('拉取请求未投递(无活链路):自动重试后成功,不再直接失败', () async {
    sync.dropFetches = 1;
    final bytes = List<int>.generate(200, (i) => i & 0xff);
    final msg = incoming('file-drop', bytes.length);
    final fut = transfer.receiveFile('peer-a', msg);
    await _waitFor(() => sync.fetches.isNotEmpty, '重试后的拉取请求');
    emitFrame('file-drop', 0, bytes, sync.fetches.single.attempt, last: true);
    await fut;
    final done = store.getMessage(msg.msgId);
    expect(done?.fileState, Message.fileStateDone);
    expect(File(done!.filePath!).readAsBytesSync(), bytes);
  });

  test('中继停滞无数据:断点重发拉取请求后成功', () async {
    final bytes = List<int>.generate(300, (i) => (i * 3) & 0xff);
    final msg = incoming('file-stall', bytes.length);
    final fut = transfer.receiveFile('peer-a', msg);
    await _waitFor(() => sync.fetches.length == 1, '首次拉取请求');
    // 先给一半数据,再停滞:重试应从已收偏移续传。
    emitFrame(
      'file-stall',
      0,
      bytes.sublist(0, 100),
      sync.fetches.single.attempt,
    );
    await _waitFor(() => sync.fetches.length == 2, '停滞后的重试拉取');
    expect(sync.fetches[1].offset.toInt(), 100);
    emitFrame(
      'file-stall',
      100,
      bytes.sublist(100),
      sync.fetches[1].attempt,
      last: true,
    );
    await fut;
    final done = store.getMessage(msg.msgId);
    expect(done?.fileState, Message.fileStateDone);
    expect(File(done!.filePath!).readAsBytesSync(), bytes);
  });

  test('重试耗尽:失败带明确原因与已收字节,断点保留', () async {
    final msg = incoming('file-dead', 1000);
    final progress = <TransferProgress>[];
    final sub = transfer.progress.listen(progress.add);
    final fut = transfer.receiveFile('peer-a', msg);
    await _waitFor(() => sync.fetches.length == 1, '首次拉取请求');
    emitFrame('file-dead', 0, List.filled(100, 1), sync.fetches.single.attempt);
    await fut; // 之后再无数据:停滞重试 2 次后失败
    await _waitFor(
      () => progress.any((p) => p.state == TransferProgress.stateFailed),
      '失败进度事件',
    );
    await sub.cancel();
    expect(sync.fetches.length, 3); // 首发 + 2 次重试
    expect(store.getMessage(msg.msgId)?.fileState, Message.fileStateFailed);
    final failed = progress.lastWhere(
      (p) => p.state == TransferProgress.stateFailed,
    );
    expect(failed.error, contains('中继传输失败'));
    expect(failed.error, contains('已自动重试 2 次'));
    expect(failed.doneBytes, 100);
    expect(File('$inbox/file-dead.part').lengthSync(), 100);
  });
}
