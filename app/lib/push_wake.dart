import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart'
    show WidgetsBinding, WidgetsBindingObserver, WidgetsFlutterBinding;
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 后台唤醒待拉取标记(SharedPreferences 键)。后台 isolate 与前台
/// isolate 靠它交接:后台只落标记,前台 attach/回前台时消费并拉邮箱。
const _pendingMailboxKey = 'push_wake_pending_mailbox_at';

/// 顶层后台消息处理器(Android/iOS 进程被杀或后台时由系统拉起独立
/// isolate 执行,必须是顶层函数才能被 FCM 插件注册)。
///
/// 平台限制(本层能做与不能做的):
///  - 后台 isolate 里没有 LittleLawEngine:引擎含 gRPC 服务、发现、
///    SQLite 与 rendezvous 长连接,在后台再建一份会与前台实例抢
///    数据库/端口,且 iOS 后台执行窗口约 30s、Android data 消息
///    处理也有时限,建引擎拉邮箱不可靠,故不尝试;
///  - 本地通知:项目未引入 flutter_local_notifications(且本次改动
///    范围不含加依赖),无法在此发本地通知。若服务器发的是带
///    notification 载荷的消息,系统本就会在通知栏展示;纯 data
///    唤醒信号则静默,只靠下面的待拉取标记在下次前台同步;
///  - 因此最小可用实现 = 初始化 Firebase + 落待拉取标记。
///    下次前台启动 attach() 或应用回前台(resumed)时消费标记,
///    经现有入口 rendezvous.fetchMailbox() 拉取离线邮箱。另有
///    rendezvous 连接建立时自动 fetchMailbox 与 15s 轮询兜底,
///    标记丢失(SharedPreferences 在个别平台后台 isolate 不可用)
///    也只是少一次即时拉取,不丢消息。
@pragma('vm:entry-point')
Future<void> firebaseBackgroundHandler(RemoteMessage message) async {
  try {
    // ignore: unnecessary_statements
    WidgetsBinding.instance;
  } catch (_) {
    // 后台 isolate 尚无 binding 时先初始化,插件通道才可用。
    WidgetsFlutterBinding.ensureInitialized();
  }
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  } catch (_) {
    // 未配置 Firebase 时本 handler 本不应被触发;初始化失败也不
    // 影响落标记,继续往下走。
  }
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
        _pendingMailboxKey, DateTime.now().millisecondsSinceEpoch);
  } catch (_) {
    // 后台 isolate 插件通道不可用:无能为力,靠前台启动时的
    // rendezvous 自动拉取/轮询兜底(见上方说明)。
  }
}

/// FCM 离线推送唤醒(可选增强):
///  - 有 Firebase 配置(google-services.json)时:注册推送令牌到中转服务器,
///    收到离线信封时服务器代发唤醒(仅信号,无内容);
///  - 未配置 Firebase 时:整体静默禁用,不影响任何功能。
class PushWake {
  PushWake._();

  static LittleLawEngine? _engine;

  /// Firebase 是否已成功初始化。重复 initializeApp 会抛
  /// duplicate-app,旧实现把引擎重建后的第二次 attach 误判为
  /// "未配置"直接返回,新引擎永远绑不上;故显式记状态只初始化一次。
  static bool _firebaseReady = false;
  static bool _permissionRequested = false;
  static bool _backgroundHandlerRegistered = false;

  /// 当前绑定的一组订阅;attach 重复调用不重复注册,引擎重建时
  /// 先取消旧订阅再绑新引擎,避免同一事件触发多次拉取/注册。
  static final List<StreamSubscription<dynamic>> _subs = [];

  /// 后台唤醒标记待消费:已落标记但 rendezvous 尚未连上时置位,
  /// 连接建立(connectionState 变 true)时补拉一次。
  static bool _pendingMailboxFetch = false;

  /// attach 串行化:并发调用排队执行,后到者按最新引擎重绑,
  /// 避免两个 attach 交错注册出两套监听。
  static Future<void> _attachChain = Future<void>.value();

  static _LifecycleObserver? _lifecycleObserver;

  static Future<void> attach(LittleLawEngine engine) {
    final run = _attachChain.then((_) => _attach(engine));
    // 链上吞掉异常,一次失败不毒化后续 attach。
    _attachChain = run.then((_) {}, onError: (_) {});
    return run;
  }

