import 'dart:async';

import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';
import 'package:uuid/uuid.dart';

import '../generated/littlelaw.pb.dart' as pb;
import '../generated/littlelaw.pbgrpc.dart' as pbg;
import '../identity/identity.dart';
import '../rendezvous/rendezvous.dart';
import '../store/store.dart';
import '../transport/auth.dart';
import '../transport/transport.dart';
import '../util.dart';

// ---------------------------------------------------------------------------
// 引擎事件(UI 与传输层共用)
// ---------------------------------------------------------------------------

sealed class EngineEvent {}

class MessageAdded extends EngineEvent {
  MessageAdded(this.peerId, this.message);
  final String peerId;
  final Message message;
}

class MessagesDeleted extends EngineEvent {
  MessagesDeleted(this.peerId, this.msgIds, this.clearAll);
  final String peerId;
  final List<String> msgIds;
  final bool clearAll;
}

class ClipboardReceived extends EngineEvent {
  ClipboardReceived(this.peerId, this.text);
  final String peerId;
  final String text;
}

class PeerStatusChanged extends EngineEvent {
  PeerStatusChanged(this.peerId, this.online);
  final String peerId;
  final bool online;
}

/// 解绑完成。UI 必须关闭对应聊天并清除其内存状态。
class PeerRemoved extends EngineEvent {
  PeerRemoved(this.peerId, {this.peerName = '', this.remote = false});
  final String peerId;
  final String peerName;

  /// true=对端发起解除配对；false=本机用户主动解除。
  final bool remote;
}

/// 文件消息到达(供传输层决定是否自动拉取)。
class FileMessageArrived extends EngineEvent {
  FileMessageArrived(this.peerId, this.message);
  final String peerId;
  final Message message;
}

class FileCancelled extends EngineEvent {
  FileCancelled(this.peerId, this.fileId);
  final String peerId;
  final String fileId;
}

/// 对端请求拉取文件(信封式,传输层无关,WebRTC 链路等场景使用)。
class FileFetchRequested extends EngineEvent {
  FileFetchRequested(this.peerId, this.fileId, this.offset, this.attempt);
  final String peerId;
  final String fileId;
  final int offset;
  final int attempt; // 拉取会话标识(重试自增,旧会话循环被终止)
}

/// 收到信封式文件数据帧。
class FileDataReceived extends EngineEvent {
  FileDataReceived(this.peerId, this.data);
  final String peerId;
  final pb.FileData data;
}

/// 收到信封式文件数据回执(窗口背压)。
class FileDataAcked extends EngineEvent {
  FileDataAcked(this.peerId, this.fileId, this.ackedOffset);
  final String peerId;
  final String fileId;
  final int ackedOffset;
}

/// 收到通话发起。
class CallOfferReceived extends EngineEvent {
  CallOfferReceived(this.peerId, this.offer);
  final String peerId;
  final pb.CallOffer offer;
}

/// 收到通话应答。
class CallAnswerReceived extends EngineEvent {
  CallAnswerReceived(this.peerId, this.answer);
  final String peerId;
  final pb.CallAnswer answer;
}

/// 收到通话 ICE 候选。
class CallCandidateReceived extends EngineEvent {
  CallCandidateReceived(this.peerId, this.candidate);
  final String peerId;
  final pb.CallCandidate candidate;
}

/// 收到通话结束(挂断/拒绝/失败)。
class CallEndReceived extends EngineEvent {
  CallEndReceived(this.peerId, this.end);
  final String peerId;
  final pb.CallEnd end;
}

/// 收到群定义(建群/改群/解散)。
class GroupSynced extends EngineEvent {
  GroupSynced(this.groupId);
  final String groupId;
}

/// 已读回执到达(自己发出的消息被对方读了)。
class ReceiptsUpdated extends EngineEvent {
  ReceiptsUpdated(this.convKey, this.msgIds);
  final String convKey; // 群 ID 或对方设备 ID
  final List<String> msgIds;
}

/// 表情回应更新(单条消息)。
class ReactionsChanged extends EngineEvent {
  ReactionsChanged(this.convKey, this.msgId);
  final String convKey; // 群 ID 或对方设备 ID
  final String msgId;
}

/// 对端资料(名称/头像)到达。
class ProfileUpdated extends EngineEvent {
  ProfileUpdated(this.peerId);
  final String peerId;
}

/// 本端消息发送状态变化(发送中/成功/失败)。
class MessageStateChanged extends EngineEvent {
  MessageStateChanged(this.msgId);
  final String msgId;
}

// ---------------------------------------------------------------------------
// 同步引擎:1:1 会话的端到端一致同步。
//
// 一致性模型:
//  - 本端变更(发消息/删消息)先落库 + 追加 ops,再尝试在线推送;
//  - 对端不在线时 ops 留表,重连后按对方 Hello 携带的游标补发;
//  - 所有 op 幂等(msg_id 主键 / 删除可重入),双通道重复投递无害;
//  - 删除即墓碑:ChatDeleted 到达后两端都硬删除,Telegram 模式。
// ---------------------------------------------------------------------------

/// 与某台设备的当前连接路径(UI 状态可视化)。
enum PeerLinkKind { direct, mailbox, offline }

class SyncEngine extends pbg.SyncServiceBase {
  SyncEngine({
    required this.identity,
    required this.store,
    this.heartbeatInterval = const Duration(seconds: 15),
  });

  final Identity identity;
  final Store store;
  final Duration heartbeatInterval;

  static const _maxBackoff = Duration(seconds: 30);

  final _events = StreamController<EngineEvent>.broadcast();
  Stream<EngineEvent> get events => _events.stream;

  /// 门面层本地点火事件(不经网络)。
  void emitLocal(EngineEvent e) => _events.add(e);

  /// peerId → 该设备所有开放中的信封流(我方连出的 + 对方连入的)。
  final _sinks = <String, Set<StreamController<pb.Envelope>>>{};
  final _sessions = <String, _OutgoingSession>{};

  RendezvousClient? _rendezvous;
  StreamSubscription<RendezvousMail>? _mailSub;

  /// 挂接中转服务器(可选):离线信封经服务器邮箱兜底送达。
  /// 不挂接时行为与之前完全一致(只留 ops 表等重连补发)。
  void attachRendezvous(RendezvousClient rc) {
    _rendezvous = rc;
    // 经服务器邮箱到达的离线信封(已解密):走统一应用路径。
    _mailSub = rc.mail.listen((mail) {
      final peer = store.getPeer(mail.fromPeerId);
      if (peer == null) return;
      try {
        _handleIncoming(peer, pb.Envelope.fromBuffer(mail.envelopeBytes));
        // 应用成功才 ack 删除邮箱副本;抛错不 ack,靠服务器重投兜底
        // (信封应用幂等,重复投递无害)。
        mail.ack?.call();
      } catch (_) {}
    });
  }

  RendezvousClient? get rendezvous => _rendezvous;

  // ------------------------------------------------------------ 公共 API

  bool isOnline(String peerId) => (_sinks[peerId]?.isNotEmpty) ?? false;

  /// 连接路径可视化:直连(有开放信封流)/离线邮箱(中继已连,
  /// 消息经邮箱兜底)/离线(仅本地队列,重连补发)。WebRTC P2P
  /// 由 app 层 rtcManager 叠加判定为「远程直连」。
  PeerLinkKind linkKind(String peerId) {
    if (isOnline(peerId)) return PeerLinkKind.direct;
    if (_rendezvous?.connected ?? false) return PeerLinkKind.mailbox;
    return PeerLinkKind.offline;
  }

  bool get rendezvousConnected => _rendezvous?.connected ?? false;

  /// 发送文本消息。
  Future<Message> sendText(
    String peerId,
    String text, {
    String entities = '',
    int expireAfterSec = 0,
  }) async {
    final msg = await _commitMessage(
      peerId,
      (lamport, createdAt) => Message(
        msgId: const Uuid().v4(),
        convId: Store.convIdFor(identity.deviceId, peerId),
        senderId: identity.deviceId,
        lamport: lamport,
        createdAtMs: createdAt,
        kind: Message.kindText,
        text: text,
        entities: entities,
        expireAfterSec: expireAfterSec,
      ),
    );
    _mirrorChat(peerId, msg);
    return msg;
  }

  /// 记录一条文件消息(由传输层调用,文件元数据已就绪)。
  Future<Message> commitFileMessage(
    String peerId,
    pb.ChatMessage fileMsg,
  ) async {
    final msg = await _commitMessage(
      peerId,
      (lamport, createdAt) => Message(
        msgId: fileMsg.msgId,
        convId: Store.convIdFor(identity.deviceId, peerId),
        senderId: identity.deviceId,
        lamport: lamport,
        createdAtMs: createdAt,
        kind: fileMsg.kind,
        fileId: fileMsg.fileId,
        fileName: fileMsg.fileName,
        fileSize: fileMsg.fileSize.toInt(),
        fileSha256: fileMsg.fileSha256.isEmpty ? null : fileMsg.fileSha256,
        durationMs: fileMsg.durationMs,
        fileState: Message.fileStatePending,
        text: fileMsg.text,
        entities: fileMsg.entities,
        expireAfterSec: fileMsg.expireAfterSec,
        albumId: fileMsg.albumId,
        spoiler: fileMsg.spoiler,
      ),
    );
    _mirrorChat(peerId, msg);
    return msg;
  }

