import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

import '../crypto/ec_keys.dart' as ec;
import '../worker/crypto_worker.dart';

/// 设备身份:首次启动生成,终身不变。
///
/// 组成:
///  - deviceId: UUID v4
///  - deviceName: 用户可见名称(可改)
///  - EC P-256 密钥对 + 自签 X.509 证书(TLS 传输凭证)
///  - 证书指纹 = SHA-256(cert DER) hex,配对与连接时的信任锚
class Identity {
  Identity._({
    required this.deviceId,
    required this.deviceName,
    required this.deviceModel,
    required this.certPem,
    required this.keyPem,
    required this.fingerprint,
  });

  final String deviceId;
  String deviceName;

  /// 机型(如 "Xiaomi 13" / "iPhone 17 Pro Max" / "Windows 10 Pro"),
  /// 由应用层采集传入,纯引擎环境下回退为主机名。
  String deviceModel;
  final String certPem;
  final String keyPem;

  /// 证书 DER 的 SHA-256,hex 小写。全网唯一信任锚。
  final String fingerprint;

  static const _certFile = 'identity.crt';
  static const _keyFile = 'identity.key';
  static const _metaFile = 'identity.json';

  /// 证书有效期(天)。自签证书,过期不影响指纹校验(按指纹 pinning)。
  /// 注意:X.509 UTCTime 两位年份上限 2049,超出会回绕成非法有效期,
  /// 故取 20 年。
  static const certDays = 7300;

  /// 加载已有身份,不存在则生成。
  ///
  /// [deviceName] 用户自定义名;缺省按 "平台-型号" 生成。
  /// [deviceModel] 应用层采集的机型;缺省回退主机名。老身份文件缺字段时
  /// 自动补写(型号为空则后续启动再补)。
  static Future<Identity> loadOrCreate(
    String dataDir, {
    String? deviceName,
    String? deviceModel,
  }) async {
    final dir = Directory(dataDir);
    await dir.create(recursive: true);

    final certFile = File('${dir.path}/$_certFile');
    final keyFile = File('${dir.path}/$_keyFile');
    final metaFile = File('${dir.path}/$_metaFile');

    if (await certFile.exists() && await keyFile.exists()) {
      final certPem = await certFile.readAsString();
      final keyPem = await keyFile.readAsString();
      // meta 丢失/损坏恢复:证书 CN 里就有 deviceId(生成时写入),
      // 不会因 meta 半写而静默重新生成身份(那会让全部配对失联)。
      Map<String, dynamic> meta;
      if (await metaFile.exists()) {
        try {
          final parsed = jsonDecode(await metaFile.readAsString());
          if (parsed is! Map<String, dynamic> ||
              (parsed['deviceId'] as String?)?.isEmpty != false) {
            throw const FormatException('bad meta');
          }
          meta = parsed;
        } catch (_) {
          meta = _recoverMetaFromCert(certPem);
          await _atomicWrite(metaFile, jsonEncode(meta));
        }
      } else {
        meta = _recoverMetaFromCert(certPem);
        await _atomicWrite(metaFile, jsonEncode(meta));
      }
      final model = (meta['deviceModel'] as String?) ?? '';
      // 老身份补机型:应用层传入了就更新并落盘。
      if (model.isEmpty && deviceModel != null && deviceModel.isNotEmpty) {
        final updated = {
          'deviceId': meta['deviceId'] as String,
          'deviceName': meta['deviceName'] as String,
          'deviceModel': deviceModel,
        };
        await _atomicWrite(metaFile, jsonEncode(updated));
      }
      return Identity._(
        deviceId: meta['deviceId'] as String,
        deviceName: meta['deviceName'] as String,
        deviceModel: (meta['deviceModel'] as String?) ?? '',
        certPem: certPem,
        keyPem: keyPem,
        fingerprint: fingerprintOfCertPem(certPem),
      );
    }

    final id = const Uuid().v4();
    final model = (deviceModel == null || deviceModel.isEmpty)
        ? _fallbackModel()
        : deviceModel;
    final name = (deviceName == null || deviceName.isEmpty)
        ? _defaultName(model)
        : deviceName;
    final pair = CryptoUtils.generateEcKeyPair(curve: 'prime256v1');
    final priv = pair.privateKey as ECPrivateKey;
    final pub = pair.publicKey as ECPublicKey;

    final csr = X509Utils.generateEccCsrPem(
      {'CN': id, 'O': 'LittleLaw', 'OU': 'LittleLaw Device'},
      priv,
      pub,
    );
    final certPem = X509Utils.generateSelfSignedCertificate(
      priv,
      csr,
      certDays,
      sans: ['littlelaw.local'],
      // 不传 keyUsage:basic_utils 的 KeyUsage 扩展 BIT STRING 编码有 bug,
      // 会被 BoringSSL 严格拒绝。缺省 keyUsage = 不限制用途,满足 TLS。
      extKeyUsage: [ExtendedKeyUsage.SERVER_AUTH, ExtendedKeyUsage.CLIENT_AUTH],
      serialNumber: DateTime.now().millisecondsSinceEpoch.toString(),
    );
    final keyPem = CryptoUtils.encodeEcPrivateKeyToPem(priv);

    // 三文件全部 temp+rename 原子写:直接覆写时崩溃在写之间会留下
    // 混合残缺状态,下次启动静默重新生成身份 = 全部配对失联。
    // 顺序:证书 → 私钥 → meta(meta 是完整性标记,最后落位)。
    await _atomicWrite(certFile, certPem);
    await _atomicWrite(keyFile, keyPem);
    await _atomicWrite(
      metaFile,
      jsonEncode({'deviceId': id, 'deviceName': name, 'deviceModel': model}),
    );

    return Identity._(
      deviceId: id,
      deviceName: name,
      deviceModel: model,
      certPem: certPem,
      keyPem: keyPem,
      fingerprint: fingerprintOfCertPem(certPem),
    );
  }

