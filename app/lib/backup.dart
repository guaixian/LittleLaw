import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';
import 'package:littlelaw_core/littlelaw_core.dart';

import 'toast.dart';

/// 备份与恢复:打包身份 + 消息库 + 收件箱元数据,口令加密。
///
/// 安全约束:
///  - 解包白名单:只接受固定 4 个文件名,拒绝一切路径穿越(Zip Slip);
///  - 解包/落盘全部在本端数据目录 tmp 下,不进系统共享临时目录;
///  - 恢复先全部解包校验,再 dispose 引擎,把现有关键文件快照到回滚目录,
///    最后逐文件 rename 到位;任一步失败都用回滚快照还原旧文件;
///  - 身份三件套(crt/key/json)缺一即拒绝恢复,绝不与旧私钥/旧证书混搭。
class BackupManager {
  BackupManager(this._engine);
  final LittleLawEngine _engine;

  static const _backupFiles = [
    'littlelaw.db',
    'identity.crt',
    'identity.key',
    'identity.json',
  ];

  static const _identityFiles = [
    'identity.crt',
    'identity.key',
    'identity.json',
  ];

  /// 恢复时一并快照/清理的 SQLite 旁文件:旧 wal/shm 若残留,新库会被
  /// SQLite 当作旧库的日志重放,轻则报错重则串数据,必须清掉。
  static const _dbSidecars = ['littlelaw.db-wal', 'littlelaw.db-shm'];

  // ---- 解压上限(防 zip 炸弹)----
  // 合法备份只有 4 个文件;条目数给一点余量容忍其它工具加的目录条目。
  static const _maxEntries = 16;
  // db 只存消息文本/ops/元数据(附件本体在 inbox,不进备份),1 GiB 已是
  // 极端上限;且整包在内存里解密+解压,更大只会 OOM,故创建/恢复同限。
  static const _maxTotalBytes = 1024 * 1024 * 1024; // 1 GiB
  // 身份文件实际各 ~1 KiB,256 KiB 上限足够宽容。
  static const _maxIdentityFileBytes = 256 * 1024;
  // 加密包本身:明文上限 + LLBK 头/盐/nonce/MAC 余量,读入内存前先查。
  static const _maxPackedBytes = _maxTotalBytes + 1024 * 1024;

