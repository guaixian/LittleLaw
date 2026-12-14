import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:littlelaw_core/littlelaw_core.dart';

import 'avatar.dart';
import 'chat_page.dart';
import 'globals.dart';
import 'i18n.dart';
import 'theme/glass_tokens.dart';
import 'toast.dart';
import 'widgets/glass.dart';

/// 当前是否处于桌面三栏外壳(宽屏桌面):转发后不 push 全屏聊天页,
/// 由外壳 _activeKey 驱动嵌入面板。
bool get isDesktopShell {
  final ctx = navigatorKey.currentContext;
  if (ctx == null) return false;
  if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
    return false;
  }
  return MediaQuery.sizeOf(ctx).width >= 850;
}

/// 转发选择器:把内容(text / 文件,可多个)发到某个会话(1:1 或群)。
/// 供消息长按"转发"、批量转发与系统分享入口共用。
Future<void> showForwardPicker(
  LittleLawEngine engine, {
  String? text,
  List<String>? texts,
  List<String>? filePaths,
  String? filePath,
}) {
  final ctx = navigatorKey.currentContext;
  if (ctx == null) return Future.value();
  final files = [
    ?filePath,
    ...?filePaths,
  ];
  final allTexts = [
    ?text,
    ...?texts,
  ];
  return showGlassDialog<void>(
    context: ctx,
    width: 400,
    builder: (dialogCtx) => SizedBox(
      height: 440,
      child: _ForwardSheet(
        engine: engine,
        text: allTexts.isEmpty ? null : allTexts.first,
        extraTexts:
            allTexts.length > 1 ? allTexts.sublist(1) : const <String>[],
        filePaths: files.isEmpty ? null : files,
        controller: ScrollController(),
        onClose: () => Navigator.of(dialogCtx).pop(),
      ),
    ),
  );
}

class _ForwardSheet extends StatelessWidget {
  const _ForwardSheet({
    required this.engine,
    required this.controller,
    required this.onClose,
    this.text,
    this.extraTexts = const [],
    this.filePaths,
  });

  final LittleLawEngine engine;
  final ScrollController controller;
  final VoidCallback onClose;
  final String? text;
  final List<String> extraTexts; // 批量转发:后续文本(逐条发送)
  final List<String>? filePaths;

  Future<void> _sendTo(String target, {required bool isGroup}) async {
    onClose();
    try {
      if (text != null) {
        isGroup
            ? await engine.sendGroupText(target, text!)
            : await engine.sendText(target, text!);
      }
      for (final t in extraTexts) {
        isGroup
            ? await engine.sendGroupText(target, t)
            : await engine.sendText(target, t);
      }
      for (final path in filePaths ?? const <String>[]) {
        isGroup
            ? await engine.sendGroupFile(target, path)
            : await engine.sendFile(target, path);
      }
      final name = isGroup
          ? engine.groupById(target)?.name
          : engine.peerById(target)?.deviceName;
      showToast('已发送到 $name', type: ToastType.success);
      // 发送后直达目标会话,且绝不 popUntil 冲栈(旧版把源会话连同
      // 草稿一起冲掉,返回也回不去):
      //  - 桌面三栏:经 requestDesktopChat 让外壳切换 _activeKey,
      //    嵌入面板直接换成目标会话,不 push 全屏页盖住三栏。
      //    (源会话若正是嵌入面板,切换即卸载、草稿不保留——三栏
      //    只有一个面板,无 chat_page 草稿持久化时无法兼得。)
      //  - 移动端:在源会话之上 push 目标整页,返回即回源会话,
      //    草稿/滚动原样保留。转发给当前会话本身则不重复 push。
      if (isDesktopShell) {
        requestDesktopChat(target, isGroup: isGroup);
        return;
      }
      final targetKey = isGroup ? groupChatKey(target) : peerChatKey(target);
      if (isChatActive(targetKey)) return;
      final nav = navigatorKey.currentState;
      if (nav == null) return;
      if (isGroup) {
        final group = engine.groupById(target);
        if (group != null) {
          nav.push(
            MaterialPageRoute(
              builder: (_) => ChatPage(
                peer: peerForGroupChat(engine, group),
                engine: engine,
                group: group,
              ),
            ),
          );
        }
      } else {
        final peer = engine.peerById(target);
        if (peer != null) {
          nav.push(
            MaterialPageRoute(
              builder: (_) => ChatPage(peer: peer, engine: engine),
            ),
          );
        }
      }
    } catch (e) {
      showToast('发送失败: $e', type: ToastType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final peers = engine.peers;
    final groups = engine.groups;
    return ListView(
      controller: controller,
      padding: const EdgeInsets.symmetric(vertical: GlassSpace.xs),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
              GlassSpace.sm, GlassSpace.xs, GlassSpace.sm, GlassSpace.sm),
          child: Text(L10n.t('forward.title'), style: GlassText.title3(p)),
        ),
        for (final g in groups)
          GlassRow(
            leading: CircleAvatar(
              radius: 18,
              backgroundColor: p.accentTint,
              backgroundImage: Avatars.imageOf(engine, groupId: g.id),
              child: Avatars.imageOf(engine, groupId: g.id) == null
                  ? Icon(Icons.groups_outlined, size: 18, color: p.accent)
                  : null,
            ),
            title: g.name,
            subtitle: L10n.t('devices.groupMembers', {'n': g.memberIds.length}),
            chevron: true,
            onTap: () => _sendTo(g.id, isGroup: true),
          ),
        for (final peer in peers)
          GlassRow(
            leading: CircleAvatar(
              radius: 18,
              backgroundColor: p.accentTint,
              backgroundImage: Avatars.imageOf(engine, peerId: peer.deviceId),
              child: Avatars.imageOf(engine, peerId: peer.deviceId) == null
                  ? Icon(
                      peer.platform == 'android' || peer.platform == 'ios'
                          ? Icons.smartphone
                          : Icons.computer_outlined,
                      size: 18,
                      color: p.accent,
                    )
                  : null,
            ),
            title: peer.deviceName,
            subtitle: peer.deviceModel.isNotEmpty
                ? peer.deviceModel
                : peer.platform,
            chevron: true,
            onTap: () => _sendTo(peer.deviceId, isGroup: false),
          ),
        if (peers.isEmpty && groups.isEmpty)
          Padding(
            padding: const EdgeInsets.all(GlassSpace.xxl),
            child: Center(
              child: Text(L10n.t('forward.empty'),
                  style: GlassText.caption(p)),
            ),
          ),
      ],
    );
  }
}
