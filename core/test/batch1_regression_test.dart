import 'dart:io';

import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:littlelaw_core/src/generated/littlelaw.pb.dart' as pb;
import 'package:littlelaw_core/src/sync/sync_engine.dart';
import 'package:littlelaw_core/src/transfer/transfer.dart';
import 'package:test/test.dart';

/// 捕获 TransferManager 经信封发出的帧(不经真实链路)。
class _CapturingSync extends SyncEngine {
  _CapturingSync({required super.identity, required super.store});

  final envelopes = <pb.Envelope>[];

  @override
  bool sendEnvelope(String peerId, pb.Envelope env) {
    envelopes.add(env);
    return true;
  }
}

Peer _peer(String id, {bool isSelf = false}) => Peer(
  deviceId: id,
  deviceName: id,
  platform: 'test',
  certFingerprint: 'fp-$id',
  token: 'token-$id',
  isSelfDevice: isSelf,
  pairedAtMs: 1,
);

void main() {
  late Directory dir;
  late Identity identity;
  late Store store;
  late _CapturingSync sync;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('ll_batch1_');
    identity = await Identity.loadOrCreate(dir.path);
    store = Store()..open('${dir.path}/chat.db');
    sync = _CapturingSync(identity: identity, store: store);
  });

  tearDown(() {
    store.dispose();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('P0-4 镜像删除 op 落库 payload 保留 convPeer(重放不丢会话归属)', () async {
    const friendId = 'friend-device';
    const selfId = 'my-other-device';
    store.upsertPeer(_peer(friendId));
    store.upsertPeer(_peer(selfId, isSelf: true));

    await sync.deleteMessages(friendId, ['msg-1', 'msg-2']);

    // 镜像 op:重放时 _replayOps 从 payload 重建 ChatDeleted,
    // payload 必须带 convPeer,否则我的另一台设备会把删除落到
    // 与发送设备的会话(convPeer 为空回退信封发送者),原会话删不掉。
    final mirrorOps = store.opsSince(selfId, 0);
    expect(mirrorOps, hasLength(1));
    final mirrorDel = pb.ChatDeleted.fromBuffer(mirrorOps.single.payload);
    expect(mirrorDel.convPeer, friendId);
    expect(mirrorDel.msgIds, ['msg-1', 'msg-2']);

    // 直发 op:convPeer 留空,接收方回退到信封发送者即正确会话对方。
    final directOps = store.opsSince(friendId, 0);
    expect(directOps, hasLength(1));
    final directDel = pb.ChatDeleted.fromBuffer(directOps.single.payload);
    expect(directDel.convPeer, isEmpty);
    expect(directDel.msgIds, ['msg-1', 'msg-2']);
  });

  group('P0-8 信封供源续传 seek', () {
    late TransferManager transfer;
    late List<int> bytes;
    const fileId = 'file-1';

    setUp(() async {
      // 非周期平凡内容:每字节可定位,错位一格即可检出。
      bytes = List<int>.generate(200000, (i) => (i * 31 + i ~/ 251) & 0xff);
      final src = File('${dir.path}/src.bin');
      await src.writeAsBytes(bytes);
      final convId = Store.convIdFor(identity.deviceId, 'friend-device');
      store.ensureConversation(convId, 'friend-device');
      store.insertMessage(
        Message(
          msgId: 'msg-file',
          convId: convId,
          senderId: identity.deviceId,
          lamport: 1,
          createdAtMs: 1,
          kind: Message.kindFile,
          fileId: fileId,
          fileName: 'src.bin',
          fileSize: bytes.length,
          filePath: src.path,
          fileState: Message.fileStateDone,
        ),
      );
      transfer = TransferManager(
        identity: identity,
        store: store,
        sync: sync,
        inboxDir: '${dir.path}/inbox',
      )..start();
    });

    tearDown(() async {
      await transfer.dispose();
    });

    Future<List<pb.FileData>> fetchFrom(int offset) async {
      sync.envelopes.clear();
      sync.emitLocal(FileFetchRequested('friend-device', fileId, offset, 1));
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (DateTime.now().isBefore(deadline)) {
        final frames = sync.envelopes.map((e) => e.fileData).toList();
        if (frames.isNotEmpty && frames.last.last) return frames;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      throw StateError('未收到 last 帧(offset=$offset)');
    }

    test('offset>0 时帧数据为文件[offset:] 且帧偏移连续', () async {
      const offset = 70000; // 跨过一个 64KiB 信封帧
      final frames = await fetchFrom(offset);
      var expectedOffset = offset;
      final received = <int>[];
      for (final frame in frames) {
        expect(frame.offset.toInt(), expectedOffset);
        received.addAll(frame.data);
        expectedOffset += frame.data.length;
      }
      expect(received, bytes.sublist(offset));
    });

    test('offset==total 与 offset>total 均回空 last 帧收尾', () async {
      for (final offset in [bytes.length, bytes.length + 4096]) {
        final frames = await fetchFrom(offset);
        expect(frames, hasLength(1), reason: 'offset=$offset');
        expect(frames.single.offset.toInt(), offset);
        expect(frames.single.data, isEmpty);
        expect(frames.single.last, isTrue);
      }
    });
  });
}
