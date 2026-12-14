import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 置顶会话(本地偏好,移动/桌面共用)。key 为会话标识:
/// 群用 groupId,单聊用 peer deviceId(与桌面 _ConvEntry.key 同口径)。
class Pins {
  static const _key = 'pinned_convs';
  static final ValueNotifier<Set<String>> pinned = ValueNotifier({});
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      pinned.value = (prefs.getStringList(_key) ?? []).toSet();
    } catch (_) {}
  }

  static bool isPinned(String key) => pinned.value.contains(key);

  static Future<void> toggle(String key) async {
    final next = {...pinned.value};
    if (!next.remove(key)) next.add(key);
    pinned.value = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_key, next.toList());
    } catch (_) {}
  }
}
