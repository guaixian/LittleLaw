import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:littlelaw_core/littlelaw_core.dart';

import 'chat_page.dart';
import 'globals.dart';
import 'i18n.dart';
import 'theme/glass_tokens.dart';
import 'toast.dart';
import 'widgets/glass.dart';

/// 全库消息搜索:文本 + 文件名,跨全部会话,点击跳转会话。
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.engine});
  final LittleLawEngine engine;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _controller = TextEditingController();
  List<Message> _results = const [];

  /// 击键防抖(300ms):旧版每击键同步全库 LIKE 查询,大库上 UI 线程卡顿。
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _run);
  }

  void _run() {
    if (!mounted) return;
    setState(() {
      _results = widget.engine.searchMessages(_controller.text);
    });
  }

  /// 会话显示名:群名或对方设备名。
  (String, IconData, bool) _convInfo(Message m) {
    final engine = widget.engine;
    if (m.convId.startsWith('g:')) {
      final g = engine.groupById(m.convId.substring(2));
      return (g?.name ?? '已删除的群', Icons.groups_outlined, true);
    }
    // 1:1 convId = 'idA:idB'(排序拼接),取不是我的那段。
    final parts = m.convId.split(':');
    final other = parts.first == engine.identity.deviceId && parts.length > 1
        ? parts.last
        : parts.first;
    final peer = engine.peerById(other);
    final isMobile = peer?.platform == 'android' || peer?.platform == 'ios';
    return (
      peer?.deviceName ?? '未知设备',
      isMobile ? Icons.smartphone : Icons.computer_outlined,
      false,
    );
  }

  void _open(Message m) {
    final engine = widget.engine;
    if (m.convId.startsWith('g:')) {
      final group = engine.groupById(m.convId.substring(2));
      if (group == null) {
        showToast('该群已解散,无法打开', type: ToastType.info);
        return;
      }
      // 桌面三栏:先关搜索页,再让外壳在右栏嵌入打开并定位高亮
      // 命中的那条消息,不 push 整页盖住三栏。
      if (isDesktopShell) {
        Navigator.of(context).pop();
        requestDesktopChat(group.id, isGroup: true, highlightMsgId: m.msgId);
        return;
      }
      // peers 为空也打开(peerForGroupChat 占位);highlightMsgId 让
      // ChatPage 定位并高亮命中的那条消息。
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatPage(
            peer: peerForGroupChat(engine, group),
            engine: engine,
            group: group,
            highlightMsgId: m.msgId,
          ),
        ),
      );
      return;
    }
    final parts = m.convId.split(':');
    final other = parts.first == engine.identity.deviceId && parts.length > 1
        ? parts.last
        : parts.first;
    final peer = engine.peerById(other);
    if (peer == null) {
      showToast('对方已解除配对,无法打开', type: ToastType.info);
      return;
    }
    if (isDesktopShell) {
      Navigator.of(context).pop();
      requestDesktopChat(
        peer.deviceId,
        isGroup: false,
        highlightMsgId: m.msgId,
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            ChatPage(peer: peer, engine: engine, highlightMsgId: m.msgId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return GlassScaffold(
      title: L10n.t('search.title'),
      // 桌面宽窗下限宽居中,不让搜索框/结果列表拉满整窗。
      body: PageScaffold(
        maxWidth: 640,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                GlassSpace.gutter,
                GlassSpace.sm,
                GlassSpace.gutter,
                GlassSpace.sm,
              ),
              child: GlassTextField(
                controller: _controller,
                autofocus: true,
                hint: L10n.t('search.hint'),
                prefixIcon: Icons.search_rounded,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) {
                  _debounce?.cancel();
                  _run();
                },
                onChanged: (_) => _onChanged(),
              ),
            ),
            Expanded(
              child: _results.isEmpty
                  ? EmptyState(
                      compact: true,
                      icon: Icons.search_rounded,
                      title: _controller.text.isEmpty
                          ? L10n.t('search.empty')
                          : L10n.t('search.noMatch'),
                    )
                  : ListView.builder(
                      padding: EdgeInsets.zero,
                      itemCount: _results.length,
                      itemBuilder: (ctx, i) {
                        final m = _results[i];
                        final (name, icon, _) = _convInfo(m);
                        final isMine =
                            m.senderId == widget.engine.identity.deviceId;
                        final snippet = switch (m.kind) {
                          Message.kindImage => '[图片] ${m.text}',
                          Message.kindVideo => '[视频] ${m.text}',
                          Message.kindFile => '[文件] ${m.fileName ?? ''}',
                          Message.kindVoice => '[语音] ${m.durationMs / 1000}s',
                          _ => m.text,
                        };
                        return GlassRow(
                          leading: CircleAvatar(
                            radius: 18,
                            backgroundColor: p.accentTint,
                            child: Icon(icon, size: 18, color: p.accent),
                          ),
                          title: snippet,
                          subtitle: isMine ? '我 → $name' : '$name → 我',
                          trailing: Text(
                            _timeText(m.createdAtMs),
                            style: GlassText.caption2(p),
                          ),
                          onTap: () => _open(m),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  static String _timeText(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final sameDay =
        t.year == now.year && t.month == now.month && t.day == now.day;
    return sameDay ? '${two(t.hour)}:${two(t.minute)}' : '${t.month}/${t.day}';
  }
}
