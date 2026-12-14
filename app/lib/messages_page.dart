import 'dart:async';

import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';

import 'avatar.dart';
import 'chat_page.dart';
import 'globals.dart';
import 'i18n.dart';
import 'search_page.dart';
import 'theme/glass_tokens.dart';
import 'widgets/glass.dart';

/// 首页消息列表：只展示真实会话，点击后进入现有 ChatPage。
class MessagesPage extends StatefulWidget {
  const MessagesPage({super.key, required this.engine, this.onOpenContacts});

  final LittleLawEngine engine;
  final VoidCallback? onOpenContacts;

  @override
  State<MessagesPage> createState() => _MessagesPageState();
}

class _MessagesPageState extends State<MessagesPage> {
  StreamSubscription<EngineEvent>? _subscription;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    _subscription = widget.engine.events.listen((event) {
      if (event is MessageAdded ||
          event is MessagesDeleted ||
          event is PeerRemoved ||
          event is GroupSynced ||
          event is ReceiptsUpdated ||
          event is ReactionsChanged ||
          event is PeerStatusChanged ||
          event is ProfileUpdated) {
        if (event is ProfileUpdated) Avatars.invalidate();
        _refreshTimer?.cancel();
        _refreshTimer = Timer(const Duration(milliseconds: 100), () {
          if (mounted) setState(() {});
        });
      }
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    unawaited(_subscription?.cancel() ?? Future<void>.value());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine;
    final summaries = engine.conversationSummaries().toList()
      ..sort((a, b) => b.atMs.compareTo(a.atMs));
    return PageScaffold(
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: SizedBox(height: GlassShellScope.of(context).topInset),
          ),
          SliverToBoxAdapter(
            child: GlassPageTitle(
              title: L10n.t('nav.home'),
              subtitle: L10n.t('messages.subtitle'),
              actions: [
                GlassIconButton(
                  icon: Icons.search_rounded,
                  tooltip: L10n.t('common.search'),
                  glass: true,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SearchPage(engine: engine),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (summaries.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.chat_bubble_outline_rounded,
                title: L10n.t('messages.emptyTitle'),
                message: L10n.t('messages.emptyBody'),
                action: widget.onOpenContacts == null
                    ? null
                    : GlassButton(
                        label: L10n.t('messages.openContacts'),
                        icon: Icons.people_outline_rounded,
                        kind: GlassButtonKind.secondary,
                        onPressed: widget.onOpenContacts,
                      ),
              ),
            )
          else
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) => _ConversationTile(
                  summary: summaries[index],
                  engine: engine,
                ),
                childCount: summaries.length,
              ),
            ),
          const SliverToBoxAdapter(child: GlassBottomSpacer()),
        ],
      ),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({required this.summary, required this.engine});

  final ConvSummary summary;
  final LittleLawEngine engine;

  @override
  Widget build(BuildContext context) {
    final engine = this.engine;
    final p = GlassPalette.of(context);
    final group = engine.groupById(
      summary.convId.startsWith('g:') ? summary.convId.substring(2) : '',
    );
    Peer? peer;
    if (group == null) {
      for (final candidate in engine.peers) {
        if (Store.convIdFor(engine.identity.deviceId, candidate.deviceId) ==
            summary.convId) {
          peer = candidate;
          break;
        }
      }
    }
    if (group == null && peer == null) return const SizedBox.shrink();
    final isGroup = group != null;
    final title = isGroup ? group.name : peer!.deviceName;
    final avatar = isGroup
        ? Avatars.imageOf(engine, groupId: group.id)
        : Avatars.imageOf(engine, peerId: peer!.deviceId);
    final online = !isGroup && engine.isOnline(peer!.deviceId);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: GlassSpace.gutter,
        vertical: 2,
      ),
      child: GlassContainer(
        radius: 18,
        shadow: false,
        padding: EdgeInsets.zero,
        child: GlassRow(
          minHeight: 68,
          leading: Stack(
            clipBehavior: Clip.none,
            children: [
              CircleAvatar(
                radius: 23,
                backgroundColor: p.accentTint,
                backgroundImage: avatar,
                child: avatar == null
                    ? Icon(
                        isGroup ? Icons.groups_outlined : Icons.person_outline,
                        color: p.accent,
                        size: 22,
                      )
                    : null,
              ),
              if (online)
                Positioned(
                  right: -1,
                  bottom: -1,
                  child: StatusDot(color: p.good, size: 11),
                ),
            ],
          ),
          title: title,
          subtitle: _preview(summary),
          trailing: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(_timeText(summary.atMs), style: GlassText.caption2(p)),
              if (summary.unread > 0) ...[
                const SizedBox(height: 4),
                GlassBadge(count: summary.unread),
              ],
            ],
          ),
          onTap: () {
            if (isGroup) {
              // peers 为空也打开群聊(peerForGroupChat 占位),不静默无反应。
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ChatPage(
                    peer: peerForGroupChat(engine, group),
                    engine: engine,
                    group: group,
                  ),
                ),
              );
            } else {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ChatPage(peer: peer!, engine: engine),
                ),
              );
            }
          },
        ),
      ),
    );
  }

  static String _preview(ConvSummary summary) {
    return switch (summary.kind) {
      Message.kindImage => '[${L10n.t('chat.image')}]',
      Message.kindVideo => '[${L10n.t('chat.video')}]',
      Message.kindVoice => '[${L10n.t('chat.voiceMsg')}]',
      Message.kindFile =>
        '[${L10n.t('chat.file')}] ${summary.fileName ?? summary.text}',
      Message.kindSystem => '[已解除配对]',
      _ => summary.text,
    };
  }

  static String _timeText(int ms) {
    if (ms <= 0) return '';
    final time = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    final sameDay =
        time.year == now.year && time.month == now.month && time.day == now.day;
    return sameDay
        ? '${two(time.hour)}:${two(time.minute)}'
        : '${time.month}/${time.day}';
  }
}
