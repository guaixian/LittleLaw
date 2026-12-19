import 'dart:async';
import 'dart:io';

import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';
import 'package:uuid/uuid.dart';

import '../generated/littlelaw.pb.dart' as pb;
import '../generated/littlelaw.pbgrpc.dart' as pbg;
import '../crypto/file_vault.dart';
import '../identity/identity.dart';
import '../store/store.dart';
import '../sync/sync_engine.dart';
import '../transport/auth.dart';
import '../transport/transport.dart';
import '../util.dart';
import '../worker/crypto_worker.dart';

/// 传输进度事件(UI 进度条)。
class TransferProgress {
  TransferProgress({
    required this.fileId,
    required this.msgId,
    required this.peerId,
    required this.fileName,
    required this.totalBytes,
    required this.doneBytes,
    required this.direction,
    required this.state,
    this.error,
    this.via = '',
  });

  static const stateRunning = 'running';
  static const stateDone = 'done';
  static const stateFailed = 'failed';
  static const stateCancelled = 'cancelled';

  static const directionSend = 'send';
  static const directionReceive = 'receive';

  final String fileId;
  final String msgId;
  final String peerId;
  final String fileName;
  final int totalBytes;
  final int doneBytes;
  final String direction;
  final String state;
  final String? error;

  /// 实际数据路径:'grpc'=直连拉取,'envelope'=信封回退(中继/慢链路
  /// 场景)。UI 据此提示用户当前链路质量。
  final String via;
}

/// 文件传输管理:拉取式数据面。
///
/// 模型:发送方提交文件消息(元数据)后,文件本体由【接收方主动拉取】——
/// 接收方调对端 TransferService.FetchFile(file_id, offset),offset 取
/// 本地 .part 文件大小,天然断点续传。整包 SHA-256 校验后落盘重命名。
class TransferManager extends pbg.TransferServiceBase {
  TransferManager({
    required this.identity,
    required this.store,
    required this.sync,
    required this.inboxDir,
    this.chunkSize = 1 << 20, // 1 MiB
    this.autoAcceptFiles = true,
    this.vault,
    this.envelopeStallTimeout = const Duration(seconds: 30),
    this.envelopeMaxRetries = 3,
    this.envelopeRetryDelay = const Duration(seconds: 2),
  });

  final Identity identity;
  final Store store;
  final SyncEngine sync;
  final String inboxDir;

  /// 落盘加密(非空时收到的文件以 .llenc 密文存放,按设备/类型分目录)。
  final FileVault? vault;

  /// 单帧大小(gRPC 数据面)。
  final int chunkSize;

  /// 信封式数据面单帧数据量。必须给 Envelope/FileData 的 protobuf
  /// 开销(fileId、信封 id、偏移等约百字节)留余量:整帧须小于
  /// WebRTC DataChannel 常见的 64KiB 消息上限。旧值数据恰好 64KiB,
  /// 加开销后整帧超限,在部分平台(iOS/Chrome 系 libwebrtc)会被
  /// 静默丢弃甚至关闭通道——表现为"中继传输后直接失败"。
  static const envelopeChunkSize = 48 * 1024;

  /// 信封路停滞判定:无数据超过此时长即断点重发拉取请求。
  final Duration envelopeStallTimeout;

  /// 信封路停滞/未投递时自动重试次数(断点续传,不从头来)。
  final int envelopeMaxRetries;

  /// 信封路重试间隔(等链路恢复/对端重连)。
  final Duration envelopeRetryDelay;

  /// 接收侧单帧上限:防恶意/畸形对端用巨帧撑爆内存。gRPC 发送侧
  /// chunkSize 为 1MiB,留 4 倍余量;信封发送侧 48KiB,留余量且
  /// 兼容旧端 64KiB 数据帧。
  /// 累计字节另以消息声明的 fileSize 为准校验(见 _checkIncomingFrame),
  /// 不设绝对大小上限——任意文件传输,大文件合法。
  static const _maxGrpcFrameBytes = 4 * 1024 * 1024;
  static const _maxEnvelopeFrameBytes = 128 * 1024;

  /// 收到文件消息是否自动开始拉取(false 则由 UI 调 [receiveFile])。
  bool autoAcceptFiles;

  final _progress = StreamController<TransferProgress>.broadcast();
  Stream<TransferProgress> get progress => _progress.stream;

  /// fileId → 发送源路径(本端作为发送方时供 FetchFile 读取)。
  final _sendSources = <String, String>{};

  /// fileId → 拉取任务取消标记。
  final _cancelled = <String>{};

  /// 已随解绑清除的文件。不同于单次 cancel，此标记不能被传输 finally
  /// 移除；它阻止在途校验/收尾在解绑后重新创建附件或消息状态。
  final _purgedFileIds = <String>{};

  /// fileId → 正在进行的拉取任务(去重)。
  final _receiving = <String, Future<void>>{};

  /// fileId → 信封式数据帧暂存(接收侧)。
  final _envelopeData = <String, StreamController<pb.FileData>>{};

  /// 窗口背压:发送侧等待 ACK 状态(在途未确认字节上限)。
  /// 1MiB:旧值 512KB 在跨网/中继链路上限制吞吐;但 4MiB 一次性
  /// 灌入 WebRTC DataChannel 原生发送缓冲,慢中继下易溢出丢帧/断通道。
  /// 1MiB 在长 RTT 下仍可跑出可观吞吐,且缓冲压力可控。
  static const _ackWindowBytes = 1 * 1024 * 1024;

  /// 供源状态键:(peerId, fileId)。群多成员同时拉同一文件时各供源
  /// 循环独立,互不取代、ACK 不串话。peerId 为 UUID 不含 '|',拼接
  /// 不可碰撞。
  static String _serveKey(String peerId, String fileId) => '$peerId|$fileId';
  final _lastAck = <String, int>{};
  final _ackNotifiers = <String, Completer<void>>{};

  /// 对端取消拉取的供源键集合(只停该 peer 的供源,不波及其他成员)。
  final _serveCancelled = <String>{};

  /// fileId → 当前拉取会话的来源 peer(信封数据帧来源校验用)。
  final _receivingPeer = <String, String>{};

