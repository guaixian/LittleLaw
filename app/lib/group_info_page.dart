import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:littlelaw_core/littlelaw_core.dart';

import 'avatar.dart';
import 'feature_pages.dart';
import 'feature_store.dart';
import 'i18n.dart';
import 'theme/glass_tokens.dart';
import 'toast.dart';
import 'widgets/glass.dart';
import 'widgets/app_icon.dart';

/// 群资料页:成员列表、拉人、踢人、改群名、退群、解散。
class GroupInfoPage extends StatefulWidget {
  const GroupInfoPage({super.key, required this.engine, required this.groupId});
  final LittleLawEngine engine;
  final String groupId;

  @override
  State<GroupInfoPage> createState() => _GroupInfoPageState();
}

class _GroupInfoPageState extends State<GroupInfoPage> {
  StreamSubscription? _eventSub;

  @override
  void initState() {
    super.initState();
    // 订阅存字段,dispose 时取消(旧版直接丢弃返回值,每开一次
    // 群资料页就永久泄漏一个订阅 + 整个 State 闭包链)。
    _eventSub = widget.engine.events.listen((e) {
      if (!mounted) return;
      if ((e is GroupSynced || e is PeerStatusChanged || e is ProfileUpdated) &&
          (e is! GroupSynced || e.groupId == widget.groupId)) {
        if (e is ProfileUpdated) Avatars.invalidate();
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    super.dispose();
  }

  LittleLawEngine get engine => widget.engine;

  Future<void> _rename() async {
    final group = engine.groupById(widget.groupId);
    if (group == null) return;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameGroupDialog(initialName: group.name),
    );
    if (!mounted) return;
    if (name != null && name.isNotEmpty) {
      engine.renameGroup(widget.groupId, name);
      setState(() {});
    }
  }

  Future<void> _addMembers() async {
    final group = engine.groupById(widget.groupId);
    if (group == null) return;
    final selected = <String>{};
    final candidates =
        engine.peers.where((p) => !group.memberIds.contains(p.deviceId)).toList();
    if (candidates.isEmpty) {
      showToast('没有可添加的已配对设备', type: ToastType.info);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setInner) => AlertDialog(
          title: Text(L10n.t('group.addMembers')),
          content: ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.55),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final p in candidates)
                  CheckboxListTile(
                    dense: true,
                    value: selected.contains(p.deviceId),
                    onChanged: (v) => setInner(() =>
                        v == true ? selected.add(p.deviceId) : selected.remove(p.deviceId)),
                    title: Text(p.deviceName,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                        p.deviceModel.isNotEmpty ? p.deviceModel : p.platform,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('添加')),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (ok == true && selected.isNotEmpty) {
      engine.addGroupMembers(widget.groupId, selected.toList());
      showToast('已添加 ${selected.length} 名成员', type: ToastType.success);
    }
  }

  Future<void> _confirm(String title, String body, VoidCallback onOk) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确定')),
        ],
      ),
    );
    // onOk 里有 Navigator.pop(context) 等依赖本页的操作,
    // 页面已销毁时不再执行。
    if (ok == true && mounted) onOk();
  }

  @override
  Widget build(BuildContext context) {
    final group = engine.groupById(widget.groupId);
    if (group == null) {
      // 群已解散/被移出。
      return GlassScaffold(
        title: L10n.t('group.info'),
        body: const EmptyState(
          icon: Icons.groups_outlined,
          title: '该群已不存在',
        ),
      );
    }
    final p = GlassPalette.of(context);
    final avatar = Avatars.imageOf(engine, groupId: widget.groupId);
    return GlassScaffold(
      title: L10n.t('group.info'),
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          // 群身份卡
          GlassContainer(
            margin: const EdgeInsets.fromLTRB(
                GlassSpace.gutter, GlassSpace.sm, GlassSpace.gutter, GlassSpace.xs),
            padding: const EdgeInsets.all(GlassSpace.lg),
            child: Row(
              children: [
                // 群头像:点击更换(扇出给全体成员)。原图本地保留,
                // 扇出走设置时生成的同步档(≤96KB)。
                GestureDetector(
                  onTap: () async {
                    final original = await Avatars.pickAndCropped(context);
                    if (original == null || !mounted) return;
                    final syncBytes = await Avatars.encodeCapped(original);
                    Avatars.invalidate();
                    await engine.setGroupAvatar(widget.groupId, original,
                        syncBytes: syncBytes);
                    if (mounted) setState(() {});
                  },
                  child: Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: p.accentTint,
                      image: avatar != null
                          ? DecorationImage(image: avatar, fit: BoxFit.cover)
                          : null,
                    ),
                    child: avatar == null
                        ? AppGlyph(Icons.groups_outlined, size: 26, color: p.accent)
                        : null,
                  ),
                ),
                const SizedBox(width: GlassSpace.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(group.name, style: GlassText.title3(p)),
                      const SizedBox(height: 2),
                      Text('${group.memberIds.length} 名成员',
                          style: GlassText.caption(p)),
                    ],
                  ),
                ),
                GlassIconButton(
                  tooltip: L10n.t('group.rename'),
                  icon: Icons.edit_outlined,
                  glass: true,
                  onPressed: _rename,
                ),
              ],
            ),
          ),
          const SectionHeader('群功能'),
          GlassGroup(
            children: [
              GlassRow(
                icon: Icons.campaign_outlined,
                iconColor: const Color(0xFFF5A623),
                title: '群公告',
                subtitle:
                    FeatureStore.groupAnnouncements.value[widget.groupId] ??
                    '未设置,点按编辑(本地生效)',
                chevron: true,
                onTap: _editAnnouncement,
              ),
              GlassRow(
                icon: Icons.folder_outlined,
                iconColor: const Color(0xFF2AABEE),
                title: '群文件',
                subtitle: '本群图片/视频/文件汇总',
                chevron: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => FileCenterPage(engine: engine),
                  ),
                ),
              ),
            ],
          ),
          SectionHeader(L10n.t('group.members'), trailing: GlassChip(
            label: '添加',
            icon: Icons.person_add_alt_1_outlined,
            onTap: _addMembers,
          )),
          GlassGroup(
            dividerIndent: 62,
            children: [
              for (final id in group.memberIds) _memberTile(group, id, p),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
                GlassSpace.gutter, GlassSpace.xl, GlassSpace.gutter, 0),
            child: Column(
              children: [
                GlassButton(
                  label: L10n.t('group.leave'),
                  icon: Icons.logout_rounded,
                  kind: GlassButtonKind.secondary,
                  expand: true,
                  onPressed: () => _confirm('退出群聊', '退出后本机保留聊天记录,'
                          '重新入群前无法收发该群消息。', () {
                    engine.leaveGroup(widget.groupId);
                    Navigator.of(context).pop();
                  }),
                ),
                const SizedBox(height: GlassSpace.sm),
                GlassButton(
                  label: L10n.t('group.dissolve'),
                  icon: Icons.delete_outline_rounded,
                  kind: GlassButtonKind.danger,
                  expand: true,
                  onPressed: () => _confirm('解散群聊',
                      '解散后全体成员的该群与群消息将被删除,且不可恢复。', () {
                    engine.dissolveGroup(widget.groupId);
                    Navigator.of(context).pop();
                  }),
                ),
              ],
            ),
          ),
          const SizedBox(height: GlassSpace.xxl),
        ],
      ),
    );
  }

  Future<void> _editAnnouncement() async {
    final ctl = TextEditingController(
      text: FeatureStore.groupAnnouncements.value[widget.groupId] ?? '',
    );
    await showGlassDialog<void>(
      context: context,
      builder: (dialogContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '群公告',
            style: GlassText.headline(GlassPalette.of(context)),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: ctl,
            maxLines: 3,
            decoration: const InputDecoration(hintText: '输入群公告'),
          ),
          const SizedBox(height: 12),
          GlassButton(
            label: '保存',
            onPressed: () async {
              await FeatureStore.setAnnouncement(widget.groupId, ctl.text);
              if (dialogContext.mounted) Navigator.of(dialogContext).pop();
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
    );
  }

  Widget _memberTile(Group group, String memberId, GlassPalette p) {
    final isMe = memberId == engine.identity.deviceId;
    final peer = isMe ? null : engine.peerById(memberId);
    final name = isMe
        ? '${engine.identity.deviceName}(我)'
        : (peer?.deviceName ?? '未知设备');
    final subtitle = isMe
        ? engine.identity.deviceModel
        : (peer?.deviceModel.isNotEmpty == true
            ? peer!.deviceModel
            : (peer?.platform ?? ''));
    final online = isMe || engine.isOnline(memberId);
    final img = isMe
        ? Avatars.imageOf(engine)
        : Avatars.imageOf(engine, peerId: memberId);
    return GlassRow(
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: p.accentTint,
            backgroundImage: img,
            child: img == null
                ? AppGlyph(
                    isMe
                        ? Icons.person
                        : (peer?.platform == 'android' ||
                                peer?.platform == 'ios'
                            ? Icons.smartphone
                            : Icons.computer_outlined),
                    size: 19,
                    color: p.accent,
                  )
                : null,
          ),
          if (online)
            Positioned(
              right: -1,
              bottom: -1,
              child: StatusDot(color: p.good, size: 10),
            ),
        ],
      ),
      title: name,
      subtitle: subtitle,
      trailing: isMe
          ? null
          : GlassIconButton(
              tooltip: L10n.t('group.removeMember'),
              icon: Icons.person_remove_outlined,
              size: 38,
              iconSize: 19,
              color: p.critical,
              onPressed: () => _confirm('移出成员',
                  '将 $name 移出群聊?对方本地的群与消息会被删除。', () {
                engine.removeGroupMembers(widget.groupId, [memberId]);
              }),
            ),
      minHeight: 60,
    );
  }
}

/// 改群名对话框。控制器由自身 State 持有并在 dispose 释放:
/// showDialog 的 Future 在 pop 时即完成、退场动画尚未结束,
/// 在 await 后立刻 dispose 控制器会撞上仍挂载的 TextField
/// (debug 下 removeListener 断言)。
class _RenameGroupDialog extends StatefulWidget {
  const _RenameGroupDialog({required this.initialName});
  final String initialName;

  @override
  State<_RenameGroupDialog> createState() => _RenameGroupDialogState();
}

class _RenameGroupDialogState extends State<_RenameGroupDialog> {
  late final _ctrl = TextEditingController(text: widget.initialName);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _ctrl.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(L10n.t('group.rename')),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        maxLength: 24,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消')),
        FilledButton(onPressed: _submit, child: const Text('确定')),
      ],
    );
  }
}
