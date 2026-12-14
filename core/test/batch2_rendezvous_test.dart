import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:littlelaw_core/src/crypto/secure_codec.dart';
import 'package:test/test.dart';

/// 第二批 rendezvous 回归:P0-10 连接代次、P0-11 邮箱 ack 后置、
/// 畸形帧不毒化、建连握手超时。
///
/// 用进程内假 WebSocket 服务器模拟真实服务器语义:challenge→hello→
/// hello_ok;mailbox_fetch 返回当前邮箱全部条目;mailbox_ack 才删除
/// 对应条目(未 ack 的下次拉取重投)。

enum _ServerMode { normal, silent, challengeOnly }

class _Conn {
  _Conn(this.ws);
  final WebSocket ws;
  final frames = <Map<String, dynamic>>[];
  bool closed = false;

  List<int> get ackIds => [
    for (final f in frames)
      if (f['type'] == 'mailbox_ack')
        for (final id in (f['ids'] as List? ?? const [])) (id as num).toInt(),
  ];

  int countFrames(String type) => frames.where((f) => f['type'] == type).length;
}

class _FakeServer {
  _FakeServer(this.mode);

  final _ServerMode mode;
  HttpServer? _http;
  final conns = <_Conn>[];

  /// 服务器邮箱:ack 后才删除。
  final mailbox = <Map<String, dynamic>>[];

  String get url => 'ws://127.0.0.1:${_http!.port}/ws';

  Future<void> start() async {
    _http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _http!.listen((req) async {
      if (!WebSocketTransformer.isUpgradeRequest(req)) {
        req.response.statusCode = 404;
        await req.response.close();
        return;
      }
      final ws = await WebSocketTransformer.upgrade(req);
      final conn = _Conn(ws);
      conns.add(conn);
      ws.listen(
        (raw) {
          if (raw is! String) return;
          Map<String, dynamic> f;
          try {
            f = jsonDecode(raw) as Map<String, dynamic>;
          } catch (_) {
            return;
          }
          conn.frames.add(f);
          switch (f['type']) {
            case 'hello':
              if (mode == _ServerMode.normal) {
                ws.add(jsonEncode({'type': 'hello_ok'}));
              }
            case 'mailbox_fetch':
              ws.add(
                jsonEncode({
                  'type': 'mailbox',
                  'items': [for (final m in mailbox) Map.of(m)],
                }),
              );
            case 'mailbox_ack':
              final ids = {
                for (final id in (f['ids'] as List? ?? const []))
                  (id as num).toInt(),
              };
              mailbox.removeWhere((m) => ids.contains(m['id']));
          }
        },
        onDone: () => conn.closed = true,
        onError: (_) => conn.closed = true,
      );
      if (mode != _ServerMode.silent) {
        ws.add(jsonEncode({'type': 'challenge', 'nonce': 'test-nonce'}));
      }
    });
  }

  void sendRaw(int connIndex, String raw) {
    try {
      conns[connIndex].ws.add(raw);
    } catch (_) {}
  }

  void sendFrame(int connIndex, Map<String, dynamic> frame) =>
      sendRaw(connIndex, jsonEncode(frame));

  Future<void> closeConn(int connIndex) async {
    try {
      await conns[connIndex].ws.close();
    } catch (_) {}
  }

  Future<void> dispose() async {
    for (final c in conns) {
      try {
        await c.ws.close();
      } catch (_) {}
    }
    await _http?.close(force: true);
  }
}

Future<void> waitFor(
  bool Function() cond, {
  Duration timeout = const Duration(seconds: 8),
  String description = 'condition',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (cond()) return;
    await Future.delayed(const Duration(milliseconds: 20));
  }
  throw StateError('waitFor timeout: $description');
}

Peer _peer(String id, String token) => Peer(
  deviceId: id,
  deviceName: id,
  platform: 'test',
  certFingerprint: 'fp-$id',
  token: token,
  pairedAtMs: 1,
);

