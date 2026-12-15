import 'package:material_ui/material_ui.dart';
import 'package:littlelaw_core/littlelaw_core.dart';

import 'chat_page.dart';
import 'globals.dart';
import 'i18n.dart';
import 'theme/glass_tokens.dart';
import 'toast.dart';
import 'widgets/glass.dart';
import 'widgets/app_icon.dart';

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
    final nav = Navigator.of(context);
    nav.pop();
    // 桌面三栏:让外壳在右栏嵌入打开新群,不 push 整页盖住三栏;
    // 移动端保持整页 push(peer 用 peerForGroupChat 统一口径,
    // 不再 peers.first 硬取——成员可能不在已配对列表首位)。
    if (isDesktopShell) {
      requestDesktopChat(group.id, isGroup: true);
      return;
    }
    nav.push(
      MaterialPageRoute(
        builder: (_) => ChatPage(
          peer: peerForGroupChat(widget.engine, group),
          engine: widget.engine,
          group: group,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final peers = widget.engine.peers;
    final p = GlassPalette.of(context);
    return GlassScaffold(
      title: L10n.t('group.create'),
      // 桌面宽窗下限宽居中;创建按钮吸底,成员再多也不用滚到底才点得到。
      body: PageScaffold(
        maxWidth: 640,
        child: Column(
          children: [
            Expanded(
              child: ListView(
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
                            child: AppGlyph(
                              peer.platform == 'android' ||
                                      peer.platform == 'ios'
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
                          trailing: AppGlyph(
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
                          child: Text(
                            L10n.t('group.noCandidates'),
                            style: GlassText.caption(p),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: GlassSpace.xxl),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  GlassSpace.gutter,
                  GlassSpace.sm,
                  GlassSpace.gutter,
                  GlassSpace.lg,
                ),
                child: GlassButton(
                  label: L10n.t('group.createBtn'),
                  icon: Icons.group_add_outlined,
                  expand: true,
                  onPressed: _create,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
