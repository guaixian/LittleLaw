import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'toast.dart';

/// 应用内自动更新:检查 GitHub Releases 最新版本,下载并安装。
/// - Windows:下载 littlelaw-windows-x64-setup.exe 并启动安装程序;
/// - Android:下载 app-arm64-v8a-release.apk 并拉起系统安装器;
/// - 其他平台:仅提示有新版本。
///
/// 安全约束:
///  - 下载 URL 必须是 https 且 host ∈ GitHub 官方域名白名单,每一跳
///    重定向都重新校验(手动跟随,不信任 HttpClient 自动跳转);
///  - 下载有总超时与字节上限,防慢速/无限流耗尽磁盘与电量;
///  - 下载完成强制校验 GitHub API 提供的 sha256 digest,不匹配删除拒装;
///  - 产物落在本端数据目录 tmp 下,不进系统共享临时目录。
class AppUpdate {
  AppUpdate({
    required this.version,
    required this.assetName,
    required this.url,
    required this.sizeBytes,
    required this.notes,
    required this.sha256Hex,
  });

  final String version; // 2.5.0(无 v 前缀)
  final String assetName;
  final String url; // 直链(browser_download_url)
  final int sizeBytes;
  final String notes;
  final String sha256Hex; // 产物 sha256(十六进制),来自 GitHub API digest
}

/// 检查结果三态(检查失败 ≠ 已是最新)。
enum UpdateCheckStatus { available, upToDate, error }

class UpdateCheckResult {
  UpdateCheckResult(this.status, [this.update, this.errorText]);
  final UpdateCheckStatus status;
  final AppUpdate? update;
  final String? errorText;
}

class Updater {
  static const repo = 'oulanxian/LittleLaw';
  static const _api = 'https://api.github.com/repos/$repo/releases/latest';

  static const _channel = MethodChannel('dev.littlelaw/share');

  /// 当前应用版本(与 pubspec 同步维护;发布时一起改)。
  static const currentVersion = '2.6.36';

  /// 下载源白名单:只允许 GitHub 官方域名,防 API/链路被劫持后跳到任意主机。
  static const _allowedHosts = {
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
    'api.github.com',
  };

  /// 下载字节上限:当前产物(apk/exe/dmg/deb)均在百 MB 量级,
  /// 500 MiB 留足增长余量,又能挡住无限流/超大文件耗尽磁盘。
  static const _maxDownloadBytes = 500 * 1024 * 1024;

  /// 下载总超时(含全部重定向与读体):慢速滴流也不能无限拖。
  static const _downloadTimeout = Duration(minutes: 10);

  /// Release JSON 上限:正常几十 KiB,2 MiB 足够容纳长更新说明。
  static const _maxJsonBytes = 2 * 1024 * 1024;

  static const _maxRedirects = 5;

  /// 简单 semver 比较:返回 <0 / 0 / >0;任一版本无法解析返回 null。
  ///
  /// 逐段数值比较 major/minor/patch(旧实现把三段压成一个整数,
  /// minor/patch ≥1000 时会进位串段,如 2.6.1000 被误判等于 2.7.0);
  /// 预发布后缀按 semver 规则:2.7.0-beta < 2.7.0,标识符逐个比较
  /// (数值标识按数值比且小于字符串标识,短列表在前缀相同时更小);
  /// `+build` 元数据不参与比较。
  static int? compareVersions(String a, String b) {
    final pa = _parseVersion(a);
    final pb = _parseVersion(b);
    if (pa == null || pb == null) return null;
    for (var i = 0; i < 3; i++) {
      if (pa.core[i] != pb.core[i]) return pa.core[i] < pb.core[i] ? -1 : 1;
    }
    final preA = pa.prerelease;
    final preB = pb.prerelease;
    if (preA.isEmpty && preB.isEmpty) return 0;
    if (preA.isEmpty) return 1; // 正式版 > 预发布
    if (preB.isEmpty) return -1;
    final n = preA.length < preB.length ? preA.length : preB.length;
    for (var i = 0; i < n; i++) {
      final x = preA[i];
      final y = preB[i];
      if (x == y) continue;
      final xi = int.tryParse(x);
      final yi = int.tryParse(y);
      if (xi != null && yi != null) return xi < yi ? -1 : 1;
      if (xi != null) return -1; // 数值标识 < 字符串标识
      if (yi != null) return 1;
      return x.compareTo(y) < 0 ? -1 : 1;
    }
    if (preA.length == preB.length) return 0;
    return preA.length < preB.length ? -1 : 1;
  }

