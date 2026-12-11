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
      // 发送后直达目标会话。桌面三栏外壳:嵌入面板由 _activeKey 驱动,
      // 不再 push 全屏页(旧版覆盖三栏外壳,关闭后嵌入面板并非目标会话);
      // 移动端 push 整页。
      final nav = navigatorKey.currentState;
      if (nav != null) {
        nav.popUntil((route) => route.isFirst);
        if (!isDesktopShell) {
          if (isGroup) {
            final group = engine.groupById(target);
            if (group != null && engine.peers.isNotEmpty) {
              nav.push(MaterialPageRoute(
                builder: (_) => ChatPage(
                    peer: engine.peers.first, engine: engine, group: group),
              ));
            }
          } else {
            final peer = engine.peerById(target);
            if (peer != null) {
              nav.push(MaterialPageRoute(
                builder: (_) => ChatPage(peer: peer, engine: engine),
              ));
            }
          }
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