  StreamSubscription<EngineEvent>? _eventSub;
  Timer? _recoveryTimer;
  bool _disposed = false;

  void start() {
    Directory(inboxDir).createSync(recursive: true);
    _eventSub = sync.events.listen((e) {
      if (e is FileMessageArrived && autoAcceptFiles) {
        unawaited(receiveFile(e.peerId, e.message));
      } else if (e is FileCancelled) {
        // 只停对该 peer 的供源(群里一人取消不杀其他成员的拉取);
        // 若本端正从该 peer 拉取同一文件,则同时取消本端接收。
        final key = _serveKey(e.peerId, e.fileId);
        _serveCancelled.add(key);
        _ackNotifiers.remove(key)?.complete();
        if (_receivingPeer[e.fileId] == e.peerId) {
          _cancelled.add(e.fileId);
        }
      } else if (e is FileFetchRequested) {
        unawaited(_serveEnvelopeFetch(e));
      } else if (e is FileDataReceived) {
        // 来源校验:只接受当前拉取会话 peer 的帧,防群内其他成员
        // (或迟到的旧源)注入错位数据污染 .part。
        if (_receivingPeer[e.data.fileId] == e.peerId) {
          _envelopeData[e.data.fileId]?.add(e.data);
        }
      } else if (e is FileDataAcked) {
        // 窗口背压:更新该 peer 已落盘偏移,唤醒其供源节奏等待。
        // (事件不带 attempt,同 peer 重试的迟到 ACK 靠单调递增吸收。)
        final key = _serveKey(e.peerId, e.fileId);
        final cur = _lastAck[key] ?? 0;
        if (e.ackedOffset > cur) _lastAck[key] = e.ackedOffset;
        _ackNotifiers.remove(key)?.complete();
      } else if (e is PeerStatusChanged && e.online && autoAcceptFiles) {
        // 重启后若发送者当时离线,启动扫描会跳过;上线时补一次续传。
        unawaited(
          Future<void>.delayed(
            const Duration(seconds: 1),
            () => _recoverPeerReceives(e.peerId),
          ),
        );
      }
    });
    // 进程被杀/崩溃后残留的 transferring 不会再有实时事件:
    // 等发现/会话就绪后按 .part 续传,避免永久卡在"传输中"。
    _recoveryTimer?.cancel();
    _recoveryTimer = Timer(
      const Duration(seconds: 8),
      _recoverInterruptedReceives,
    );
  }

  void _recoverPeerReceives(String peerId) {
    if (_disposed || !autoAcceptFiles) return;
    final seen = <String>{};
    for (final state in const [
      Message.fileStateTransferring,
      Message.fileStatePending,
    ]) {
      for (final msg in store.messagesWithFileState(state)) {
        if (msg.senderId != peerId || !seen.add(msg.msgId)) continue;
        unawaited(receiveFile(peerId, msg));
      }
    }
  }

  void _recoverInterruptedReceives() {
    if (_disposed || !autoAcceptFiles) return;
    final seen = <String>{};
    for (final state in const [
      Message.fileStateTransferring,
      Message.fileStatePending,
    ]) {
      for (final msg in store.messagesWithFileState(state)) {
        if (msg.senderId == identity.deviceId) continue;
        if (!seen.add(msg.msgId)) continue;
        final isGroup = msg.convId.startsWith('g:');
        // 群文件可从其他成员多源拉取,发送者本身不必仍是已配对 peer。
        if (!isGroup && store.getPeer(msg.senderId) == null) continue;
        if (!isGroup && !sync.isOnline(msg.senderId)) {
          // 对方离线:保留待传输,等上线事件再触发(不强行拉)。
          continue;
        }
        unawaited(receiveFile(msg.senderId, msg));
      }
    }
  }

  // ------------------------------------------------------------ 发送侧

  /// 发送群文件:元数据扇出给全体成员,各成员向本机拉取文件本体。
  /// [kind] 缺省按扩展名识别;语音消息传 [Message.kindVoice] + [durationMs]。
  Future<Message> sendGroupFileTo(
    String groupId,
    String filePath, {
    int? kind,
    int durationMs = 0,
    String caption = '',
    String entities = '',
    String albumId = '',
    bool spoiler = false,
    int expireAfterSec = 0,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw ArgumentError('file not found: $filePath');
    }
    final size = await file.length();
    final fileId = const Uuid().v4();
    final hash = await _sha256OfFile(file);
    _sendSources[fileId] = filePath;

    final convId = Group.convIdOf(groupId);
    final msgId = const Uuid().v4();
    final msgKind = kind ?? _kindForPath(filePath);
    final chatMsg = pb.ChatMessage(
      msgId: msgId,
      lamport: Int64(store.nextLamport(convId)),
      createdAtMs: Int64(DateTime.now().millisecondsSinceEpoch),
      kind: msgKind,
      fileId: fileId,
      fileName: file.uri.pathSegments.last,
      fileSize: Int64(size),
      fileSha256: hash,
      durationMs: durationMs,
      groupId: groupId,
      text: caption,
      entities: entities,
      albumId: albumId,
      spoiler: spoiler,
      expireAfterSec: expireAfterSec,
    );
    final msg = await sync.commitGroupFileMessage(groupId, chatMsg);
    // 本端直接标记完成(源文件在本机)。
    store.updateFileState(msgId, Message.fileStateDone, filePath: filePath);
    _emit(
      TransferProgress(
        fileId: fileId,
        msgId: msgId,
        peerId: groupId,
        fileName: chatMsg.fileName,
        totalBytes: size,
        doneBytes: size,
        direction: TransferProgress.directionSend,
        state: TransferProgress.stateDone,
      ),
    );
    return msg;
  }

