import 'package:material_ui/material_ui.dart';
import 'package:littlelaw_core/littlelaw_core.dart';

import 'chat_page.dart';
import 'i18n.dart';
import 'theme/glass_tokens.dart';
import 'toast.dart';
import 'widgets/glass.dart';

/// 新建群聊:群名 + 从已配对设备多选成员。
class GroupCreatePage extends StatefulWidget {
  const GroupCreatePage({super.key, required this.engine});
  final LittleLawEngine engine;

  @override
  State<GroupCreatePage> createState() => _GroupCreatePageState();
}

class _GroupCreatePageState extends State<GroupCreatePage> {
  final _nameCtrl = TextEditingController();
  final _selected = <String>{};

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      showToast(L10n.t('group.nameRequired'), type: ToastType.error);
      return;
    }
    if (_selected.isEmpty) {
      showToast(L10n.t('group.memberRequired'), type: ToastType.error);
      return;
    }
    final group = widget.engine.createGroup(name, _selected.toList());
    if (!mounted) return;
    Navigator.of(context).pop();
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ChatPage(
        peer: widget.engine.peers.first,
        engine: widget.engine,
        group: group,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final peers = widget.engine.peers;
    final p = GlassPalette.of(context);
    return GlassScaffold(
      title: L10n.t('group.create'),
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          const SectionHeader('群名称'),
          GlassGroup(
            children: [
              Padding(
                padding: const EdgeInsets.all(GlassSpace.sm),
                child: GlassTextField(
                  controller: _nameCtrl,
                  autofocus: true,
                  hint: '输入群名称',
                ),
              ),
            ],
          ),
          SectionHeader('选择成员(${_selected.length}/${peers.length})'),
          GlassGroup(
            dividerIndent: 62,
            children: [
              for (final peer in peers)
                GlassRow(
                  leading: CircleAvatar(
                    radius: 18,
                    backgroundColor: p.accentTint,
                    child: Icon(
                      peer.platform == 'android' || peer.platform == 'ios'
                          ? Icons.smartphone
                          : Icons.computer_outlined,
                      size: 18,
                      color: p.accent,
                    ),
                  ),
                  title: peer.deviceName,
                  subtitle: peer.deviceModel.isNotEmpty
                      ? peer.deviceModel
                      : peer.platform,
                  trailing: Icon(
                    _selected.contains(peer.deviceId)
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: _selected.contains(peer.deviceId)
                        ? p.accent
                        : p.textMuted,
                    size: 22,
                  ),
                  onTap: () => setState(() {
                    if (!_selected.remove(peer.deviceId)) {
                      _selected.add(peer.deviceId);
                    }
                  }),
                ),
              if (peers.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(GlassSpace.lg),
                  child: Text(L10n.t('group.noCandidates'),
                      style: GlassText.caption(p)),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
                GlassSpace.gutter, GlassSpace.xl, GlassSpace.gutter, 0),
            child: GlassButton(
              label: L10n.t('group.createBtn'),
              icon: Icons.group_add_outlined,
              expand: true,
              onPressed: _create,
            ),
          ),
          const SizedBox(height: GlassSpace.xxl),
        ],
      ),
    );
  }
}