  /// 消息落库 + op 记录 + 在线推送(通用路径)。
  Future<Message> _commitMessage(
    String peerId,
    Message Function(int lamport, int createdAt) build,
  ) async {
    final convId = Store.convIdFor(identity.deviceId, peerId);
    store.ensureConversation(convId, peerId);
    final msg = build(
      store.nextLamport(convId),
      DateTime.now().millisecondsSinceEpoch,
    );
    store.insertMessage(msg);
    // 三态语义:在线 → 发送中;离线 → 已入队(存储转发必然送达,
    // 显示时钟而不是红色失败;旧版 45s 判死与离线补发语义冲突,
    // 造成"发一条红一条,过会儿又变绿")。
    store.setSendState(
      msg.msgId,
      isOnline(peerId) ? Message.sendSending : Message.sendQueued,
    );
    final proto = _chatToProto(msg);
    final seq = store.appendOp(peerId, Op.typeMsg, proto.writeToBuffer());
    proto.opSeq = Int64(seq);
    _trackPending(peerId, seq, msg.msgId);
    _push(peerId, pb.Envelope(id: const Uuid().v4(), chat: proto));
    _events.add(MessageAdded(peerId, msg));
    return msg;
  }

  // ------------------------------------------------ 发送状态机(ACK 驱动)

  /// peerId → {opSeq → msgId}:等对端游标 ACK 的发出消息。
  final _pendingAcks = <String, Map<int, String>>{};

  void _trackPending(String peerId, int seq, String msgId) {
    _pendingAcks.putIfAbsent(peerId, () => {})[seq] = msgId;
  }

  /// 链路断开:在途消息 sending → queued(待投递,非失败)。
  void _markPendingQueued(String peerId) {
    final pend = _pendingAcks[peerId];
    if (pend == null) return;
    for (final msgId in pend.values) {
      final m = store.getMessage(msgId);
      if (m != null && m.sendState == Message.sendSending) {
        store.setSendState(msgId, Message.sendQueued);
        _events.add(MessageStateChanged(msgId));
      }
    }
  }

  /// 链路恢复:queued → sending(重连重放会按游标补发)。
  void _markPendingSending(String peerId) {
    final pend = _pendingAcks[peerId];
    if (pend == null) return;
    for (final msgId in pend.values) {
      final m = store.getMessage(msgId);
      if (m != null && m.sendState == Message.sendQueued) {
        store.setSendState(msgId, Message.sendSending);
        _events.add(MessageStateChanged(msgId));
      }
    }
  }

  /// 对端游标推进:seq ≤ cursor 的挂起消息 → 已送达。
  void _markDelivered(String peerId, int cursor) {
    final pend = _pendingAcks[peerId];
    if (pend == null || pend.isEmpty) return;
    final done = <String>[];
    pend.removeWhere((seq, msgId) {
      if (seq <= cursor) {
        done.add(msgId);
        return true;
      }
      return false;
    });
    for (final id in done) {
      store.setSendState(id, Message.sendOk);
      _events.add(MessageStateChanged(id));
    }
  }

  /// 标记发送失败(仅真正的终态失败:发送方取消、落库失败等;
  /// 离线补发永不判死)。
  void markFailed(String msgId) {
    store.setSendState(msgId, Message.sendFailed);
    _events.add(MessageStateChanged(msgId));
  }

  /// 重推一条自己发的消息(失败重发;接收方文件消息则触发重新拉取)。
  void repushMessage(Message m) {
    store.setSendState(m.msgId, Message.sendSending);
    _events.add(MessageStateChanged(m.msgId));
    final proto = _chatToProto(m);
    if (m.convId.startsWith('g:')) {
      final gid = m.convId.substring(2);
      _fanOutGroup(gid, proto..groupId = gid);
    } else {
      // 1:1:convId = 'devA:devB',取不是我的那段。
      final parts = m.convId.split(':');
      final other = (parts.length > 1 && parts.first == identity.deviceId)
          ? parts.last
          : parts.first;
      // 用真实 op seq 重新入账(不再用 seq=0 特判:否则任意 Hello
      // 都会把它误标"已送达",且多条重发共用 key 0 互相覆盖)。
      final seq = store.appendOp(other, Op.typeMsg, proto.writeToBuffer());
      proto.opSeq = Int64(seq);
      _trackPending(other, seq, m.msgId);
      _push(other, pb.Envelope(id: const Uuid().v4(), chat: proto));
    }
  }

  /// 编辑自己发的文本消息:本地更新 + edited 信封同步(群扇出/1:1/镜像)。
  /// 旧版对端收到同 msg_id 会按幂等忽略,不会乱码或重复。
  Future<bool> editMessage(
    Message m,
    String newText, {
    String entities = '',
  }) async {
    if (!store.updateMessageText(m.msgId, newText, entities)) return false;
    m.text = newText;
    m.entities = entities;
    m.edited = true;
    _events.add(MessageStateChanged(m.msgId));
    final proto = _chatToProto(m)..edited = true;
    if (m.convId.startsWith('g:')) {
      final gid = m.convId.substring(2);
      _fanOutGroup(gid, proto..groupId = gid);
    } else {
      final parts = m.convId.split(':');
      final other = (parts.length > 1 && parts.first == identity.deviceId)
          ? parts.last
          : parts.first;
      final seq = store.appendOp(other, Op.typeMsg, proto.writeToBuffer());
      proto.opSeq = Int64(seq);
      _push(other, pb.Envelope(id: const Uuid().v4(), chat: proto));
      _mirrorChat(other, m);
    }
    return true;
  }

  /// 多设备镜像:把发给 [peerId] 的消息同步给"我的设备"(带 conv_peer 标记)。
  /// 注意:每个目标必须用 deepCopy——共享同一 proto 对象会在 gRPC 异步
  /// 序列化前被改 opSeq,导致对端收到【别的序号空间】的游标号,
  /// 连续游标协议下造成永久空洞。
  void _mirrorChat(String peerId, Message msg) {
    final selfPeers = store.selfPeers();
    if (selfPeers.isEmpty) return;
    final proto = _chatToProto(msg)
      ..convPeer = peerId
      ..sender = identity.deviceId;
    for (final self in selfPeers) {
      if (self.deviceId == peerId) continue; // 对方本身就是我的设备,无需镜像
      final seq = store.appendOp(
        self.deviceId,
        Op.typeMsg,
        (proto..opSeq = Int64.ZERO).writeToBuffer(),
      );
      _push(
        self.deviceId,
        pb.Envelope(
          id: const Uuid().v4(),
          chat: proto.deepCopy()..opSeq = Int64(seq),
        ),
      );
    }
  }

  /// 删除消息(Telegram 模式):本端硬删除 + 墓碑 op,对端在线即推、
  /// 不在线则重连补发。同时镜像给"我的设备"。
  Future<void> deleteMessages(
    String peerId,
    List<String> msgIds, {
    bool clearAll = false,
  }) async {
    _doDelete(peerId, peerId, msgIds, clearAll);
    // 镜像:我的设备上删除同一个会话(conv_peer=peerId)。
    for (final self in store.selfPeers()) {
      if (self.deviceId == peerId) continue;
      _doDelete(self.deviceId, peerId, msgIds, clearAll);
    }
  }

  void _doDelete(
    String targetPeer,
    String convPeer,
    List<String> msgIds,
    bool clearAll,
  ) {
    final convId = Store.convIdFor(identity.deviceId, convPeer);
    if (clearAll) {
      store.clearConversation(convId);
    } else {
      store.deleteMessages(convId, msgIds);
    }
    // conv_peer 语义 = "接收方视角下的会话对方":
    //  - 直发(target==convPeer):留空,接收方回退到信封发送者,即正确会话对方;
    //  - 镜像(target 是我的设备):填 convPeer,使其落到与我对应设备的会话。
    // 落库 payload 必须与线上包带同一个 wireConvPeer:对端离线时靠
    // _replayOps 从 payload 重建,缺了它镜像删除重放后会落错会话。
    final wireConvPeer = targetPeer == convPeer ? '' : convPeer;
    final deleted = pb.ChatDeleted(
      msgIds: msgIds,
      clearAll: clearAll,
      convPeer: wireConvPeer,
    );
    final seq = store.appendOp(
      targetPeer,
      Op.typeDelete,
      deleted.writeToBuffer(),
    );
    _push(
      targetPeer,
      pb.Envelope(
        id: const Uuid().v4(),
        chatDeleted: pb.ChatDeleted(
          opSeq: Int64(seq),
          msgIds: msgIds,
          clearAll: clearAll,
          convPeer: wireConvPeer,
        ),
      ),
    );
    _events.add(MessagesDeleted(targetPeer, msgIds, clearAll));
  }

  /// 剪贴板同步(瞬态,不落库不补发)。
  void sendClipboard(String peerId, String text) {
    _push(
      peerId,
      pb.Envelope(
        id: const Uuid().v4(),
        clipboard: pb.ClipboardSync(
          text: text,
          atMs: Int64(DateTime.now().millisecondsSinceEpoch),
        ),
      ),
    );
  }

  /// 取消文件传输信号。
  void sendFileCancel(String peerId, String fileId) {
    _push(
      peerId,
      pb.Envelope(
        id: const Uuid().v4(),
        fileCancel: pb.FileCancel(fileId: fileId),
      ),
    );
  }

  /// 对端上线(被发现在线/已知地址变化)时调用,确保连出会话存在。
  /// 已放弃重试的会话(连续失败超限)在发现层刷新地址时复活——
  /// 对方不在局域网时宣告本来就停,重试纯属浪费且造成状态闪跳。
  void ensureSession(Peer peer, {String? host, int? port}) {
    final existing = _sessions[peer.deviceId];
    // 建连中(in-flight)也算忙:gRPC 是惰性建连,若只看 isOpen,
    // 每 3s 一次的发现宣告都会把正在握手的会话拆掉重来。
    if (existing != null && existing.isBusy) return;
    if (existing != null && existing.gaveUp) {
      existing.dispose();
      _sessions.remove(peer.deviceId);
    }
    final targetHost = host ?? peer.lastHost;
    final targetPort = port ?? peer.lastPort;
    if (targetHost == null || targetHost.isEmpty || targetPort == null) return;
    _sessions[peer.deviceId]?.dispose();
    final session = _OutgoingSession(
      engine: this,
      peer: peer,
      host: targetHost,
      port: targetPort,
    );
    _sessions[peer.deviceId] = session;
    session.start();
  }