  /// 发送文件:提交文件消息(同步到对端),之后等对端来拉取。
  /// [kind] 缺省按扩展名识别:图片/视频/普通文件;语音传 [Message.kindVoice]。
  Future<Message> sendFileTo(
    String peerId,
    String filePath, {
    int? kind,
    int durationMs = 0,
    String caption = '',
    String entities = '',
    String albumId = '',
    bool spoiler = false,
    int expireAfterSec = 0,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw ArgumentError('file not found: $filePath');
    }
    final size = await file.length();
    final fileId = const Uuid().v4();
    final hash = await _sha256OfFile(file);
    _sendSources[fileId] = filePath;

    final convId = Store.convIdFor(identity.deviceId, peerId);
    final msgId = const Uuid().v4();
    final msgKind = kind ?? _kindForPath(filePath);
    final chatMsg = pb.ChatMessage(
      msgId: msgId,
      lamport: Int64(store.nextLamport(convId)),
      createdAtMs: Int64(DateTime.now().millisecondsSinceEpoch),
      kind: msgKind,
      fileId: fileId,
      fileName: file.uri.pathSegments.last,
      fileSize: Int64(size),
      fileSha256: hash,
      durationMs: durationMs,
      text: caption,
      entities: entities,
      albumId: albumId,
      spoiler: spoiler,
      expireAfterSec: expireAfterSec,
    );
    final msg = await sync.commitFileMessage(peerId, chatMsg);
    // 本端消息直接标记完成(源文件在本机)。
    store.updateFileState(msgId, Message.fileStateDone, filePath: filePath);
    _emit(
      TransferProgress(
        fileId: fileId,
        msgId: msgId,
        peerId: peerId,
        fileName: chatMsg.fileName,
        totalBytes: size,
        doneBytes: size,
        direction: TransferProgress.directionSend,
        state: TransferProgress.stateDone,
      ),
    );
    return msg;
  }

  // ------------------------------------------------------------ 接收侧

  /// 收件最终路径:按来源(对方设备/群)+ 类型分子目录。
  /// 结构:<inbox>/<设备名_ab12cd>/images|videos|voice|files/<文件名>。
  String _folderFor(Message msg) {
    String owner;
    if (msg.convId.startsWith('g:')) {
      final group = store.getGroup(msg.convId.substring(2));
      owner = 'group-${_sanitize(group?.name ?? msg.convId.substring(2))}';
    } else {
      // 1:1:convId = 'devA:devB',取不是我的那段。
      final parts = msg.convId.split(':');
      final other = (parts.length > 1 && parts.first == identity.deviceId)
          ? parts.last
          : parts.first;
      final peer = store.getPeer(other);
      owner =
          '${_sanitize(peer?.deviceName ?? 'peer')}_${other.length >= 6 ? other.substring(0, 6) : other}';
    }
    final type = switch (msg.kind) {
      Message.kindImage => 'images',
      Message.kindVideo => 'videos',
      Message.kindVoice => 'voice',
      _ => 'files',
    };
    return '$owner/$type';
  }

  static String _sanitize(String name) {
    final cleaned = name
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final safe = cleaned.isEmpty ? 'peer' : cleaned;
    return safe.length > 40 ? safe.substring(0, 40) : safe;
  }

  Future<String> _finalPathFor(Message msg) async {
    final sub = _folderFor(msg);
    // 文件名/fileId 来自对端,必须净化:拒绝分隔符与相对路径片段,
    // 否则恶意文件名可写出收件目录(路径穿越)。
    final safeName = _sanitize(msg.fileName ?? msg.fileId ?? 'file');
    final path = '$inboxDir/$sub/$safeName';
    // 子目录可能首次出现,确保存在(rename 目标父目录缺失会抛错)。
    await File(path).parent.create(recursive: true);
    // 去重必须放到落盘瞬间(_finishReceive)做:并发同名文件在拉取开始
    // 时都查不到目标,会拿到同一个路径,后完成者覆盖先完成者(静默丢文件)。
    return path;
  }

  /// 落盘串行化:同一 isolate 内的接收完成(改名前查重 + 改名/加密)
  /// 必须原子,否则并发同名文件仍会互相覆盖。
  Future<void> _finishLock = Future.value();

