import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 产品功能本地存储:收藏/置顶消息/自定义文件夹/剪贴板历史/
/// 定时发送/通知免打扰/本地 API/群公告。全部本地偏好,不进协议
/// (跨端同步属 P2 后续),SharedPreferences JSON 持久化。

class FavoriteItem {
  const FavoriteItem({
    required this.msgId,
    required this.convKey,
    required this.title,
    required this.preview,
    required this.atMs,
    this.kind = 0,
  });

  final String msgId;
  final String convKey; // peerId 或 groupId
  final String title;
  final String preview;
  final int atMs;
  final int kind;

  Map<String, Object?> toJson() => {
    'msgId': msgId,
    'convKey': convKey,
    'title': title,
    'preview': preview,
    'atMs': atMs,
    'kind': kind,
  };

  static FavoriteItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return FavoriteItem(
      msgId: '${raw['msgId'] ?? ''}',
      convKey: '${raw['convKey'] ?? ''}',
      title: '${raw['title'] ?? ''}',
      preview: '${raw['preview'] ?? ''}',
      atMs: (raw['atMs'] as num?)?.toInt() ?? 0,
      kind: (raw['kind'] as num?)?.toInt() ?? 0,
    );
  }
}

class CustomFolder {
  const CustomFolder({required this.name, required this.convKeys});

  final String name;
  final Set<String> convKeys;

  Map<String, Object?> toJson() => {'name': name, 'keys': convKeys.toList()};

  static CustomFolder? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = '${raw['name'] ?? ''}';
    if (name.isEmpty) return null;
    return CustomFolder(
      name: name,
      convKeys: ((raw['keys'] as List?) ?? []).map((e) => '$e').toSet(),
    );
  }
}

class ScheduledSend {
  const ScheduledSend({
    required this.id,
    required this.convKey,
    required this.isGroup,
    required this.text,
    required this.entities,
    required this.atMs,
  });

  final String id;
  final String convKey;
  final bool isGroup;
  final String text;
  final String entities;
  final int atMs;

  Map<String, Object?> toJson() => {
    'id': id,
    'convKey': convKey,
    'isGroup': isGroup,
    'text': text,
    'entities': entities,
    'atMs': atMs,
  };

  static ScheduledSend? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return ScheduledSend(
      id: '${raw['id'] ?? ''}',
      convKey: '${raw['convKey'] ?? ''}',
      isGroup: raw['isGroup'] == true,
      text: '${raw['text'] ?? ''}',
      entities: '${raw['entities'] ?? ''}',
      atMs: (raw['atMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class FeatureStore {
  static final favorites = ValueNotifier<List<FavoriteItem>>([]);
  static final pinnedMessages = ValueNotifier<Map<String, String>>(
    {},
  ); // convKey -> msgId
  static final folders = ValueNotifier<List<CustomFolder>>([]);
  static final clipboardHistory = ValueNotifier<List<String>>([]);
  static final scheduled = ValueNotifier<List<ScheduledSend>>([]);
  static final groupAnnouncements = ValueNotifier<Map<String, String>>({});

  // 通知与免打扰
  static final notifyEnabled = ValueNotifier(true);
  static final notifyPreview = ValueNotifier(true);
  static final dndEnabled = ValueNotifier(false);
  static final dndStartHour = ValueNotifier(22);
  static final dndEndHour = ValueNotifier(8);
  static final mutedConvs = ValueNotifier<Set<String>>({});

  // 本地 API / 机器人(P2 预留:开关+Token,服务未内嵌)
  static final localApiEnabled = ValueNotifier(false);
  static final localApiToken = ValueNotifier('');

  // 桌面守护(P2:关窗最小化到托盘的偏好,平台能力范围内生效)
  static final trayEnabled = ValueNotifier(true);
  static final launchAtLogin = ValueNotifier(false);

  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      List<T> decodeList<T>(String key, T? Function(Object?) f) {
        final raw = p.getString(key);
        if (raw == null || raw.isEmpty) return [];
        final list = jsonDecode(raw);
        if (list is! List) return [];
        return list.map(f).whereType<T>().toList();
      }

      favorites.value = decodeList('fav_items', FavoriteItem.fromJson);
      folders.value = decodeList('custom_folders', CustomFolder.fromJson);
      scheduled.value = decodeList('scheduled_sends', ScheduledSend.fromJson);
      clipboardHistory.value = p.getStringList('clipboard_history') ?? [];
      pinnedMessages.value = _decodeMap(p.getString('pinned_messages'));
      groupAnnouncements.value = _decodeMap(p.getString('group_announce'));
      notifyEnabled.value = p.getBool('notify_enabled') ?? true;
      notifyPreview.value = p.getBool('notify_preview') ?? true;
      dndEnabled.value = p.getBool('dnd_enabled') ?? false;
      dndStartHour.value = p.getInt('dnd_start') ?? 22;
      dndEndHour.value = p.getInt('dnd_end') ?? 8;
      mutedConvs.value = (p.getStringList('muted_convs') ?? []).toSet();
      localApiEnabled.value = p.getBool('local_api_enabled') ?? false;
      localApiToken.value = p.getString('local_api_token') ?? '';
      trayEnabled.value = p.getBool('tray_enabled') ?? true;
      launchAtLogin.value = p.getBool('launch_at_login') ?? false;
    } catch (_) {}
  }

  static Map<String, String> _decodeMap(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final m = jsonDecode(raw);
      if (m is Map) return m.map((k, v) => MapEntry('$k', '$v'));
    } catch (_) {}
    return {};
  }