  /// 对端地址刷新(发现层回调)。
  void notePeerAddress(Peer peer, String host, int port) {
    store.updatePeerSeen(
      peer.deviceId,
      host,
      port,
      DateTime.now().millisecondsSinceEpoch,
    );
    peer.lastHost = host;
    peer.lastPort = port;
    ensureSession(peer, host: host, port: port);
  }

  /// 启动时已配对设备逐个尝试建连。
  void bootstrapSessions() {
    for (final peer in store.allPeers()) {
      ensureSession(peer);
    }
    // 周期复活扫描:发现层事件丢失/重试耗尽(gaveUp)后,会话不再有
    // 任何复活驱动——长时间挂机后"对方明明在却显示离线,重启才好"。
    // 每 30s 对无活链路且不再自重试的会话重建拨号,自愈。
    _reviveTimer ??= Timer.periodic(const Duration(seconds: 30), (_) {
      for (final peer in store.allPeers()) {
        if (_sinks[peer.deviceId]?.isNotEmpty == true) continue;
        final s = _sessions[peer.deviceId];
        if (s != null && !s.gaveUp) continue; // 还在自身退避重试中
        ensureSession(peer);
      }
    });
  }

  Timer? _reviveTimer;

  /// 对端从局域网消失(发现层超时未再出现):立即断开全部链路并标记离线。
  ///
  /// 解决的场景:对方离开后 TCP 处于半开状态,gRPC 不会立刻报错,
  /// 若不主动断开,在线状态将长期失真。对方再次出现时由发现层
  /// 回调重新建连(见 notePeerAddress)。
  void forceDisconnect(String peerId) {
    _peerLastRecv.remove(peerId);
    // 1) 连出会话(其 dispose 会注销 sink、关闭通道、取消重连定时器)。
    _sessions[peerId]?.dispose();
    _sessions.remove(peerId);
    // 1.5) 外部链路(WebRTC):必须走 detachExternalTransport 才能取消
    // incoming 订阅并清掉 _ext* 映射。只关 sink 会留下"只收不发"的
    // 僵尸链路:对端继续投递、本端 ACK/回执全部丢弃。
    final extSinks = _extPeerOf.entries
        .where((e) => e.value == peerId)
        .map((e) => e.key)
        .toList(growable: false);
    for (final sink in extSinks) {
      detachExternalTransport(peerId, sink);
    }
    // 2) 对端连入的服务端 sink:关闭即触发 handler 的 yield* 收尾与注销。
    final set = _sinks[peerId];
    if (set != null) {
      for (final sink in Set.of(set)) {
        unawaited(sink.close());
      }
      _sinks.remove(peerId);
    }
    _markPendingQueued(peerId);
    if (_announcedOnline.remove(peerId)) {
      _events.add(PeerStatusChanged(peerId, false));
    }
  }

  // ------------------------------------------------------------ 群聊

  /// 群定义扇出(建群/改群):全体成员 + 我的设备。
  /// [extraTargets] 追加接收方(新拉入的成员 / 被移出者,用于告知变更)。
  /// [dissolve] true 时通知成员解散并删除本地群数据。
  /// [avatarPng] 群头像(门面从 avatars/group_<id>.png 读取)。
  void broadcastGroupSync(
    Group group, {
    Set<String>? extraTargets,
    bool dissolve = false,
    List<int>? avatarPng,
  }) {
    // 只发给 peers 表里存在的设备:未互相配对的群成员(例如群成员之间
    // 没配对)没有 ops 归属,appendOp 会抛 StateError,让整个扇出半途
    // 中断(改名/踢人/退群/解散全部受影响)。
    final targets = <String>{
      ...group.memberIds.where(
        (id) => id != identity.deviceId && store.getPeer(id) != null,
      ),
      ...store.selfPeers().map((s) => s.deviceId),
      ...?extraTargets?.where((id) => store.getPeer(id) != null),
    };
    final avatar = (avatarPng != null && avatarPng.length <= 96 * 1024)
        ? avatarPng
        : const <int>[];
    final def = pb.GroupSync(
      groupId: group.id,
      name: group.name,
      memberIds: group.memberIds,
      createdAtMs: Int64(group.createdAtMs),
      dissolved: dissolve,
      avatarPng: avatar,
    );
    for (final target in targets) {
      final seq = store.appendOp(target, Op.typeGroup, def.writeToBuffer());
      _push(
        target,
        pb.Envelope(
          id: const Uuid().v4(),
          groupSync: def.deepCopy()..opSeq = Int64(seq),
        ),
      );
    }
  }

  void _applyGroupSync(String peerId, pb.GroupSync gs) {
    _advanceCursor(peerId, gs.opSeq);
    if (gs.groupId.isEmpty) return;
    // 入向授权:群定义只能由成员(或我的自设备镜像)变更。
    // 已有群以现有成员为准(解散/改名/换成员);新群要求发送者在
    // member_ids 内。否则任一已配对设备可解散/篡改不属于它的群。
    // 校验失败只丢弃业务,游标已推进并 ACK,防毒丸卡死后续 op。
    final existingGroup = store.getGroup(gs.groupId);
    final groupSyncAllowed =
        store.isSelfDevice(peerId) ||
        (existingGroup != null
            ? existingGroup.memberIds.contains(peerId)
            : gs.memberIds.contains(peerId));
    if (!groupSyncAllowed) return;
    if (gs.dissolved) {
      // 解散:删除本地群与群消息。
      if (store.getGroup(gs.groupId) != null) {
        store.deleteGroup(gs.groupId);
        _events.add(GroupSynced(gs.groupId));
      }
      return;
    }
    if (gs.memberIds.isEmpty) return;
    if (!gs.memberIds.contains(identity.deviceId)) {
      final fromMyDevice = store.isSelfDevice(peerId);
      final existing = store.getGroup(gs.groupId);
      // 多设备群镜像:本机不一定要在 memberIds 里。来源自设备本身仍是
      // 群成员、且本机尚未建群时,接受定义让镜像消息有会话可归属;
      // 若来源自设备也已不在成员中,则是"我在其他端退群",不能重建。
      if (existing == null && fromMyDevice && gs.memberIds.contains(peerId)) {
        store.insertGroup(
          Group(
            id: gs.groupId,
            name: gs.name,
            createdAtMs: gs.createdAtMs.toInt(),
            memberIds: gs.memberIds,
          ),
        );
        if (gs.avatarPng.isNotEmpty) {
          onGroupAvatar?.call(gs.groupId, gs.avatarPng);
        }
        _events.add(GroupSynced(gs.groupId));
        return;
      }
      // 被移出群:删除本地群与群消息(保留 ops 供幂等)。
      // 同步来自"我的设备"= 我在其他端主动退群的镜像,保留历史。
      if (existing != null) {
        store.deleteGroup(gs.groupId, keepMessages: fromMyDevice);
        _events.add(GroupSynced(gs.groupId));
      }
      return;
    }
    store.insertGroup(
      Group(
        id: gs.groupId,
        name: gs.name,
        createdAtMs: gs.createdAtMs.toInt(),
        memberIds: gs.memberIds,
      ),
    );
    if (gs.avatarPng.isNotEmpty) {
      onGroupAvatar?.call(gs.groupId, gs.avatarPng);
    }
    _events.add(GroupSynced(gs.groupId));
  }

  /// 群剪贴板同步(扇出)。
  void sendGroupClipboard(String groupId, String text) {
    for (final memberId in store.groupRecipients(groupId)) {
      sendClipboard(memberId, text);
    }
  }

  /// 发送群消息:同一 msg_id 扇出给每个成员(每条链路独立 E2E 加密),
  /// 重复到达按 msg_id 幂等去重;同时镜像给自己的其他设备。
  Future<Message> sendGroupText(
    String groupId,
    String text, {
    String entities = '',
    int expireAfterSec = 0,
  }) async {
    final convId = Group.convIdOf(groupId);
    final msg = Message(
      msgId: const Uuid().v4(),
      convId: convId,
      senderId: identity.deviceId,
      lamport: store.nextLamport(convId),
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      kind: Message.kindText,
      text: text,
      entities: entities,
      expireAfterSec: expireAfterSec,
    );
    store.insertMessage(msg);
    _fanOutGroup(groupId, _chatToProto(msg)..groupId = groupId);
    _events.add(MessageAdded(groupId, msg));
    return msg;
  }

  /// 群文件消息(传输层调用):元数据扇出,各成员向发送者拉取文件本体。
  Future<Message> commitGroupFileMessage(
    String groupId,
    pb.ChatMessage fileMsg,
  ) async {
    final convId = Group.convIdOf(groupId);
    final msg = Message(
      msgId: fileMsg.msgId,
      convId: convId,
      senderId: identity.deviceId,
      lamport: store.nextLamport(convId),
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      kind: fileMsg.kind,
      fileId: fileMsg.fileId,
      fileName: fileMsg.fileName,
      fileSize: fileMsg.fileSize.toInt(),
      fileSha256: fileMsg.fileSha256.isEmpty ? null : fileMsg.fileSha256,
      durationMs: fileMsg.durationMs,
      fileState: Message.fileStatePending,
      text: fileMsg.text,
      entities: fileMsg.entities,
      expireAfterSec: fileMsg.expireAfterSec,
      albumId: fileMsg.albumId,
      spoiler: fileMsg.spoiler,
    );
    store.insertMessage(msg);
    _fanOutGroup(groupId, fileMsg..groupId = groupId);
    _events.add(MessageAdded(groupId, msg));
    return msg;
  }

