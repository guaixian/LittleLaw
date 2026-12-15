import 'dart:async';
import 'dart:io';

import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:littlelaw_core/src/generated/littlelaw.pb.dart' as pb;
import 'package:test/test.dart';

Future<void> waitFor(bool Function() cond) async {
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (DateTime.now().isBefore(deadline)) {
    if (cond()) return;
    await Future<void>.delayed(const Duration(milliseconds: 80));
  }
  throw StateError('waitFor timeout');
}

void main() {
  test('ChatMessage 新字段 proto 往返 + 旧字段兼容', () {
    final m = pb.ChatMessage(
      msgId: 'x',
      text: '你好世界',
      entities: '[["bold",0,2]]',
      expireAfterSec: 60,
      albumId: 'alb1',
      spoiler: true,
      edited: true,
    );
    final back = pb.ChatMessage.fromBuffer(m.writeToBuffer());
    expect(back.text, '你好世界');
    expect(back.entities, '[["bold",0,2]]');
    expect(back.expireAfterSec, 60);
    expect(back.albumId, 'alb1');
    expect(back.spoiler, isTrue);
    expect(back.edited, isTrue);
    // 旧版消息(无新字段)解析默认值。
    final old = pb.ChatMessage.fromBuffer(
      pb.ChatMessage(msgId: 'y', text: '旧').writeToBuffer(),
    );
    expect(old.entities, isEmpty);
    expect(old.expireAfterSec, 0);
    expect(old.edited, isFalse);
  });

  test('entities/阅后即焚随消息同步,编辑覆盖不新增,linkKind 判定', () async {
    final dirA = await Directory.systemTemp.createTemp('ll_rich_a');
    final dirB = await Directory.systemTemp.createTemp('ll_rich_b');
    final a = await LittleLawEngine.start(
      dataDir: dirA.path,
      grpcPort: 0,
      discoveryPort: 0,
      deviceName: 'A',
    );
    final b = await LittleLawEngine.start(
      dataDir: dirB.path,
      grpcPort: 0,
      discoveryPort: 0,
      deviceName: 'B',
    );
    try {
      // OOB offer/answer 配对 + 内存链路(模拟 WebRTC)。
      final token = a.beginRemoteOffer();
      b.acceptRemoteOffer(
        OobBlob.decode(OobBlob(
          type: OobBlob.typeOffer,
          deviceId: a.identity.deviceId,
          deviceName: 'A',
          platform: 'windows',
          fingerprint: a.identity.fingerprint,
          certDer: Identity.derOfCertPem(a.identity.certPem),
          token: token,
        ).encode()),
      );
      a.acceptRemoteAnswer(
        OobBlob.decode(OobBlob(
          type: OobBlob.typeAnswer,
          deviceId: b.identity.deviceId,
          deviceName: 'B',
          platform: 'windows',
          fingerprint: b.identity.fingerprint,
          certDer: Identity.derOfCertPem(b.identity.certPem),
          token: token,
        ).encode()),
      );
      // 未建连且无中继 → offline;建连后 direct。
      expect(b.linkKind(a.identity.deviceId), PeerLinkKind.offline);
      final a2b = StreamController<pb.Envelope>();
      final b2a = StreamController<pb.Envelope>();
      final sinkA = a.attachExternalTransport(b.identity.deviceId, b2a.stream);
      sinkA.stream.listen(a2b.add);
      final sinkB = b.attachExternalTransport(a.identity.deviceId, a2b.stream);
      sinkB.stream.listen(b2a.add);
      await waitFor(() => a.isOnline(b.identity.deviceId));
      expect(a.linkKind(b.identity.deviceId), PeerLinkKind.direct);

      final msg = await b.sendText(
        a.identity.deviceId,
        '粗体文字',
        entities: '[["bold",0,2]]',
        expireAfterSec: 3600,
      );
      await waitFor(() => a.store.getMessage(msg.msgId) != null);
      final got = a.store.getMessage(msg.msgId)!;
      expect(got.text, '粗体文字');
      expect(got.entities, '[["bold",0,2]]');
      expect(got.expireAfterSec, 3600);
      expect(got.edited, isFalse);

      final ok = await b.editMessage(msg, '改过的文字', entities: '[["italic",0,3]]');
      expect(ok, isTrue);
      await waitFor(() => a.store.getMessage(msg.msgId)!.edited);
      final edited = a.store.getMessage(msg.msgId)!;
      expect(edited.text, '改过的文字');
      expect(edited.entities, '[["italic",0,3]]');
      // 不新增消息。
      final conv = a.store.listMessages(
        Store.convIdFor(a.identity.deviceId, b.identity.deviceId),
      );
      expect(conv.where((m) => m.msgId == msg.msgId).length, 1);
    } finally {
      await a.dispose();
      await b.dispose();
      await dirA.delete(recursive: true);
      await dirB.delete(recursive: true);
    }
  });
}