  static Future<void> _attach(LittleLawEngine engine) async {
    final sameEngine = identical(_engine, engine);
    if (sameEngine && _firebaseReady && _subs.isNotEmpty) {
      // 重复 attach 同一引擎:不重复注册监听,只消费可能新落的
      // 后台唤醒标记并补拉一次。
      await _consumePendingMailboxFlag();
      _fetchMailboxIfPending();
      return;
    }

    // 1) 未放 google-services.json / GoogleService-Info.plist 时初始化会抛异常。
    if (!_firebaseReady) {
      try {
        if (Firebase.apps.isEmpty) {
          await Firebase.initializeApp();
        }
        _firebaseReady = true;
      } catch (_) {
        return; // 未配置 Firebase:静默禁用
      }
    }

    try {
      final messaging = FirebaseMessaging.instance;
      if (!_permissionRequested) {
        _permissionRequested = true;
        await messaging.requestPermission(
            alert: false, badge: true, sound: false);
      }
      // 后台 handler(iOS 被杀进程拉起必须注册顶层函数);只需注册一次。
      if (!_backgroundHandlerRegistered) {
        _backgroundHandlerRegistered = true;
        FirebaseMessaging.onBackgroundMessage(firebaseBackgroundHandler);
      }

      // 引擎重建:先拆旧订阅,再绑新引擎(保存引用并以 identical 比较)。
      for (final sub in _subs) {
        await sub.cancel();
      }
      _subs.clear();
      _engine = engine;

      void register(String? token) {
        // 异步回调落地时引擎可能已换代,旧引擎的注册一律丢弃。
        if (!identical(_engine, engine)) return;
        final rc = engine.rendezvous;
        if (rc == null || !rc.connected || token == null || token.isEmpty) {
          return;
        }
        rc.registerPushToken(token, Platform.isIOS ? 'ios' : 'android');
      }

      // 已连接则立即注册;令牌轮换时重新注册。
      register(await messaging.getToken());
      _subs.add(FirebaseMessaging.instance.onTokenRefresh.listen(register));
      // 服务器(重)连后补注册,并消费后台唤醒的待拉取标记。
      final rc = engine.rendezvous;
      if (rc != null) {
        _subs.add(rc.connectionState.listen((up) {
          if (!up || !identical(_engine, engine)) return;
          messaging.getToken().then(register);
          _fetchMailboxIfPending();
        }));
      }

      // 前台收到推送:立即拉取离线邮箱。
      _subs.add(FirebaseMessaging.onMessage.listen((_) {
        if (identical(_engine, engine)) {
          engine.rendezvous?.fetchMailbox();
        }
      }));
      // 后台点通知进前台 / 被杀后点通知冷启动:同样立即拉取。
      _subs.add(FirebaseMessaging.onMessageOpenedApp.listen((_) {
        if (identical(_engine, engine)) {
          engine.rendezvous?.fetchMailbox();
        }
      }));
      final initial = await messaging.getInitialMessage();
      if (initial != null && identical(_engine, engine)) {
        engine.rendezvous?.fetchMailbox();
      }

      // 回前台时消费后台 isolate 落的待拉取标记(应用只是切后台
      // 未被杀时,不会再走 attach,靠生命周期回调补拉)。
      if (_lifecycleObserver == null) {
        _lifecycleObserver = _LifecycleObserver(() async {
          await _consumePendingMailboxFlag();
          _fetchMailboxIfPending();
        });
        WidgetsBinding.instance.addObserver(_lifecycleObserver!);
      }

      // 冷启动消费后台唤醒标记:连上则立即拉,未连上等 connectionState。
      await _consumePendingMailboxFlag();
      _fetchMailboxIfPending();
    } catch (_) {
      // 权限被拒或插件异常:禁用。清掉半成品订阅,下次 attach 可重试;
      // 但若已绑上引擎且订阅齐全,异常多半来自 getInitialMessage
      // 等非关键步骤,保留绑定不拆。
      if (!identical(_engine, engine)) {
        for (final sub in _subs) {
          await sub.cancel();
        }
        _subs.clear();
      }
    }
  }

  /// 读后台 isolate 落的待拉取标记,有则清标记并置位内存待拉取。
  static Future<void> _consumePendingMailboxFlag() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // 后台 isolate 写入的值可能在本 isolate 有缓存,先 reload。
      await prefs.reload();
      if (prefs.getInt(_pendingMailboxKey) != null) {
        await prefs.remove(_pendingMailboxKey);
        _pendingMailboxFetch = true;
      }
    } catch (_) {
      // SharedPreferences 不可用:靠 rendezvous 自动拉取/轮询兜底。
    }
  }

  /// 有待拉取标记且已连接时拉一次邮箱;未连接则保留标记等连上。
  static void _fetchMailboxIfPending() {
    if (!_pendingMailboxFetch) return;
    final rc = _engine?.rendezvous;
    if (rc == null || !rc.connected) return;
    _pendingMailboxFetch = false;
    rc.fetchMailbox();
  }
}

/// 应用回前台回调(只关心 resumed)。
class _LifecycleObserver with WidgetsBindingObserver {
  _LifecycleObserver(this._onResumed);
  final Future<void> Function() _onResumed;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_onResumed());
    }
  }
}
