import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'feature_store.dart';
import 'globals.dart';

/// 新消息声音与总未读数。未读数以 SQLite 为准，不在内存另建账本。
class MessageNotificationCenter {
  MessageNotificationCenter({this.soundPlayerForTest});

  final Future<void> Function()? soundPlayerForTest;
  StreamSubscription<EngineEvent>? _subscription;
  LittleLawEngine? _engine;
  Player? _player;
  int _lastSoundMs = 0;

  static const _badgeChannel = MethodChannel('dev.littlelaw/app_badge');

  void start(LittleLawEngine engine) {
    if (identical(_engine, engine) && _subscription != null) return;
    unawaited(_subscription?.cancel() ?? Future<void>.value());
    _engine = engine;
    refresh();
    _subscription = engine.events.listen((event) {
      if (event is MessageAdded) {
        final lifecycle = WidgetsBinding.instance.lifecycleState;
        final visible =
            lifecycle == null || lifecycle == AppLifecycleState.resumed;
        final viewing = visible && activeChatKey == event.peerId;
        if (!viewing &&
            event.message.kind != Message.kindSystem &&
            !engine.isFromMe(event.message.senderId) &&
            FeatureStore.shouldNotify(event.peerId)) {
          _playMessageSound();
        }
      }
      if (event is MessageAdded ||
          event is MessagesDeleted ||
          event is ReceiptsUpdated ||
          event is PeerRemoved ||
          event is GroupSynced) {
        refresh();
      }
    });
  }

  int get totalUnread {
    final engine = _engine;
    if (engine == null) return 0;
    var total = 0;
    for (final summary in engine.store.conversationSummaries(
      engine.identity.deviceId,
    )) {
      total += summary.unread;
    }
    return total;
  }

  void refresh() {
    final count = totalUnread;
    if (unreadCount.value != count) unreadCount.value = count;
    unawaited(_setNativeBadge(count));
  }

  void _playMessageSound() {
    final now = DateTime.now().millisecondsSinceEpoch;
    // 离线补发可能在几十毫秒内落入多条消息：每批最多响一次。
    if (now - _lastSoundMs < 1500) return;
    _lastSoundMs = now;
    if (Platform.isIOS || Platform.isAndroid) {
      unawaited(HapticFeedback.vibrate());
    }
    unawaited(_playChime());
  }

  Future<void> _playChime() async {
    final testPlayer = soundPlayerForTest;
    if (testPlayer != null) {
      await testPlayer();
      return;
    }
    try {
      final player = _player ??= Player();
      await player.open(Media('asset:///assets/audio/message.wav'));
    } catch (_) {
      // 桌面系统提示音作为最后回退；移动端的自定义 asset 是主路径。
      try {
        await SystemSound.play(SystemSoundType.alert);
      } catch (_) {}
    }
  }

  Future<void> _setNativeBadge(int count) async {
    if (!Platform.isIOS && !Platform.isMacOS) return;
    try {
      await _badgeChannel.invokeMethod<void>('setBadgeCount', count);
    } catch (_) {
      // 应用内角标始终可用；系统角标不应成为聊天故障点。
    }
  }

  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
    _engine = null;
    await _player?.dispose();
    _player = null;
  }
}

final messageNotifications = MessageNotificationCenter();