  void _fanOutGroup(String groupId, pb.ChatMessage proto) {
    proto
      ..sender = identity.deviceId
      ..groupId = groupId;
    final recipients = store.groupRecipients(groupId);
    // 发送状态三态(与 1:1 同语义):无收件人(全员解配)视为完成。
    if (recipients.isNotEmpty) {
      final anyOnline = recipients.any((m) => isOnline(m));
      store.setSendState(
        proto.msgId,
        anyOnline ? Message.sendSending : Message.sendQueued,
      );
    }
    for (final memberId in recipients) {
      final seq = store.appendOp(
        memberId,
        Op.typeMsg,
        (proto..opSeq = Int64.ZERO).writeToBuffer(),
      );
      // 全员追踪【各自序号空间】的 seq(旧版只追踪第一个成员:第一个
      // 成员离线时即使其他人都收到了也显示失败;且 firstSeq 是第一个
      // 成员的序号空间,其他成员的 ACK 永远匹配不到)。
      // 语义 = 任一成员游标覆盖即送达(_markDelivered 按 peerId 匹配)。
      _trackPending(memberId, seq, proto.msgId);
      // deepCopy:见 _mirrorChat 注释(序号空间串号问题)。
      _push(
        memberId,
        pb.Envelope(
          id: const Uuid().v4(),
          chat: proto.deepCopy()..opSeq = Int64(seq),
        ),
      );
    }
    // 镜像到我的设备(group_id 已带,接收端按群会话落地)。
    for (final self in store.selfPeers()) {
      if (recipients.contains(self.deviceId)) continue;
      final seq = store.appendOp(
        self.deviceId,
        Op.typeMsg,
        (proto..opSeq = Int64.ZERO).writeToBuffer(),
      );
      _push(
        self.deviceId,
        pb.Envelope(
          id: const Uuid().v4(),
          chat: proto.deepCopy()..opSeq = Int64(seq),
        ),
      );
    }
  }

  /// 删除群消息(全体成员 + 镜像)。
  Future<void> deleteGroupMessages(
    String groupId,
    List<String> msgIds, {
    bool clearAll = false,
  }) async {
    final convId = Group.convIdOf(groupId);
    if (clearAll) {
      store.clearConversation(convId);
    } else {
      store.deleteMessages(convId, msgIds);
    }
    final payload = pb.ChatDeleted(msgIds: msgIds, clearAll: clearAll)
      ..groupId = groupId;
    final targets = [
      ...store.groupRecipients(groupId),
      ...store.selfPeers().map((s) => s.deviceId),
    ];
    for (final target in targets) {
      final seq = store.appendOp(
        target,
        Op.typeDelete,
        (payload..opSeq = Int64.ZERO).writeToBuffer(),
      );
      _push(
        target,
        pb.Envelope(
          id: const Uuid().v4(),
          chatDeleted: pb.ChatDeleted(
            opSeq: Int64(seq),
            msgIds: msgIds,
            clearAll: clearAll,
            groupId: groupId,
          ),
        ),
      );
    }
    _events.add(MessagesDeleted(groupId, msgIds, clearAll));
  }

  // ------------------------------------------------------ 已读回执 / 回应

  /// 标记会话已读(convKey:群 ID 或对方设备 ID)。
  /// 给会话内所有入向消息的原作者们发送 ReadReceipt;离线走 ops 补发。
  void markRead(String convKey) {
    final isGroup = store.getGroup(convKey) != null;
    final convId = isGroup
        ? Group.convIdOf(convKey)
        : Store.convIdFor(identity.deviceId, convKey);
    final unread = store.unreadIncoming(convId, identity.deviceId);
    if (unread.isEmpty) return;
    final receipt = pb.ReadReceipt(
      reader: identity.deviceId,
      msgIds: unread,
      convPeer: isGroup ? '' : convKey,
      groupId: isGroup ? convKey : '',
    );
    // 本地立刻置已读(入向语义:回执已发,避免重复回执)。
    store.markReadByIds(unread);
    final targets = isGroup ? store.groupRecipients(convKey) : [convKey];
    for (final t in targets) {
      if (t == identity.deviceId) continue;
      final seq = store.appendOp(t, Op.typeReceipt, receipt.writeToBuffer());
      _push(
        t,
        pb.Envelope(
          id: const Uuid().v4(),
          readReceipt: receipt.deepCopy()..opSeq = Int64(seq),
        ),
      );
    }
    // 本地点火:刷新会话未读徽标等 UI。
    _events.add(ReceiptsUpdated(convKey, unread));
  }

  /// 应用已读回执:仅命中"我(或我的设备)发出的消息"。
  void _applyReadReceipt(String peerId, pb.ReadReceipt rr) {
    _advanceCursor(peerId, rr.opSeq);
    if (rr.msgIds.isEmpty) return;
    // 入向授权:reader 必须是信封发送者本人,或经我的自设备镜像转发。
    if (rr.reader != peerId && !store.isSelfDevice(peerId)) return;
    final authors = <String>{
      identity.deviceId,
      ...store.selfPeers().map((s) => s.deviceId),
    };
    final changed = store.markRead(rr.msgIds, authors.toList());
    final convKey = rr.groupId.isNotEmpty
        ? rr.groupId
        : (rr.convPeer.isNotEmpty ? rr.convPeer : peerId);
    if (changed > 0) {
      _events.add(ReceiptsUpdated(convKey, rr.msgIds));
    }
    // 转发给我的其他设备(镜像副本按原作者 ID 命中,各自更新气泡)。
    // 只转发"来自普通对端"的回执:来自自设备的消息再转发会在 ≥3 台
    // 我的设备间无限乒乓。转发必须为目标重新分配 opSeq 并落 ops 表,
    // 否则会把来源设备的序号塞进目标设备的游标空间,导致假 ACK / 提前
    // 压缩(丢消息),且离线时无法补发。
    if (!store.isSelfDevice(peerId)) {
      for (final self in store.selfPeers()) {
        if (self.deviceId == peerId) continue;
        final seq = store.appendOp(
          self.deviceId,
          Op.typeReceipt,
          rr.writeToBuffer(),
        );
        _push(
          self.deviceId,
          pb.Envelope(
            id: const Uuid().v4(),
            readReceipt: rr.deepCopy()..opSeq = Int64(seq),
          ),
        );
      }
    }
  }

  /// 设置/取消表情回应(emoji 空串 = 取消自己的回应)。
  /// convKey:群 ID 或对方设备 ID。
  void setReaction(String convKey, String msgId, String emoji) {
    final isGroup = store.getGroup(convKey) != null;
    final update = pb.ReactionUpdate(
      msgId: msgId,
      groupId: isGroup ? convKey : '',
      convPeer: isGroup ? '' : convKey,
      deviceId: identity.deviceId,
      emoji: emoji,
    );
    _applyReaction(identity.deviceId, update, local: true);
    final targets = <String>{
      ...isGroup ? store.groupRecipients(convKey) : [convKey],
      ...store.selfPeers().map((s) => s.deviceId),
    };
    for (final t in targets) {
      if (t == identity.deviceId) continue;
      final seq = store.appendOp(t, Op.typeReaction, update.writeToBuffer());
      _push(
        t,
        pb.Envelope(
          id: const Uuid().v4(),
          reaction: update.deepCopy()..opSeq = Int64(seq),
        ),
      );
    }
  }

  void _applyReaction(
    String peerId,
    pb.ReactionUpdate ru, {
    bool local = false,
  }) {
    _advanceCursor(peerId, ru.opSeq);
    if (ru.msgId.isEmpty || ru.deviceId.isEmpty) return;
    // 入向授权:回应设备必须是信封发送者本人,或经我的自设备镜像
    // 转发(local 为本机自设,deviceId 即本机,天然通过)。
    if (!local && ru.deviceId != peerId && !store.isSelfDevice(peerId)) {
      return;
    }
    store.updateReaction(ru.msgId, ru.deviceId, ru.emoji);
    final convKey = ru.groupId.isNotEmpty
        ? ru.groupId
        : (ru.convPeer.isNotEmpty ? ru.convPeer : peerId);
    _events.add(ReactionsChanged(convKey, ru.msgId));
    // 转发给我的其他设备(收到他人回应时)。同样:自设备来源不再转发
    // (防 ≥3 台镜像设备回环),并为目标重新分配序号 + 落 ops。
    if (!local && !store.isSelfDevice(peerId)) {
      for (final self in store.selfPeers()) {
        if (self.deviceId == peerId) continue;
        final seq = store.appendOp(
          self.deviceId,
          Op.typeReaction,
          ru.writeToBuffer(),
        );
        _push(
          self.deviceId,
          pb.Envelope(
            id: const Uuid().v4(),
            reaction: ru.deepCopy()..opSeq = Int64(seq),
          ),
        );
      }
    }
  }

  @override
  Stream<pb.Envelope> channel(
    ServiceCall call,
    Stream<pb.Envelope> requestStream,
  ) async* {
    final peer = Auth.verify(call, store);
    final peerId = peer.deviceId;

    final out = StreamController<pb.Envelope>();
    _registerSink(peerId, out);

    final sub = requestStream.listen(
      (env) => _handleIncoming(peer, env),
      onError: (_) {},
      onDone: () => out.close(),
    );

    try {
      yield* out.stream;
    } finally {
      await sub.cancel();
      _unregisterSink(peerId, out);
    }
  }

  // ------------------------------------------------------------ 内部

