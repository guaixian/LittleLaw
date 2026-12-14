import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:grpc/grpc.dart';
import 'package:test/test.dart';

import 'package:littlelaw_core/src/generated/littlelaw.pb.dart' as pb;
import 'package:littlelaw_core/src/generated/littlelaw.pbgrpc.dart' as pbg;
import 'package:littlelaw_core/src/identity/identity.dart';
import 'package:littlelaw_core/src/oob/blob.dart';
import 'package:littlelaw_core/src/pairing/pairing.dart';
import 'package:littlelaw_core/src/store/store.dart';
import 'package:littlelaw_core/src/transport/transport.dart';

/// 可伪造 responder 的假配对服务端(TLS 身份为 B,但响应字段任意填),
/// 用于验证客户端入账校验:deviceId 绑定 / 证书自洽 / 指纹变更拒绝。
class _FakePairingServer extends pbg.PairingServiceBase {
  pb.DeviceInfo? responder;
  int confirmCalls = 0;

  @override
  Future<pb.PairResponse> requestPair(
          ServiceCall call, pb.PairRequest request) async =>
      pb.PairResponse(
        accepted: true,
        responder: responder,
        sessionToken: 'offer-token'.codeUnits,
        confirmNonce: 'nonce',
      );

  @override
  Future<pb.PairConfirmResponse> confirmPair(
      ServiceCall call, pb.PairConfirmRequest request) async {
    confirmCalls++;
    return pb.PairConfirmResponse(ok: true);
  }

  @override
  Future<pb.TapPairResponse> pairWithTap(
          ServiceCall call, pb.TapPairRequest request) async =>
      pb.TapPairResponse(
        accepted: true,
        responder: responder,
        sessionToken: 'offer-token'.codeUnits,
      );

  @override
  Future<pb.DeliverAnswerResponse> deliverAnswer(
          ServiceCall call, pb.DeliverAnswerRequest request) async =>
      pb.DeliverAnswerResponse(ok: false);

  @override
  Future<pb.UnpairResponse> unpair(
          ServiceCall call, pb.UnpairRequest request) async =>
      pb.UnpairResponse(ok: true);

  @override
  Future<pb.PairCancelResponse> cancelPair(
          ServiceCall call, pb.PairCancelRequest request) async =>
      pb.PairCancelResponse(ok: true);
}

