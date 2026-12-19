import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart'
    show LiquidGlass;
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'adaptive_shell.dart';
import 'avatar.dart';
import 'backup.dart';
import 'call.dart';
import 'call_page.dart';
import 'chat_page.dart';
import 'device_info.dart';
import 'feature_pages.dart';
import 'feature_store.dart';
import 'globals.dart';
import 'group_create_page.dart';
import 'hotspot_page.dart';
import 'i18n.dart';
import 'intro_page.dart';
import 'message_notifications.dart';
import 'messages_page.dart';
import 'pins.dart';
import 'profile_setup.dart';
import 'push_wake.dart';
import 'quick_pair_page.dart';
import 'remote_pair_page.dart';
import 'search_page.dart';
import 'settings_page.dart';
import 'share_handler.dart';
import 'share_out.dart';
import 'theme/app_theme.dart';
import 'theme/glass_tokens.dart';
import 'toast.dart';
import 'updater.dart';
import 'webrtc_link.dart';
import 'widgets/glass.dart';
import 'widgets/app_icon.dart';

/// 命令行参数(便于同机多实例测试):
///   littlelaw.exe --data-dir C:\tmp\ll2 --name 测试机2
String? _argDataDir;
String? _argDeviceName;

/// 全局引擎单例。
LittleLawEngine? _engine;

/// 回前台恢复局域网监听:iOS 后台挂起/换网后 gRPC 监听可能已被
/// 系统关闭,发现却仍宣告旧端口,对端配对连接被拒。回前台立即
/// 自检重启监听并重新宣告,不等看门狗周期。
class _LanLifecycleObserver with WidgetsBindingObserver {
  _LanLifecycleObserver(this.engine);
  final LittleLawEngine engine;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(engine.recoverLanListener());
    }
  }
}

_LanLifecycleObserver? _lanLifecycleObserver;

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized(); // 视频播放
  for (var i = 0; i < args.length - 1; i++) {
    if (args[i] == '--data-dir') _argDataDir = args[i + 1];
    if (args[i] == '--name') _argDeviceName = args[i + 1];
  }
  // 玻璃 shader 预热与偏好加载并行:不预热时首个玻璃面会先画
  // 一两帧回退灰面再变真玻璃(底部 tab 灰闪的来源之一)。
  await Future.wait([
    LiquidGlass.precache(),
    themeController.load(),
    glassEffects.load(), // 性能模式偏好
    ProfilePrefs.load(),
    Pins.load(),
    FeatureStore.load(), // 个性签名/聊天壁纸
    L10n.load(), // 语言设置(跟随系统/中文/English)
  ]);
  runApp(const LittleLawApp());
}

Timer? _scheduledTimer;

/// 定时发送执行器:每 20 秒检查到期项并发出(应用存活期间)。
void _startScheduledRunner(LittleLawEngine engine) {
  _scheduledTimer?.cancel();
  _scheduledTimer = Timer.periodic(const Duration(seconds: 20), (_) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final due = FeatureStore.scheduled.value
        .where((e) => e.atMs <= now)
        .toList();
    if (due.isEmpty) return;
    final rest = FeatureStore.scheduled.value
        .where((e) => e.atMs > now)
        .toList();
    await FeatureStore.saveScheduled(rest);
    for (final item in due) {
      try {
        if (item.isGroup) {
          await engine.sendGroupText(
            item.convKey,
            item.text,
            entities: item.entities,
          );
        } else {
          await engine.sendText(
            item.convKey,
            item.text,
            entities: item.entities,
          );
        }
      } catch (_) {}
    }
  });
}

class LittleLawApp extends StatelessWidget {
  const LittleLawApp({super.key});