  void _registerSink(String peerId, StreamController<pb.Envelope> sink) {
    final wasOffline = !isOnline(peerId);
    _sinks.putIfAbsent(peerId, () => {}).add(sink);
    // 新链路:活性计时从现在起算(40s 内没有任何来信即判半开)。
    _peerLastRecv.putIfAbsent(
      peerId,
      () => DateTime.now().millisecondsSinceEpoch,
    );
    _startIdleSweep();
    // sink 注册只代表本端已可写;这里主动发一次 Hello,让对端尽快
    // 回带游标,避免"已注册但尚未收到任何数据"时消息要等下一轮重连。
    _sinks[peerId]?.last.add(buildHello(peerId));
    // "在线"上报时机:不再在 sink 注册时报在线(gRPC 惰性建连,
    // 发起调用 ≠ 连上了;对端已消失时每次重连尝试都会先假报在线
    // ~10s 再转离线,造成状态闪跳)。真正的在线判定移到
    // _handleIncoming 收到该对端第一个信封之时。
    if (wasOffline) {
      _markPendingSending(peerId);
      onSessionUp?.call(peerId);
    }
    // 会话建立即互推个人资料(名称/头像),对端 UI 立即可用。
    final profile = profileProvider?.call();
    if (profile != null) {
      final seq = store.appendOp(
        peerId,
        Op.typeProfile,
        profile.writeToBuffer(),
      );
      _push(
        peerId,
        pb.Envelope(
          id: const Uuid().v4(),
          profileUpdate: profile.deepCopy()..opSeq = Int64(seq),
        ),
      );
    }
  }

  /// 链路建立回调(门面注入:补发挂起的解绑通知等)。
  void Function(String peerId)? onSessionUp;

  /// 已向 UI 上报"在线"的 peer(收到第一个信封才置位)。
  final _announcedOnline = <String>{};

  /// 个人资料提供器(门面注入:名称 + 头像 PNG)。
  pb.ProfileUpdate? Function()? profileProvider;

  /// 收到对端资料(门面负责落盘与事件)。
  void Function(String peerId, pb.ProfileUpdate profile)? onProfileUpdate;

  /// 收到群头像(随 GroupSync 到达,门面落盘)。
  void Function(String groupId, List<int> avatarPng)? onGroupAvatar;

  /// 头像/名称变更后广播给全部已配对设备(含 op 离线补发)。
  void broadcastProfile() {
    final profile = profileProvider?.call();
    if (profile == null) return;
    final bytes = profile.writeToBuffer();
    for (final p in store.allPeers()) {
      final seq = store.appendOp(p.deviceId, Op.typeProfile, bytes);
      _push(
        p.deviceId,
        pb.Envelope(
          id: const Uuid().v4(),
          profileUpdate: profile.deepCopy()..opSeq = Int64(seq),
        ),
      );
    }
  }

  /// 收到对端经信封送达的解绑通知(门面接 pairing 清库+墓碑)。
  void Function(String peerId)? onUnpairNotice;

  /// 发送解绑通知(仅活链路;由门面在链路建立时触发)。
  void sendUnpairNotice(String peerId) {
    _push(
      peerId,
      pb.Envelope(
        id: const Uuid().v4(),
        unpairNotice: pb.UnpairNotice(deviceId: identity.deviceId),
      ),
    );
  }

  void _unregisterSink(String peerId, StreamController<pb.Envelope> sink) {
    final set = _sinks[peerId];
    if (set == null) return;
    set.remove(sink);
    if (set.isEmpty) {
      _sinks.remove(peerId);
      // 在途消息转"待投递"(不是失败;存储转发语义下必然送达)。
      _markPendingQueued(peerId);
      if (_announcedOnline.remove(peerId)) {
        _events.add(PeerStatusChanged(peerId, false));
      }
    }
  }

  /// 返回是否经活链路投出(邮箱兜底不计)。有状态信封(文件帧/拉取)
  /// 的调用方必须据此判断是否需要重试,不能再静默丢弃后干等超时。
  bool _push(String peerId, pb.Envelope env) {
    // 双路投递:幂等族信封(消息/删除/回执/回应/群定义/资料/剪贴板)在连着
    // 中转服务器时同时落一份到离线邮箱——活链路即时达,链路僵死时靠对端
    // 轮询邮箱兜底(msg_id 幂等去重,双份无害)。有状态信封(文件帧/拉取)
    // 绝不走邮箱,无活链路时丢弃,由调用方的超时/重试兜底。
    final delivered = _pushLive(peerId, env);
    final rc = _rendezvous;
    if (rc != null && rc.connected && _mailboxSafe(env)) {
      unawaited(rc.pushMailbox(peerId, env.writeToBuffer()));
    }
    return delivered;
  }

  /// 尝试经活 sink 投递;返回是否投出。
  bool _pushLive(String peerId, pb.Envelope env) {
    final set = _sinks[peerId];
    if (set == null || set.isEmpty) return false;
    // 同一设备可能有双向两条链路:每个信封只投递一条(避免有状态信封重复
    // 处理),优先最新注册的链路(对端重连后新链路后注册,旧链路拆除有竞态)。
    final sinks = set.toList();
    for (final sink in sinks.reversed) {
      try {
        sink.add(env);
        return true;
      } catch (_) {}
    }
    return false;
  }

  // ---------------------------------------------------- 半开链路空闲清扫

  /// peerId → 最后收到该对端任何信封的时刻(ms)。
  final _peerLastRecv = <String, int>{};
  Timer? _idleSweepTimer;

  /// 链路无来信判定半开的阈值。健康链路上双向心跳(15s)+ 回执,
  /// 间隔远小于此值;超过即视为半开死链(对端已下线而 TCP 未感知)。
  static const _peerIdleMs = 40 * 1000;

  /// 对端距上次来信的空闲毫秒数(无记录返回超大值)。
  int peerIdleMs(String peerId) {
    final last = _peerLastRecv[peerId];
    if (last == null) return 1 << 40;
    return DateTime.now().millisecondsSinceEpoch - last;
  }