void main() {
  late Directory dirA, dirB, dirC;
  late Identity idA, idB, idC;
  late Store storeA;
  late PairingManager pairingA;
  late _FakePairingServer fake;
  late Server server;
  late int port;

  List<int> derOf(Identity id) => Identity.derOfCertPem(id.certPem);

  pb.DeviceInfo infoOf(Identity id,
          {String? deviceId, String? fingerprint, List<int>? certDer}) =>
      pb.DeviceInfo(
        deviceId: deviceId ?? id.deviceId,
        deviceName: id.deviceName,
        platform: 'test',
        certFingerprint: fingerprint ?? id.fingerprint,
        certDer: certDer ?? derOf(id),
      );

  OobBlob blobOf(Identity id, String type, String token,
          {String? deviceId, String? fingerprint, List<int>? certDer}) =>
      OobBlob(
        type: type,
        deviceId: deviceId ?? id.deviceId,
        deviceName: id.deviceName,
        platform: 'test',
        fingerprint: fingerprint ?? id.fingerprint,
        token: token,
        certDer: certDer ?? derOf(id),
      );

  void seedPeer(String deviceId, String fingerprint) {
    storeA.upsertPeer(Peer(
      deviceId: deviceId,
      deviceName: 'seed',
      platform: 'test',
      certFingerprint: fingerprint,
      token: 'seed-token',
      pairedAtMs: 1,
    ));
  }

  setUpAll(() async {
    dirA = Directory.systemTemp.createTempSync('ll_pi_a_');
    dirB = Directory.systemTemp.createTempSync('ll_pi_b_');
    dirC = Directory.systemTemp.createTempSync('ll_pi_c_');
    idA = await Identity.loadOrCreate(dirA.path, deviceName: 'A');
    idB = await Identity.loadOrCreate(dirB.path, deviceName: 'B');
    idC = await Identity.loadOrCreate(dirC.path, deviceName: 'C');
    storeA = Store()..open('${dirA.path}/test.db');
    storeA.selfDeviceId = idA.deviceId;
    pairingA = PairingManager(identity: idA, store: storeA, grpcPort: 0);
    fake = _FakePairingServer();
    server = await serveEngine(identity: idB, services: [fake], port: 0);
    port = server.port!;
  });

  tearDownAll(() async {
    await server.shutdown();
    await pairingA.dispose();
    storeA.dispose();
    for (final d in [dirA, dirB, dirC]) {
      try {
        d.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  setUp(() {
    // 每例清掉 B/C 条目,避免指纹变更种子互相污染。
    storeA.removePeer(idB.deviceId);
    storeA.removePeer(idC.deviceId);
    fake.confirmCalls = 0;
    pairingA.cancelRemoteOffer();
  });

  group('rotateSessionToken 不再静默退化', () {
    test('空证书抛 ArgumentError', () {
      expect(() => pairingA.rotateSessionToken('tok', const []),
          throwsArgumentError);
    });

    test('垃圾证书抛 StateError', () {
      expect(() => pairingA.rotateSessionToken('tok', [1, 2, 3, 4]),
          throwsStateError);
    });

    test('有效证书:双方对称且不等于退化值', () async {
      final storeB = Store()..open('${dirB.path}/test.db');
      final pairingB = PairingManager(identity: idB, store: storeB, grpcPort: 0);
      try {
        final ab = pairingA.rotateSessionToken('tok', derOf(idB));
        final ba = pairingB.rotateSessionToken('tok', derOf(idA));
        expect(ab, ba);
        final degraded =
            sha256.convert(utf8.encode('ll-token-v2||tok')).toString();
        expect(ab, isNot(degraded));
      } finally {
        await pairingB.dispose();
        storeB.dispose();
      }
    });
  });

  group('acceptRemoteOffer 入账校验', () {
    test('无证书旧包明确失败且不入账', () {
      expect(
        () => pairingA.acceptRemoteOffer(
            blobOf(idB, OobBlob.typeOffer, 'tok', certDer: const [])),
        throwsStateError,
      );
      expect(storeA.getPeer(idB.deviceId), isNull);
    });

    test('证书与指纹不自洽拒绝', () {
      // 指纹报 B、证书给 C。
      expect(
        () => pairingA.acceptRemoteOffer(
            blobOf(idB, OobBlob.typeOffer, 'tok', certDer: derOf(idC))),
        throwsStateError,
      );
      expect(storeA.getPeer(idB.deviceId), isNull);
    });

    test('首次配对与同指纹重配成功;同 ID 异指纹拒绝覆盖', () {
      final peer =
          pairingA.acceptRemoteOffer(blobOf(idB, OobBlob.typeOffer, 'tok'));
      expect(peer.certFingerprint, idB.fingerprint);
      // 同指纹重配(幂等)允许。
      pairingA.acceptRemoteOffer(blobOf(idB, OobBlob.typeOffer, 'tok2'));
      // 同 deviceId 换成 C 的指纹+证书:拒绝,原条目不变。
      expect(
        () => pairingA.acceptRemoteOffer(blobOf(idC, OobBlob.typeOffer, 'tok3',
            deviceId: idB.deviceId)),
        throwsA(predicate(
            (e) => e is StateError && e.message.contains('fingerprint'))),
      );
      expect(storeA.getPeer(idB.deviceId)!.certFingerprint, idB.fingerprint);
    });
  });

  group('acceptRemoteAnswer 入账校验', () {
    test('无证书应答失败且不烧邀请,补证书后同一邀请可重试', () {
      final token = pairingA.beginRemoteOffer();
      expect(
        () => pairingA.acceptRemoteAnswer(
            blobOf(idB, OobBlob.typeAnswer, token, certDer: const [])),
        throwsStateError,
      );
      expect(storeA.getPeer(idB.deviceId), isNull);
      final peer =
          pairingA.acceptRemoteAnswer(blobOf(idB, OobBlob.typeAnswer, token));
      expect(peer.deviceId, idB.deviceId);
    });

    test('同 ID 异指纹应答拒绝覆盖', () {
      seedPeer(idB.deviceId, idC.fingerprint);
      final token = pairingA.beginRemoteOffer();
      expect(
        () => pairingA.acceptRemoteAnswer(blobOf(idB, OobBlob.typeAnswer, token)),
        throwsStateError,
      );
      expect(storeA.getPeer(idB.deviceId)!.certFingerprint, idC.fingerprint);
      expect(storeA.getPeer(idB.deviceId)!.token, 'seed-token');
    });
  });

  group('requestPairWith 入账校验(确认前拦截)', () {
    test('responder deviceId 与目标不一致:拒绝且不发 ConfirmPair', () async {
      fake.responder = infoOf(idB, deviceId: 'evil-device');
      final r = await pairingA.requestPairWith('127.0.0.1', port,
          targetDeviceId: idB.deviceId, expectedFingerprint: idB.fingerprint);
      expect(r.accepted, isFalse);
      expect(r.message, contains('device id mismatch'));
      expect(fake.confirmCalls, 0, reason: '校验必须在两阶段确认之前');
      expect(storeA.getPeer('evil-device'), isNull);
    });

    test('responder 无证书:拒绝且不发 ConfirmPair', () async {
      fake.responder = infoOf(idB, certDer: const []);
      final r = await pairingA.requestPairWith('127.0.0.1', port,
          targetDeviceId: idB.deviceId, expectedFingerprint: idB.fingerprint);
      expect(r.accepted, isFalse);
      expect(r.message, contains('cert missing'));
      expect(fake.confirmCalls, 0);
      expect(storeA.getPeer(idB.deviceId), isNull);
    });

    test('responder 证书与指纹不自洽:拒绝', () async {
      fake.responder = infoOf(idB, certDer: derOf(idC));
      final r = await pairingA.requestPairWith('127.0.0.1', port,
          targetDeviceId: idB.deviceId, expectedFingerprint: idB.fingerprint);
      expect(r.accepted, isFalse);
      expect(r.message, contains('cert invalid'));
      expect(fake.confirmCalls, 0);
    });

    test('已有同 ID 异指纹:拒绝覆盖且不发 ConfirmPair', () async {
      seedPeer(idB.deviceId, idC.fingerprint);
      fake.responder = infoOf(idB);
      final r = await pairingA.requestPairWith('127.0.0.1', port,
          targetDeviceId: idB.deviceId, expectedFingerprint: idB.fingerprint);
      expect(r.accepted, isFalse);
      expect(r.message, contains('fingerprint changed'));
      expect(fake.confirmCalls, 0);
      expect(storeA.getPeer(idB.deviceId)!.token, 'seed-token');
    });

    test('诚实 responder:正常配对入账', () async {
      fake.responder = infoOf(idB);
      final r = await pairingA.requestPairWith('127.0.0.1', port,
          targetDeviceId: idB.deviceId, expectedFingerprint: idB.fingerprint);
      expect(r.accepted, isTrue, reason: r.message);
      expect(fake.confirmCalls, 1);
      expect(storeA.getPeer(idB.deviceId)!.certFingerprint, idB.fingerprint);
    });
  });

  group('pairViaTap 入账校验', () {
    test('responder deviceId 与载荷不一致:拒绝', () async {
      fake.responder = infoOf(idB, deviceId: 'evil-device');
      final r = await pairingA.pairViaTap('127.0.0.1', port, 'tap',
          idB.fingerprint,
          expectedDeviceId: idB.deviceId);
      expect(r.accepted, isFalse);
      expect(r.message, contains('device id mismatch'));
      expect(storeA.getPeer('evil-device'), isNull);
    });

    test('responder 无证书:拒绝', () async {
      fake.responder = infoOf(idB, certDer: const []);
      final r = await pairingA.pairViaTap('127.0.0.1', port, 'tap',
          idB.fingerprint,
          expectedDeviceId: idB.deviceId);
      expect(r.accepted, isFalse);
      expect(r.message, contains('cert missing'));
      expect(storeA.getPeer(idB.deviceId), isNull);
    });

    test('已有同 ID 异指纹:拒绝覆盖', () async {
      seedPeer(idB.deviceId, idC.fingerprint);
      fake.responder = infoOf(idB);
      final r = await pairingA.pairViaTap('127.0.0.1', port, 'tap',
          idB.fingerprint,
          expectedDeviceId: idB.deviceId);
      expect(r.accepted, isFalse);
      expect(r.message, contains('fingerprint changed'));
      expect(storeA.getPeer(idB.deviceId)!.token, 'seed-token');
    });

    test('诚实 responder:正常配对入账', () async {
      fake.responder = infoOf(idB);
      final r = await pairingA.pairViaTap('127.0.0.1', port, 'tap',
          idB.fingerprint,
          expectedDeviceId: idB.deviceId);
      expect(r.accepted, isTrue, reason: r.message);
      expect(storeA.getPeer(idB.deviceId)!.certFingerprint, idB.fingerprint);
    });
  });
}