void main() {
  late Directory dir;
  late Identity identity;
  late Store store;
  _FakeServer? server;
  RendezvousClient? client;

  final mails = <RendezvousMail>[];
  final signals = <RendezvousSignal>[];
  final errors = <String>[];
  final peerOnlineIds = <String>[];

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('ll_batch2_');
    identity = await Identity.loadOrCreate(dir.path);
    store = Store()..open('${dir.path}/chat.db');
    mails.clear();
    signals.clear();
    errors.clear();
    peerOnlineIds.clear();
  });

  tearDown(() async {
    await client?.dispose();
    client = null;
    await server?.dispose();
    server = null;
    store.dispose();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<RendezvousClient> startClient({
    _ServerMode mode = _ServerMode.normal,
    Duration handshakeTimeout = const Duration(seconds: 15),
  }) async {
    server = _FakeServer(mode);
    await server!.start();
    final rc = RendezvousClient(
      identity: identity,
      store: store,
      url: server!.url,
      handshakeTimeout: handshakeTimeout,
    );
    client = rc;
    rc.mail.listen(mails.add);
    rc.signals.listen(signals.add);
    rc.errors.listen(errors.add);
    rc.peerOnlineEx.listen((e) => peerOnlineIds.add(e.id));
    return rc;
  }

  /// 按 rendezvous 的 AAD 约定加密一封邮箱条目。
  Future<Map<String, dynamic>> mailItem({
    required int id,
    required String from,
    required String token,
    required List<int> envelope,
  }) async {
    final packed = await SecureCodec(token).encrypt(
      envelope,
      aad: utf8.encode('ll-rc-v1|$from|${identity.deviceId}'),
    );
    return {'id': id, 'from': from, 'data': base64Encode(packed)};
  }

  test('P0-11 RendezvousMail.ack 幂等:多次调用只发一次,无回调为 null', () {
    var count = 0;
    final mail = RendezvousMail(
      id: 1,
      fromPeerId: 'peer',
      envelopeBytes: Uint8List(0),
      ack: () => count++,
    );
    mail.ack?.call();
    mail.ack?.call();
    mail.ack?.call();
    expect(count, 1);

    final noAck = RendezvousMail(
      id: 2,
      fromPeerId: 'peer',
      envelopeBytes: Uint8List(0),
    );
    expect(noAck.ack, isNull);
  });

  test('P0-11 解密成功不立即 ack,应用后 ack 才删服务器副本', () async {
    store.upsertPeer(_peer('peer-a', 'tok-a'));
    final rc = await startClient();
    server!.mailbox.add(
      await mailItem(
        id: 1,
        from: 'peer-a',
        token: 'tok-a',
        envelope: utf8.encode('envelope-1'),
      ),
    );
    rc.start();
    await waitFor(() => mails.length == 1, description: 'mail delivered');
    expect(utf8.decode(mails.single.envelopeBytes), 'envelope-1');

    // 投递后未 ack:服务器不得收到 ack,邮箱仍保留该封(崩溃可重投)。
    await Future.delayed(const Duration(milliseconds: 400));
    expect(server!.conns.single.ackIds, isEmpty);
    expect(server!.mailbox, hasLength(1));

    // 应用成功后 ack:多次调用只发一次。
    mails.single.ack?.call();
    mails.single.ack?.call();
    mails.single.ack?.call();
    await waitFor(() => server!.mailbox.isEmpty, description: 'acked');
    await Future.delayed(const Duration(milliseconds: 300));
    expect(server!.conns.single.ackIds, [1]);

    // ack 后再拉取不重投。
    rc.fetchMailbox();
    await Future.delayed(const Duration(milliseconds: 400));
    expect(mails, hasLength(1));
  });

  test('P0-11 未知对端无 fallback 不 ack,配对入账后重试成功', () async {
    final rc = await startClient();
    server!.mailbox.add(
      await mailItem(
        id: 2,
        from: 'unknown-peer',
        token: 'tok-unknown',
        envelope: utf8.encode('envelope-2'),
      ),
    );
    rc.start();
    await waitFor(() => rc.connected, description: 'connected');
    await Future.delayed(const Duration(milliseconds: 500));
    // 未知来源:不投递、不 ack、不报错刷屏,服务器保留待配对后重试。
    expect(mails, isEmpty);
    expect(server!.conns.single.ackIds, isEmpty);
    expect(server!.mailbox, hasLength(1));
    expect(errors, isEmpty);

    // 配对入账后下次拉取解得开。
    store.upsertPeer(_peer('unknown-peer', 'tok-unknown'));
    rc.fetchMailbox();
    await waitFor(() => mails.length == 1, description: 'retry delivered');
    mails.single.ack?.call();
    await waitFor(() => server!.mailbox.isEmpty, description: 'acked');
  });

  test('P0-11 未知对端 fallback 解不开不 ack,令牌就位后重试成功', () async {
    final rc = await startClient();
    var fallback = 'wrong-token';
    rc.fallbackTokenProvider = () => fallback;
    server!.mailbox.add(
      await mailItem(
        id: 3,
        from: 'invitee-peer',
        token: 'tok-real',
        envelope: utf8.encode('envelope-3'),
      ),
    );
    rc.start();
    await waitFor(() => rc.connected, description: 'connected');
    await Future.delayed(const Duration(milliseconds: 500));
    expect(mails, isEmpty);
    expect(server!.conns.single.ackIds, isEmpty);
    expect(server!.mailbox, hasLength(1));

    fallback = 'tok-real';
    rc.fetchMailbox();
    await waitFor(() => mails.length == 1, description: 'fallback delivered');
    mails.single.ack?.call();
    await waitFor(() => server!.mailbox.isEmpty, description: 'acked');
  });

  test('P0-11 已知对端解密失败 ack 丢弃防毒丸并报错', () async {
    store.upsertPeer(_peer('peer-a', 'tok-a'));
    final rc = await startClient();
    server!.mailbox.add(
      await mailItem(
        id: 4,
        from: 'peer-a',
        token: 'old-rotated-token', // 旧令牌邮件永不可解
        envelope: utf8.encode('envelope-4'),
      ),
    );
    rc.start();
    await waitFor(() => server!.mailbox.isEmpty, description: 'poison acked');
    expect(mails, isEmpty);
    expect(server!.conns.single.ackIds, [4]);
    expect(errors.join(), contains('解密失败'));
  });

  test('P0-11 反射/畸形条目 ack 丢弃,短 from 不抛错,合法信封照常投递', () async {
    store.upsertPeer(_peer('peer-a', 'tok-a'));
    store.upsertPeer(_peer('ab', 'tok-ab')); // 短 id:报错路径 substring 回归
    final rc = await startClient();
    server!.mailbox.addAll([
      {'id': 10, 'from': identity.deviceId, 'data': 'AAAA'}, // 反射
      {'id': 11, 'from': 'peer-a', 'data': '!!!not-base64!!!'}, // 畸形 b64
      await mailItem(
        id: 13,
        from: 'ab',
        token: 'wrong',
        envelope: utf8.encode('x'),
      ), // 已知短 id 对端毒丸
      await mailItem(
        id: 12,
        from: 'peer-a',
        token: 'tok-a',
        envelope: utf8.encode('envelope-12'),
      ),
    ]);
    // 非 Map / id 类型不对的畸形条目混在同一帧里(服务器直发)。
    rc.start();
    await waitFor(() => mails.length == 1, description: 'valid delivered');
    expect(mails.single.id, 12);
    await waitFor(
      () => server!.conns.single.ackIds.length == 3,
      description: 'discards acked',
    );
    expect(server!.conns.single.ackIds, containsAll([10, 11, 13]));
    expect(server!.mailbox.map((m) => m['id']), [12]); // 合法封未 ack 保留
    expect(errors.join(), contains('ab')); // 短 id 报错不崩

    // 同一连接再发一帧全畸形 items,不毒化后续处理。
    server!.sendFrame(0, {
      'type': 'mailbox',
      'items': [
        'junk',
        42,
        {'id': 'not-a-num', 'from': 123, 'data': null},
        {'from': 'peer-a'},
      ],
    });
    await Future.delayed(const Duration(milliseconds: 300));
    expect(rc.connected, isTrue);
    mails.single.ack?.call();
    await waitFor(() => server!.mailbox.isEmpty, description: 'acked');
  });

  test('附带 畸形帧不毒化:坏 JSON/坏 signal/坏 presence 后合法帧照常', () async {
    store.upsertPeer(_peer('peer-a', 'tok-a'));
    final rc = await startClient();
    rc.start();
    await waitFor(() => rc.connected, description: 'connected');

    server!.sendRaw(0, 'not json at all');
    server!.sendRaw(0, '[1,2,3]');
    server!.sendRaw(0, '{"type":"signal","from":"peer-a","data":"!!!b64"}');
    server!.sendRaw(0, '{"type":"signal","from":123,"data":456}');
    server!.sendRaw(0, '{"type":"challenge","nonce":123}');
    server!.sendFrame(0, {
      'type': 'presence',
      'online': [
        123,
        {'id': 456},
        {'id': 'peer-z', 'endpoint': 789},
        'peer-y',
      ],
      'offline': [123, null],
    });
    server!.sendFrame(0, {'type': 'peer_online', 'id': 42});
    server!.sendFrame(0, {'type': 'error', 'message': 42});

    await waitFor(
      () =>
          peerOnlineIds.contains('peer-z') && peerOnlineIds.contains('peer-y'),
      description: 'valid presence survived',
    );
    expect(rc.connected, isTrue);
    expect(errors, isEmpty);

    // 合法信令仍能解密投递。
    final packed = await SecureCodec('tok-a').encrypt(
      utf8.encode(jsonEncode({'sdp': 'offer-1'})),
      aad: utf8.encode('ll-rc-v1|peer-a|${identity.deviceId}'),
    );
    server!.sendFrame(0, {
      'type': 'signal',
      'from': 'peer-a',
      'data': base64Encode(packed),
    });
    await waitFor(() => signals.length == 1, description: 'signal delivered');
    expect(signals.single.payload['sdp'], 'offer-1');
  });

  test('P0-10+P0-11 换代重投,旧 mail 的 ack 经当前连接发送', () async {
    store.upsertPeer(_peer('peer-a', 'tok-a'));
    final rc = await startClient();
    server!.mailbox.add(
      await mailItem(
        id: 20,
        from: 'peer-a',
        token: 'tok-a',
        envelope: utf8.encode('envelope-20'),
      ),
    );
    rc.start();
    await waitFor(() => mails.length == 1, description: 'first delivery');
    final firstMail = mails.single;

    // 连接断开 → 自动重连(新代次)→ hello_ok 拉邮箱 → 未 ack 重投。
    await server!.closeConn(0);
    await waitFor(
      () => server!.conns.length == 2 && rc.connected,
      description: 'reconnected',
    );
    await waitFor(() => mails.length == 2, description: 'redelivered');
    expect(mails[1].id, 20);

    // 旧代次 mail 的 ack 经当前(新)连接发送,服务器照常删。
    firstMail.ack?.call();
    await waitFor(() => server!.mailbox.isEmpty, description: 'acked via new');
    expect(server!.conns[0].ackIds, isEmpty);
    expect(server!.conns[1].ackIds, [20]);
  });

  test('P0-10 重连定时器过期不重复建连:start 取代后无第三条连接', () async {
    final rc = await startClient();
    rc.start();
    await waitFor(() => rc.connected, description: 'connected');
    await server!.closeConn(0);
    // 等客户端处理断开并排好重连定时器,再手动 start 取代它。
    await waitFor(() => !rc.connected, description: 'down');
    rc.start();
    await waitFor(
      () => server!.conns.length == 2 && rc.connected,
      description: 'manual restart connected',
    );
    // 退避 1s±50%:等过最长触发窗口,过期定时器不得再建第三条连接。
    await Future.delayed(const Duration(milliseconds: 2200));
    expect(server!.conns, hasLength(2));
    expect(rc.connected, isTrue);
  });

  test('P0-10 重复 start 拆旧连接,旧连接迟到事件不影响新连接', () async {
    final rc = await startClient();
    rc.start();
    await waitFor(() => rc.connected, description: 'connected');
    rc.start(); // 重复 start:拆旧建新
    await waitFor(
      () => server!.conns.length == 2 && rc.connected,
      description: 'restarted',
    );
    // 旧连接上再发帧/关闭:迟到事件不得置空新连接或触发 markDown。
    server!.sendFrame(0, {'type': 'peer_online', 'id': 'ghost-peer'});
    await server!.closeConn(0);
    await Future.delayed(const Duration(milliseconds: 600));
    expect(rc.connected, isTrue);
    expect(server!.conns, hasLength(2));
    // 新连接仍可正常收发。
    final fetchesBefore = server!.conns[1].countFrames('mailbox_fetch');
    rc.fetchMailbox();
    await waitFor(
      () => server!.conns[1].countFrames('mailbox_fetch') > fetchesBefore,
      description: 'new conn usable',
    );
  });

  test('附带 握手超时:服务器不发 challenge 主动断开重连', () async {
    final rc = await startClient(
      mode: _ServerMode.silent,
      handshakeTimeout: const Duration(milliseconds: 300),
    );
    rc.start();
    // 300ms 握手超时 + 退避 0.5~1.5s → 应出现第二条连接尝试。
    await waitFor(
      () => server!.conns.length >= 2,
      timeout: const Duration(seconds: 6),
      description: 'handshake timeout reconnect',
    );
    expect(rc.connected, isFalse);
  });

  test('附带 握手超时:有 challenge 无 hello_ok 主动断开重连', () async {
    final rc = await startClient(
      mode: _ServerMode.challengeOnly,
      handshakeTimeout: const Duration(milliseconds: 300),
    );
    rc.start();
    await waitFor(
      () => server!.conns.length >= 2,
      timeout: const Duration(seconds: 6),
      description: 'handshake timeout reconnect',
    );
    expect(rc.connected, isFalse);
    // 每条连接都发了 hello(认证尝试),只是等不到 hello_ok。
    expect(server!.conns.first.countFrames('hello'), 1);
  });
}