  static ({List<int> core, List<String> prerelease})? _parseVersion(
      String v) {
    var s = v.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    final plus = s.indexOf('+');
    if (plus >= 0) s = s.substring(0, plus); // build 元数据忽略
    var prerelease = const <String>[];
    final dash = s.indexOf('-');
    if (dash >= 0) {
      final pre = s.substring(dash + 1);
      if (pre.isEmpty) return null;
      prerelease = pre.split('.');
      if (prerelease.any((id) => id.isEmpty)) return null;
      s = s.substring(0, dash);
    }
    final parts = s.split('.');
    if (parts.isEmpty || parts.length > 3) return null;
    final core = <int>[];
    for (final part in parts) {
      // 只接受纯数字段(拒绝 "6a" 这类半解析),防误判新旧。
      if (!RegExp(r'^\d+$').hasMatch(part)) return null;
      final value = int.tryParse(part);
      if (value == null) return null;
      core.add(value);
    }
    while (core.length < 3) {
      core.add(0);
    }
    return (core: core, prerelease: prerelease);
  }

  /// 查询最新版本。检查失败时返回 error 态(区别于"已是最新")。
  static Future<UpdateCheckResult> checkLatest() async {
    try {
      final json = await _getJson(_api);
      final tag = (json['tag_name'] ?? '') as String;
      if (!tag.startsWith('v')) {
        return UpdateCheckResult(
            UpdateCheckStatus.error, null, 'Release 标签无效: "$tag"');
      }
      final latest = tag.substring(1);
      final cmp = compareVersions(latest, currentVersion);
      if (cmp == null) {
        return UpdateCheckResult(
            UpdateCheckStatus.error, null, 'Release 版本号无法解析: "$tag"');
      }
      if (cmp <= 0) {
        return UpdateCheckResult(UpdateCheckStatus.upToDate);
      }

      // 按平台挑产物。
      String want;
      if (Platform.isWindows) {
        want = 'littlelaw-windows-x64-setup.exe';
      } else if (Platform.isAndroid) {
        want = 'app-arm64-v8a-release.apk';
      } else if (Platform.isMacOS) {
        want = 'littlelaw-macos.dmg';
      } else {
        want = 'littlelaw-linux-amd64.deb';
      }
      final assets = (json['assets'] ?? []) as List;
      Map? hit;
      for (final a in assets) {
        if ((a['name'] ?? '') == want) {
          hit = a as Map;
          break;
        }
      }
      if (hit == null) {
        return UpdateCheckResult(
            UpdateCheckStatus.error, null, 'Release 缺少产物 $want');
      }
      final url = (hit['browser_download_url'] ?? '') as String;
      if (!_isAllowedUrl(Uri.tryParse(url))) {
        return UpdateCheckResult(
            UpdateCheckStatus.error, null, '下载地址不受信任: $url');
      }
      // digest 形如 "sha256:<hex>";缺失/格式不对即拒绝(fail-closed,无哈希不安装)。
      final digest = (hit['digest'] ?? '') as String;
      final sha256Hex = digest.startsWith('sha256:') ? digest.substring(7) : '';
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256Hex)) {
        return UpdateCheckResult(
            UpdateCheckStatus.error, null, 'Release 产物缺少有效的 sha256 摘要,拒绝安装');
      }
      final sizeBytes = (hit['size'] as num?)?.toInt() ?? 0;
      if (sizeBytes > _maxDownloadBytes) {
        return UpdateCheckResult(UpdateCheckStatus.error, null,
            'Release 产物超过下载上限(${_maxDownloadBytes ~/ (1024 * 1024)} MiB),拒绝下载');
      }
      return UpdateCheckResult(
        UpdateCheckStatus.available,
        AppUpdate(
          version: latest,
          assetName: want,
          url: url,
          sizeBytes: sizeBytes,
          notes: ((json['body'] ?? '') as String)
              .split('\n')
              .take(12)
              .join('\n'),
          sha256Hex: sha256Hex,
        ),
      );
    } catch (e) {
      return UpdateCheckResult(UpdateCheckStatus.error, null, '$e');
    }
  }

  static bool _isAllowedUrl(Uri? uri) =>
      uri != null && uri.isScheme('https') && _allowedHosts.contains(uri.host);

  /// 手动跟随重定向的 GET:每一跳(含初始 URL 与重定向目标)都复检
  /// https + host 白名单,不合规立即抛错。GitHub 产物直链会 302 到
  /// release-assets.githubusercontent.com,白名单已含该域名。
  /// [deadline] 为整段请求(含读体由调用方继续遵守)的截止时刻。
  static Future<HttpClientResponse> _getFollowingRedirects(
    HttpClient client,
    Uri initial,
    DateTime deadline,
  ) async {
    var uri = initial;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      if (!_isAllowedUrl(uri)) {
        throw HttpException('下载地址不受信任: $uri');
      }
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        throw TimeoutException('请求超时', _downloadTimeout);
      }
      final req = await client.getUrl(uri).timeout(remaining);
      req.followRedirects = false;
      req.headers.set('User-Agent', 'littlelaw-updater');
      final res = await req.close().timeout(
          deadline.difference(DateTime.now()) > Duration.zero
              ? deadline.difference(DateTime.now())
              : Duration.zero);
      if (res.statusCode == 301 ||
          res.statusCode == 302 ||
          res.statusCode == 303 ||
          res.statusCode == 307 ||
          res.statusCode == 308) {
        final location = res.headers.value(HttpHeaders.locationHeader);
        // 排空并关闭重定向响应体,释放连接;超时则直接放弃等待。
        try {
          await res.drain<void>().timeout(const Duration(seconds: 5));
        } catch (_) {}
        if (location == null || location.isEmpty) {
          throw HttpException('HTTP ${res.statusCode} 缺少 Location');
        }
        if (hop == _maxRedirects) {
          throw const HttpException('重定向次数过多');
        }
        // 相对 Location 按当前 URI 解析;下一轮循环复检白名单。
        uri = uri.resolve(location);
        continue;
      }
      return res;
    }
    throw const HttpException('重定向次数过多');
  }

  /// 下载到数据目录下的 tmp(不进系统共享临时目录),校验 sha256 后返回本地路径。
  /// [progress] 回调 (已下载, 总量),节流至约每 200ms / 1 MiB 一次。
  static Future<String> download(AppUpdate u, String dataDir,
      void Function(int done, int total) progress) async {
    if (u.sizeBytes > _maxDownloadBytes) {
      throw '安装包超过下载上限(${_maxDownloadBytes ~/ (1024 * 1024)} MiB),已取消';
    }
    final tmpDir = Directory('$dataDir/tmp');
    if (!tmpDir.existsSync()) tmpDir.createSync(recursive: true);
    final file = File('${tmpDir.path}/${u.assetName}');
    final sink = file.openWrite();
    HttpClient? client;
    var sinkClosed = false;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      // 总超时从发起请求起算,覆盖重定向与整个读体过程。
      final deadline = DateTime.now().add(_downloadTimeout);
      final res = await _getFollowingRedirects(
          client, Uri.parse(u.url), deadline);
      if (res.statusCode != 200) {
        try {
          await res.drain<void>().timeout(const Duration(seconds: 5));
        } catch (_) {}
        throw HttpException('HTTP ${res.statusCode}');
      }
      if (res.contentLength > _maxDownloadBytes) {
        throw '安装包超过下载上限(${_maxDownloadBytes ~/ (1024 * 1024)} MiB),已取消';
      }
      final total = res.contentLength > 0 ? res.contentLength : u.sizeBytes;
      var done = 0;
      var lastReportAt = DateTime.fromMillisecondsSinceEpoch(0);
      var lastReported = -1;
      void report({bool force = false}) {
        final now = DateTime.now();
        // 节流:避免每块都触发 UI setState;完成时强制报一次。
        if (!force &&
            now.difference(lastReportAt) <
                const Duration(milliseconds: 200) &&
            done - lastReported < 1024 * 1024) {
          return;
        }
        lastReportAt = now;
        lastReported = done;
        try {
          progress(done, total);
        } catch (_) {
          // UI 回调异常不应中断下载。
        }
      }

      // 手动订阅以便总超时到点能真正取消读体(Stream.timeout 是
      // 空闲超时,慢速滴流永远触发不了)。
      final completer = Completer<void>();
      late final StreamSubscription<List<int>> sub;
      final remaining = deadline.difference(DateTime.now());
      final timer =
          Timer(remaining > Duration.zero ? remaining : Duration.zero, () {
        if (!completer.isCompleted) {
          completer.completeError(
              TimeoutException('下载超时', _downloadTimeout));
        }
        sub.cancel();
      });
      sub = res.listen(
        (chunk) {
          done += chunk.length;
          // 字节上限:声明大小与实际流量双查;API 给了 size 时
          // 超出即异常(最终还有 sha256 兜底,这里先止损)。
          if (done > _maxDownloadBytes ||
              (u.sizeBytes > 0 && done > u.sizeBytes)) {
            if (!completer.isCompleted) {
              completer.completeError('安装包大小异常,已取消下载');
            }
            sub.cancel();
            return;
          }
          sink.add(chunk);
          report();
        },
        onError: (Object e) {
          if (!completer.isCompleted) completer.completeError(e);
        },
        onDone: () {
          if (!completer.isCompleted) completer.complete();
        },
        cancelOnError: true,
      );
      try {
        await completer.future;
      } finally {
        timer.cancel();
        await sub.cancel();
      }
      report(force: true);
      if (u.sizeBytes > 0 && done != u.sizeBytes) {
        throw '安装包不完整($done/${u.sizeBytes} 字节),已取消';
      }
      await sink.flush();
      await sink.close();
      sinkClosed = true;
      client.close();
      client = null;

      // 完整性校验:哈希不匹配即删除拒装(防 Release 被替换/下载链路劫持)。
      final actual = await _sha256OfFile(file);
      if (!_hexEqualsConstTime(actual, u.sha256Hex)) {
        try {
          file.deleteSync();
        } catch (_) {}
        throw '安装包校验失败(sha256 不匹配),已删除';
      }
      return file.path;
    } catch (e) {
      if (!sinkClosed) {
        try {
          await sink.close();
        } catch (_) {}
      }
      client?.close(force: true);
      try {
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
      rethrow;
    }
  }

  /// 安装/启动安装程序。
  static Future<void> install(String path) async {
    if (Platform.isWindows) {
      // Inno Setup 安装器接管(用户按提示完成覆盖安装)。
      await Process.start(path, const [], mode: ProcessStartMode.detached);
      return;
    }
    if (Platform.isAndroid) {
      await _channel.invokeMethod('installApk', {'path': path});
      return;
    }
    showToast('该平台请手动下载更新包', type: ToastType.info);
  }

  /// 安装包遗留清理(启动时/安装后调用;Windows 安装器运行中删除可能失败,容忍)。
  static void cleanupInstallers(String dataDir, {String? exceptPath}) {
    try {
      final tmpDir = Directory('$dataDir/tmp');
      if (!tmpDir.existsSync()) return;
      final keep = exceptPath == null
          ? null
          : File(exceptPath).absolute.path.toLowerCase();
      for (final f in tmpDir.listSync()) {
        final name = f.path.replaceAll('\\', '/').split('/').last;
        final isSetup =
            name.startsWith('littlelaw-') && name.endsWith('.exe');
        final isApk = name.startsWith('app-') && name.endsWith('.apk');
        if (!isSetup && !isApk) continue;
        if (keep != null &&
            f is File &&
            f.absolute.path.toLowerCase() == keep) {
          continue;
        }
        try {
          f.deleteSync(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  static Future<Map<String, dynamic>> _getJson(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      final res =
          await _getFollowingRedirects(client, Uri.parse(url), deadline);
      if (res.statusCode != 200) {
        try {
          await res.drain<void>().timeout(const Duration(seconds: 5));
        } catch (_) {}
        throw HttpException('HTTP ${res.statusCode}');
      }
      // 限量读体:超限即取消,不把任意大响应读进内存。
      final bytes = <int>[];
      // 空闲超时取剩余总时限与 15s 的较小者,每块再查截止时刻,
      // 慢速滴流最迟在截止后一个空闲窗口内被掐断。
      await for (final chunk in res.timeout(const Duration(seconds: 15))) {
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException('请求超时', const Duration(seconds: 30));
        }
        bytes.addAll(chunk);
        if (bytes.length > _maxJsonBytes) {
          throw const HttpException('Release 信息过大');
        }
      }
      return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } finally {
      client.close(force: true);
    }
  }

  /// 流式 sha256(避免整包读入内存)。
  static Future<String> _sha256OfFile(File f) async {
    final out = _DigestCollector();
    final input = sha256.startChunkedConversion(out);
    await f.openRead().listen(input.add).asFuture<void>();
    input.close();
    return out.hash ?? '';
  }
}

class _DigestCollector implements Sink<Digest> {
  String? hash;

  @override
  void add(Digest data) => hash = data.toString();

  @override
  void close() {}
}

bool _hexEqualsConstTime(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}