  /// 临时文件 + rename 原子替换。
  static Future<void> _atomicWrite(File target, String content) async {
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(content, flush: true);
    await tmp.rename(target.path);
  }

  /// 从证书 CN 恢复 meta(deviceId 生成时写进 CN,是最后的真实来源)。
  static Map<String, dynamic> _recoverMetaFromCert(String certPem) {
    var deviceId = '';
    try {
      final parsed = X509Utils.x509CertificateFromPem(certPem);
      final subject = (parsed.tbsCertificate?.subject ?? '') as String;
      final m = RegExp(r'CN=([0-9a-fA-F-]{36})').firstMatch(subject);
      if (m != null) deviceId = m.group(1)!;
    } catch (_) {}
    if (deviceId.isEmpty) {
      throw const FileSystemException(
        'identity meta lost and cert CN unreadable; '
        'explicit recovery required',
      );
    }
    return {'deviceId': deviceId, 'deviceName': '已恢复设备', 'deviceModel': ''};
  }

  /// 持久化改名(只覆盖名称,型号不变)。
  Future<void> rename(String dataDir, String newName) async {
    deviceName = newName;
    await _atomicWrite(
      File('$dataDir/$_metaFile'),
      jsonEncode({
        'deviceId': deviceId,
        'deviceName': newName,
        'deviceModel': deviceModel,
      }),
    );
  }

  /// 从 PEM 计算指纹:剥头尾 → base64 解码 DER → SHA-256 → hex。
  static String fingerprintOfCertPem(String pem) {
    final der = derOfCertPem(pem);
    return sha256.convert(der).toString();
  }

  static List<int> derOfCertPem(String pem) {
    final body = pem
        .replaceAll('-----BEGIN CERTIFICATE-----', '')
        .replaceAll('-----END CERTIFICATE-----', '')
        .replaceAll(RegExp(r'\s+'), '');
    return base64Decode(body);
  }

  /// 从证书 DER 提取 EC 公钥(ECDH 密钥派生用)。失败抛异常。
  static ECPublicKey ecPublicKeyOfCertDer(List<int> certDer) =>
      ec.ecPublicKeyOfCertDer(certDer);

  /// 私钥 PEM → ECPrivateKey。
  static ECPrivateKey ecPrivateKeyOfPem(String keyPem) =>
      ec.ecPrivateKeyOfPem(keyPem);

  // ------------------------------------------------------------ 签名/验签

  /// 用身份私钥对消息做 ECDSA-P256(SHA-256) 签名,返回 r||s 各 32 字节。
  /// 用于发现层宣告报文签名(防伪造/防重放)。
  Uint8List signMessage(List<int> message) =>
      ec.ecdsaSignMessage(keyPem, message);

  /// 异步签名(worker 池):生产路径用这个,主线程不阻塞 12ms 级。
  Future<Uint8List> signMessageAsync(List<int> message) =>
      CryptoWorker.ecdsaSign(keyPem, message);

  /// 用证书公钥验证 ECDSA 签名(r||s 64B)。
  static bool verifyWithCertDer(
    List<int> certDer,
    List<int> message,
    List<int> sig64,
  ) => ec.ecdsaVerifyWithCertDer(certDer, message, sig64);

  /// 异步验签(worker 池)。
  static Future<bool> verifyWithCertDerAsync(
    List<int> certDer,
    List<int> message,
    List<int> sig64,
  ) => CryptoWorker.ecdsaVerify(certDer, message, sig64);

  /// 短认证串(SAS):双方各自对两个指纹排序后哈希取 6 位数字。
  /// 不经网络传输,肉眼核对即绑定双方真实证书,主动中间人必现形。
  static String computeSasPin(String fingerprintA, String fingerprintB) {
    final parts = [fingerprintA, fingerprintB]..sort();
    final digest = sha256
        .convert(utf8.encode('littlelaw-sas-v1:${parts[0]}:${parts[1]}'))
        .bytes;
    final n =
        ((digest[0] << 24) | (digest[1] << 16) | (digest[2] << 8) | digest[3]) &
        0x7fffffff;
    return (n % 1000000).toString().padLeft(6, '0');
  }

  /// 引擎层机型回退(无应用层采集时):主机名。
  static String _fallbackModel() {
    try {
      return Platform.localHostname;
    } catch (_) {
      return 'Unknown';
    }
  }

  /// 缺省设备名:平台-型号。
  static String _defaultName(String model) {
    final platform = platformName();
    final label = switch (platform) {
      'android' => '安卓',
      'ios' => '苹果',
      'windows' => 'Windows',
      'macos' => 'macOS',
      'linux' => 'Linux',
      _ => 'LittleLaw',
    };
    return '$label-$model';
  }

  static String platformName() {
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    if (Platform.isWindows) return 'windows';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isLinux) return 'linux';
    return 'unknown';
  }
}