  void _startIdleSweep() {
    _idleSweepTimer ??= Timer.periodic(const Duration(seconds: 15), (_) {
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final peerId in _sinks.keys.toList()) {
        final last = _peerLastRecv[peerId];
        // 从未有过来信的新链路:注册时已埋了起点,同样适用超时判定。
        if (last != null && now - last <= _peerIdleMs) continue;
        forceDisconnect(peerId);
      }
    });
  }

  /// 信封是否可安全进离线邮箱(幂等 + 尺寸可控)。
  bool _mailboxSafe(pb.Envelope env) {
    switch (env.whichPayload()) {
      case pb.Envelope_Payload.chat:
      case pb.Envelope_Payload.chatDeleted:
      case pb.Envelope_Payload.readReceipt:
      case pb.Envelope_Payload.reaction:
      case pb.Envelope_Payload.groupSync:
      case pb.Envelope_Payload.profileUpdate:
      case pb.Envelope_Payload.clipboard:
        return env.writeToBuffer().length <= 128 * 1024;
      default:
        return false;
    }
  }

  /// 处理来自对端的信封(两个方向共用)。
  void _handleIncoming(Peer peer, pb.Envelope env) {
    final peerId = peer.deviceId;
    _peerLastRecv[peerId] = DateTime.now().millisecondsSinceEpoch;
    // 在线判定的权威时刻:收到该对端第一个信封(Hello/心跳/任何数据)
    // 才上报在线——此刻 TCP+TLS+鉴权确已完成。
    if (_sinks[peerId]?.isNotEmpty == true &&
        !_announcedOnline.contains(peerId)) {
      _announcedOnline.add(peerId);
      _events.add(PeerStatusChanged(peerId, true));
    }
    switch (env.whichPayload()) {
      case pb.Envelope_Payload.hello:
        _handleHello(peer, env.hello);
      case pb.Envelope_Payload.chat:
        _applyChat(peer, env.chat);
      case pb.Envelope_Payload.chatDeleted:
        _applyDelete(peer, env.chatDeleted);
      case pb.Envelope_Payload.clipboard:
        _events.add(ClipboardReceived(peerId, env.clipboard.text));
      case pb.Envelope_Payload.fileCancel:
        _events.add(FileCancelled(peerId, env.fileCancel.fileId));
      case pb.Envelope_Payload.syncAck:
        _applyPeerCursor(peerId, env.syncAck.appliedPeerSeq.toInt());
      case pb.Envelope_Payload.fileFetch:
        _events.add(
          FileFetchRequested(
            peerId,
            env.fileFetch.fileId,
            env.fileFetch.offset.toInt(),
            env.fileFetch.attempt,
          ),
        );
      case pb.Envelope_Payload.fileData:
        _events.add(FileDataReceived(peerId, env.fileData));
      case pb.Envelope_Payload.fileDataAck:
        _events.add(
          FileDataAcked(
            peerId,
            env.fileDataAck.fileId,
            env.fileDataAck.ackedOffset.toInt(),
          ),
        );
      case pb.Envelope_Payload.callOffer:
        _events.add(CallOfferReceived(peerId, env.callOffer));
      case pb.Envelope_Payload.callAnswer:
        _events.add(CallAnswerReceived(peerId, env.callAnswer));
      case pb.Envelope_Payload.callCandidate:
        _events.add(CallCandidateReceived(peerId, env.callCandidate));
      case pb.Envelope_Payload.callEnd:
        _events.add(CallEndReceived(peerId, env.callEnd));
      case pb.Envelope_Payload.groupSync:
        _applyGroupSync(peerId, env.groupSync);
      case pb.Envelope_Payload.readReceipt:
        _applyReadReceipt(peerId, env.readReceipt);
      case pb.Envelope_Payload.reaction:
        _applyReaction(peerId, env.reaction);
      case pb.Envelope_Payload.profileUpdate:
        if (env.profileUpdate.deviceName.isNotEmpty ||
            env.profileUpdate.avatarPng.isNotEmpty) {
          _advanceCursor(peerId, env.profileUpdate.opSeq);
          onProfileUpdate?.call(peerId, env.profileUpdate);
        }
      case pb.Envelope_Payload.linkAuth:
        break; // 外部链路鉴权在 attach 前由调用方完成,此处忽略
      case pb.Envelope_Payload.noop:
        // 序号占位(发送方的墓碑已过期):只推进游标,无业务动作。
        _advanceCursor(peerId, env.noop.opSeq);
      case pb.Envelope_Payload.unpairNotice:
        // 对端解绑通知:清本地信任/会话并落墓碑(幂等)。
        if (peerId == env.unpairNotice.deviceId) {
          onUnpairNotice?.call(peerId);
        }
      case pb.Envelope_Payload.heartbeat:
        // 心跳回执:让单向会话(仅一侧拨出)的两端都能看到活性,
        // 空闲清扫不会误杀健康链路。回执不再回,无循环。
        if (!env.heartbeat.reply) {
          _push(
            peerId,
            pb.Envelope(
              id: const Uuid().v4(),
              heartbeat: pb.Heartbeat(atMs: env.heartbeat.atMs, reply: true),
            ),
          );
        }
      case pb.Envelope_Payload.fileOffer:
      case pb.Envelope_Payload.fileAnswer:
      case pb.Envelope_Payload.notSet:
        break; // 文件拉取走 TransferService,此处无需处理
    }
  }

  // ---------------------------------------------------- 外部传输链路

  /// 已 attach 的外部链路 sink → 其入向订阅(清理用)。
  final _externalSubs =
      <StreamController<pb.Envelope>, StreamSubscription<pb.Envelope>>{};

  /// 外部链路 sink → 对端 peerId(拆除时注销用)。
  final _extPeerOf = <StreamController<pb.Envelope>, String>{};

  /// 外部链路(WebRTC)活性跟踪:按【链路】记账,不是按 peer——
  /// 这样 gRPC 流量不会给僵死的 WebRTC 链路"续命",看门狗也只拆除
  /// 僵死的外部链路本身,不会误杀健康的 gRPC 链路。
  final _extLastRecv = <StreamController<pb.Envelope>, int>{};
  final _extHeartbeatSeen = <StreamController<pb.Envelope>, bool>{};
  final _extEverRecv = <StreamController<pb.Envelope>, bool>{};
  Timer? _extHeartbeatTimer;
  Timer? _extWatchdogTimer;

  /// 无来信判定僵死阈值:2 分钟。手机退后台时系统冻结 Dart 定时器,
  /// 心跳停发可达分钟级;阈值过短会造成在线状态反复横跳。
  /// (前提仍是"对端发过心跳"才判定,旧版对端不受影响。)
  static const _extStaleMs = 120 * 1000;

  void _noteIncoming(StreamController<pb.Envelope> sink, pb.Envelope env) {
    _extLastRecv[sink] = DateTime.now().millisecondsSinceEpoch;
    _extEverRecv[sink] = true;
    if (env.whichPayload() == pb.Envelope_Payload.heartbeat) {
      _extHeartbeatSeen[sink] = true;
    }
  }

  void _startExtTimers() {
    _extHeartbeatTimer ??= Timer.periodic(heartbeatInterval, (_) {
      for (final sink in _externalSubs.keys.toList()) {
        try {
          sink.add(
            pb.Envelope(
              id: const Uuid().v4(),
              heartbeat: pb.Heartbeat(
                atMs: Int64(DateTime.now().millisecondsSinceEpoch),
              ),
            ),
          );
        } catch (_) {}
      }
    });
    _extWatchdogTimer ??= Timer.periodic(const Duration(seconds: 10), (_) {
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final sink in _externalSubs.keys.toList()) {
        final sawHeartbeat = _extHeartbeatSeen[sink] ?? false;
        final everRecv = _extEverRecv[sink] ?? false;
        // 旧版对端不发心跳:只要收到过任何数据即跳过判定(兼容)。
        if (!sawHeartbeat && everRecv) continue;
        // 从未收到过数据的链路:僵死与否都无法区分,超时即拆
        // (对端在 attach 前崩溃的场景,否则在线徽标永远卡住)。
        final last = _extLastRecv[sink];
        if (last == null || now - last <= _extStaleMs) continue;
        // 判死:只拆除这条僵死的外部链路(触发其重连),其他链路不动。
        _extHeartbeatSeen.remove(sink);
        _extLastRecv.remove(sink);
        _extEverRecv.remove(sink);
        final peerId = _extPeerOf.remove(sink);
        final sub = _externalSubs.remove(sink);
        unawaited(sub?.cancel() ?? Future.value());
        if (peerId != null) _unregisterSink(peerId, sink);
        unawaited(sink.close());
      }
    });
  }

  void _stopExtTimers() {
    _extHeartbeatTimer?.cancel();
    _extHeartbeatTimer = null;
    _extWatchdogTimer?.cancel();
    _extWatchdogTimer = null;
    _extLastRecv.clear();
    _extHeartbeatSeen.clear();
    _extEverRecv.clear();
  }

  /// 外部传输层(WebRTC DataChannel 等)注册一条到 [peerId] 的信封链路。
  ///
  /// 前置条件(调用方保证):链路已加密且对端 LinkAuth 已校验通过。
  /// 返回的 sink 用于向对端【发送】信封;[incoming] 为对端来的信封流。
  /// 注册后自动发送 Hello 触发双向 op 补发。
  StreamController<pb.Envelope> attachExternalTransport(
    String peerId,
    Stream<pb.Envelope> incoming,
  ) {
    final peer = store.getPeer(peerId);
    if (peer == null) {
      throw StateError('attachExternalTransport: unknown peer $peerId');
    }
    final sink = StreamController<pb.Envelope>();
    _extPeerOf[sink] = peerId;
    _extLastRecv[sink] = DateTime.now().millisecondsSinceEpoch;
    _extEverRecv[sink] = false;
    final sub = incoming.listen(
      (env) {
        _noteIncoming(sink, env);
        _handleIncoming(peer, env);
      },
      onError: (_) => detachExternalTransport(peerId, sink),
      onDone: () => detachExternalTransport(peerId, sink),
    );
    _externalSubs[sink] = sub;
    _registerSink(peerId, sink);
    _startExtTimers();
    sink.add(buildHello(peerId));
    return sink;
  }

  /// 断开并注销外部链路。
  void detachExternalTransport(
    String peerId,
    StreamController<pb.Envelope> sink,
  ) {
    final sub = _externalSubs.remove(sink);
    _extPeerOf.remove(sink);
    _extLastRecv.remove(sink);
    _extHeartbeatSeen.remove(sink);
    _extEverRecv.remove(sink);
    unawaited(sub?.cancel() ?? Future.value());
    _unregisterSink(peerId, sink);
    unawaited(sink.close());
  }

  /// 向指定对端发送信封(供 TransferManager 等内部模块使用)。
  /// 返回是否经活链路投出;文件拉取/数据帧不走离线邮箱,
  /// 返回 false 即本次未送达,调用方应重试或明确报错。
  bool sendEnvelope(String peerId, pb.Envelope env) => _push(peerId, env);

  /// 重放本端 ops(对端重连补发)。入库时 op_seq 未知,此处按分配的
  /// seq 回填,保证对端游标能推进、ACK 能回流、ops 能压缩。
  void _replayOps(Peer peer, int sinceSeq) {
    final ops = store.opsSince(peer.deviceId, sinceSeq);
    for (final op in ops) {
      pb.Envelope env;
      if (op.type == Op.typeMsg) {
        final chat = pb.ChatMessage.fromBuffer(op.payload);
        chat.opSeq = Int64(op.seq);
        env = pb.Envelope(id: const Uuid().v4(), chat: chat);
      } else if (op.type == Op.typeGroup) {
        final gs = pb.GroupSync.fromBuffer(op.payload);
        env = pb.Envelope(
          id: const Uuid().v4(),
          groupSync: gs..opSeq = Int64(op.seq),
        );
      } else if (op.type == Op.typeProfile) {
        final pu = pb.ProfileUpdate.fromBuffer(op.payload);
        env = pb.Envelope(
          id: const Uuid().v4(),
          profileUpdate: pu..opSeq = Int64(op.seq),
        );
      } else if (op.type == Op.typeReaction) {
        final ru = pb.ReactionUpdate.fromBuffer(op.payload);
        env = pb.Envelope(
          id: const Uuid().v4(),
          reaction: ru..opSeq = Int64(op.seq),
        );
      } else if (op.type == Op.typeReceipt) {
        final rr = pb.ReadReceipt.fromBuffer(op.payload);
        env = pb.Envelope(
          id: const Uuid().v4(),
          readReceipt: rr..opSeq = Int64(op.seq),
        );
      } else if (op.type == Op.typeNoop) {
        // 过期墓碑占位:只推进对端游标。
        env = pb.Envelope(
          id: const Uuid().v4(),
          noop: pb.Noop(opSeq: Int64(op.seq)),
        );
      } else {
        final del = pb.ChatDeleted.fromBuffer(op.payload);
        env = pb.Envelope(
          id: const Uuid().v4(),
          chatDeleted: pb.ChatDeleted(
            opSeq: Int64(op.seq),
            msgIds: del.msgIds,
            clearAll: del.clearAll,
            convPeer: del.convPeer,
            groupId: del.groupId,
          ),
        );
      }
      _push(peer.deviceId, env);
    }
  }

  /// 处理对端 Hello:纪元校验 + 游标钳制 + 按游标重放我方 ops。
  void _handleHello(Peer peer, pb.Hello hello) {
    final peerId = peer.deviceId;
    var cursor = hello.appliedPeerSeq.toInt();
    final epoch = hello.epoch.toInt();
    // epoch=0:旧版本对端,无纪元概念,旧行为不重置。
    // epoch<0:非法值,同样忽略(随机纪元恒为正)。
    if (epoch > 0) {
      final stored = store.getPeer(peerId)?.peerEpoch ?? 0;
      if (stored == 0) {
        // 首次见到该对端的纪元(存量升级):只记录,不重置——
        // 既有游标是真实同步进度,清零只会造成无谓全量重放。
        store.setPeerEpoch(peerId, epoch);
      } else if (stored != epoch) {
        // 对端已重装/清库:其序号空间从 1 重新开始,我方旧游标
        // (myAppliedSeq)会让新 op 全部被当作已应用而永不 ACK;
        // 对端回报的 appliedPeerSeq 亦不可信(新库未应用我方任何
        // op),按 0 处理并全量重放我方 ops。
        store.setMyAppliedSeq(peerId, 0);
        store.setPeerAppliedSeq(peerId, 0);
        _appliedOps.remove(peerId);
        store.setPeerEpoch(peerId, epoch);
        cursor = 0;
        // 回发我方 Hello(游标已清零):请对端从 0 重放它的新 ops,
        // 否则它按我先前 Hello 的旧游标只补发尾部,新序号段丢失。
        _push(peerId, buildHello(peerId));
      }
    }
    final clamped = _applyPeerCursor(peerId, cursor);
    _replayOps(peer, clamped);
  }

  /// 应用对端回报的游标(Hello/SyncAck 共用),返回钳制后的游标。
  /// 越界游标(负数或超过我已发最大 seq)整体不采信:不记录、
  /// 不压缩 ops、不标记送达——诚实对端不可能应用我未发出的 seq,
  /// 采信超大游标等于让伪造/错位回报删光未确认 op 造成丢信。
  /// 重放仍按钳制值进行(负数→全量重放,幂等无害)。
  int _applyPeerCursor(String peerId, int cursor) {
    final clamped = store.clampPeerCursor(peerId, cursor);
    if (cursor >= 0 && cursor == clamped) {
      store.setPeerAppliedSeq(peerId, cursor);
      store.compactOps(peerId, cursor);
      _markDelivered(peerId, cursor);
    }
    return clamped;
  }

  bool _isGroupMember(String groupId, String deviceId) =>
      store.getGroup(groupId)?.memberIds.contains(deviceId) ?? false;

  void _applyChat(Peer peer, pb.ChatMessage chat) {
    final peerId = peer.deviceId;
    // 入向授权(校验失败丢弃业务但推进游标+ACK,防毒丸卡死):
    //  - convPeer 指向第三方会话 = 多设备镜像,只接受我的自设备转发;
    //  - sender 冒充他人时,只接受自设备镜像,或群内成员经群成员
    //    信封送达(群扇出/镜像的合法形态)。
    // 否则任一已配对设备可伪造他人消息,或往任意会话注入消息。
    final fromSelf = store.isSelfDevice(peerId);
    final convPeerForged =
        chat.convPeer.isNotEmpty && chat.convPeer != peerId && !fromSelf;
    final senderForged =
        chat.sender.isNotEmpty &&
        chat.sender != peerId &&
        !fromSelf &&
        !(chat.groupId.isNotEmpty &&
            _isGroupMember(chat.groupId, chat.sender) &&
            _isGroupMember(chat.groupId, peerId));
    if (convPeerForged || senderForged) {
      _advanceCursor(peerId, chat.opSeq);
      return;
    }
    // 原作者:镜像/群消息显式携带,普通 1:1 即信封发送者。
    final senderId = chat.sender.isEmpty ? peerId : chat.sender;

    Message msg;
    String convKey; // 事件里标识会话(群 ID 或对方设备 ID)
    if (chat.groupId.isNotEmpty) {
      // 群消息:落群会话。
      final convId = Group.convIdOf(chat.groupId);
      store.ensureConversation(convId, chat.groupId);
      convKey = chat.groupId;
      msg = Message(
        msgId: chat.msgId,
        convId: convId,
        senderId: senderId,
        lamport: chat.lamport.toInt(),
        createdAtMs: chat.createdAtMs.toInt(),
        kind: chat.kind,
        text: chat.text,
        fileId: chat.fileId.isEmpty ? null : chat.fileId,
        fileName: chat.fileName.isEmpty ? null : chat.fileName,
        fileSize: chat.fileSize == Int64.ZERO ? null : chat.fileSize.toInt(),
        fileSha256: chat.fileSha256.isEmpty ? null : chat.fileSha256,
        durationMs: chat.durationMs,
        fileState: Message.hasFilePayload(chat.kind)
            ? Message.fileStatePending
            : 0,
        entities: chat.entities,
        expireAfterSec: chat.expireAfterSec,
        albumId: chat.albumId,
        spoiler: chat.spoiler,
        edited: chat.edited,
      );
    } else {
      // 多设备镜像:conv_peer 指明会话实际属于哪个对方设备。
      final convPeer = chat.convPeer.isEmpty ? peerId : chat.convPeer;
      final convId = Store.convIdFor(identity.deviceId, convPeer);
      store.ensureConversation(convId, convPeer);
      convKey = convPeer;
      msg = Message(
        msgId: chat.msgId,
        convId: convId,
        senderId: senderId,
        lamport: chat.lamport.toInt(),
        createdAtMs: chat.createdAtMs.toInt(),
        kind: chat.kind,
        text: chat.text,
        fileId: chat.fileId.isEmpty ? null : chat.fileId,
        fileName: chat.fileName.isEmpty ? null : chat.fileName,
        fileSize: chat.fileSize == Int64.ZERO ? null : chat.fileSize.toInt(),
        fileSha256: chat.fileSha256.isEmpty ? null : chat.fileSha256,
        durationMs: chat.durationMs,
        fileState: Message.hasFilePayload(chat.kind)
            ? Message.fileStatePending
            : 0,
        entities: chat.entities,
        expireAfterSec: chat.expireAfterSec,
        albumId: chat.albumId,
        spoiler: chat.spoiler,
        edited: chat.edited,
      );
    }
    store.observeLamport(msg.convId, msg.lamport);
    // 编辑更新:同 msg_id 已存在且 edited 标记 → 覆盖正文/entities,
    // 不新增消息;原作者校验已在上方 sender 授权完成。
    if (chat.edited && store.getMessage(chat.msgId) != null) {
      store.updateMessageText(chat.msgId, chat.text, chat.entities);
      _advanceCursor(peerId, chat.opSeq);
      _events.add(MessageStateChanged(chat.msgId));
      return;
    }
    final isNew = store.insertMessage(msg);
    _advanceCursor(peerId, chat.opSeq);
    if (isNew) {
      _events.add(MessageAdded(convKey, msg));
      if (Message.hasFilePayload(msg.kind)) {
        // 群文件:向原作者(信封对端或显式 sender)拉取。
        _events.add(
          FileMessageArrived(
            senderId == identity.deviceId ? peerId : senderId,
            msg,
          ),
        );
      }
      // 入向镜像:收到的原始 1:1 / 群消息同步给"我的设备"。
      // 镜像来自自设备时不再二次转发,防止多端回环。
      if ((chat.groupId.isNotEmpty || chat.convPeer.isEmpty) &&
          !store.isSelfDevice(peerId) &&
          store.selfPeers().isNotEmpty) {
        final mirror = pb.ChatMessage(
          msgId: chat.msgId,
          lamport: chat.lamport,
          createdAtMs: chat.createdAtMs,
          kind: chat.kind,
          text: chat.text,
          fileId: chat.fileId,
          fileName: chat.fileName,
          fileSize: chat.fileSize,
          fileSha256: chat.fileSha256,
          durationMs: chat.durationMs,
          groupId: chat.groupId,
          convPeer: chat.groupId.isEmpty ? peerId : '',
          sender: senderId,
        );
        for (final self in store.selfPeers()) {
          if (self.deviceId == peerId) continue;
          final seq = store.appendOp(
            self.deviceId,
            Op.typeMsg,
            (mirror..opSeq = Int64.ZERO).writeToBuffer(),
          );
          _push(
            self.deviceId,
            pb.Envelope(
              id: const Uuid().v4(),
              chat: mirror.deepCopy()..opSeq = Int64(seq),
            ),
          );
        }
      }
      // 群消息中继:成员 C 不在线时可经其他在线成员转达——
      // 本实现所有成员两两直连,无需中继,跳过。
    }
  }

  void _applyDelete(Peer peer, pb.ChatDeleted del) {
    final peerId = peer.deviceId;
    // 入向授权(同 _applyChat:失败丢弃业务、推进游标):
    //  - 群删除(含 clearAll)只接受群成员或我的自设备;
    //  - convPeer 指向第三方会话的删除是镜像,只接受自设备。
    // 否则任一已配对设备可清空/删除不属于它的群或会话。
    final fromSelf = store.isSelfDevice(peerId);
    final groupForged =
        del.groupId.isNotEmpty &&
        !fromSelf &&
        !_isGroupMember(del.groupId, peerId);
    final convPeerForged =
        del.convPeer.isNotEmpty && del.convPeer != peerId && !fromSelf;
    if (groupForged || convPeerForged) {
      _advanceCursor(peerId, del.opSeq);
      return;
    }
    String convKey;
    if (del.groupId.isNotEmpty) {
      convKey = del.groupId;
      final convId = Group.convIdOf(del.groupId);
      if (del.clearAll) {
        store.clearConversation(convId);
      } else {
        store.deleteMessages(convId, del.msgIds);
      }
    } else {
      final convPeer = del.convPeer.isEmpty ? peerId : del.convPeer;
      convKey = convPeer;
      final convId = Store.convIdFor(identity.deviceId, convPeer);
      if (del.clearAll) {
        store.clearConversation(convId);
      } else {
        store.deleteMessages(convId, del.msgIds);
      }
    }
    _advanceCursor(peerId, del.opSeq);
    _events.add(MessagesDeleted(convKey, del.msgIds, del.clearAll));
    // 入向删除镜像(仅原始 1:1 删除;群删除自带扇出,镜像删除不再转发)。
    if (del.convPeer.isEmpty &&
        del.groupId.isEmpty &&
        !store.isSelfDevice(peerId) &&
        store.selfPeers().isNotEmpty) {
      for (final self in store.selfPeers()) {
        if (self.deviceId == peerId) continue;
        final payload = pb.ChatDeleted(
          msgIds: del.msgIds,
          clearAll: del.clearAll,
          convPeer: peerId,
        );
        final seq = store.appendOp(
          self.deviceId,
          Op.typeDelete,
          (payload..opSeq = Int64.ZERO).writeToBuffer(),
        );
        _push(
          self.deviceId,
          pb.Envelope(
            id: const Uuid().v4(),
            chatDeleted: pb.ChatDeleted(
              opSeq: Int64(seq),
              msgIds: del.msgIds,
              clearAll: del.clearAll,
              convPeer: peerId,
            ),
          ),
        );
      }
    }
  }

  /// 本端已应用的对端 op 序号集合(用于连续前缀判定;重启后靠
  /// myAppliedSeq 与对端重放重建,空洞会随重放补上)。
  final _appliedOps = <String, Set<int>>{};

  /// 推进"我已应用对方 op"游标并回 ACK(供对端压缩 ops)。
  /// 只对【连续前缀】推进:出现空洞(seq 跳号)时游标停在空洞前,
  /// 对端重放会补上缺失 seq——否则跳号 ACK 会让对端把空洞前的
  /// 消息一并压缩删除,造成永久丢信。
  void _advanceCursor(String peerId, Int64 opSeq) {
    if (opSeq == Int64.ZERO) return;
    final seq = opSeq.toInt();
    final peer = store.getPeer(peerId);
    if (peer == null || seq <= peer.myAppliedSeq) return;
    final set = _appliedOps.putIfAbsent(peerId, () => <int>{});
    set.add(seq);
    var prefix = peer.myAppliedSeq;
    while (set.contains(prefix + 1)) {
      prefix++;
    }
    if (prefix > peer.myAppliedSeq) {
      store.setMyAppliedSeq(peerId, prefix);
      // 已连续确认的序号无需永久留在集合中;只保留未来的乱序空洞。
      // 旧版全量累积,长跑会话会无界增长。
      set.removeWhere((applied) => applied <= prefix);
      _push(
        peerId,
        pb.Envelope(
          id: const Uuid().v4(),
          syncAck: pb.SyncAck(appliedPeerSeq: Int64(prefix)),
        ),
      );
    } else if (seq > prefix + 1) {
      // 检测到空洞:主动发 Hello 请对端按当前游标重放,尽快补洞,
      // 不必等下一次重连。
      _push(
        peerId,
        pb.Envelope(
          id: const Uuid().v4(),
          hello: pb.Hello(
            appliedPeerSeq: Int64(prefix),
            epoch: Int64(store.localEpoch),
          ),
        ),
      );
    }
  }

  /// 解绑后清理该 peer 的内存游标状态。
  /// 否则未来重新配对同一 deviceId 时,旧的乱序序号可能污染新游标。
  void resetPeerSyncState(String peerId) {
    _appliedOps.remove(peerId);
  }

  pb.ChatMessage _chatToProto(Message m, {int? opSeq}) => pb.ChatMessage(
    msgId: m.msgId,
    opSeq: Int64(opSeq ?? 0),
    lamport: Int64(m.lamport),
    createdAtMs: Int64(m.createdAtMs),
    kind: m.kind,
    text: m.text,
    fileId: m.fileId ?? '',
    fileName: m.fileName ?? '',
    fileSize: Int64(m.fileSize ?? 0),
    fileSha256: m.fileSha256 ?? '',
    durationMs: m.durationMs,
    entities: m.entities,
    expireAfterSec: m.expireAfterSec,
    albumId: m.albumId,
    spoiler: m.spoiler,
    edited: m.edited,
  );

  /// 供会话内部使用:连出通道打开时发送 Hello。
  pb.Envelope buildHello(String peerId) {
    final peer = store.getPeer(peerId);
    return pb.Envelope(
      id: const Uuid().v4(),
      hello: pb.Hello(
        appliedPeerSeq: Int64(peer?.myAppliedSeq ?? 0),
        epoch: Int64(store.localEpoch),
      ),
    );
  }

  void registerSessionSink(String peerId, StreamController<pb.Envelope> sink) =>
      _registerSink(peerId, sink);

  void unregisterSessionSink(
    String peerId,
    StreamController<pb.Envelope> sink,
  ) => _unregisterSink(peerId, sink);

  Future<void> dispose() async {
    _idleSweepTimer?.cancel();
    _idleSweepTimer = null;
    _reviveTimer?.cancel();
    _reviveTimer = null;
    _peerLastRecv.clear();
    _announcedOnline.clear();
    // 1) 关闭所有连出会话(客户端侧)。
    for (final s in _sessions.values) {
      s.dispose();
    }
    _sessions.clear();
    await _mailSub?.cancel();
    // 2) 外部链路订阅清理。
    for (final sub in _externalSubs.values) {
      unawaited(sub.cancel());
    }
    _externalSubs.clear();
    _extPeerOf.clear();
    _stopExtTimers();
    // 3) 关闭所有服务端入向 sink,让 channel handler 的 yield* 收尾,
    //    连接才能 finish,server.shutdown() 才不会挂起。
    for (final set in _sinks.values) {
      for (final sink in Set.of(set)) {
        unawaited(sink.close());
      }
    }
    _sinks.clear();
    await _events.close();
  }
}