  static Future<void> _save(String key, Object? value) async {
    try {
      final p = await SharedPreferences.getInstance();
      if (value is bool) {
        await p.setBool(key, value);
      } else if (value is int) {
        await p.setInt(key, value);
      } else if (value is List<String>) {
        await p.setStringList(key, value);
      } else {
        await p.setString(key, jsonEncode(value));
      }
    } catch (_) {}
  }

  // ---- 收藏
  static bool isFavorite(String msgId) =>
      favorites.value.any((f) => f.msgId == msgId);

  static Future<void> toggleFavorite(FavoriteItem item) async {
    final next = [...favorites.value];
    final i = next.indexWhere((f) => f.msgId == item.msgId);
    if (i >= 0) {
      next.removeAt(i);
    } else {
      next.insert(0, item);
    }
    favorites.value = next;
    await _save('fav_items', next.map((e) => e.toJson()).toList());
  }

  // ---- 置顶消息
  static Future<void> setPinnedMessage(String convKey, String? msgId) async {
    final next = {...pinnedMessages.value};
    if (msgId == null) {
      next.remove(convKey);
    } else {
      next[convKey] = msgId;
    }
    pinnedMessages.value = next;
    await _save('pinned_messages', next);
  }

  // ---- 自定义文件夹
  static Future<void> saveFolders(List<CustomFolder> next) async {
    folders.value = next;
    await _save('custom_folders', next.map((e) => e.toJson()).toList());
  }

  // ---- 剪贴板历史(最近 50 条,去重)
  static Future<void> pushClipboard(String text) async {
    final t = text.trim();
    if (t.isEmpty) return;
    final next = [t, ...clipboardHistory.value.where((e) => e != t)];
    clipboardHistory.value = next.take(50).toList();
    await _save('clipboard_history', clipboardHistory.value);
  }

  static Future<void> clearClipboardHistory() async {
    clipboardHistory.value = [];
    await _save('clipboard_history', <String>[]);
  }

  // ---- 定时发送
  static Future<void> saveScheduled(List<ScheduledSend> next) async {
    scheduled.value = next;
    await _save('scheduled_sends', next.map((e) => e.toJson()).toList());
  }

  // ---- 群公告(本地;群定义同步协议未含公告字段,先本地生效)
  static Future<void> setAnnouncement(String groupId, String text) async {
    final next = {...groupAnnouncements.value};
    if (text.trim().isEmpty) {
      next.remove(groupId);
    } else {
      next[groupId] = text.trim();
    }
    groupAnnouncements.value = next;
    await _save('group_announce', next);
  }

  // ---- 通知/免打扰
  static bool get inDndNow {
    if (!dndEnabled.value) return false;
    final h = DateTime.now().hour;
    final s = dndStartHour.value;
    final e = dndEndHour.value;
    return s <= e ? (h >= s && h < e) : (h >= s || h < e);
  }

  static bool shouldNotify(String convKey) =>
      notifyEnabled.value && !inDndNow && !mutedConvs.value.contains(convKey);

  static Future<void> setNotify(bool v) async {
    notifyEnabled.value = v;
    await _save('notify_enabled', v);
  }

  static Future<void> setNotifyPreview(bool v) async {
    notifyPreview.value = v;
    await _save('notify_preview', v);
  }

  static Future<void> setDnd(bool v) async {
    dndEnabled.value = v;
    await _save('dnd_enabled', v);
  }

  static Future<void> setDndHours(int start, int end) async {
    dndStartHour.value = start;
    dndEndHour.value = end;
    await _save('dnd_start', start);
    await _save('dnd_end', end);
  }

  static Future<void> toggleMuted(String convKey) async {
    final next = {...mutedConvs.value};
    if (!next.remove(convKey)) next.add(convKey);
    mutedConvs.value = next;
    await _save('muted_convs', next.toList());
  }

  // ---- 本地 API
  static Future<void> setLocalApi(bool v, {String? token}) async {
    localApiEnabled.value = v;
    await _save('local_api_enabled', v);
    if (token != null) {
      localApiToken.value = token;
      try {
        final p = await SharedPreferences.getInstance();
        await p.setString('local_api_token', token);
      } catch (_) {}
    }
  }

  static Future<void> setTray(bool v) async {
    trayEnabled.value = v;
    await _save('tray_enabled', v);
  }

  static Future<void> setLaunchAtLogin(bool v) async {
    launchAtLogin.value = v;
    await _save('launch_at_login', v);
  }
}