  /// 数据目录下的临时工作区(唯一临时位置约定,启动时可整体清理)。
  static Directory _tmpArea(String dataDir) {
    final d = Directory('$dataDir/tmp');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  /// 启动时清理:上次异常退出残留的 restore_* 工作区。
  ///
  /// 例外:含 `rollback/INCOMPLETE` 标记的目录说明上次在换文件途中崩溃,
  /// 数据目录可能处于新旧混搭状态,回滚快照是唯一旧数据副本,不得删。
  /// 本函数在引擎启动后才被调用(main.dart),已来不及自动回滚,只能
  /// 保留现场供人工恢复;真正的开机自动回滚需在引擎 start 前调用。
  static void cleanupResidual(String dataDir) {
    try {
      final d = Directory('$dataDir/tmp');
      if (!d.existsSync()) return;
      for (final e in d.listSync()) {
        final name = e.path.replaceAll('\\', '/').split('/').last;
        if (!name.startsWith('restore_')) continue;
        if (File('${e.path}/rollback/INCOMPLETE').existsSync()) continue;
        try {
          e.deleteSync(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// 创建加密备份,返回保存路径(用户取消返回 null)。
  Future<String?> createBackup(String passphrase) async {
    if (passphrase.length < 6) {
      showToast('口令至少 6 个字符', type: ToastType.error);
      return null;
    }
    final dir = Directory(_engine.dataDir);
    // 身份三件套缺一不备份:否则产出的备份恢复时会被拒绝(防混搭),
    // 与其生成废包不如当场报错。
    for (final name in _backupFiles) {
      if (!File('${dir.path}/$name').existsSync()) {
        showToast('数据文件缺失($name),无法备份', type: ToastType.error);
        return null;
      }
    }

    // 快照一致性(尽力而为):身份文件除改名外不变,先读;db 则
    // checkpoint(TRUNCATE 把 WAL 全部并入主文件)后立刻读,读完若
    // wal 又非空,说明读的窗口内有新写入提交,主文件可能被写一半/
    // 缺最新事务,重做一轮(最多 3 次,持续写入则接受最后一次)。
    // 真正的原子快照需 core 提供 VACUUM INTO / sqlite3 backup API,
    // 或暂停引擎写入,本层做不到;此法保证绝大多数情况下单文件完整。
    final contents = <String, List<int>>{};
    for (final name in _identityFiles) {
      contents[name] = await File('${dir.path}/$name').readAsBytes();
    }
    List<int>? dbBytes;
    for (var attempt = 0; attempt < 3; attempt++) {
      _engine.checkpointDb();
      dbBytes = await File('${dir.path}/littlelaw.db').readAsBytes();
      final wal = File('${dir.path}/littlelaw.db-wal');
      if (!wal.existsSync() || wal.lengthSync() == 0) break;
    }
    contents['littlelaw.db'] = dbBytes!;
    if (!_isSqliteDb(dbBytes)) {
      showToast('消息库文件异常,无法备份', type: ToastType.error);
      return null;
    }
    final total = contents.values.fold<int>(0, (s, b) => s + b.length);
    if (total > _maxTotalBytes) {
      showToast('数据超过备份上限(1 GiB),无法备份', type: ToastType.error);
      return null;
    }

    final archive = Archive();
    for (final name in _backupFiles) {
      final data = contents[name]!;
      archive.add(ArchiveFile(name, data.length, data));
    }
    final zip = ZipEncoder().encode(archive);
    final blob = await BackupCodec.encrypt(zip, passphrase);

    final ts = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final defaultName =
        'littlelaw-backup-${ts.year}${two(ts.month)}${two(ts.day)}-${two(ts.hour)}${two(ts.minute)}.llbk';
    final result = await FilePicker.saveFile(
      fileName: defaultName,
      bytes: blob,
    );
    if (result == null) return null;
    // file_picker 12.x 返回 Uri;平台已用传入的 bytes 自动写盘。
    String savePath;
    if (result.isScheme('file')) {
      savePath = result.toFilePath();
      // 个别平台不落盘的兜底:确认不存在才手动写。
      if (!File(savePath).existsSync()) {
        await File(savePath).writeAsBytes(blob);
      }
    } else {
      // content:// (Android SAF)等:平台已写入,仅展示 URI。
      savePath = result.toString();
    }
    showToast('备份已保存', type: ToastType.success);
    return savePath;
  }

  /// 恢复备份:解密解包校验后写入数据目录。
  /// 返回 true 表示引擎已 dispose、需要重启应用生效(恢复成功或已回滚
  /// 都如此);false 表示未动现有数据,可继续使用。
  Future<bool> restoreBackup(String path, String passphrase) async {
    // 读入内存前先查大小,防超大文件直接 OOM。
    final packedLength = await File(path).length();
    if (packedLength > _maxPackedBytes) {
      showToast('备份文件过大,已取消恢复', type: ToastType.error);
      return false;
    }
    final bytes = await File(path).readAsBytes();
    final zip = await BackupCodec.decrypt(bytes, passphrase);

    // archive 的 ZipDecoder 是惰性的:decodeBytes 只读中央目录,
    // entry.size 是头里声明的解压后大小,content 访问时才真正解压。
    // 因此先用声明大小做上限检查,再逐个解压;解压后还要复核实际
    // 长度,防头里谎报小尺寸。callback 按原始条目触发,可数出
    // 重名条目(archive.files 会把重名合并,数不出来)。
    var rawEntries = 0;
    final rawNames = <String>[];
    final archive = ZipDecoder().decodeBytes(zip, callback: (entry) {
      rawEntries++;
      rawNames.add(entry.name);
    });
    // 重名条目:archive 会静默合并(只留第一份),构造者可借此让
    // 校验看到一份、解压拿到另一份,直接拒绝。
    if (rawNames.toSet().length != rawNames.length) {
      showToast('备份中包含重名条目,已取消恢复', type: ToastType.error);
      return false;
    }
    if (rawEntries > _maxEntries) {
      showToast('备份条目过多,已取消恢复', type: ToastType.error);
      return false;
    }
    final names = archive.files.map((f) => f.name).toSet();
    // 身份三件套 + db 必须齐全:缺任一身份文件都拒绝,绝不拿现有
    // 设备的旧私钥/旧证书与备份的另一半拼凑(那必然配对全失联)。
    final missing = _backupFiles.where((n) => !names.contains(n)).toList();
    if (missing.isNotEmpty) {
      showToast('备份内容不完整(缺 ${missing.join(', ')})',
          type: ToastType.error);
      return false;
    }
    var declaredTotal = 0;
    for (final file in archive.files) {
      if (!file.isFile) {
        // 目录条目冒充关键文件:齐全性检查会被骗过,拒绝。
        if (_backupFiles.contains(file.name)) {
          showToast('备份条目类型异常,已取消恢复', type: ToastType.error);
          return false;
        }
        continue;
      }
      if (file.isSymbolicLink || !_backupFiles.contains(file.name)) {
        showToast('备份中包含不认识的条目 "${file.name}",已取消恢复',
            type: ToastType.error);
        return false;
      }
      if (file.size < 0) {
        showToast('备份条目大小异常,已取消恢复', type: ToastType.error);
        return false;
      }
      if (_identityFiles.contains(file.name) &&
          file.size > _maxIdentityFileBytes) {
        showToast('备份中身份文件过大,已取消恢复', type: ToastType.error);
        return false;
      }
      declaredTotal += file.size;
      if (declaredTotal > _maxTotalBytes) {
        showToast('备份解压后过大,已取消恢复', type: ToastType.error);
        return false;
      }
    }

    // 白名单解包到数据目录 tmp 下(同盘,后续 rename 近原子)。
    final rand = Random.secure();
    final tag = List<int>.generate(6, (_) => rand.nextInt(16))
        .map((b) => b.toRadixString(16))
        .join();
    final tmp = Directory('${_tmpArea(_engine.dataDir).path}/restore_$tag');
    var keepTmp = false; // 回滚也失败时保留现场(含旧数据快照)
    try {
      tmp.createSync(recursive: true);
      var actualTotal = 0;
      for (final file in archive.files) {
        if (!file.isFile) continue;
        final data = file.content;
        // 复核实际解压长度(声明大小可谎报)。
        if (_identityFiles.contains(file.name) &&
            data.length > _maxIdentityFileBytes) {
          throw '备份中身份文件过大,已取消恢复';
        }
        actualTotal += data.length;
        if (actualTotal > _maxTotalBytes) {
          throw '备份解压后过大,已取消恢复';
        }
        await File('${tmp.path}/${file.name}')
            .writeAsBytes(data, flush: true);
      }

      // 停引擎前先做基本校验:校验不过现有数据毫发无损,直接取消。
      await _validateRestored(tmp);

      // 全部校验通过才停引擎;此后无论成败都必须重启。
      await _engine.dispose();
      final dir = Directory(_engine.dataDir);
      final rollback = Directory('${tmp.path}/rollback');
      // 快照未完成前原文件未被触碰,失败无需(也不能)回滚:
      // 此时快照缺文件只代表还没拷到,拿它回滚会误删原件。
      var snapshotDone = false;
      final existed = <String>{};
      try {
        // 1) 快照现有关键文件(含 wal/shm)到回滚目录。引擎已停,
        //    拷贝是一致的;记录哪些原本存在,回滚时只还原这些,
        //    原本不存在的则删掉新落位文件,不留混搭。
        rollback.createSync(recursive: true);
        // 崩溃标记:换文件完成前进程若死,启动清理靠它保留快照。
        File('${rollback.path}/INCOMPLETE')
            .writeAsStringSync('restore in progress', flush: true);
        for (final name in [..._backupFiles, ..._dbSidecars]) {
          final src = File('${dir.path}/$name');
          if (await src.exists()) {
            await src.copy('${rollback.path}/$name');
            existed.add(name);
          }
        }
        snapshotDone = true;

        // 2) 清旧 wal/shm,再逐文件换入新文件(身份先、db 最后:
        //    db 是最显眼的"已恢复"标记,中途崩溃时混搭状态至少
        //    仍是旧库配新身份,而非新库被旧 wal 重放)。
        for (final name in _dbSidecars) {
          final sidecar = File('${dir.path}/$name');
          if (await sidecar.exists()) await sidecar.delete();
        }
        for (final name in [..._identityFiles, 'littlelaw.db']) {
          final src = File('${tmp.path}/$name');
          final dst = File('${dir.path}/$name');
          // rename 同盘近原子;失败(占用)退化为 copy+delete。
          try {
            if (await dst.exists()) await dst.delete();
            await src.rename(dst.path);
          } catch (_) {
            await src.copy(dst.path);
            await src.delete();
          }
        }

        // 3) 落位后复检:防 rename/copy 半写留下的截断文件被当成功。
        await _validateRestored(dir);
        // 成功:撤崩溃标记,tmp(含回滚快照)由 finally 清掉。
        try {
          File('${rollback.path}/INCOMPLETE').deleteSync();
        } catch (_) {}
        return true;
      } catch (e) {
        if (!snapshotDone) {
          showToast('恢复失败($e),原数据未被修改,请重启应用',
              type: ToastType.error);
          return true;
        }
        // 换文件/复检失败:用快照回滚旧文件(含 wal/shm)。
        final rolledBack = await _rollback(dir, rollback, existed);
        if (rolledBack) {
          showToast('恢复失败($e),已回滚到原数据,请重启应用',
              type: ToastType.error);
        } else {
          keepTmp = true;
          showToast('恢复失败且回滚未完成,旧数据快照保留在 '
              '${rollback.path},请勿删除并重启应用',
              type: ToastType.error);
        }
        return true; // 引擎已 disposed,必须重启
      }
    } catch (e) {
      showToast('$e', type: ToastType.error);
      return false;
    } finally {
      if (!keepTmp) {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// 用回滚快照还原数据目录。成功返回 true。
  /// 快照用 copy 而非 rename 还原:即使还原中途再失败,快照原件仍在。
  Future<bool> _rollback(
      Directory dir, Directory rollback, Set<String> existed) async {
    try {
      for (final name in [..._backupFiles, ..._dbSidecars]) {
        final snap = File('${rollback.path}/$name');
        final dst = File('${dir.path}/$name');
        if (existed.contains(name)) {
          // 快照完成时拷过的文件必须在;不在说明快照已损坏,报失败
          // 保留现场,而不是把缺失当作"原本不存在"删掉原件。
          if (!await snap.exists()) return false;
          await snap.copy(dst.path);
        } else if (await dst.exists()) {
          // 原本不存在:删掉新落位的,避免与还原的旧文件混搭。
          await dst.delete();
        }
      }
      // 还原后基本复检(db 头 + 身份一致性);旧数据原本就坏时
      // 复检会失败,但文件已尽力还原,仍报回滚完成更诚实?不——
      // 复检失败说明现状不可信,保留快照供人工处理。
      await _validateRestored(dir);
      try {
        File('${rollback.path}/INCOMPLETE').deleteSync();
      } catch (_) {}
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 恢复文件基本校验(解包后、落位后、回滚后共用):
  ///  - db:SQLite 文件头 + 页大小合法 + 文件大小是页大小整数倍;
  ///  - identity.json:可解析、deviceId/deviceName 为非空字符串;
  ///  - identity.crt:PEM 证书可解析出公钥,且证书 CN 含 json 的
  ///    deviceId(生成身份时 CN=deviceId,三件套同源的基本证据);
  ///  - identity.key:PEM 私钥可解析。
  /// 局限:私钥与证书是否数学配对需 pointycastle 参与运算,app 层
  /// 未直接依赖该包,此处不验;不配对的备份会在重启建引擎时报错,
  /// 届时回滚快照已随 tmp 清理——故校验尽量前置到停引擎之前。
  Future<void> _validateRestored(Directory dir) async {
    final dbFile = File('${dir.path}/littlelaw.db');
    if (!await dbFile.exists() || !_isSqliteDbFile(dbFile)) {
      throw '备份中的消息库文件损坏,已取消恢复';
    }
    final metaRaw = await File('${dir.path}/identity.json').readAsString();
    final meta = jsonDecode(metaRaw);
    if (meta is! Map<String, dynamic>) {
      throw '备份中的身份元数据损坏,已取消恢复';
    }
    final deviceId = meta['deviceId'];
    final deviceName = meta['deviceName'];
    if (deviceId is! String ||
        deviceId.isEmpty ||
        deviceName is! String ||
        deviceName.isEmpty) {
      throw '备份中的身份元数据不完整,已取消恢复';
    }
    final certPem = await File('${dir.path}/identity.crt').readAsString();
    if (!certPem.contains('-----BEGIN CERTIFICATE-----')) {
      throw '备份中的身份证书损坏,已取消恢复';
    }
    final der = Identity.derOfCertPem(certPem);
    // 公钥可解析 + 指纹可算,才算结构完整的证书。
    Identity.ecPublicKeyOfCertDer(der);
    Identity.fingerprintOfCertPem(certPem);
    if (!_containsBytes(der, utf8.encode(deviceId))) {
      throw '备份中证书与身份元数据不一致,已取消恢复';
    }
    final keyPem = await File('${dir.path}/identity.key').readAsString();
    if (!keyPem.contains('PRIVATE KEY-----')) {
      throw '备份中的身份私钥损坏,已取消恢复';
    }
    Identity.ecPrivateKeyOfPem(keyPem);
  }

  /// 从文件头 100 字节解析 SQLite 页大小;头不合法返回 null。
  static int? _sqlitePageSize(List<int> head) {
    if (head.length < 100) return null;
    const magic = 'SQLite format 3';
    for (var i = 0; i < magic.length; i++) {
      if (head[i] != magic.codeUnitAt(i)) return null;
    }
    if (head[15] != 0) return null;
    // 页大小:16-17 字节大端,1 表示 65536;须为 512..65536 的 2 的幂。
    var pageSize = (head[16] << 8) | head[17];
    if (pageSize == 1) pageSize = 65536;
    if (pageSize < 512 ||
        pageSize > 65536 ||
        (pageSize & (pageSize - 1)) != 0) {
      return null;
    }
    return pageSize;
  }

  /// SQLite 文件头校验(内存版,创建备份时用)。
  static bool _isSqliteDb(List<int> bytes) {
    final pageSize = _sqlitePageSize(bytes);
    return pageSize != null && bytes.length % pageSize == 0;
  }

  /// SQLite 文件头校验(文件版,只读头 100 字节,不整库入内存)。
  static bool _isSqliteDbFile(File f) {
    try {
      final length = f.lengthSync();
      if (length < 100) return false;
      final raf = f.openSync();
      try {
        final pageSize = _sqlitePageSize(raf.readSync(100));
        return pageSize != null && length % pageSize == 0;
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      return false;
    }
  }

  static bool _containsBytes(List<int> haystack, List<int> needle) {
    if (needle.isEmpty || needle.length > haystack.length) return false;
    outer:
    for (var i = 0; i + needle.length <= haystack.length; i++) {
      for (var j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) continue outer;
      }
      return true;
    }
    return false;
  }
}