// ---------------------------------------------------------------------------
// 连出会话:维持到某个可信设备的 Channel 长连接,断线指数退避重连。
// ---------------------------------------------------------------------------

class _OutgoingSession {
  _OutgoingSession({
    required this.engine,
    required this.peer,
    required this.host,
    required this.port,
  });

  final SyncEngine engine;
  final Peer peer;
  final String host;
  final int port;

  PeerChannel? _channel;
  StreamController<pb.Envelope>? _out;
  StreamSubscription<pb.Envelope>? _inSub;
  Timer? _heartbeat;
  Timer? _reconnect;
  Duration _backoff = const Duration(seconds: 1);
  bool _disposed = false;
  bool _open = false;

  /// 建连中:已发起 RPC 但还没收到对端任何信封。
  /// 不能把它当成 open(否则保存失败计数、退避永不生效),
  /// 也不能当成空闲(否则发现层每次宣告都会重建会话)。
  bool _connecting = false;

  /// 连续建连失败次数(成功一次即清零)。
  int _consecutiveFails = 0;

  /// 连续失败超限后放弃自动重连(等发现层刷新地址复活)。
  /// 无限重试会在发现超时窗口内制造 4-5 次"在线→离线"闪跳。
  static const _maxConsecutiveFails = 3;

  bool get gaveUp => _consecutiveFails >= _maxConsecutiveFails;