  @override
  Widget build(BuildContext context) {
    return GlassEffectsScope(
      effects: glassEffects,
      child: AnimatedBuilder(
        animation: themeController,
        builder: (context, _) => MaterialApp(
          title: 'LittleLaw',
          debugShowCheckedModeBanner: false,
          navigatorKey: navigatorKey,
          scaffoldMessengerKey: rootScaffoldMessengerKey,
          theme: themeController.light(),
          darkTheme: themeController.dark(),
          themeMode: themeController.mode,
          locale: L10n.localeOf(context),
          supportedLocales: const [Locale('zh'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          // 限制系统字号缩放:0.9 ~ 1.2,防止仪表盘/表格被撑破。
          builder: (context, child) {
            final mq = MediaQuery.of(context);
            return MediaQuery(
              data: mq.copyWith(
                textScaler: mq.textScaler.clamp(
                  minScaleFactor: 0.9,
                  maxScaleFactor: 1.2,
                ),
              ),
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: const BootPage(),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 启动页:初始化引擎
// ---------------------------------------------------------------------------

class BootPage extends StatefulWidget {
  const BootPage({super.key});

  @override
  State<BootPage> createState() => _BootPageState();
}

class _BootPageState extends State<BootPage> {
  String? _error;
  StreamSubscription<String>? _rcErrSub;

  /// 来电页是否已在栈上:stateChanges 可能对同一通来电多次发
  /// incoming,旧版每次都 push 一张通话页,叠成一摞。
  bool _callPageOpen = false;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  /// 解析数据目录,优先级:
  /// 1) 命令行 --data-dir(多实例测试用);
  /// 2) 便携模式:exe 旁存在 portable.marker 或 `<exeDir>/data` 且可写 → 数据随程序目录;
  /// 3) Windows:%LOCALAPPDATA%\LittleLaw(Roaming 放 SQLite/私钥会在域环境漫游同步,
  ///    登录变慢且双机并用会损坏 db);旧 Roaming 数据首次自动迁移;
  /// 4) 其他平台:系统支持目录。
  static Future<String> _resolveDataDir() async {
    if (_argDataDir != null) return _argDataDir!;
    if (Platform.isWindows || Platform.isLinux) {
      try {
        final exeDir = File(Platform.resolvedExecutable).parent;
        final sep = Platform.pathSeparator;
        final marker = File('${exeDir.path}${sep}portable.marker');
        final portable = Directory('${exeDir.path}${sep}data');
        if (marker.existsSync() || portable.existsSync()) {
          try {
            portable.createSync(recursive: true);
            final probe = File('${portable.path}$sep.probe');
            probe.writeAsStringSync('ok');
            probe.deleteSync();
            return portable.path;
          } catch (_) {
            // exe 目录不可写(装进 Program Files)→ 回退标准目录。
          }
        }
      } catch (_) {}
    }
    if (Platform.isWindows) {
      final local = Platform.environment['LOCALAPPDATA'];
      if (local != null && local.isNotEmpty) {
        final dir = Directory('$local\\LittleLaw');
        try {
          dir.createSync(recursive: true);
          await _maybeMigrateRoamingTo(dir.path);
          return dir.path;
        } catch (_) {}
      }
    }
    return (await getApplicationSupportDirectory()).path;
  }

  /// 一次性迁移:目标目录还没有 db 而旧 Roaming 目录有 → 全量搬过来。
  static Future<void> _maybeMigrateRoamingTo(String target) async {
    try {
      final roaming = Platform.environment['APPDATA'];
      if (roaming == null || roaming.isEmpty) return;
      if (File('$target\\littlelaw.db').existsSync()) return;
      final candidates = [
        '$roaming\\dev.littlelaw\\littlelaw', // path_provider 旧默认
        '$roaming\\littlelaw',
      ];
      for (final srcPath in candidates) {
        final src = Directory(srcPath);
        if (!File('${src.path}\\littlelaw.db').existsSync()) continue;
        for (final e in src.listSync(recursive: false)) {
          final name = e.path
              .split(Platform.pathSeparator)
              .last
              .split('/')
              .last;
          if (name == 'tmp') continue;
          try {
            await e.rename('$target\\$name');
          } catch (_) {
            // 被占用等:尝试复制。
            try {
              if (e is File) {
                await e.copy('$target\\$name');
              } else if (e is Directory) {
                await _copyDir(e, Directory('$target\\$name'));
              }
            } catch (_) {}
          }
        }
        return; // 旧目录找到即止
      }
    } catch (_) {}
  }

  static Future<void> _copyDir(Directory src, Directory dst) async {
    await dst.create(recursive: true);
    await for (final e in src.list()) {
      final name = e.path.split(Platform.pathSeparator).last.split('/').last;
      if (e is File) {
        await e.copy('${dst.path}\\$name');
      } else if (e is Directory) {
        await _copyDir(e, Directory('${dst.path}\\$name'));
      }
    }
  }

  /// 清掉数据目录 tmp 下超过 48h 的残留(录音崩溃残留、下载中断件等)。
  static void _sweepOldTmp(String dataDir) {
    try {
      final d = Directory('$dataDir/tmp');
      if (!d.existsSync()) return;
      final cutoff = DateTime.now().subtract(const Duration(hours: 48));
      for (final e in d.listSync()) {
        try {
          final st = e.statSync();
          if (st.modified.isBefore(cutoff)) {
            e.deleteSync(recursive: true);
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<void> _maybeShowIntro() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool('intro_done') == true) {
        await _maybeShowProfileSetup();
        return;
      }
      final ctx = navigatorKey.currentContext;
      if (ctx == null || !ctx.mounted) return;
      await Navigator.of(ctx).push(
        MaterialPageRoute(
          builder: (_) => IntroPage(onDone: () => Navigator.of(ctx).pop()),
        ),
      );
      // 真正看完/跳过之后才落标记:中途异常不会让引导永久消失。
      await prefs.setBool('intro_done', true);
      await _maybeShowProfileSetup();
    } catch (_) {}
  }

  /// 首次资料设置:选默认头像 + 昵称 + 签名。已设置过/跳过则不再弹;
  /// 老用户(已有头像)直接标记完成,不打扰。
  Future<void> _maybeShowProfileSetup() async {
    try {
      if (await ProfilePrefs.setupDone()) return;
      final engine = _engine;
      if (engine == null) return;
      if (Avatars.imageOf(engine) != null) {
        await ProfilePrefs.save(markDone: true);
        return;
      }
      final ctx = navigatorKey.currentContext;
      if (ctx == null || !ctx.mounted) return;
      await Navigator.of(ctx).push(
        MaterialPageRoute(
          builder: (_) => ProfileSetupPage(engine: engine, firstRun: true),
        ),
      );
    } catch (_) {}
  }

  Future<void> _boot() async {
    try {
      final dataDir = await _resolveDataDir();
      // 机型采集(显示用);桌面端缺省名带计算机名,移动端由引擎按 "平台-型号" 生成。
      final model = await gatherDeviceModel();
      final defaultName = _argDeviceName ?? await gatherDesktopDefaultName();
      final engine = await LittleLawEngine.start(
        dataDir: dataDir,
        deviceName: defaultName,
        deviceModel: model,
        rendezvousUrl: await SettingsPage.loadRendezvousUrl().then((raw) {
          if (raw.isEmpty) return RendezvousClient.defaultUrl; // 内置公共服务
          if (raw.toLowerCase() == 'off') return null; // 显式关闭
          return raw; // 自建地址
        }),
        upnpEnabled: await SettingsPage.loadUpnpEnabled(),
        encryptFilesAtRest: true, // 收件按设备分目录 + 落盘加密
      );
      // 临时区清理:上次异常退出的备份残留、旧更新包、>48h 的临时文件。
      BackupManager.cleanupResidual(dataDir);
      Updater.cleanupInstallers(dataDir);
      _sweepOldTmp(dataDir);
      final iceServers = await SettingsPage.loadIceServers();
      final rtc = WebRtcLinkManager(engine: engine, iceServers: iceServers)
        ..start();
      // TURN 凭据同时供 WebRTC 链路与音视频通话使用(旧版只配了链路,
      // 通话在 CGNAT 下会因没有 TURN 中继而静默失败)。
      final turn = await SettingsPage.loadTurnCredentials();
      rtc.configureTurn(username: turn.$1, credential: turn.$2);
      if (!mounted) return;
      setState(() {
        _engine = engine;
        activeEngine = engine;
        rtcManager = rtc;
      });
      if (_lanLifecycleObserver != null) {
        WidgetsBinding.instance.removeObserver(_lanLifecycleObserver!);
      }
      _lanLifecycleObserver = _LanLifecycleObserver(engine);
      WidgetsBinding.instance.addObserver(_lanLifecycleObserver!);
      unawaited(engine.recoverLanListener());
      ShareHandler.attach(engine); // 系统分享面板接入
      PushWake.attach(engine); // FCM 离线推送唤醒(可选,无配置自动禁用)
      // 旧头像超 96KB 会被引擎拒发(对端收不到):启动时自动压缩并重广播。
      unawaited(Avatars.ensureMyAvatarSendable(engine));
      // 中转服务器错误(认证失败/邮箱满/对端离线等)过去只进流没人消费,
      // 用户完全无感。这里统一节流提示一次。
      _rcErrSub?.cancel();
      _rcErrSub = engine.rendezvous?.errors.listen((msg) {
        final now = DateTime.now();
        if (_lastRendezvousToast != null &&
            now.difference(_lastRendezvousToast!) <
                const Duration(seconds: 30)) {
          return;
        }
        _lastRendezvousToast = now;
        showToast('中转服务器: $msg', type: ToastType.error);
      });
      // 配对请求全局监听(移动/桌面壳都弹 PIN 核对窗)。
      _pairReqSub?.cancel();
      _pairReqSub = engine.pairRequests.listen(showPairRequestDialog);
      final calls = CallManager(engine: engine, iceServers: iceServers)
        ..configureTurn(username: turn.$1, credential: turn.$2)
        ..start();
      callManager = calls;
      // 来电自动弹通话页(全屏呼入界面)。
      calls.stateChanges.listen((s) {
        if (s.state != CallState.incoming || _callPageOpen) return;
        final nav = navigatorKey.currentState;
        if (nav == null) return;
        _callPageOpen = true;
        nav
            .push(
              PageRouteBuilder(
                opaque: false,
                settings: const RouteSettings(name: 'call'),
                pageBuilder: (_, _, _) => CallPage(manager: calls),
                fullscreenDialog: true,
              ),
            )
            .whenComplete(() => _callPageOpen = false);
      });
      // 先换到主页,再叠加首次引导:顺序反了会被 pushReplacement
      // 连引导页一起替换掉(引导永远不出现)。
      if (!mounted) return;
      Navigator.of(
        context,
      ).pushReplacement(MaterialPageRoute(builder: (_) => const HomeShell()));
      unawaited(_maybeShowIntro());
    } catch (e) {
      // 启动失败必须留下可诊断日志:仅显示在页面上会让远程/无显示器
      // 环境完全无法定位(例如发现层 UDP 绑定失败)。
      debugPrint('LittleLaw 引擎启动失败: $e');
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          Positioned.fill(child: GlassBackground()),
          Center(
            child: _error != null
                ? ErrorPanel(message: _error!, title: '引擎启动失败')
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 96,
                        height: 96,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: p.accentGradient,
                          boxShadow: [
                            BoxShadow(
                              color: p.accent.withValues(alpha: 0.35),
                              blurRadius: 32,
                              offset: const Offset(0, 12),
                            ),
                          ],
                        ),
                        child: AppGlyph(
                          Icons.shield_outlined,
                          size: 46,
                          color: p.onAccent,
                        ),
                      ),
                      const SizedBox(height: GlassSpace.xxl),
                      Text('LittleLaw', style: GlassText.largeTitle(p)),
                      const SizedBox(height: GlassSpace.xs),
                      Text('端到端加密 · 设备直连', style: GlassText.secondary(p)),
                      const SizedBox(height: 32),
                      SizedBox(
                        width: 26,
                        height: 26,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: p.accent,
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 全局配对流程(移动端/桌面端共用;经 navigatorKey 弹窗,任何壳下都能响应)
// ---------------------------------------------------------------------------

StreamSubscription<PairRequestEvent>? _pairReqSub;

/// 程序化关闭的对话框句柄(配对等待/更新进度)。
///
/// 旧版用 navigatorKey.currentState.pop() 关弹窗:pop 的是栈顶,
/// 等待期间若来电页/配对请求弹窗压上来,关掉的就成了人家。
/// 这里记住对话框自己的 context/route:是栈顶才 pop,被压住则
/// removeRoute 只摘自己;closed 标记防重复关。
class _DialogHandle {
  BuildContext? _ctx;
  bool closed = false;

  /// 在 showDialog 的 builder 里调用,绑定对话框自己的 context。
  void bind(BuildContext ctx) => _ctx = ctx;

  void close() {
    if (closed) return;
    closed = true;
    final ctx = _ctx;
    if (ctx == null || !ctx.mounted) return;
    final nav = Navigator.of(ctx);
    final route = ModalRoute.of(ctx);
    if (route == null || route.isCurrent) {
      if (nav.canPop()) nav.pop();
    } else {
      nav.removeRoute(route);
    }
  }
}

/// 中转服务器错误提示节流(避免断网时刷屏)。
DateTime? _lastRendezvousToast;

/// PIN 码展示块:渐变底 + 大字距数字。
Widget _pinBlockIn(BuildContext context, String pin) {
  final p = GlassPalette.of(context);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 12),
    decoration: BoxDecoration(
      gradient: p.accentGradient,
      borderRadius: BorderRadius.circular(18),
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        pin,
        maxLines: 1,
        style: TextStyle(
        fontSize: 34,
        fontWeight: FontWeight.bold,
        letterSpacing: 8,
          color: p.onAccent,
        ),
      ),
    ),
  );
}

/// 已弹窗/排队中的配对请求(去重:回放+实时事件可能重复投递)。
final _pairDialogShown = <String>{};
bool _pairDialogOpen = false;
final _pairDialogQueue = <PairRequestEvent>[];

/// 收到配对请求 → PIN 核对弹窗(BootPage 全局挂接,桌面壳也有响应)。
/// 排队逐个弹、去重、导航未就绪时重试——旧版 ctx 为空直接丢弃,
/// 请求在对方等到超时也不弹窗。
void showPairRequestDialog(PairRequestEvent event) {
  if (!_pairDialogShown.add(event.requestId)) return;
  _pairDialogQueue.add(event);
  unawaited(_drainPairDialogQueue());
}

Future<void> _drainPairDialogQueue() async {
  if (_pairDialogOpen) return;
  _pairDialogOpen = true;
  try {
    while (_pairDialogQueue.isNotEmpty) {
      final event = _pairDialogQueue.removeAt(0);
      if (event.completer.isCompleted) continue;
      // 导航未就绪(启动早期)等一等,别把请求丢掉。
      BuildContext? ctx;
      for (var i = 0; i < 50; i++) {
        ctx = navigatorKey.currentContext;
        if (ctx != null && ctx.mounted) break;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (ctx == null || !ctx.mounted || event.completer.isCompleted) {
        continue;
      }
      showToast(
        '${event.requester.deviceName} 请求与本机配对',
        type: ToastType.info,
      );
      await showDialog<void>(
        context: ctx,
        barrierDismissible: false,
        builder: (dctx) => PairRequestDialog(event: event),
      );
    }
  } finally {
    _pairDialogOpen = false;
  }
}

/// 配对请求窗口:皮肤氛围 + 对方设备信息 + 安全码 + 接受/拒绝。
class PairRequestDialog extends StatelessWidget {
  const PairRequestDialog({super.key, required this.event});

  final PairRequestEvent event;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final r = event.requester;
    final platformIcon =
        (r.platform == 'android' || r.platform == 'ios')
            ? Icons.smartphone_rounded
            : Icons.computer_rounded;
    final model = r.deviceModel.isNotEmpty ? r.deviceModel : r.platform;
    void respond(bool accept) {
      activeEngine?.respondPair(event.requestId, accept);
      Navigator.of(context).pop();
    }

    return Dialog(
      key: const ValueKey('pair-request-dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: Stack(
            children: [
              const Positioned.fill(child: GlassBackground()),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 34,
                      backgroundColor: p.accentTint,
                      child: AppGlyph(platformIcon, size: 32, color: p.accent),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      r.deviceName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GlassText.title2(p),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$model · ${event.host}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GlassText.caption(p),
                    ),
                    const SizedBox(height: 10),
                    Text('请求与本机配对', style: GlassText.body(p)),
                    const SizedBox(height: 20),
                    Text('安全码 · 与对方设备核对一致', style: GlassText.caption(p)),
                    const SizedBox(height: 8),
                    _pinBlockIn(context, event.pin),
                    const SizedBox(height: 10),
                    Text(
                      '不一致说明链路可能被监听,请拒绝',
                      textAlign: TextAlign.center,
                      style:
                          GlassText.caption(p).copyWith(color: p.critical),
                    ),
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            key: const ValueKey('pair-reject'),
                            onPressed: () => respond(false),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: p.critical,
                              padding:
                                  const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            child: const Text('拒绝'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: FilledButton(
                            key: const ValueKey('pair-accept'),
                            onPressed: () => respond(true),
                            style: FilledButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            child: const Text('安全码一致,接受'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 主动向发现的设备发起配对(等待对方同意,显示本端 PIN)。
Future<void> startPairFlow(
  DiscoveredDevice device, {
  VoidCallback? onFinished,
}) async {
  final engine = activeEngine;
  final ctx = navigatorKey.currentContext;
  if (engine == null || ctx == null) return;
  final pin = engine.pinFor(device.info.certFingerprint);
  var cancelled = false;
  final dialog = _DialogHandle();
  unawaited(
    showDialog<void>(
      context: ctx,
      barrierDismissible: false,
      builder: (dctx) {
        dialog.bind(dctx);
        return PopScope(
          canPop: false,
          child: AlertDialog(
            scrollable: true,
            title: Text(
              '与 ${device.info.deviceName} 配对',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '等待对方同意…请核对 PIN:',
                  style: GlassText.body(GlassPalette.of(dctx)),
                ),
                const SizedBox(height: GlassSpace.md),
                _pinBlockIn(dctx, pin),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () {
                  cancelled = true;
                  // 真正取消:B 侧挂起的请求被置为拒绝,双方都不入账。
                  unawaited(engine.cancelPairRequest(device.info.deviceId));
                  dialog.close();
                },
                child: const Text('取消'),
              ),
            ],
          ),
        );
      },
    ).whenComplete(() => dialog.closed = true),
  );
  PairResult result;
  try {
    result = await engine.requestPair(device);
  } catch (e) {
    // 连接失败(对方防火墙/端口不通/已离线)以前静默抛出:等待弹窗
    // 不关、无提示,对方自然也不弹窗。明确报错并关弹窗。
    dialog.close();
    if (!cancelled) {
      showToast(
        '配对请求没送达 ${device.info.deviceName}:请让对方打开 LittleLaw 并保持前台、确认已允许本地网络权限,再重试($e)',
        type: ToastType.error,
      );
    }
    onFinished?.call();
    return;
  }
  dialog.close(); // 只关等待弹窗自己,不误 pop 期间压上来的来电页等
  if (cancelled) {
    // 竞态兜底:取消前对方恰好点了同意 → 静默解绑回滚,并提示。
    if (result.accepted) {
      unawaited(engine.unpair(device.info.deviceId));
      showToast('已取消配对请求', type: ToastType.info);
    }
    return;
  }
  showToast(
    result.accepted
        ? '已与 ${device.info.deviceName} 完成配对'
        : '配对被拒绝: ${result.message}',
    type: result.accepted ? ToastType.success : ToastType.error,
  );
  onFinished?.call();
}

// ---------------------------------------------------------------------------
// 主页骨架:消息 / 联系人 / 我的(iOS 27 胶囊 Tab Bar)
// ---------------------------------------------------------------------------

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  bool _navShrunk = false;
  StreamSubscription? _rtcSub;
  StreamSubscription? _peerRemovedSub;

  /// 桌面双壳懒挂载:记录两种形态是否被访问过。未访问过的不构建
  /// (SizedBox 占位),避免一开窗就把另一套壳的页面/订阅/定时器
  /// 全部跑起来;访问过后 Offstage 保活,跨阈值不丢状态。
  bool _everWide = false;
  bool _everNarrow = false;

  /// 页面只创建一次:切 Tab 不销毁状态(草稿/滚动位置/加载中的列表)。
  late final List<Widget> _pages = [
    MessagesPage(
      engine: _engine!,
      onOpenContacts: () => setState(() => _index = 2),
      onOpenDiscovery: () => setState(() => _index = 1),
      onOpenProfile: () => setState(() => _index = 3),
    ),
    const DevicesPage(view: DevicesView.discovery),
    const ContactsPage(),
    const ProfilePage(),
  ];

  @override
  void initState() {
    super.initState();
    final engine = _engine;
    if (engine != null) {
      messageNotifications.start(engine);
      _startScheduledRunner(engine);
    }
    // 对端发起的解绑由全局外壳只提示一次；ChatPage/AdaptiveHomeShell
    // 各自负责关闭路由或右栏，本机主动解绑仍由确认按钮反馈。
    _peerRemovedSub = _engine?.events.listen((event) {
      if (event is! PeerRemoved || !event.remote) return;
      final name = event.peerName.isEmpty ? '对方设备' : event.peerName;
      showToast(
        L10n.t('devices.unpairedRemote', {'name': name}),
        type: ToastType.info,
        duration: const Duration(seconds: 5),
      );
    });
    // WebRTC 远程链路事件:异步网络事件不抢导航。
    // 旧版链路一建立就 push 聊天页,用户正看别的会话/弹窗/设置时
    // 被硬拽走;现在只 toast 提示,列表在线状态与未读角标照常更新,
    // 进不进会话由用户自己点。(配对成功后的跳转归配对页,不在此。)
    _rtcSub = rtcManager?.linkEvents.listen((e) {
      if (e.error != null) {
        showToast('远程应答处理失败: ${e.error}', type: ToastType.error);
        return;
      }
      final peer = _engine?.peerById(e.peerId);
      final name = peer?.deviceName ?? '对方设备';
      showToast(
        e.connected ? '远程链路已建立: $name' : '远程链路已断开: $name',
        type: e.connected ? ToastType.success : ToastType.info,
      );
    });
  }

  @override
  void dispose() {
    _rtcSub?.cancel();
    _peerRemovedSub?.cancel();
    unawaited(messageNotifications.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 桌面平台:宽窗三栏外壳(图标栏 + 会话列表 + 聊天面板),
    // 窄窗移动壳。双壳懒挂载:未访问过的形态不构建(SizedBox 占位),
    // 访问过后 Offstage 共存保状态(打开的会话/Tab/滚动)——否则
    // 一开窗两套壳的页面/订阅/定时器就全跑起来,桌面壳的懒构建
    // 也被架空。但 Offstage 只是不绘制:不可见壳里的嵌入 ChatPage
    // 若继续挂载,会照常 markRead 清未读、占用 activeChatKey 抑制
    // 通知。故把 visible 传给桌面壳,窄屏时它真正卸载 ChatPage
    // (SizedBox 占位),靠保留的 _activeKey 在恢复宽屏时重建。
    // 移动壳无嵌入 ChatPage(聊天是 push 的整页),Offstage 保活无此问题。
    // 阈值统一 desktopShellBreakpoint;桌面窄窗移动壳强制底部胶囊
    // (见 _mobileScaffold 的 forceBottomCapsule),拖窗口时导航
    // 只在三栏/底部胶囊两处之间切换,不再经过顶部胶囊。
    // 注意这里判的是桌面平台而非 isDesktopShell(后者含宽屏条件,
    // 窄窗时会误落移动平台分支,双壳保活与强制底部胶囊都失效)。
    final desktopPlatform =
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.linux;
    if (desktopPlatform) {
      final wide = MediaQuery.sizeOf(context).width >= desktopShellBreakpoint;
      // build 中记录即可,无需 setState(本次构建直接用新值)。
      if (wide) {
        _everWide = true;
      } else {
        _everNarrow = true;
      }
      return Stack(
        children: [
          _everNarrow
              ? Offstage(
                  offstage: wide,
                  child: _mobileScaffold(forceBottomCapsule: true),
                )
              : const SizedBox.shrink(),
          _everWide
              ? Offstage(
                  offstage: !wide,
                  child: AdaptiveHomeShell(visible: wide),
                )
              : const SizedBox.shrink(),
        ],
      );
    }
    return _mobileScaffold();
  }

  /// [forceBottomCapsule]:桌面平台窄窗时强制底部胶囊导航,不走
  /// 移动平台的 wideBreakpoint 顶部胶囊;移动平台保持原逻辑。
  Widget _mobileScaffold({bool forceBottomCapsule = false}) {
    final p = GlassPalette.of(context);
    final mq = MediaQuery.of(context);
    final wide =
        !forceBottomCapsule && mq.size.width >= GlassNavMetrics.wideBreakpoint;
    final safeBottom = mq.padding.bottom;
    final barBottom = (safeBottom - 13.5).clamp(20.0, 40.0);
    final barHeight = GlassNavMetrics.barHeight;

    final metrics = wide
        ? GlassShellMetrics(
            topInset: mq.padding.top + 56 + GlassNavMetrics.topBarInset,
            bottomInset: mq.padding.bottom + GlassSpace.lg,
            wide: true,
          )
        : GlassShellMetrics(
            topInset: mq.padding.top + GlassSpace.sm,
            bottomInset: barHeight + barBottom + GlassSpace.sm,
            wide: false,
          );

    return ValueListenableBuilder<int>(
      valueListenable: unreadCount,
      builder: (context, unread, _) {
        final items = mainNavItems(unread);
        // 导航顺序(首页/发现/联系人/设置)与页面下标一致。
        const navOrder = [0, 1, 2, 3];
        final navIndex = navOrder.indexOf(_index);
        void onNav(int i) => setState(() => _index = navOrder[i]);

        return Scaffold(
          backgroundColor: p.canvas,
          body: Stack(
            children: [
              const Positioned.fill(child: GlassBackground()),
              Positioned.fill(
                child: GlassShellScope(
                  metrics: metrics,
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      // iOS 26 tab bar minimize:下滑收缩、上滑/回顶展开。
                      if (n is ScrollUpdateNotification &&
                          n.scrollDelta != null) {
                        final d = n.scrollDelta!;
                        if (d > 6 && n.metrics.pixels > 80 && !_navShrunk) {
                          setState(() => _navShrunk = true);
                        } else if (d < -6 && _navShrunk) {
                          setState(() => _navShrunk = false);
                        }
                      }
                      if (n.metrics.pixels <= 0 && _navShrunk) {
                        setState(() => _navShrunk = false);
                      }
                      return false;
                    },
                    child: IndexedStack(
                      index: _index,
                      // 每页独立重绘层:切 tab/页内滚动不牵连
                      // 底部玻璃导航的重绘范围。
                      children: [
                        for (final page in _pages)
                          RepaintBoundary(child: page),
                      ],
                    ),
                  ),
                ),
              ),
              if (wide)
                Positioned(
                  left: 0,
                  right: 0,
                  top: mq.padding.top + GlassNavMetrics.topBarInset,
                  child: GlassTopTabBar(
                    items: items,
                    index: navIndex,
                    onChanged: onNav,
                  ),
                )
              else
                Positioned(
                  left: GlassNavMetrics.barInset,
                  right: GlassNavMetrics.barInset,
                  bottom: barBottom,
                  // 不套 AnimatedSwitcher:展开/收缩由 GlassNavBar
                  // 内部单层 morph,避免两层玻璃交叉淡入灰闪。
                  child: GlassNavBar(
                    items: items,
                    index: navIndex,
                    shrunk: _navShrunk,
                    onExpand: () => setState(() => _navShrunk = false),
                    onChanged: onNav,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// 主导航:首页(个人卡+快捷宫格+最近会话)、发现、联系人、设置。
/// 未读只在首页。页面下标与导航顺序一致。
List<GlassNavItem> mainNavItems(int unread) => [
  GlassNavItem(
    icon: Icons.home_outlined,
    label: L10n.t('nav.home'),
    count: unread,
  ),
  GlassNavItem(icon: Icons.explore_outlined, label: L10n.t('nav.discovery')),
  GlassNavItem(
    icon: Icons.person_outline_rounded,
    label: L10n.t('nav.contacts'),
  ),
  GlassNavItem(icon: Icons.settings_outlined, label: L10n.t('nav.settings')),
];

// ---------------------------------------------------------------------------
// 设备发现与联系人共用视图
// ---------------------------------------------------------------------------

enum DevicesView { discovery, contacts }

class DevicesPage extends StatefulWidget {
  const DevicesPage({
    super.key,
    this.engine,
    this.view = DevicesView.discovery,
    this.embedded = false,
  });

  final LittleLawEngine? engine;
  final DevicesView view;

  /// 桌面三栏外壳内嵌时为 true:抑制大标题/身份渐变卡(外壳已有
  /// 语境,身份只留设置页),改紧凑标题行;peer/群行与配对成功走
  /// requestDesktopChat 嵌入右栏,不 push 整页盖三栏;搜索只留
  /// 首页、建群只留首页中栏,故内嵌时都不渲染。移动端默认 false,
  /// 保持原整页形态。
  final bool embedded;

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  LittleLawEngine get _engineInstance => widget.engine ?? _engine!;
  final _discovered = <String, DiscoveredDevice>{};
  final _subscriptions = <StreamSubscription>[];
  Timer? _snapshotTimer;
  final _knownPeerIds = <String>{};

  @override
  void initState() {
    super.initState();
    final engine = _engineInstance;
    _knownPeerIds.addAll(engine.peers.map((p) => p.deviceId));

    _subscriptions.add(
      engine.discoveredDevices.listen((d) {
        if (!mounted || engine.peerById(d.deviceId) != null) return;
        setState(() => _discovered[d.deviceId] = d);
      }),
    );
    // 设备离开(报文超时):未配对的从发现列表移除;
    // 已配对的由引擎标记离线,经 PeerStatusChanged 刷新。
    _subscriptions.add(
      engine.discovery.expiredDevices.listen((deviceId) {
        if (!mounted) return;
        if (_discovered.remove(deviceId) != null) setState(() {});
      }),
    );
    _subscriptions.add(
      engine.events.listen((e) {
        if (!mounted) return;
        if (e is PeerStatusChanged || e is PeerRemoved || e is GroupSynced) {
          setState(() {});
        }
        if (e is ProfileUpdated) {
          Avatars.invalidate(); // 对端头像落盘,存在性缓存失效
          setState(() {});
        }
      }),
    );

    // broadcast stream 不回放订阅前事件;引擎启动到本页 init 之间的合法
    // 宣告必须从这里补齐,否则附近列表只能靠下一次网络事件偶然刷新。
    for (final d in engine.discovery.current) {
      if (engine.peerById(d.deviceId) == null) _discovered[d.deviceId] = d;
    }
    // PairingManager 当前没有 PeerAdded 事件,尤其"出示二维码"的一方没有
    // 页面 Future 可 await。轻量对账同时覆盖双方:新 peer 半秒内重绘,并
    // 直接按配对时保存的真实地址建链,不等待 UDP 或 30s revive。
    _snapshotTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _reconcileSnapshot(),
    );
  }

  void _reconcileSnapshot() {
    final engine = _engine;
    if (!mounted || engine == null) return;
    var changed = false;
    for (final d in engine.discovery.current) {
      if (engine.peerById(d.deviceId) != null) continue;
      final previous = _discovered[d.deviceId];
      if (previous == null || previous.lastSeenMs != d.lastSeenMs) {
        _discovered[d.deviceId] = d;
        changed = true;
      }
    }
    final peers = [...engine.peers]
      ..sort((a, b) {
        final ao = engine.isOnline(a.deviceId) ? 0 : 1;
        final bo = engine.isOnline(b.deviceId) ? 0 : 1;
        return ao != bo
            ? ao.compareTo(bo)
            : a.deviceName.compareTo(b.deviceName);
      });
    for (final peer in peers) {
      if (_knownPeerIds.add(peer.deviceId)) {
        if (peer.lastHost != null && peer.lastPort != null) {
          engine.sync.ensureSession(peer);
        }
        changed = true;
      }
    }
    if (_knownPeerIds.length != peers.length) {
      _knownPeerIds
        ..clear()
        ..addAll(peers.map((p) => p.deviceId));
      changed = true;
    }
    if (changed) setState(() {});
  }

  @override
  void dispose() {
    _snapshotTimer?.cancel();
    for (final s in _subscriptions) {
      s.cancel();
    }
    super.dispose();
  }

  Future<void> _startPair(DiscoveredDevice d) async {
    // 成功配对由 build 的 peerById 过滤；取消/拒绝必须继续留在附近列表。
    await startPairFlow(d);
    // 内嵌桌面壳:配对成功(peer 已入账)直接在右栏打开会话,
    // 与联系人行点击同一口径;移动端保持原行为(不跳转)。
    if (!widget.embedded || !mounted) return;
    if (_engineInstance.peerById(d.deviceId) != null) {
      requestDesktopChat(d.deviceId, isGroup: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final engine = _engineInstance;
    final peers = [...engine.peers]
      ..sort((a, b) {
        final ao = engine.isOnline(a.deviceId) ? 0 : 1;
        final bo = engine.isOnline(b.deviceId) ? 0 : 1;
        return ao != bo
            ? ao.compareTo(bo)
            : a.deviceName.compareTo(b.deviceName);
      });
    // 渲染时过滤:已配对设备不出现在附近列表(同意配对瞬间即消失)。
    _discovered.removeWhere((id, d) => engine.peerById(id) != null);
    final discovered = _discovered.values.toList();
    final groups = engine.groups;
    final discovering = widget.view == DevicesView.discovery;

    return PageScaffold(
      child: RefreshIndicator(
        // 下拉刷新:立即重宣告 + 子网扫描,快速发现新设备。
        onRefresh: () async {
          await engine.discovery.rescan();
          await Future<void>.delayed(const Duration(milliseconds: 600));
        },
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: SizedBox(height: GlassShellScope.of(context).topInset),
            ),
            SliverToBoxAdapter(
              child: widget.embedded
                  ? _embeddedHeader(engine)
                  : _header(engine),
            ),
            // 联系人全空:给空状态说明去哪配对,不留死胡同
            // (内嵌与移动端一致;移动端下方另有新建群行)。
            if (!discovering && peers.isEmpty && groups.isEmpty)
              const SliverToBoxAdapter(
                child: EmptyState(
                  icon: Icons.people_outline_rounded,
                  title: '还没有联系人',
                  message:
                      '去「发现」页配对附近设备,或通过添加连接邀请对方,'
                      '配对成功后会显示在这里。',
                ),
              ),
            if (!discovering && peers.isNotEmpty) ...[
              SliverToBoxAdapter(child: SectionHeader('按在线状态排序')),
              SliverToBoxAdapter(
                child: GlassGroup(
                  dividerIndent: 62,
                  children: [for (final peer in peers) _peerRow(engine, peer)],
                ),
              ),
            ],
            if (!discovering && groups.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: SectionHeader(L10n.t('devices.groups')),
              ),
              SliverToBoxAdapter(
                child: GlassGroup(
                  dividerIndent: 62,
                  children: [for (final g in groups) _groupRow(engine, g)],
                ),
              ),
            ],
            if (discovering) ...[
              SliverToBoxAdapter(
                child: SectionHeader(L10n.t('devices.nearby')),
              ),
              SliverToBoxAdapter(
                child: discovered.isEmpty
                    ? _searchingPanel(engine)
                    : GlassGroup(
                        dividerIndent: 62,
                        children: [
                          for (final d in discovered) _discoveredRow(d),
                        ],
                      ),
              ),
            ],
            // 建群入口只留首页中栏,内嵌联系人页不再重复一份。
            if (!discovering && !widget.embedded)
              SliverToBoxAdapter(child: _createGroupRow(engine)),
            const SliverToBoxAdapter(child: GlassBottomSpacer()),
          ],
        ),
      ),
    );
  }

  /// 原“连接”页不再占主导航，统一从发现页右上角「＋」进入。
  void _openConnect() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GlassScaffold(
          title: '添加连接',
          body: ConnectPage(embedded: true, engine: _engineInstance),
        ),
      ),
    );
  }

  /// 内嵌桌面壳的紧凑标题行:标题只出现一次,不带身份卡/搜索。
  /// 发现视图带刷新(rescan)+「＋添加连接」;联系人视图无动作
  /// (搜索只留首页,建群只留首页中栏)。
  Widget _embeddedHeader(LittleLawEngine engine) {
    final p = GlassPalette.of(context);
    final discovering = widget.view == DevicesView.discovery;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        GlassSpace.gutter,
        GlassSpace.lg,
        GlassSpace.gutter,
        GlassSpace.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              L10n.t(discovering ? 'nav.discovery' : 'nav.contacts'),
              style: GlassText.title2(p),
            ),
          ),
          if (discovering) ...[
            GlassIconButton(
              icon: Icons.refresh_rounded,
              tooltip: '刷新',
              glass: true,
              onPressed: () => unawaited(engine.discovery.rescan()),
            ),
            const SizedBox(width: GlassSpace.sm),
            GlassButton(
              label: L10n.t('contacts.add'),
              icon: Icons.add_rounded,
              kind: GlassButtonKind.secondary,
              height: 36,
              onPressed: _openConnect,
            ),
          ],
        ],
      ),
    );
  }

  /// Telegram 式页头:居中标题 + 右侧动作;联系人带搜索胶囊。
  /// 身份信息只在设置页,不再每页复制渐变身份卡。
  Widget _header(LittleLawEngine engine) {
    final p = GlassPalette.of(context);
    final discovering = widget.view == DevicesView.discovery;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
          child: Row(
            children: [
              const SizedBox(width: 40),
              Expanded(
                child: Text(
                  L10n.t(discovering ? 'nav.discovery' : 'nav.contacts'),
                  textAlign: TextAlign.center,
                  style: GlassText.headline(p).copyWith(fontSize: 17),
                ),
              ),
              GestureDetector(
                onTap: discovering
                    ? _openConnect
                    : () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => GroupCreatePage(engine: engine),
                        ),
                      ),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: p.isDark
                        ? p.cardTop
                        : Colors.white.withValues(alpha: 0.72),
                    shape: BoxShape.circle,
                    border: Border.all(color: p.cardBorder, width: 0.8),
                  ),
                  child: Tooltip(
                    message: L10n.t('contacts.add'),
                    child: AppGlyph(
                      Icons.add_rounded,
                      size: 22,
                      color: p.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (!discovering)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: GestureDetector(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => SearchPage(engine: engine)),
              ),
              child: Container(
                height: 40,
                decoration: BoxDecoration(
                  color: p.fieldFill,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AppGlyph(
                      Icons.search_rounded,
                      size: 18,
                      color: p.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      L10n.t('common.search'),
                      style: TextStyle(fontSize: 15, color: p.textMuted),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _peerRow(LittleLawEngine engine, Peer peer) {
    final p = GlassPalette.of(context);
    final online = engine.isOnline(peer.deviceId);
    final isPhone = peer.platform == 'android' || peer.platform == 'ios';
    final avatar = Avatars.imageOf(engine, peerId: peer.deviceId);
    // 菜单锚点取自本行/本按钮的 RenderBox，保证弹出位置贴着触发点，
    // 而不是从屏幕底部滑出。
    return Builder(
      builder: (rowContext) => GlassRow(
        leading: Stack(
          clipBehavior: Clip.none,
          children: [
            CircleAvatar(
              radius: 21,
              backgroundColor: p.accentTint,
              backgroundImage: avatar,
              child: avatar == null
                  ? AppGlyph(
                      isPhone ? Icons.smartphone : Icons.computer_outlined,
                      color: p.accent,
                      size: 20,
                    )
                  : null,
            ),
            if (online)
              Positioned(
                right: -1,
                bottom: -1,
                child: StatusDot(color: p.good, size: 11),
              ),
          ],
        ),
        title: peer.deviceName,
        subtitle:
            '${platformLabel(peer.platform)} · '
            '${online ? L10n.t('common.online') : L10n.t('common.offline')}'
            '${engine.isSelfDevice(peer.deviceId) ? ' · 我的设备' : ''}',
        // 内嵌桌面壳走右栏嵌入会话,不 push 整页盖三栏。
        onTap: widget.embedded
            ? () => requestDesktopChat(peer.deviceId, isGroup: false)
            : () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ChatPage(peer: peer, engine: engine),
                ),
              ),
        onLongPress: () => _peerMenu(peer, glassAnchorOf(rowContext)),
        trailing: Builder(
          builder: (buttonContext) => GlassIconButton(
            icon: Icons.more_horiz_rounded,
            tooltip: '更多',
            onPressed: () => _peerMenu(peer, glassAnchorOf(buttonContext)),
          ),
        ),
        minHeight: 64,
      ),
    );
  }

  void _peerMenu(Peer peer, Offset? anchor) {
    final engine = _engineInstance;
    final p = GlassPalette.of(context);
    final isSelf = engine.isSelfDevice(peer.deviceId);
    final position =
        anchor ?? Offset(MediaQuery.sizeOf(context).width / 2, 160);
    unawaited(
      showGlassPopover<void>(
        context: context,
        anchor: position,
        alignEnd: true,
        builder: (_) => GlassPopoverMenu(
          title: peer.deviceName,
          width: 236,
          actions: [
            GlassMenuAction(
              label: isSelf ? '取消我的设备标记' : '标记为我的设备(消息全量镜像)',
              icon: isSelf ? Icons.devices_other : Icons.devices,
              onTap: () {
                final nowSelf = !isSelf;
                engine.setSelfDevice(peer.deviceId, nowSelf);
                setState(() {});
                showToast(
                  nowSelf
                      ? '${peer.deviceName} 已标记为我的设备,消息将全量镜像'
                      : '已取消 ${peer.deviceName} 的我的设备标记',
                  type: ToastType.success,
                );
              },
            ),
            GlassMenuAction(
              label: L10n.t('devices.unpair'),
              icon: Icons.link_off_outlined,
              color: p.critical,
              onTap: () => _confirmUnpair(peer),
            ),
          ],
        ),
      ),
    );
  }

  Widget _groupRow(LittleLawEngine engine, Group group) {
    final p = GlassPalette.of(context);
    final onlineCount = group.memberIds
        .where((id) => id != engine.identity.deviceId && engine.isOnline(id))
        .length;
    final avatar = Avatars.imageOf(engine, groupId: group.id);
    return GlassRow(
      leading: CircleAvatar(
        radius: 21,
        backgroundColor: p.accentTint,
        backgroundImage: avatar,
        child: avatar == null
            ? AppGlyph(Icons.groups_outlined, color: p.accent, size: 20)
            : null,
      ),
      title: group.name,
      subtitle: '${group.memberIds.length} 名成员 · $onlineCount 在线',
      chevron: true,
      // 内嵌桌面壳走右栏嵌入会话,不 push 整页盖三栏。
      onTap: widget.embedded
          ? () => requestDesktopChat(group.id, isGroup: true)
          : () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ChatPage(
                  peer: peerForGroupChat(engine, group),
                  engine: engine,
                  group: group,
                ),
              ),
            ),
      minHeight: 64,
    );
  }

  Widget _createGroupRow(LittleLawEngine engine) {
    final p = GlassPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: GlassSpace.gutter,
        vertical: GlassSpace.xs,
      ),
      child: GlassContainer(
        radius: GlassRadius.card,
        shadow: false,
        padding: EdgeInsets.zero,
        child: GlassRow(
          icon: Icons.add,
          iconColor: p.accent,
          title: L10n.t('devices.newGroup'),
          subtitle: L10n.t('devices.newGroupHint'),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => GroupCreatePage(engine: engine)),
          ),
        ),
      ),
    );
  }

  Widget _discoveredRow(DiscoveredDevice d) {
    final p = GlassPalette.of(context);
    final isPhone = d.info.platform == 'android' || d.info.platform == 'ios';
    // v2 宣告不再携带 platform/deviceModel(分级披露):陌生设备显示 IP。
    final sub = d.info.deviceModel.isNotEmpty
        ? '${platformLabel(d.info.platform)} · ${d.info.deviceModel}'
        : (d.info.platform.isNotEmpty
              ? '${platformLabel(d.info.platform)} · ${d.host}'
              : d.host);
    return GlassRow(
      leading: CircleAvatar(
        radius: 21,
        backgroundColor: p.accentTint,
        child: AppGlyph(
          isPhone ? Icons.smartphone : Icons.computer_outlined,
          color: p.accent,
          size: 20,
        ),
      ),
      title: d.info.deviceName,
      subtitle: sub,
      trailing: GlassButton(
        label: '配对',
        kind: GlassButtonKind.secondary,
        height: 34,
        onPressed: () => _startPair(d),
      ),
      minHeight: 64,
    );
  }

  Widget _searchingPanel(LittleLawEngine engine) {
    final p = GlassPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: GlassSpace.gutter),
      child: GlassContainer(
        padding: const EdgeInsets.all(GlassSpace.xl),
        shadow: false,
        child: Column(
          children: [
            SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: p.accent,
              ),
            ),
            const SizedBox(height: GlassSpace.md),
            Text('正在搜索局域网设备…', style: GlassText.body(p)),
            const SizedBox(height: GlassSpace.xxs),
            Text(
              '确保对方设备已打开 LittleLaw 并接入同一网络',
              textAlign: TextAlign.center,
              style: GlassText.caption(p),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmUnpair(Peer peer) {
    showDialog<void>(
      context: context,
      builder: (ctx) {
        final p = GlassPalette.of(ctx);
        return AlertDialog(
          title: Text('解除与 ${peer.deviceName} 的配对?'),
          content: Text(
            '双方将同时删除全部聊天记录与信任关系(Telegram 模式),不可恢复。',
            style: GlassText.body(p),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: p.critical),
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _engineInstance.unpair(peer.deviceId);
                showToast(
                  '已解除与 ${peer.deviceName} 的配对',
                  type: ToastType.success,
                );
                if (mounted) setState(() {});
              },
              child: const Text('解除'),
            ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// 联系人页：仅群聊与已配对设备/好友，不包含发现和连接操作。
// ---------------------------------------------------------------------------

class ContactsPage extends StatelessWidget {
  const ContactsPage({super.key, this.engine, this.embedded = false});

  final LittleLawEngine? engine;

  /// 桌面三栏外壳内嵌时为 true,透传给 DevicesPage(见其说明)。
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    return DevicesPage(
      engine: engine,
      view: DevicesView.contacts,
      embedded: embedded,
    );
  }
}

// ---------------------------------------------------------------------------
// 连接页:三种连接方式(服务器设置在设置页)
// ---------------------------------------------------------------------------

class ConnectPage extends StatelessWidget {
  const ConnectPage({super.key, this.embedded = false, this.engine});

  /// 作为发现页「＋添加连接」的二级页时，由外层 GlassScaffold 提供返回与标题。
  final bool embedded;
  final LittleLawEngine? engine;

  @override
  Widget build(BuildContext context) {
    final engine = this.engine ?? _engine;
    final rtc = rtcManager;
    if (engine == null || rtc == null) {
      return const SizedBox.shrink();
    }
    final p = GlassPalette.of(context);

    final items = [
      _ConnectItem(
        icon: Icons.qr_code_2_rounded,
        title: L10n.t('connect.qr'),
        subtitle: L10n.t('connect.qrSub'),
        color: p.accent,
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => QuickPairPage(engine: engine)),
        ),
      ),
      _ConnectItem(
        icon: Icons.wifi_tethering_rounded,
        title: L10n.t('connect.hotspot'),
        subtitle: L10n.t('connect.hotspotSub'),
        color: p.serious,
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const HotspotPage())),
      ),
      _ConnectItem(
        icon: Icons.travel_explore_rounded,
        title: L10n.t('connect.remote'),
        subtitle: L10n.t('connect.remoteSub'),
        color: p.warn,
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => RemotePairPage(rtc: rtc))),
      ),
    ];

    return PageScaffold(
      child: ListView(
        padding: EdgeInsets.only(
          top: embedded ? 0 : GlassShellScope.of(context).topInset,
          bottom: 0,
        ),
        children: [
          if (!embedded)
            GlassPageTitle(
              title: L10n.t('connect.title'),
              subtitle: L10n.t('connect.subtitle'),
            ),
          for (final item in items)
            GlassCard(
              margin: const EdgeInsets.symmetric(
                horizontal: GlassSpace.gutter,
                vertical: GlassSpace.xs,
              ),
              padding: const EdgeInsets.all(GlassSpace.lg),
              onTap: item.onTap,
              child: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: item.color.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: AppGlyph(item.icon, color: item.color, size: 24),
                  ),
                  const SizedBox(width: GlassSpace.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.title, style: GlassText.headline(p)),
                        const SizedBox(height: 2),
                        Text(item.subtitle, style: GlassText.caption(p)),
                      ],
                    ),
                  ),
                  AppGlyph(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: p.textMuted,
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              GlassSpace.gutter,
              GlassSpace.lg,
              GlassSpace.gutter,
              0,
            ),
            child: GlassContainer(
              padding: const EdgeInsets.all(GlassSpace.lg),
              shadow: false,
              child: Row(
                children: [
                  AppGlyph(
                    Icons.lock_outline_rounded,
                    size: 20,
                    color: p.accent,
                  ),
                  const SizedBox(width: GlassSpace.md),
                  Expanded(
                    child: Text(
                      '所有连接都走 TLS / DTLS 端到端加密,配对令牌校验通过前无法收发任何数据。',
                      style: GlassText.caption(p),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const GlassBottomSpacer(),
        ],
      ),
    );
  }
}

class _ConnectItem {
  const _ConnectItem({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;
}

// ---------------------------------------------------------------------------
// 我的页:身份卡 + 外观 + 连接 + 关于
// ---------------------------------------------------------------------------

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, this.embedded = false, this.engine});

  final LittleLawEngine? engine;

  /// 桌面三栏外壳内嵌时为 true:抑制 GlassPageTitle 大标题
  /// (外壳已有语境),身份卡保留为唯一身份展示。移动端默认
  /// false,保持原整页形态。
  final bool embedded;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  AppUpdate? _update;
  bool _checkingUpdate = false;

  /// 上次检查更新的结果;null 表示尚未检查出结果。副标题据此
  /// 区分已最新/失败/未检查,不再无条件误报「已是最新」。
  UpdateCheckStatus? _lastCheckStatus;
  bool _avatarBusy = false;

  /// 移除头像(长按头像触发;广播空头像,对端同步清除)。
  Future<void> _confirmRemoveAvatar(LittleLawEngine engine) async {
    if (Avatars.imageOf(engine) == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移除头像'),
        content: const Text('移除后恢复为默认图标,并同步给已配对设备。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await engine.removeMyAvatar();
    Avatars.invalidate();
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _checkUpdate(silent: true); // 进入设置页静默检查一次
  }

  Future<void> _checkUpdate({bool silent = false}) async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    final r = await Updater.checkLatest();
    if (!mounted) return;
    setState(() {
      _update = r.update;
      _lastCheckStatus = r.status;
      _checkingUpdate = false;
    });
    if (!silent) {
      if (r.status == UpdateCheckStatus.upToDate) {
        showToast('当前已是最新版本', type: ToastType.success);
      } else if (r.status == UpdateCheckStatus.error) {
        showToast('检查更新失败: ${r.errorText ?? '网络错误'}', type: ToastType.error);
      }
    }
  }

  /// 检查更新行副标题五态:检查中/有新版本/失败/已最新/尚未检查。
  /// 当前版本号只在「关于 LittleLaw」行出现,这里不重复。
  String get _updateSubtitle {
    if (_checkingUpdate) return '正在检查更新…';
    if (_update != null) return '发现新版本 v${_update!.version}';
    return switch (_lastCheckStatus) {
      UpdateCheckStatus.error => '检查更新失败，点击重试',
      UpdateCheckStatus.upToDate => '已是最新版本',
      // available 但 _update 为空不应发生;与未检查同口径引导点击。
      UpdateCheckStatus.available || null => '点击检查是否有新版本',
    };
  }

  Future<void> _onCheckUpdate() async {
    if (_update != null) {
      await _confirmUpdate(_update!);
      return;
    }
    await _checkUpdate();
    if (!mounted) return;
    if (_update != null) await _confirmUpdate(_update!);
  }

  /// 更新确认 → 下载(进度) → 安装。
  Future<void> _confirmUpdate(AppUpdate u) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        scrollable: true,
        title: Text('发现新版本 v${u.version}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '当前 v${Updater.currentVersion} → 最新 v${u.version}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (u.notes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(u.notes, style: GlassText.caption(GlassPalette.of(dctx))),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: const Text('暂不更新'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dctx, true),
            child: const Text('立即更新'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    // 下载进度弹窗。setter 在首帧后才可用,避免回调早于弹窗构建导致
    // LateInitializationError。
    StateSetter? setDlg;
    var done = 0;
    var total = u.sizeBytes;
    // 按对话框自己的 route 关闭:下载期间来电页等压上来时,
    // 旧版 nav.pop() 会误关栈顶的来电页。
    final dialog = _DialogHandle();
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dctx) {
          dialog.bind(dctx);
          return StatefulBuilder(
            builder: (dctx, set) {
              setDlg = set;
              return AlertDialog(
                title: const Text('正在下载更新'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LinearProgressIndicator(
                      value: total > 0 ? done / total : null,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${(done / 1048576).toStringAsFixed(1)} / '
                      '${(total / 1048576).toStringAsFixed(1)} MB',
                      style: GlassText.caption(GlassPalette.of(dctx)),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ).whenComplete(() => dialog.closed = true),
    );
    try {
      final path = await Updater.download(u, _engine!.dataDir, (d, t) {
        done = d;
        total = t;
        if (!dialog.closed) setDlg?.call(() {});
      });
      dialog.close(); // 无论本页是否还在,进度框必须关掉,不泄漏在栈上
      if (!mounted) return;
      await Updater.install(path);
      showToast('已开始安装,请按提示完成', type: ToastType.success);
    } catch (e) {
      dialog.close();
      if (!mounted) return;
      showToast('下载失败: $e', type: ToastType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine ?? _engine!;
    final p = GlassPalette.of(context);
    final m = GlassShellScope.of(context);
    // 建立对"降低特效"开关的依赖:切换后本页(含 Switch)立即重建,
    // 否则值只变在 notifier 里,开关视觉会停在旧状态。
    final reducedEffects = GlassEffectsScope.reducedOf(context);

    return PageScaffold(
      child: ListView(
        padding: EdgeInsets.only(
          top: m.topInset + (widget.embedded ? GlassSpace.sm : 0),
        ),
        children: [
          // 内嵌桌面壳抑制大标题,身份卡为唯一身份展示。
          if (!widget.embedded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
              child: Text(
                L10n.t('nav.settings'),
                textAlign: TextAlign.center,
                style: GlassText.headline(p).copyWith(fontSize: 17),
              ),
            ),
          _identityCard(engine),
          const SectionHeader('个人资料'),
          GlassGroup(
            children: [
              GlassRow(
                icon: Icons.photo_camera_outlined,
                iconColor: const Color(0xFF0A84FF),
                title: '设置头像',
                subtitle: '从相册/文件选择图片并裁剪',
                chevron: true,
                onTap: _avatarBusy ? null : () => _pickAvatarFile(engine),
              ),
              GlassRow(
                icon: Icons.face_retouching_natural_outlined,
                iconColor: const Color(0xFFFF3B30),
                title: '默认头像包',
                subtitle: '二次元头像 · 昵称 · 个性签名',
                chevron: true,
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ProfileSetupPage(engine: engine),
                    ),
                  );
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
          const SectionHeader('外观'),
          GlassGroup(
            children: [
              // 选择器锚定在本行下方弹出(靠右对齐),不再从底部滑出。
              Builder(
                builder: (rowContext) => GlassRow(
                  icon: Icons.palette_outlined,
                  iconColor: const Color(0xFF2AABEE),
                  title: '主题皮肤',
                  subtitle: themeController.skin.name,
                  chevron: true,
                  onTap: () => _pickSkin(glassAnchorOf(rowContext)),
                ),
              ),
              Builder(
                builder: (rowContext) => GlassRow(
                  icon: Icons.brightness_6_outlined,
                  iconColor: const Color(0xFF5AC8FA),
                  title: '外观模式',
                  subtitle: switch (themeController.mode) {
                    ThemeMode.light => '浅色',
                    ThemeMode.dark => '深色',
                    ThemeMode.system => '跟随系统',
                  },
                  chevron: true,
                  onTap: () => _pickMode(glassAnchorOf(rowContext)),
                ),
              ),
              GlassRow(
                icon: Icons.wallpaper_rounded,
                iconColor: const Color(0xFFAF52DE),
                title: '聊天壁纸',
                subtitle: ProfilePrefs.wallpaper?.name ?? '默认皮肤底',
                chevron: true,
                onTap: _pickWallpaper,
              ),
              GlassRow(
                icon: Icons.speed_rounded,
                iconColor: const Color(0xFFFF9500),
                title: '降低视觉特效',
                subtitle: '关闭实时模糊,旧设备更流畅',
                trailing: Switch.adaptive(
                  value: reducedEffects,
                  activeThumbColor: p.accent,
                  onChanged: (v) => glassEffects.setReduced(v),
                ),
              ),
            ],
          ),
          const SectionHeader('连接与数据'),
          GlassGroup(
            children: [
              GlassRow(
                icon: Icons.dns_outlined,
                iconColor: const Color(0xFF8E8E93),
                title: L10n.t('connect.servers'),
                subtitle: '${L10n.t('connect.serversSub')} · 备份与恢复',
                chevron: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SettingsPage(rtc: rtcManager!),
                  ),
                ),
              ),
              GlassRow(
                icon: Icons.folder_outlined,
                iconColor: const Color(0xFF5AC8FA),
                title: '数据目录',
                subtitle: engine.dataDir,
                chevron: true,
                onTap: () => ShareOut.openDataDir(engine.dataDir),
              ),
              Builder(
                builder: (rowContext) => GlassRow(
                  icon: Icons.translate_rounded,
                  iconColor: const Color(0xFFAF52DE),
                  title: L10n.t('settings.lang'),
                  subtitle: switch (L10n.code) {
                    'zh' => '中文',
                    'en' => 'English',
                    _ => L10n.t('settings.langSystem'),
                  },
                  chevron: true,
                  onTap: () => _pickLanguage(glassAnchorOf(rowContext)),
                ),
              ),
            ],
          ),
          const SectionHeader('设备与通知'),
          GlassGroup(
            children: [
              GlassRow(
                icon: Icons.devices_other,
                iconColor: const Color(0xFF0EBB9C),
                title: '设备中心',
                subtitle: '在线状态 · 安全码 · 解除配对',
                chevron: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => DeviceCenterPage(engine: engine),
                  ),
                ),
              ),
              GlassRow(
                icon: Icons.notifications_outlined,
                iconColor: const Color(0xFFFF2D78),
                title: '通知与免打扰',
                subtitle: '本地通知 · 定时免打扰 · 会话静音',
                chevron: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => NotificationSettingsPage(engine: engine),
                  ),
                ),
              ),
            ],
          ),
          const SectionHeader('数据与存储'),
          GlassGroup(
            children: [
              GlassRow(
                icon: Icons.folder_outlined,
                iconColor: const Color(0xFFF5A623),
                title: '文件中心',
                subtitle: '传输任务 · 已收文件 · 存储清理',
                chevron: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => FileCenterPage(engine: engine),
                  ),
                ),
              ),
              GlassRow(
                icon: Icons.bookmark_border,
                iconColor: const Color(0xFFFF9500),
                title: '收藏',
                subtitle: '稍后看的消息',
                chevron: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => FavoritesPage(engine: engine),
                  ),
                ),
              ),
              GlassRow(
                icon: Icons.content_paste_rounded,
                iconColor: const Color(0xFF5AC8FA),
                title: '剪贴板历史',
                subtitle: '同步与复制过的文本',
                chevron: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const ClipboardHistoryPage(),
                  ),
                ),
              ),
              GlassRow(
                icon: Icons.cloud_upload_outlined,
                iconColor: const Color(0xFF2AABEE),
                title: '备份到文件 / NAS',
                subtitle: '口令加密备份目标目录',
                chevron: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => BackupNasPage(engine: engine),
                  ),
                ),
              ),
              GlassRow(
                icon: Icons.swap_horiz_rounded,
                iconColor: const Color(0xFF9B5DE5),
                title: '换机迁移',
                subtitle: '身份与记录搬到新设备',
                chevron: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => MigrationWizardPage(engine: engine),
                  ),
                ),
              ),
            ],
          ),
          const SectionHeader('高级'),
          GlassGroup(
            children: [
              GlassRow(
                icon: Icons.api_outlined,
                iconColor: const Color(0xFF0EBB9C),
                title: '本地 API / 机器人',
                subtitle: '开关与 Token(预留)',
                chevron: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const LocalApiSettingsPage(),
                  ),
                ),
              ),
              GlassRow(
                icon: Icons.inbox_outlined,
                iconColor: const Color(0xFF5C7CFA),
                title: '桌面常驻',
                subtitle: '托盘 · 关窗不断线 · 开机自启',
                chevron: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const DesktopDaemonSettingsPage(),
                  ),
                ),
              ),
            ],
          ),
          const SectionHeader('关于'),
          GlassGroup(
            children: [
              GlassRow(
                icon: Icons.system_update_outlined,
                iconColor: const Color(0xFF0ACF83),
                title: '检查更新',
                subtitle: _updateSubtitle,
                trailing: _checkingUpdate
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : (_update != null ? GlassBadge(count: 1) : null),
                onTap: _onCheckUpdate,
              ),
              GlassRow(
                icon: Icons.school_outlined,
                iconColor: const Color(0xFFFF9500),
                title: L10n.t('intro.replay'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        IntroPage(onDone: () => Navigator.of(context).pop()),
                  ),
                ),
              ),
              GlassRow(
                icon: Icons.info_outline_rounded,
                iconColor: const Color(0xFF2AABEE),
                title: '关于 LittleLaw',
                subtitle: 'v${Updater.currentVersion} · NoServer 架构 · 协议 v1',
              ),
            ],
          ),
          const GlassBottomSpacer(),
        ],
      ),
    );
  }

  /// 设置头像:相册/文件选图 + 裁剪(身份卡点头像与「设置头像」
  /// 行共用)。裁剪返回 512×512 原图;同步档(≤96KB)在设置时
  /// 生成,原图保留本机显示。
  Future<void> _pickAvatarFile(LittleLawEngine engine) async {
    setState(() => _avatarBusy = true);
    try {
      final original = await Avatars.pickAndCropped(context);
      if (original != null) {
        final syncBytes = await Avatars.encodeCapped(original);
        Avatars.invalidate();
        await engine.setMyAvatar(original, syncBytes: syncBytes);
        if (mounted) setState(() {});
      }
    } finally {
      if (mounted) setState(() => _avatarBusy = false);
    }
  }

  Widget _identityCard(LittleLawEngine engine) {
    final p = GlassPalette.of(context);
    final avatar = Avatars.imageOf(engine);
    return Container(
      margin: const EdgeInsets.fromLTRB(
        GlassSpace.gutter,
        GlassSpace.sm,
        GlassSpace.gutter,
        GlassSpace.xs,
      ),
      padding: const EdgeInsets.all(GlassSpace.lg + 2),
      decoration: BoxDecoration(
        color: p.cardTop,
        borderRadius: BorderRadius.circular(GlassRadius.card),
        border: Border.all(color: p.cardBorder, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: _avatarBusy ? null : () => _pickAvatarFile(engine),
                onLongPress: () => _confirmRemoveAvatar(engine),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 62,
                      height: 62,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: p.accent,
                        border: Border.all(color: p.cardBorder, width: 2),
                        image: avatar != null
                            ? DecorationImage(image: avatar, fit: BoxFit.cover)
                            : null,
                      ),
                      child: _avatarBusy
                          ? Padding(
                              padding: const EdgeInsets.all(16),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : (avatar == null
                                ? AppGlyph(
                                    Icons.person,
                                    color: Colors.white,
                                    size: 30,
                                  )
                                : null),
                    ),
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: p.accent,
                          shape: BoxShape.circle,
                          border: Border.all(color: p.cardTop, width: 2),
                        ),
                        child: const AppGlyph(
                          Icons.photo_camera,
                          size: 12,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: GlassSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      engine.identity.deviceName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GlassText.title3(p),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${platformLabel(Identity.platformName())} · '
                      '${engine.identity.deviceModel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GlassText.caption(
                        p,
                      ).copyWith(color: p.textSecondary),
                    ),
                    if (ProfilePrefs.signature.value.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        ProfilePrefs.signature.value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GlassText.caption(p).copyWith(
                          color: p.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              GlassIconButton(
                icon: Icons.edit_outlined,
                tooltip: '修改设备名',
                color: Colors.white,
                onPressed: () => _rename(engine),
              ),
            ],
          ),
          const SizedBox(height: GlassSpace.md),
          _metaLine(p, '设备 ID', engine.identity.deviceId),
          const SizedBox(height: 6),
          _metaLine(p, '证书指纹', engine.identity.fingerprint),
        ],
      ),
    );
  }

  Widget _metaLine(GlassPalette p, String label, String value) {
    return Row(
      children: [
        SizedBox(
          width: 64,
          child: Text(
            label,
            style: GlassText.caption2(p).copyWith(color: p.textMuted),
          ),
        ),
        Expanded(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GlassText.mono(p, size: 11, color: p.textSecondary),
          ),
        ),
        GestureDetector(
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: value));
            showToast('已复制$label', type: ToastType.success);
          },
          child: AppGlyph(Icons.copy_rounded, size: 14, color: p.textMuted),
        ),
      ],
    );
  }

  Future<void> _pickWallpaper() async {
    final p = GlassPalette.of(context);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => GlassContainer(
        margin: const EdgeInsets.all(16),
        radius: 28,
        blur: true,
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('聊天壁纸', style: GlassText.title3(p)),
            const SizedBox(height: 14),
            Row(
              children: [
                _wallTile(sheetContext, null, '默认'),
                for (final w in wallpaperPack)
                  _wallTile(sheetContext, w, w.name),
              ],
            ),
          ],
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _wallTile(BuildContext ctx, WallpaperChoice? w, String label) {
    final p = GlassPalette.of(ctx);
    final selected = ProfilePrefs.wallpaperId.value == w?.id;
    return Expanded(
      child: GestureDetector(
        onTap: () async {
          await ProfilePrefs.setWallpaper(w?.id);
          if (ctx.mounted) Navigator.of(ctx).pop();
        },
        child: Column(
          children: [
            Container(
              height: 92,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: w == null ? p.backgroundGradient : null,
                image: w != null
                    ? DecorationImage(image: w.image, fit: BoxFit.cover)
                    : null,
                border: Border.all(
                  color: selected ? p.accent : p.cardBorder,
                  width: selected ? 2.5 : 0.8,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GlassText.caption2(p).copyWith(
                color: selected ? p.accent : p.textSecondary,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickSkin(Offset? anchor) async {
    final position =
        anchor ?? Offset(MediaQuery.sizeOf(context).width - 32, 200);
    await showGlassPopover<void>(
      context: context,
      anchor: position,
      alignEnd: true,
      builder: (menuContext) {
        final p = GlassPalette.of(menuContext);
        return GlassContainer(
          key: const ValueKey('skin-picker'),
          width: 300,
          radius: 20,
          blur: true,
          padding: const EdgeInsets.all(GlassSpace.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                child: Text('主题皮肤', style: GlassText.title3(p)),
              ),
              Wrap(
                spacing: GlassSpace.md,
                runSpacing: GlassSpace.md,
                children: [
                  for (final s in Skins.all)
                    GestureDetector(
                      onTap: () {
                        themeController.setSkin(s);
                        Navigator.of(menuContext).pop();
                      },
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              gradient: s.gradient,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: themeController.skin.id == s.id
                                    ? p.textPrimary
                                    : Colors.transparent,
                                width: 2.5,
                              ),
                            ),
                            child: themeController.skin.id == s.id
                                ? const AppGlyph(
                                    Icons.check,
                                    color: Colors.white,
                                    size: 22,
                                  )
                                : null,
                          ),
                          const SizedBox(height: 5),
                          Text(s.name, style: GlassText.caption2(p)),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
    if (mounted) setState(() {});
  }

  Future<void> _pickMode(Offset? anchor) async {
    final position =
        anchor ?? Offset(MediaQuery.sizeOf(context).width - 32, 260);
    await showGlassPopover<void>(
      context: context,
      anchor: position,
      alignEnd: true,
      builder: (menuContext) => GlassContainer(
        key: const ValueKey('mode-picker'),
        width: 320,
        radius: 20,
        blur: true,
        padding: const EdgeInsets.all(GlassSpace.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
              child: Text(
                '外观模式',
                style: GlassText.title3(GlassPalette.of(menuContext)),
              ),
            ),
            GlassSegmentedControl<ThemeMode>(
              values: const [ThemeMode.system, ThemeMode.light, ThemeMode.dark],
              labelOf: (m) => switch (m) {
                ThemeMode.system => '跟随系统',
                ThemeMode.light => '浅色',
                ThemeMode.dark => '深色',
              },
              selected: themeController.mode,
              onChanged: (m) {
                themeController.setMode(m);
                Navigator.of(menuContext).pop();
              },
            ),
          ],
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _pickLanguage(Offset? anchor) async {
    final position =
        anchor ?? Offset(MediaQuery.sizeOf(context).width - 32, 320);
    await showGlassPopover<void>(
      context: context,
      anchor: position,
      alignEnd: true,
      builder: (menuContext) {
        final p = GlassPalette.of(menuContext);
        final entries = const [
          ('', '跟随系统 / System'),
          ('zh', '中文'),
          ('en', 'English'),
        ];
        return GlassContainer(
          key: const ValueKey('language-picker'),
          width: 240,
          radius: 20,
          blur: true,
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                child: Text('语言 / Language', style: GlassText.caption(p)),
              ),
              for (final e in entries)
                GlassRow(
                  title: e.$2,
                  trailing: L10n.code == e.$1
                      ? AppGlyph(Icons.check_rounded, color: p.accent, size: 20)
                      : null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: GlassSpace.sm,
                    vertical: 8,
                  ),
                  minHeight: 40,
                  onTap: () {
                    Navigator.of(menuContext).pop();
                    unawaited(() async {
                      await L10n.set(e.$1);
                      themeController.refresh(); // 触发全局重建
                    }());
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _rename(LittleLawEngine engine) async {
    final ctrl = TextEditingController(text: engine.identity.deviceName);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('修改设备名'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 32,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(hintText: '输入新设备名'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name != null && name.isNotEmpty) {
      await engine.renameDevice(name);
      if (mounted) setState(() {});
    }
  }
}