  Future<void> _serializedFinish(Future<void> Function() action) {
    final completer = Completer<void>();
    _finishLock = _finishLock.then((_) async {
      try {
        await action();
        completer.complete();
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  /// 在锁内挑一个不存在的最终路径(含 vault 的 .llenc 变体)。
  String _claimFinalPath(String basePath) {
    final dot = basePath.lastIndexOf('.');
    final slash = basePath.lastIndexOf(Platform.pathSeparator);
    final hasExt = dot > slash;
    final stem = hasExt ? basePath.substring(0, dot) : basePath;
    final ext = hasExt ? basePath.substring(dot) : '';
    bool taken(String p) =>
        File(p).existsSync() ||
        (vault != null && File('$p${FileVault.encExt}').existsSync());
    for (var i = 0; i < 999; i++) {
      final candidate = i == 0 ? basePath : '$stem ($i)$ext';
      if (!taken(candidate)) return candidate;
    }
    return '$stem-${DateTime.now().millisecondsSinceEpoch}$ext';
  }

  /// 拉取对端文件(可重复调用,断点续传)。
  /// 群消息自动启用多源:发送者失败时改从其他在线成员拉取。
  Future<void> receiveFile(String peerId, Message msg) async {
    if (_disposed) return;
    final fileId = msg.fileId;
    if (fileId == null || _purgedFileIds.contains(fileId)) return;
    // 已完成的消息不重复拉取:信封双路投递(活链路+邮箱轮询)会让
    // FileMessageArrived 触发多次,旧版会对已完成的文件【整包重拉】
    // ——用户看到的就是"78MB 传了半小时"(第一遍早已完成)。
    // (transferring 状态不受影响:那是进程中断残留,仍允许续传。)
    final cur = store.getMessage(msg.msgId)?.fileState ?? msg.fileState;
    if (cur == Message.fileStateDone) return;
    if (msg.convId.startsWith('g:')) {
      return _guardReceiving(
        fileId,
        () => _receiveGroupFileMulti(msg.convId.substring(2), peerId, msg),
      );
    }
    return _guardReceiving(fileId, () => _doReceive(peerId, msg));
  }

  Future<void> _guardReceiving(String fileId, Future<void> Function() task) {
    final existing = _receiving[fileId];
    if (existing != null) return existing;
    final t = task().whenComplete(() {
      _receiving.remove(fileId);
    });
    _receiving[fileId] = t;
    return t;
  }

  /// 群文件多源拉取:发送者离线/无文件时,从已下载成功的其他在线成员拉。
  /// 服务侧无文件会快速失败或 30s 超时,逐源尝试有界。
  Future<void> _receiveGroupFileMulti(
    String groupId,
    String sender,
    Message msg,
  ) async {
    final candidates = <String>[sender];
    for (final m in store.groupRecipients(groupId)) {
      if (m != sender && sync.isOnline(m)) candidates.add(m);
    }
    for (final candidate in candidates) {
      await _doReceive(candidate, msg);
      final state = store.getMessage(msg.msgId)?.fileState;
      if (state == Message.fileStateDone) return;
      if (state == Message.fileStateFailed) {
        // 本源失败:复位待传输,尝试下一源(.part 续传保留)。
        store.updateFileState(msg.msgId, Message.fileStatePending);
      }
    }
  }

  Future<void> _doReceive(String peerId, Message msg) async {
    final fileId = msg.fileId!;
    // 记录当前拉取来源:信封帧来源校验与 FileCancelled 归属判定用。
    // 群多源逐源尝试时随 candidate 更新,旧源迟到帧随之被拒。
    _receivingPeer[fileId] = peerId;
    try {
      await _doReceiveInner(peerId, msg);
    } finally {
      if (_receivingPeer[fileId] == peerId) _receivingPeer.remove(fileId);
    }
  }

  /// 声明大小前置校验:负数或已有 .part 超过声明大小时,.part 永无
  /// 成功可能(续传 offset>size),清除并标记失败,重试可干净重拉。
  /// fileSize 为 null 表示零字节或旧端未声明,无从以声明为准,放行
  /// (单帧上限仍兜底)。
  Future<bool> _checkDeclaredSize(
    Message msg,
    String peerId,
    File partFile,
    int offset,
  ) async {
    final declared = msg.fileSize;
    if (declared == null || (declared >= 0 && offset <= declared)) {
      return true;
    }
    if (await partFile.exists()) await partFile.delete();
    _fail(msg, peerId, '声明文件大小异常(size=$declared, offset=$offset),已清除 .part');
    return false;
  }

  /// 入站帧校验:单帧上限 + 累计不超过声明大小。超限抛错中止,
  /// 帧不落盘,.part 保留(不超过声明大小)可断点重试。
  void _checkIncomingFrame({
    required int frameBytes,
    required int received,
    required int? declared,
    required int maxFrameBytes,
  }) {
    if (frameBytes > maxFrameBytes) {
      throw StateError('单帧超限: $frameBytes > $maxFrameBytes');
    }
    if (declared != null && received + frameBytes > declared) {
      throw StateError('接收字节超过声明大小: $received + $frameBytes > $declared');
    }
  }

  Future<void> _doReceiveInner(String peerId, Message msg) async {
    final fileId = msg.fileId!;
    if (_purgedFileIds.contains(fileId)) return;
    final peer = store.getPeer(peerId);
    if (peer == null) return;
    final host = peer.lastHost;
    final port = peer.lastPort;
    // 无 gRPC 可达地址(如 WebRTC 跨网链路)→ 走信封式拉取。
    if (host == null || host.isEmpty || port == null) {
      return _doReceiveViaEnvelope(peerId, msg);
    }

    final partPath = '$inboxDir/${_sanitize(fileId)}.part';
    final finalPath = await _finalPathFor(msg);
    final partFile = File(partPath);
    var offset = await partFile.exists() ? await partFile.length() : 0;
    if (!await _checkDeclaredSize(msg, peerId, partFile, offset)) return;

    store.updateFileState(msg.msgId, Message.fileStateTransferring);

    final ch = PeerChannel.connect(
      host: host,
      port: port,
      pinnedFingerprint: peer.certFingerprint,
      selfCertPem: identity.certPem,
    );
    IOSink? sink;
    var received = offset;
    try {
      final client = pbg.TransferServiceClient(ch.channel);
      // 不设整体超时:大文件 + 慢链路会整体失败(30min 上限对 4GB@慢速
      // 不够);停滞检测由逐帧 30s timeout 承担。
      final attempt = _nextAttempt(fileId);
      final stream = client
          .fetchFile(
            pb.FetchRequest(
              fileId: fileId,
              offset: Int64(offset),
              attempt: attempt,
            ),
            options: CallOptions(
              metadata: Auth.metadata(identity.deviceId, peer.token),
            ),
          )
          .timeout(
            const Duration(seconds: 30),
            onTimeout: (sink) => sink.addError(TimeoutException('stalled')),
          );

      sink = partFile.openWrite(mode: FileMode.append);
      await for (final chunk in stream) {
        if (_cancelled.contains(fileId)) {
          throw _TransferCancelled();
        }
        if (chunk.hasData()) {
          _checkIncomingFrame(
            frameBytes: chunk.data.length,
            received: received,
            declared: msg.fileSize,
            maxFrameBytes: _maxGrpcFrameBytes,
          );
          sink.add(chunk.data);
          received += chunk.data.length;
          _emit(
            TransferProgress(
              fileId: fileId,
              msgId: msg.msgId,
              peerId: peerId,
              fileName: msg.fileName ?? fileId,
              totalBytes: msg.fileSize ?? 0,
              doneBytes: received,
              direction: TransferProgress.directionReceive,
              state: TransferProgress.stateRunning,
              via: 'grpc',
            ),
          );
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      _attempts.remove(fileId);

      // 截断校验:流提前结束且未收满声明大小不算成功(无 SHA 时
      // 旧版会把半截文件当完成)。保留 .part,重试可断点续传。
      final declared = msg.fileSize;
      if (declared != null && received != declared) {
        _fail(
          msg,
          peerId,
          '接收字节数与声明不符: $received != $declared',
          doneBytes: received,
        );
        return;
      }
      // 整包校验(发送方在消息里宣告的 SHA-256)。
      final digest = await _sha256OfFile(partFile);
      final expected = msg.fileSha256;
      final ok = expected == null || expected.isEmpty || digest == expected;
      if (!ok) {
        await partFile.delete(); // 校验失败不留坏文件
        _fail(msg, peerId, 'sha256 mismatch');
        return;
      }
      await _finishReceive(partFile, finalPath, msg, peerId, received);
    } on _TransferCancelled {
      await sink?.close();
      store.updateFileState(msg.msgId, Message.fileStatePending);
      _emit(
        TransferProgress(
          fileId: fileId,
          msgId: msg.msgId,
          peerId: peerId,
          fileName: msg.fileName ?? fileId,
          totalBytes: msg.fileSize ?? 0,
          doneBytes: offset,
          direction: TransferProgress.directionReceive,
          state: TransferProgress.stateCancelled,
        ),
      );
    } on TimeoutException catch (e) {
      await sink?.close();
      // gRPC 路径停滞:自动回退信封式(见下)。
      await _fallbackToEnvelope(peerId, msg, e);
    } catch (e) {
      await sink?.close();
      if (_isTransportError(e)) {
        // 陈旧地址不可达(远程设备曾同网段配对,DHCP 地址已易主)/
        // 指纹不匹配/连接失败:自动回退信封式拉取,不再永久失败。
        await _fallbackToEnvelope(peerId, msg, e);
        return;
      }
      _fail(msg, peerId, e.toString(), doneBytes: received);
    } finally {
      _cancelled.remove(fileId);
      await ch.shutdown();
    }
  }

  /// gRPC 拉取失败后的信封式回退。即使此刻无活链路也进信封路重试:
  /// 链路可能正在恢复,信封路会以断点重发拉取请求,最终失败时
  /// 错误里同时带直连与中继两段原因,不再只剩一句"传输失败"。
  Future<void> _fallbackToEnvelope(
    String peerId,
    Message msg,
    Object cause,
  ) async {
    await _doReceiveViaEnvelope(peerId, msg, directCause: cause);
  }

  /// 是否传输层可达性错误(回退信封式的依据)。
  bool _isTransportError(Object e) {
    if (e is _TransferCancelled) return false;
    if (e is SocketException) return true;
    if (e is GrpcError) {
      return e.code == StatusCode.unavailable ||
          e.code == StatusCode.deadlineExceeded ||
          e.code == StatusCode.internal ||
          e.code == StatusCode.unknown;
    }
    if (e is TimeoutException) return true;
    if (e is HandshakeException) return true;
    if (e is SecurityException) return true;
    return false;
  }

  /// 拉取会话标识:重试自增,旧会话的数据帧直接丢弃(修"帧偏移错乱"——
  /// 重试时旧发送循环还在发,两个循环并发向同一接收方交错发帧)。
  final _attempts = <String, int>{};

  int _nextAttempt(String fileId) {
    final n = (_attempts[fileId] ?? 0) + 1;
    _attempts[fileId] = n;
    return n;
  }

  // ---------------------------------------------------- 信封式数据面

  /// 经任意已建立的信封链路(WebRTC 等)拉取文件。断点续传同 gRPC 路径。
  ///
  /// 停滞自愈:拉取请求未投递(无活链路,文件帧不走离线邮箱)、
  /// [envelopeStallTimeout] 无数据、帧偏移错乱时,以新 attempt 从已收
  /// 偏移重发拉取请求,最多 [envelopeMaxRetries] 次。旧版任一环节
  /// 静默丢帧就干等 30s 后直接失败,且错误不回显 UI。
  Future<void> _doReceiveViaEnvelope(
    String peerId,
    Message msg, {
    Object? directCause,
  }) async {
    final fileId = msg.fileId!;
    if (_purgedFileIds.contains(fileId)) return;
    final partPath = '$inboxDir/${_sanitize(fileId)}.part';
    final finalPath = await _finalPathFor(msg);
    final partFile = File(partPath);
    final offset = await partFile.exists() ? await partFile.length() : 0;
    if (!await _checkDeclaredSize(msg, peerId, partFile, offset)) return;

    store.updateFileState(msg.msgId, Message.fileStateTransferring);
    // broadcast:停滞重试时可重新 listen(单订阅流超时取消后不可再听);
    // 重试间隙到达的帧会被丢弃,但重发拉取请求会从已收偏移补齐。
    final dataStream = StreamController<pb.FileData>.broadcast();
    _envelopeData[fileId] = dataStream;

    IOSink? sink;
    var received = offset;
    String describe(Object e) =>
        directCause == null ? e.toString() : '直连失败($directCause);中继回退失败:$e';
    try {
      sink = partFile.openWrite(mode: FileMode.append);
      var gotLast = false;
      var retries = 0;
      while (!gotLast) {
        final myAttempt = _nextAttempt(fileId);
        try {
          // 发送拉取请求(attempt 让发送侧终止旧循环,接收侧丢弃旧帧)。
          final delivered = sync.sendEnvelope(
            peerId,
            pb.Envelope(
              id: const Uuid().v4(),
              fileFetch: pb.FileFetchRequest(
                fileId: fileId,
                offset: Int64(received),
                attempt: myAttempt,
              ),
            ),
          );
          if (!delivered) {
            throw _EnvelopeStall('拉取请求未投递(无活链路,文件帧不走离线邮箱)');
          }
          await for (final frame in dataStream.stream.timeout(
            envelopeStallTimeout,
          )) {
            if (_cancelled.contains(fileId)) throw _TransferCancelled();
            // 旧 attempt 的迟到帧直接丢弃(重试竞态下交错必偏移错乱)。
            // attempt==0 保留兼容:旧端不认识 attempt 字段,回复帧恒为 0,
            // 拒绝会断新旧互通;其风险由来源 peer 校验+帧偏移连续+
            // 声明大小上限兜底。
            if (frame.attempt != 0 && frame.attempt != myAttempt) continue;
            final frameOffset = frame.offset.toInt();
            // 已收过的重复帧(重试后旧循环补发)跳过,不误判错乱。
            if (frameOffset + frame.data.length <= received) {
              final declared = msg.fileSize;
              if (frame.last && declared != null && received == declared) {
                gotLast = true;
                break;
              }
              continue;
            }
            if (frameOffset != received) {
              throw _EnvelopeStall('帧偏移错乱: 期望 $received, 收到 $frameOffset');
            }
            _checkIncomingFrame(
              frameBytes: frame.data.length,
              received: received,
              declared: msg.fileSize,
              maxFrameBytes: _maxEnvelopeFrameBytes,
            );
            sink.add(frame.data);
            received += frame.data.length;
            if (frame.last) gotLast = true;
            // 数据帧回执(窗口背压):回报已落盘偏移。ACK 未投递不
            // 立即失败——发送侧停滞后本端会以新 attempt 重发拉取。
            sync.sendEnvelope(
              peerId,
              pb.Envelope(
                id: const Uuid().v4(),
                fileDataAck: pb.FileDataAck(
                  fileId: fileId,
                  ackedOffset: Int64(received),
                  attempt: myAttempt,
                ),
              ),
            );
            _emit(
              TransferProgress(
                fileId: fileId,
                msgId: msg.msgId,
                peerId: peerId,
                fileName: msg.fileName ?? fileId,
                totalBytes: msg.fileSize ?? 0,
                doneBytes: received,
                direction: TransferProgress.directionReceive,
                state: TransferProgress.stateRunning,
                via: 'envelope',
              ),
            );
            // 已收满声明大小即收尾,不必等 last 帧(发送侧漏标 last 时
            // 不必干等超时;整包 SHA 仍做最终校验)。
            final declared = msg.fileSize;
            if (frame.last || (declared != null && received == declared)) {
              gotLast = true;
              break;
            }
          }
          if (!gotLast) throw _EnvelopeStall('传输中断,未收到结束帧');
        } on _TransferCancelled {
          rethrow;
        } catch (e) {
          final stall = e is TimeoutException
              ? _EnvelopeStall(
                  '${envelopeStallTimeout.inMilliseconds >= 1000 ? '${envelopeStallTimeout.inSeconds}秒' : '${envelopeStallTimeout.inMilliseconds}毫秒'}无数据(链路停滞或对端未供源)',
                )
              : e;
          if (stall is! _EnvelopeStall) rethrow;
          if (_cancelled.contains(fileId)) throw _TransferCancelled();
          if (retries >= envelopeMaxRetries) {
            throw StateError(
              '中继传输失败:$stall;已自动重试 $retries 次仍未恢复'
              '(已收 $received/${msg.fileSize ?? '?'} 字节,断点保留可重试);'
              '请确认对方在线、app 在前台且本地网络权限已开',
            );
          }
          retries++;
          print(
            'LittleLaw envelope transfer stall file=$fileId peer=$peerId '
            'received=$received retry=$retries/$envelopeMaxRetries: $stall',
          );
          await Future<void>.delayed(envelopeRetryDelay);
          if (_cancelled.contains(fileId)) throw _TransferCancelled();
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      _attempts.remove(fileId);

      // 截断校验:last 帧提前到达但未收满声明大小不算成功
      // (无 SHA 时旧版会把半截文件当完成)。保留 .part 可续传。
      final declared = msg.fileSize;
      if (declared != null && received != declared) {
        _fail(
          msg,
          peerId,
          describe('接收字节数与声明不符: $received != $declared'),
          doneBytes: received,
        );
        return;
      }
      final digest = await _sha256OfFile(partFile);
      final expected = msg.fileSha256;
      if (expected != null && expected.isNotEmpty && digest != expected) {
        await partFile.delete();
        _fail(msg, peerId, describe('sha256 mismatch'), doneBytes: received);
        return;
      }
      await _finishReceive(partFile, finalPath, msg, peerId, received);
    } on _TransferCancelled {
      await sink?.close();
      store.updateFileState(msg.msgId, Message.fileStatePending);
    } catch (e) {
      await sink?.close();
      _fail(msg, peerId, describe(e), doneBytes: received);
    } finally {
      _envelopeData.remove(fileId);
      unawaited(dataStream.close());
      _cancelled.remove(fileId);
    }
  }

  /// 响应对端的信封式拉取请求(发送侧):按窗口(8 帧)节奏分帧发送,
  /// 带背压——慢链路不会撑爆缓冲;ACK 超时即中止(接收方可断点重试)。
  ///
  /// 互斥:同一 (peerId, fileId) 新请求到达即终止其旧循环(版本号
  /// 自增,旧循环在下一个 await 点退出)——两个循环并发向同一接收方
  /// 发帧,接收侧帧偏移必然错乱。不同 peer 拉同一文件互不干扰
  /// (群多成员并发拉取)。_ackNotifiers 不再覆盖:新请求先唤醒旧等待者。
  final _serveGen = <String, int>{};

  /// 清理某供源键状态;仅当本循环仍是当前代次(未被同 peer 新请求
  /// 取代)时才清,避免误删新循环的状态。
  void _clearServeState(String key, int gen) {
    if ((_serveGen[key] ?? gen) != gen) return;
    _serveGen.remove(key);
    _lastAck.remove(key);
    _ackNotifiers.remove(key);
    _serveCancelled.remove(key);
  }

  Future<void> _serveEnvelopeFetch(FileFetchRequested req) async {
    final key = _serveKey(req.peerId, req.fileId);
    final gen = (_serveGen[key] ?? 0) + 1;
    _serveGen[key] = gen;
    // 新拉取请求取代此前该 peer 的取消标记。
    _serveCancelled.remove(key);
    // 唤醒旧循环的背压等待(它会在下个循环检查发现代次落后而退出)。
    _ackNotifiers.remove(key)?.complete();
    // 负 offset 是畸形请求,钳到 0(接收方帧偏移校验会自行拒绝错位帧)。
    final startOffset = req.offset < 0 ? 0 : req.offset;
    _lastAck[key] = startOffset;

    final rawPath = _sendSources[req.fileId] ?? _findSentFile(req.fileId);
    if (rawPath == null) {
      // 源文件不在本机:接收方会停滞重试后明确失败,此处留日志定位。
      print(
        'LittleLaw envelope serve: source not found '
        'file=${req.fileId} peer=${req.peerId}',
      );
      _clearServeState(key, gen);
      return;
    }
    final path = await _plaintextFor(rawPath);
    final file = File(path);
    if (!await file.exists()) {
      print(
        'LittleLaw envelope serve: source file missing '
        'file=${req.fileId} peer=${req.peerId} path=$path',
      );
      _clearServeState(key, gen);
      return;
    }

    var offset = startOffset;
    final total = await file.length();
    final raf = await file.open();
    // 断点续传必须 seek 到请求偏移再读:漏了这步会从文件头读、却把帧
    // 标成 offset 起,接收方拼出的 .part 必然错位且 SHA 校验失败。
    // offset>=total 时不 seek,走下方空 last 帧收尾(接收方已齐或
    // .part 超长,靠其整包校验判定),不死循环也不发错位数据。
    if (offset < total) await raf.setPosition(offset);
    // 本供源循环是否应退出:被同 peer 新请求取代、该 peer 取消拉取,
    // 或本端取消/解绑清除该文件。
    bool shouldStop() =>
        (_serveGen[key] ?? gen) != gen ||
        _serveCancelled.contains(key) ||
        _cancelled.contains(req.fileId) ||
        _purgedFileIds.contains(req.fileId);
    try {
      while (offset < total) {
        // 背压:在途未确认字节达到窗口上限时等待 ACK。
        while (offset - (_lastAck[key] ?? offset) >= _ackWindowBytes) {
          if (shouldStop()) return;
          final notifier = Completer<void>();
          _ackNotifiers[key] = notifier;
          var timedOut = false;
          await notifier.future.timeout(
            const Duration(seconds: 30),
            onTimeout: () => timedOut = true,
          );
          if (timedOut) {
            // 对端停滞:中止(.part 保留,接收方会断点重发拉取请求)。
            print(
              'LittleLaw envelope serve: ack timeout '
              'file=${req.fileId} peer=${req.peerId} offset=$offset',
            );
            return;
          }
        }
        if (shouldStop()) return;
        final end = (offset + envelopeChunkSize > total)
            ? total
            : offset + envelopeChunkSize;
        final chunk = await raf.read(end - offset);
        // 短读(文件被并发截断等)时按实际读到的字节推进,帧偏移与
        // 数据长度保持自洽;读到空则中止,接收方超时后可断点重试,
        // 不发假 last 帧诱使其删掉 .part。
        if (chunk.isEmpty) break;
        final actualEnd = offset + chunk.length;
        final delivered = sync.sendEnvelope(
          req.peerId,
          pb.Envelope(
            id: const Uuid().v4(),
            fileData: pb.FileData(
              fileId: req.fileId,
              offset: Int64(offset),
              data: chunk,
              last: actualEnd >= total,
              attempt: req.attempt,
            ),
          ),
        );
        if (!delivered) {
          // 无活链路:继续发只会把帧灌进虚空并等 ACK 超时。
          // 立即中止,接收方停滞重试会在链路恢复后重新拉取。
          print(
            'LittleLaw envelope serve: frame not delivered '
            'file=${req.fileId} peer=${req.peerId} offset=$offset',
          );
          return;
        }
        offset = actualEnd;
      }
      // 零字节文件 / offset>=total:补发空 last 帧收尾。
      if (offset == startOffset && startOffset >= total) {
        sync.sendEnvelope(
          req.peerId,
          pb.Envelope(
            id: const Uuid().v4(),
            fileData: pb.FileData(
              fileId: req.fileId,
              offset: Int64(offset),
              data: const [],
              last: true,
              attempt: req.attempt,
            ),
          ),
        );
      }
    } finally {
      _clearServeState(key, gen);
      await raf.close();
    }
  }

  void cancelReceive(String fileId) {
    _cancelled.add(fileId);
  }

  /// 解除配对后的本地附件清理。只删除引擎收件箱和应用自有的
  /// voice/outgoing 录音，绝不把用户从系统文件选择器选入的发送源文件删掉。
  void purgeLocalMessageFiles(Iterable<Message> messages) {
    final dataDir = Directory(inboxDir).parent;
    final ownedRoots = [
      Directory(inboxDir).absolute.uri.normalizePath().path,
      Directory(
        '${dataDir.path}/voice/outgoing',
      ).absolute.uri.normalizePath().path,
    ];
    void deleteIfPresent(String path) {
      final file = File(path);
      try {
        if (file.existsSync()) file.deleteSync();
      } catch (_) {
        // Windows 上读句柄/杀毒扫描可能短暂占用文件；信任与会话已经删除，
        // 附件必须在句柄释放后继续清理，不能因一次 EBUSY 永久残留。
        unawaited(_deleteWithRetry(file));
      }
    }

    for (final msg in messages) {
      final fileId = msg.fileId;
      if (fileId != null) {
        _purgedFileIds.add(fileId);
        _cancelled.add(fileId);
        _sendSources.remove(fileId);
        deleteIfPresent('$inboxDir/${_sanitize(fileId)}.part');
      }
      final stored = msg.filePath;
      if (stored == null || stored.isEmpty) continue;
      final candidate = File(stored).absolute.uri.normalizePath().path;
      if (!ownedRoots.any(candidate.startsWith)) continue;
      // Uri.path 仅用于安全比较；它会 percent-encode 中文并在 Windows
      // 前加 '/'，不能再拿去构造 File，否则 exists=false、文件被静默留下。
      deleteIfPresent(stored);
      if (stored.endsWith(FileVault.encExt)) {
        deleteIfPresent(
          stored.substring(0, stored.length - FileVault.encExt.length),
        );
      }
    }
    if (vault != null) unawaited(vault!.clearCache());
  }

  Future<void> _deleteWithRetry(File file) async {
    for (var attempt = 0; attempt < 30; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      try {
        if (!await file.exists()) return;
        await file.delete();
        return;
      } catch (_) {
        // 下一次重试；最后一次失败也不能抛出未处理异步异常。
      }
    }
  }

  /// 按扩展名识别消息类型。
  static int _kindForPath(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0) return Message.kindFile;
    final ext = path.substring(dot + 1).toLowerCase();
    const images = {
      'jpg',
      'jpeg',
      'png',
      'gif',
      'webp',
      'bmp',
      'heic',
      'heif',
      'avif',
    };
    const videos = {
      'mp4',
      'mov',
      'mkv',
      'webm',
      'avi',
      'm4v',
      '3gp',
      'flv',
      'wmv',
      'ts',
    };
    if (images.contains(ext)) return Message.kindImage;
    if (videos.contains(ext)) return Message.kindVideo;
    return Message.kindFile;
  }

  void _fail(Message msg, String peerId, String error, {int doneBytes = 0}) {
    store.updateFileState(msg.msgId, Message.fileStateFailed);
    _emit(
      TransferProgress(
        fileId: msg.fileId ?? '',
        msgId: msg.msgId,
        peerId: peerId,
        fileName: msg.fileName ?? '',
        totalBytes: msg.fileSize ?? 0,
        // 回报当前已收字节(旧版恒 0,进度条会瞬间跳回起点)。
        doneBytes: doneBytes,
        direction: TransferProgress.directionReceive,
        state: TransferProgress.stateFailed,
        error: error,
      ),
    );
  }

  /// 接收完成:有 vault 时加密落盘(.llenc,明文 .part 删除),
  /// 否则直接改名到最终路径。filePath 记录实际存放路径。
  Future<void> _finishReceive(
    File partFile,
    String finalPath,
    Message msg,
    String peerId,
    int received,
  ) {
    return _serializedFinish(() async {
      final fileId = msg.fileId;
      if (fileId != null &&
          (_purgedFileIds.contains(fileId) || _cancelled.contains(fileId))) {
        if (_purgedFileIds.contains(fileId) && await partFile.exists()) {
          await partFile.delete();
        }
        return;
      }
      // 落盘瞬间才定最终名:并发同名文件不会互相覆盖。
      final claimed = _claimFinalPath(finalPath);
      String storedPath;
      if (vault != null) {
        storedPath = await vault!.encryptFile(
          partFile.path,
          outPath: '$claimed${FileVault.encExt}',
        );
      } else {
        await partFile.rename(claimed);
        storedPath = claimed;
      }
      if (fileId != null && _purgedFileIds.contains(fileId)) {
        final stored = File(storedPath);
        if (await stored.exists()) await stored.delete();
        return;
      }
      store.updateFileState(
        msg.msgId,
        Message.fileStateDone,
        filePath: storedPath,
      );
      _emit(
        TransferProgress(
          fileId: msg.fileId ?? '',
          msgId: msg.msgId,
          peerId: peerId,
          fileName: msg.fileName ?? '',
          totalBytes: msg.fileSize ?? received,
          doneBytes: received,
          direction: TransferProgress.directionReceive,
          state: TransferProgress.stateDone,
        ),
      );
    });
  }

  /// 供源侧:密文文件 → 解密缓存明文(给 FetchFile/信封数据面读)。
  Future<String> _plaintextFor(String path) async {
    if (vault == null || !path.endsWith(FileVault.encExt)) return path;
    final base = path
        .split(Platform.pathSeparator)
        .last
        .replaceAll(FileVault.encExt, '');
    return vault!.decryptToCache(path, 'srv-${path.hashCode}-$base');
  }

  // ------------------------------------------------------------ 服务端

  @override
  Stream<pb.FileChunk> fetchFile(
    ServiceCall call,
    pb.FetchRequest request,
  ) async* {
    Auth.verify(call, store); // 仅可信设备可拉取
    final fileId = request.fileId;
    final path = _sendSources[fileId] ?? _findSentFile(fileId);
    if (path == null) {
      throw GrpcError.notFound('unknown file_id');
    }
    // 密文文件先解到缓存再供源。
    final servePath = await _plaintextFor(path);
    final file = File(servePath);
    if (!await file.exists()) {
      throw GrpcError.failedPrecondition('file no longer exists');
    }

    // openRead(start) 本身即 seek,续传偏移正确;负 offset 钳到 0,
    // offset>=文件长时为空流,接收方靠整包 SHA 校验判定收尾/重拉。
    final offset = request.offset.toInt();
    final reader = file.openRead(offset < 0 ? 0 : offset);
    await for (final data in reader) {
      var index = 0;
      while (index < data.length) {
        final end = (index + chunkSize > data.length)
            ? data.length
            : index + chunkSize;
        yield pb.FileChunk(data: data.sublist(index, end));
        index = end;
      }
    }
  }

  /// 重启后 _sendSources 丢失:从消息表反查本端或"我的设备"发出的文件路径。
  String? _findSentFile(String fileId) {
    // 自己发的。
    final mine = store.findMessageByFileId(fileId, senderId: identity.deviceId);
    if (mine?.filePath != null) return mine!.filePath;
    // 我的设备发送的(文件本体在对端,可按通道中转拉取)。
    for (final self in store.selfPeers()) {
      final m = store.findMessageByFileId(fileId, senderId: self.deviceId);
      if (m?.filePath != null) return m!.filePath;
    }
    // 群文件:我可能只是接收方,已下载完成即可为其他成员供源。
    final any = store.findMessageByFileId(fileId);
    if (any?.fileState == Message.fileStateDone && any?.filePath != null) {
      return any!.filePath;
    }
    return null;
  }

  @override
  Future<pb.FileResult> sendFile(
    ServiceCall call,
    Stream<pb.FileChunk> request,
  ) async {
    // 推送式传输保留:当前架构统一走拉取式,此方法返回未实现。
    throw GrpcError.unimplemented('push transfer not used; pull via FetchFile');
  }

  // ------------------------------------------------------------ 工具

  /// 文件 SHA-256:大文件走 worker 池流式哈希,小文件主线程直算
  /// (阈值见 CryptoWorker.hashThresholdBytes)。
  Future<String> _sha256OfFile(File file) => CryptoWorker.sha256File(file.path);

  void _emit(TransferProgress p) => _progress.add(p);

  Future<void> dispose() async {
    _disposed = true;
    _recoveryTimer?.cancel();
    await _eventSub?.cancel();
    await _progress.close();
  }
}

class _TransferCancelled implements Exception {}

/// 信封路可重试停滞(未投递/无数据/偏移错乱):断点重发拉取请求。
class _EnvelopeStall implements Exception {
  _EnvelopeStall(this.message);
  final String message;
  @override
  String toString() => message;
}