  bool get isOpen => _open;

  /// 打开中或建连中(发现层刷新地址时不应重建)。
  bool get isBusy => _open || _connecting;

  void start() => unawaited(_connect());

  Future<void> _connect() async {
    if (_disposed) return;
    _connecting = true;
    _channel = PeerChannel.connect(
      host: host,
      port: port,
      pinnedFingerprint: peer.certFingerprint,
      selfCertPem: engine.identity.certPem,
    );
    final out = StreamController<pb.Envelope>();
    _out = out;

    try {
      final client = pbg.SyncServiceClient(_channel!.channel);
      final responses = client.channel(
        out.stream,
        options: CallOptions(
          metadata: Auth.metadata(engine.identity.deviceId, peer.token),
        ),
      );
      var gotData = false;
      _inSub = responses.listen(
        (env) {
          // 在线/可写状态的权威时刻:收到对端第一个信封。
          // gRPC 返回 stream 只代表"发起了调用",TCP+TLS 可能还没建立。
          if (!gotData) {
            gotData = true;
            _connecting = false;
            _open = true;
            _consecutiveFails = 0;
            _backoff = const Duration(seconds: 1);
            _startHeartbeat(out);
          }
          engine._handleIncoming(peer, env);
        },
        onError: (Object e) => _onClosed(
          fatal: e is GrpcError && e.code == StatusCode.unauthenticated,
        ),
        onDone: () => _onClosed(),
        cancelOnError: true,
      );
      engine.registerSessionSink(peer.deviceId, out);
      out.add(engine.buildHello(peer.deviceId));
    } catch (_) {
      _onClosed();
    }
  }

  void _startHeartbeat(StreamController<pb.Envelope> out) {
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(engine.heartbeatInterval, (_) {
      if (_open && !out.isClosed) {
        out.add(
          pb.Envelope(
            id: const Uuid().v4(),
            heartbeat: pb.Heartbeat(
              atMs: Int64(DateTime.now().millisecondsSinceEpoch),
            ),
          ),
        );
      }
    });
  }

  /// 通道关闭清理。幂等。[fatal] 为 true 时(如对端已解绑)不再重连。
  void _onClosed({bool fatal = false}) {
    if (_disposed) return;
    if (fatal) _disposed = true;
    final wasOpen = _open;
    _open = false;
    _connecting = false;
    if (wasOpen) {
      _consecutiveFails = 0; // 曾真正连上过:重新计数
    } else {
      _consecutiveFails++;
    }
    _heartbeat?.cancel();
    _heartbeat = null;
    final out = _out;
    _out = null;
    if (out != null) {
      engine.unregisterSessionSink(peer.deviceId, out);
      unawaited(out.close());
    }
    unawaited(_inSub?.cancel() ?? Future.value());
    _inSub = null;
    unawaited(_channel?.shutdown() ?? Future.value());
    _channel = null;
    if (gaveUp) return; // 放弃:等发现层刷新地址再复活
    if (wasOpen || !fatal) {
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (_disposed || (_reconnect?.isActive ?? false)) return;
    _reconnect = Timer(_backoff, () {
      _backoff = _backoff * 2 > SyncEngine._maxBackoff
          ? SyncEngine._maxBackoff
          : _backoff * 2;
      unawaited(_connect());
    });
  }

  void dispose() {
    _disposed = true;
    _reconnect?.cancel();
    _heartbeat?.cancel();
    _open = false;
    final out = _out;
    _out = null;
    if (out != null) {
      engine.unregisterSessionSink(peer.deviceId, out);
      unawaited(out.close());
    }
    unawaited(_inSub?.cancel() ?? Future.value());
    _inSub = null;
    unawaited(_channel?.shutdown() ?? Future.value());
    _channel = null;
  }
}
