import 'dart:io';

import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:test/test.dart';

void main() {
  test('离线解绑:对方重启后由 outbox 主动补发并双向清理', () async {
    final dirA = Directory.systemTemp.createTempSync('ll_unpair_a_');
    final dirB = Directory.systemTemp.createTempSync('ll_unpair_b_');
    var a = await LittleLawEngine.start(
      dataDir: dirA.path,
      grpcPort: 0,
      discoveryPort: 49231,
      deviceName: 'A',
    );
    var b = await LittleLawEngine.start(
      dataDir: dirB.path,
      grpcPort: 0,
      discoveryPort: 49233,
      deviceName: 'B',
    );
    final bPort = b.grpcPort;

    try {
      final token = a.beginRemoteOffer();
      b.acceptRemoteOffer(
        OobBlob(
          type: OobBlob.typeOffer,
          deviceId: a.identity.deviceId,
          deviceName: 'A',
          platform: 'windows',
          fingerprint: a.identity.fingerprint,
          certDer: Identity.derOfCertPem(a.identity.certPem),
          token: token,
        ),
      );
      a.acceptRemoteAnswer(
        OobBlob(
          type: OobBlob.typeAnswer,
          deviceId: b.identity.deviceId,
          deviceName: 'B',
          platform: 'windows',
          fingerprint: b.identity.fingerprint,
          certDer: Identity.derOfCertPem(b.identity.certPem),
          token: token,
        ),
      );
      final aId = a.identity.deviceId;
      final bId = b.identity.deviceId;
      // 给 A 留下 B 的可达地址,B 离线后 outbox 才能主动拨回。
      a.store.updatePeerSeen(
        bId,
        '127.0.0.1',
        bPort,
        DateTime.now().millisecondsSinceEpoch,
      );

      await b.sendText(aId, '解绑后必须清除的本地聊天');
      expect(b.loadMessages(aId), isNotEmpty);
      await b.dispose();
      await a.unpair(bId);
      expect(a.peerById(bId), isNull);
      expect(a.store.unpairOutbox().map((e) => e.deviceId), contains(bId));

      // 同一身份与数据库重启,仍监听原端口。
      b = await LittleLawEngine.start(
        dataDir: dirB.path,
        grpcPort: bPort,
        discoveryPort: 49233,
        deviceName: 'B',
      );
      expect(b.peerById(aId), isNotNull);
      PeerRemoved? removed;
      final removedSub = b.events.listen((event) {
        if (event is PeerRemoved && event.peerId == aId) removed = event;
      });
      await a.pairing.flushUnpairOutbox();
      expect(a.store.unpairOutbox(), isEmpty);
      expect(b.peerById(aId), isNull, reason: '补发成功后对方必须清除信任关系');
      expect(b.loadMessages(aId), isEmpty, reason: '对端解绑后本机聊天消息必须立即归零');
      expect(removed, isNotNull);
      expect(removed!.remote, isTrue);
      expect(removed!.peerName, 'A');
      await removedSub.cancel();
    } finally {
      await a.dispose();
      await b.dispose();
      try {
        dirA.deleteSync(recursive: true);
        dirB.deleteSync(recursive: true);
      } catch (_) {}
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
