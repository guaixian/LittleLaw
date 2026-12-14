import 'dart:async';
import 'dart:io';

import 'package:fixnum/fixnum.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:littlelaw_core/src/generated/littlelaw.pb.dart' as pb;
import 'package:littlelaw_core/src/sync/sync_engine.dart';
import 'package:test/test.dart';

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
  late SyncEngine sync;

  const friendId = 'friend-device';
  const selfId = 'my-other-device';
  const victimId = 'victim-device';
  const otherId = 'other-device'; // 已配对但非群成员的第三方
  const groupId = 'group-1';

  /// peerId → 入向控制器(模拟该对端的链路)。
  final incoming = <String, StreamController<pb.Envelope>>{};

  /// peerId → 我方经该链路发出的信封。
  final outgoing = <String, List<pb.Envelope>>{};

  Future<void> pump() => Future<void>.delayed(const Duration(milliseconds: 30));

  Future<void> attach(String peerId) async {
    final ctl = StreamController<pb.Envelope>();
    incoming[peerId] = ctl;
    outgoing[peerId] = [];
    final sink = sync.attachExternalTransport(peerId, ctl.stream);
    sink.stream.listen(outgoing[peerId]!.add);
    await pump();
    outgoing[peerId]!.clear(); // 丢弃建链 Hello
  }

  Future<void> send(String peerId, pb.Envelope env) async {
    incoming[peerId]!.add(env);
    await pump();
  }

  pb.Envelope chatEnv({
    required String msgId,
    required int opSeq,
    String sender = '',
    String convPeer = '',
    String gid = '',
    String text = 'hi',
  }) => pb.Envelope(
    id: 'env-$msgId',
    chat: pb.ChatMessage(
      msgId: msgId,
      opSeq: Int64(opSeq),
      lamport: Int64(1),
      createdAtMs: Int64(1),
      text: text,
      sender: sender,
      convPeer: convPeer,
      groupId: gid,
    ),
  );

  Message seedMsg(String msgId, String convId, String senderId) {
    final m = Message(
      msgId: msgId,
      convId: convId,
      senderId: senderId,
      lamport: 1,
      createdAtMs: 1,
      kind: Message.kindText,
      text: 'seed',
    );
    store.insertMessage(m);
    return m;
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('ll_batch2_');
    identity = await Identity.loadOrCreate(dir.path);
    store = Store()..open('${dir.path}/chat.db');
    store.selfDeviceId = identity.deviceId;
    sync = SyncEngine(identity: identity, store: store);
    store.upsertPeer(_peer(friendId));
    store.upsertPeer(_peer(selfId, isSelf: true));
    store.upsertPeer(_peer(victimId));
    store.upsertPeer(_peer(otherId));
  });

  tearDown(() async {
    await sync.dispose();
    for (final c in incoming.values) {
      await c.close();
    }
    incoming.clear();
    outgoing.clear();
    store.dispose();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('P0-5 序号纪元', () {
    test('Hello 带本机 epoch:正数、<2^62、持久稳定', () async {
      final hello = sync.buildHello(friendId).hello;
      expect(hello.epoch.toInt(), greaterThan(0));
      expect(hello.epoch.toInt(), lessThan(1 << 62));
      expect(sync.buildHello(friendId).hello.epoch, hello.epoch);
      // 重开同一库 epoch 不变(meta 持久化)。
      final reopened = Store()..open('${dir.path}/chat.db');
      expect(reopened.localEpoch, hello.epoch.toInt());
      reopened.dispose();
      // proto 往返不丢 epoch。
      final round = pb.Hello.fromBuffer(hello.writeToBuffer());
      expect(round.epoch, hello.epoch);
    });

    test('首次见 epoch 只记录不重置;epoch 变化清零双向游标并从 0 重放', () async {
      await attach(friendId);
      // 我方已有一条发给 friend 的 op(seq=1)待确认。
      await sync.sendText(friendId, 'before');
      store.setMyAppliedSeq(friendId, 5);
      store.setPeerAppliedSeq(friendId, 5);
      outgoing[friendId]!.clear();

      // 首次见 epoch=111:只记录,游标不动。
      await send(
        friendId,
        pb.Envelope(
          id: 'h1',
          hello: pb.Hello(appliedPeerSeq: Int64(0), epoch: Int64(111)),
        ),
      );
      expect(store.getPeer(friendId)!.peerEpoch, 111);
      expect(store.getPeer(friendId)!.myAppliedSeq, 5);

      // epoch 变为 222(对端重装):其 appliedPeerSeq=99 不可信,
      // 双向游标清零、我方 op 从 0 重放、回发 Hello 请对端重放。
      store.setMyAppliedSeq(friendId, 5);
      store.setPeerAppliedSeq(friendId, 5);
      outgoing[friendId]!.clear();
      await send(
        friendId,
        pb.Envelope(
          id: 'h2',
          hello: pb.Hello(appliedPeerSeq: Int64(99), epoch: Int64(222)),
        ),
      );
      final p = store.getPeer(friendId)!;
      expect(p.peerEpoch, 222);
      expect(p.myAppliedSeq, 0);
      expect(p.peerAppliedSeq, 0);
      final replayed = outgoing[friendId]!
          .where((e) => e.whichPayload() == pb.Envelope_Payload.chat)
          .toList();
      expect(replayed, hasLength(1));
      expect(replayed.single.chat.opSeq.toInt(), 1);
      final hellos = outgoing[friendId]!
          .where((e) => e.whichPayload() == pb.Envelope_Payload.hello)
          .toList();
      expect(hellos, hasLength(1));
      expect(hellos.single.hello.appliedPeerSeq.toInt(), 0);
      expect(hellos.single.hello.epoch.toInt(), store.localEpoch);

      // 重置后对端新序号空间的 op seq=1 能正常推进游标并 ACK。
      await send(friendId, chatEnv(msgId: 'new-era-1', opSeq: 1));
      expect(store.getMessage('new-era-1'), isNotNull);
      expect(store.getPeer(friendId)!.myAppliedSeq, 1);
    });

    test('旧端 epoch=0 不重置游标', () async {
      await attach(friendId);
      store.setMyAppliedSeq(friendId, 5);
      store.setPeerEpoch(friendId, 111);
      await send(
        friendId,
        pb.Envelope(
          id: 'h0',
          hello: pb.Hello(appliedPeerSeq: Int64(0)),
        ),
      );
      final p = store.getPeer(friendId)!;
      expect(p.myAppliedSeq, 5);
      expect(p.peerEpoch, 111);
    });

    test('超大/负数游标不采信:不压缩、不标送达;合法游标正常生效', () async {
      await attach(friendId);
      final msg = await sync.sendText(friendId, 'pending');
      expect(store.getMessage(msg.msgId)!.sendState, Message.sendSending);
      expect(store.opsSince(friendId, 0), hasLength(1));

      // 超大游标 Hello:op 不得被压缩,消息不得标送达,记录不被污染。
      await send(
        friendId,
        pb.Envelope(
          id: 'huge',
          hello: pb.Hello(appliedPeerSeq: Int64(999999)),
        ),
      );
      expect(store.opsSince(friendId, 0), hasLength(1));
      expect(store.getMessage(msg.msgId)!.sendState, Message.sendSending);
      expect(store.getPeer(friendId)!.peerAppliedSeq, 0);

      // 负数 SyncAck:同样不采信。
      await send(
        friendId,
        pb.Envelope(
          id: 'neg',
          syncAck: pb.SyncAck(appliedPeerSeq: Int64(-5)),
        ),
      );
      expect(store.opsSince(friendId, 0), hasLength(1));
      expect(store.getPeer(friendId)!.peerAppliedSeq, 0);

      // 合法游标:压缩 + 标送达。
      await send(
        friendId,
        pb.Envelope(
          id: 'ok',
          syncAck: pb.SyncAck(appliedPeerSeq: Int64(1)),
        ),
      );
      expect(store.opsSince(friendId, 0), isEmpty);
      expect(store.getMessage(msg.msgId)!.sendState, Message.sendOk);
      expect(store.getPeer(friendId)!.peerAppliedSeq, 1);
    });
  });

  group('P0-6 入向授权', () {
    test('伪造 sender / convPeer 被拒且游标推进;合法直发与镜像通过', () async {
      await attach(friendId);
      await attach(selfId);

      // friend 冒充 victim 发消息。
      await send(
        friendId,
        chatEnv(msgId: 'forged-sender', opSeq: 1, sender: victimId),
      );
      expect(store.getMessage('forged-sender'), isNull);
      expect(store.getPeer(friendId)!.myAppliedSeq, 1);

      // friend 往 victim 的会话注入镜像消息。
      await send(
        friendId,
        chatEnv(msgId: 'forged-conv', opSeq: 2, convPeer: victimId),
      );
      expect(store.getMessage('forged-conv'), isNull);
      expect(store.getPeer(friendId)!.myAppliedSeq, 2);

      // 合法直发。
      await send(friendId, chatEnv(msgId: 'direct-1', opSeq: 3));
      expect(store.getMessage('direct-1')!.senderId, friendId);

      // 合法镜像:自设备转发 friend 的消息,落 friend 会话。
      await send(
        selfId,
        chatEnv(
          msgId: 'mirror-1',
          opSeq: 1,
          sender: friendId,
          convPeer: friendId,
        ),
      );
      final mirrored = store.getMessage('mirror-1')!;
      expect(mirrored.senderId, friendId);
      expect(mirrored.convId, Store.convIdFor(identity.deviceId, friendId));
    });

    test('群消息:非成员冒充成员被拒;成员直发与自设备镜像通过', () async {
      store.insertGroup(
        Group(
          id: groupId,
          name: 'g',
          createdAtMs: 1,
          memberIds: [identity.deviceId, friendId],
        ),
      );
      await attach(otherId);
      await attach(friendId);
      await attach(selfId);

      // other 非群成员,冒充 friend 发群消息。
      await send(
        otherId,
        chatEnv(msgId: 'g-forged', opSeq: 1, sender: friendId, gid: groupId),
      );
      expect(store.getMessage('g-forged'), isNull);
      expect(store.getPeer(otherId)!.myAppliedSeq, 1);

      // 成员 friend 直发群消息(sender=本人)。
      await send(
        friendId,
        chatEnv(msgId: 'g-direct', opSeq: 1, sender: friendId, gid: groupId),
      );
      expect(store.getMessage('g-direct')!.convId, Group.convIdOf(groupId));

      // 自设备镜像 friend 的群消息。
      await send(
        selfId,
        chatEnv(msgId: 'g-mirror', opSeq: 1, sender: friendId, gid: groupId),
      );
      expect(store.getMessage('g-mirror'), isNotNull);
    });

    test('群定义:非成员解散/篡改被拒;成员解散与合法建群通过', () async {
      store.insertGroup(
        Group(
          id: groupId,
          name: 'orig',
          createdAtMs: 1,
          memberIds: [identity.deviceId, friendId],
        ),
      );
      await attach(otherId);
      await attach(friendId);

      // other 解散不属于它的群。
      await send(
        otherId,
        pb.Envelope(
          id: 'gs1',
          groupSync: pb.GroupSync(
            groupId: groupId,
            name: 'orig',
            memberIds: [identity.deviceId, friendId],
            dissolved: true,
            opSeq: Int64(1),
          ),
        ),
      );
      expect(store.getGroup(groupId), isNotNull);
      expect(store.getPeer(otherId)!.myAppliedSeq, 1);

      // other 篡改成员表把自己塞进来。
      await send(
        otherId,
        pb.Envelope(
          id: 'gs2',
          groupSync: pb.GroupSync(
            groupId: groupId,
            name: 'hacked',
            memberIds: [identity.deviceId, otherId],
            opSeq: Int64(2),
          ),
        ),
      );
      expect(store.getGroup(groupId)!.name, 'orig');
      expect(store.getGroup(groupId)!.memberIds, contains(friendId));

      // other 建新群但自己不在成员内(冒充 friend 建群)。
      await send(
        otherId,
        pb.Envelope(
          id: 'gs3',
          groupSync: pb.GroupSync(
            groupId: 'group-2',
            name: 'fake',
            memberIds: [identity.deviceId, friendId],
            opSeq: Int64(3),
          ),
        ),
      );
      expect(store.getGroup('group-2'), isNull);

      // friend 合法建新群(自己在成员内)。
      await send(
        friendId,
        pb.Envelope(
          id: 'gs4',
          groupSync: pb.GroupSync(
            groupId: 'group-3',
            name: 'real',
            memberIds: [identity.deviceId, friendId],
            opSeq: Int64(1),
          ),
        ),
      );
      expect(store.getGroup('group-3'), isNotNull);

      // 成员 friend 解散原群。
      await send(
        friendId,
        pb.Envelope(
          id: 'gs5',
          groupSync: pb.GroupSync(
            groupId: groupId,
            name: 'orig',
            memberIds: [identity.deviceId, friendId],
            dissolved: true,
            opSeq: Int64(2),
          ),
        ),
      );
      expect(store.getGroup(groupId), isNull);
    });

    test('删除:伪造 convPeer 清空与非成员群删被拒;合法删除通过', () async {
      final victimConv = Store.convIdFor(identity.deviceId, victimId);
      seedMsg('victim-msg', victimConv, victimId);
      store.insertGroup(
        Group(
          id: groupId,
          name: 'g',
          createdAtMs: 1,
          memberIds: [identity.deviceId, friendId],
        ),
      );
      seedMsg('group-msg', Group.convIdOf(groupId), friendId);
      await attach(friendId);
      await attach(otherId);

      // friend 试图清空 victim 的会话。
      await send(
        friendId,
        pb.Envelope(
          id: 'd1',
          chatDeleted: pb.ChatDeleted(
            opSeq: Int64(1),
            clearAll: true,
            convPeer: victimId,
          ),
        ),
      );
      expect(store.getMessage('victim-msg'), isNotNull);
      expect(store.getPeer(friendId)!.myAppliedSeq, 1);

      // other 非群成员删除群消息。
      await send(
        otherId,
        pb.Envelope(
          id: 'd2',
          chatDeleted: pb.ChatDeleted(
            opSeq: Int64(1),
            msgIds: ['group-msg'],
            groupId: groupId,
          ),
        ),
      );
      expect(store.getMessage('group-msg'), isNotNull);
      expect(store.getPeer(otherId)!.myAppliedSeq, 1);

      // 成员 friend 合法删除群消息。
      await send(
        friendId,
        pb.Envelope(
          id: 'd3',
          chatDeleted: pb.ChatDeleted(
            opSeq: Int64(2),
            msgIds: ['group-msg'],
            groupId: groupId,
          ),
        ),
      );
      expect(store.getMessage('group-msg'), isNull);
    });

    test('跨会话 msg_id 不写墓碑(store 作用域)', () {
      final victimConv = Store.convIdFor(identity.deviceId, victimId);
      final friendConv = Store.convIdFor(identity.deviceId, friendId);
      final m = seedMsg('victim-msg', victimConv, victimId);
      // 在 friend 会话里删 victim 的消息:消息不动,也不得写墓碑。
      store.deleteMessages(friendConv, ['victim-msg']);
      expect(store.getMessage('victim-msg'), isNotNull);
      store.deleteConversation(victimConv);
      expect(store.insertMessage(m), isTrue, reason: '无跨会话墓碑,可重新落库');
    });

    test('Reaction / ReadReceipt 冒充被拒且游标推进;合法与镜像通过', () async {
      final friendConv = Store.convIdFor(identity.deviceId, friendId);
      seedMsg('m-in', friendConv, friendId);
      seedMsg('m-out', friendConv, identity.deviceId);
      await attach(friendId);
      await attach(selfId);

      // friend 冒充 victim 回应。
      await send(
        friendId,
        pb.Envelope(
          id: 'r1',
          reaction: pb.ReactionUpdate(
            msgId: 'm-in',
            convPeer: friendId,
            deviceId: victimId,
            emoji: '🔥',
            opSeq: Int64(1),
          ),
        ),
      );
      expect(store.getMessage('m-in')!.reactions, isEmpty);
      expect(store.getPeer(friendId)!.myAppliedSeq, 1);

      // friend 本人回应。
      await send(
        friendId,
        pb.Envelope(
          id: 'r2',
          reaction: pb.ReactionUpdate(
            msgId: 'm-in',
            convPeer: friendId,
            deviceId: friendId,
            emoji: '👍',
            opSeq: Int64(2),
          ),
        ),
      );
      expect(store.getMessage('m-in')!.reactions[friendId], '👍');

      // 自设备镜像转发 friend 的回应(改 emoji)。
      await send(
        selfId,
        pb.Envelope(
          id: 'r3',
          reaction: pb.ReactionUpdate(
            msgId: 'm-in',
            convPeer: friendId,
            deviceId: friendId,
            emoji: '❤️',
            opSeq: Int64(1),
          ),
        ),
      );
      expect(store.getMessage('m-in')!.reactions[friendId], '❤️');

      // friend 冒充 victim 已读。
      await send(
        friendId,
        pb.Envelope(
          id: 'rr1',
          readReceipt: pb.ReadReceipt(
            reader: victimId,
            convPeer: friendId,
            msgIds: ['m-out'],
            opSeq: Int64(3),
          ),
        ),
      );
      expect(store.getMessage('m-out')!.read, isFalse);
      expect(store.getPeer(friendId)!.myAppliedSeq, 3);

      // friend 本人已读。
      await send(
        friendId,
        pb.Envelope(
          id: 'rr2',
          readReceipt: pb.ReadReceipt(
            reader: friendId,
            convPeer: friendId,
            msgIds: ['m-out'],
            opSeq: Int64(4),
          ),
        ),
      );
      expect(store.getMessage('m-out')!.read, isTrue);
    });
  });
}
