import 'dart:async';

import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';

import 'avatar.dart';
import 'chat_page.dart';
import 'globals.dart';
import 'group_create_page.dart';
import 'i18n.dart';
import 'pins.dart';
import 'profile_setup.dart';
import 'quick_pair_page.dart';
import 'search_page.dart';
import 'theme/glass_tokens.dart';
import 'widgets/glass.dart';

/// 首页:个人卡(头像/昵称/签名/加密与在线徽章)+ 在线设备条 +
/// 快捷入口 + 置顶/最近会话卡片列表。内容丰富但每块都有真实数据。
class MessagesPage extends StatefulWidget {
  const MessagesPage({
    super.key,
    required this.engine,
    this.onOpenContacts,
    this.onOpenDiscovery,
    this.onOpenProfile,
  });

  final LittleLawEngine engine;
  final VoidCallback? onOpenContacts;
  final VoidCallback? onOpenDiscovery;
  final VoidCallback? onOpenProfile;

  @override
  State<MessagesPage> createState() => _MessagesPageState();
}

class _MessagesPageState extends State<MessagesPage> {
  StreamSubscription<EngineEvent>? _subscription;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    unawaited(Pins.load());
    Pins.pinned.addListener(_onPins);
    ProfilePrefs.signature.addListener(_onPins);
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

  void _onPins() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    Pins.pinned.removeListener(_onPins);
    ProfilePrefs.signature.removeListener(_onPins);
    _refreshTimer?.cancel();
    unawaited(_subscription?.cancel() ?? Future<void>.value());
    super.dispose();
  }

  String _pinKeyOf(ConvSummary s) {
    if (s.convId.startsWith('g:')) return s.convId.substring(2);
    for (final peer in widget.engine.peers) {
      if (Store.convIdFor(widget.engine.identity.deviceId, peer.deviceId) ==
          s.convId) {
        return peer.deviceId;
      }
    }
    return s.convId;
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine;
    final summaries = engine.conversationSummaries().toList()
      ..sort((a, b) => b.atMs.compareTo(a.atMs));
    final pinned = summaries.where((s) => Pins.isPinned(_pinKeyOf(s))).toList();
    final rest = summaries.where((s) => !Pins.isPinned(_pinKeyOf(s))).toList();
    final totalUnread = summaries.fold<int>(0, (a, s) => a + s.unread);
    final unreadConvs = summaries.where((s) => s.unread > 0).length;

    return PageScaffold(
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: SizedBox(height: GlassShellScope.of(context).topInset),
          ),
          SliverToBoxAdapter(child: _ProfileHeader(engine: engine, onTap: widget.onOpenProfile)),
          SliverToBoxAdapter(child: _OnlineStrip(engine: engine)),
          SliverToBoxAdapter(
            child: _QuickActions(
              engine: engine,
              onOpenDiscovery: widget.onOpenDiscovery,
              onOpenContacts: widget.onOpenContacts,
            ),
          ),
          if (totalUnread > 0)
            SliverToBoxAdapter(
              child: _UnreadBanner(unread: totalUnread, convs: unreadConvs),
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
          else ...[
            if (pinned.isNotEmpty) ...[
              const SliverToBoxAdapter(child: _SectionLabel('置顶')),
              _tileSliver(pinned, engine),
            ],
            const SliverToBoxAdapter(child: _SectionLabel('最近会话')),
            _tileSliver(rest, engine),
          ],
          const SliverToBoxAdapter(child: GlassBottomSpacer()),
        ],
      ),
    );
  }

  SliverList _tileSliver(List<ConvSummary> list, LittleLawEngine engine) {
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, index) => _StaggerIn(
          index: index,
          child: _ConversationTile(
            summary: list[index],
            engine: engine,
            pinKey: _pinKeyOf(list[index]),
          ),
        ),
        childCount: list.length,
      ),
    );
  }
}

/// 个人卡:大头像 + 昵称 + 签名 + 加密/在线徽章,皮肤渐变底。
class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({required this.engine, this.onTap});
  final LittleLawEngine engine;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final avatar = Avatars.imageOf(engine);
    final online = engine.peers.where((e) => engine.isOnline(e.deviceId)).length;
    final sig = ProfilePrefs.signature.value;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: p.heroGradient,
            borderRadius: BorderRadius.circular(30),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.28),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: p.accent.withValues(alpha: 0.42),
                blurRadius: 36,
                offset: const Offset(0, 16),
              ),
              BoxShadow(
                color: const Color(0xFF22D3EE).withValues(alpha: 0.22),
                blurRadius: 28,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.9),
                        width: 2.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFE879F9)
                              .withValues(alpha: 0.45),
                          blurRadius: 18,
                          offset: const Offset(0, 4),
                        ),
                      ],
                      color: Colors.white.withValues(alpha: 0.22),
                      image: avatar != null
                          ? DecorationImage(image: avatar, fit: BoxFit.cover)
                          : null,
                    ),
                    child: avatar == null
                        ? const Icon(Icons.person, color: Colors.white, size: 32)
                        : null,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          engine.identity.deviceName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GlassText.title2(p).copyWith(color: Colors.white),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          sig.isNotEmpty
                              ? sig
                              : '${engine.identity.deviceModel} · 点这里完善资料',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GlassText.caption(p).copyWith(
                            color: Colors.white.withValues(alpha: 0.85),
                          ),
                        ),
                      ],
                    ),
                  ),
                  GlassIconButton(
                    icon: Icons.search_rounded,
                    tooltip: L10n.t('common.search'),
                    color: Colors.white,
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SearchPage(engine: engine),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _badge(Icons.lock_rounded, '端到端加密'),
                  _badge(
                    Icons.circle,
                    online > 0 ? '$online 台设备在线' : '设备离线',
                  ),
                  _badge(Icons.devices_rounded, '已配对 ${engine.peers.length} 台'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _badge(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.20),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.35), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: Colors.white),
          const SizedBox(width: 5),
          Text(
            text,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

/// 在线设备横向头像条(QQ/微信式),点开直达聊天。
class _OnlineStrip extends StatelessWidget {
  const _OnlineStrip({required this.engine});
  final LittleLawEngine engine;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final peers = [...engine.peers]
      ..sort((a, b) {
        final ao = engine.isOnline(a.deviceId) ? 0 : 1;
        final bo = engine.isOnline(b.deviceId) ? 0 : 1;
        return ao.compareTo(bo);
      });
    if (peers.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionLabel('我的设备与好友'),
        SizedBox(
          height: 86,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: peers.length,
            separatorBuilder: (_, _) => const SizedBox(width: 16),
            itemBuilder: (context, i) {
              final peer = peers[i];
              final online = engine.isOnline(peer.deviceId);
              final img = Avatars.imageOf(engine, peerId: peer.deviceId);
              return GestureDetector(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ChatPage(peer: peer, engine: engine),
                  ),
                ),
                child: SizedBox(
                  width: 60,
                  child: Column(
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: online ? p.accentGradient : null,
                              color: online ? null : p.chipFill,
                              image: img != null
                                  ? DecorationImage(image: img, fit: BoxFit.cover)
                                  : null,
                            ),
                            child: img == null
                                ? Icon(
                                    Icons.person_outline,
                                    color: online ? Colors.white : p.textMuted,
                                    size: 26,
                                  )
                                : null,
                          ),
                          Positioned(
                            right: 1,
                            bottom: 1,
                            child: StatusDot(
                              color: online ? p.good : p.textMuted,
                              size: 13,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        peer.deviceName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: GlassText.caption2(p).copyWith(
                          color: online ? p.textPrimary : p.textMuted,
                          fontWeight: online ? FontWeight.w600 : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({
    required this.engine,
    this.onOpenDiscovery,
    this.onOpenContacts,
  });
  final LittleLawEngine engine;
  final VoidCallback? onOpenDiscovery;
  final VoidCallback? onOpenContacts;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final items = <(IconData, String, VoidCallback?, Color)>[
      (
        Icons.qr_code_scanner_rounded,
        '扫码配对',
        () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => QuickPairPage(engine: engine)),
        ),
        const Color(0xFF38BDF8),
      ),
      (
        Icons.group_add_outlined,
        '新建群聊',
        () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => GroupCreatePage(engine: engine)),
        ),
        const Color(0xFF9B5CFF),
      ),
      (Icons.explore_outlined, '发现设备', onOpenDiscovery,
          const Color(0xFFEC4899)),
      (Icons.people_outline_rounded, '联系人', onOpenContacts,
          const Color(0xFF22C3A6)),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 2),
      child: Row(
        children: [
          for (final (icon, label, onTap, hue) in items) ...[
            Expanded(
              child: GestureDetector(
                onTap: onTap,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  decoration: BoxDecoration(
                    gradient: p.cardGradient,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: p.cardBorder, width: 0.8),
                    boxShadow: [
                      BoxShadow(
                        color: p.cardShadowSoft,
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              hue.withValues(alpha: 0.92),
                              Color.alphaBlend(
                                  const Color(0xFF9B5CFF)
                                      .withValues(alpha: 0.45),
                                  hue),
                            ],
                          ),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.55),
                            width: 0.8,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: hue.withValues(alpha: 0.42),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Icon(icon, color: Colors.white, size: 21),
                      ),
                      const SizedBox(height: 8),
                      Text(label, style: GlassText.caption(p)),
                    ],
                  ),
                ),
              ),
            ),
            if (label != items.last.$2) const SizedBox(width: 12),
          ],
        ],
      ),
    );
  }
}

class _UnreadBanner extends StatelessWidget {
  const _UnreadBanner({required this.unread, required this.convs});
  final int unread;
  final int convs;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: p.accentTint,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.accent.withValues(alpha: 0.25), width: 0.8),
      ),
      child: Row(
        children: [
          Icon(Icons.mark_chat_unread_outlined, size: 20, color: p.accent),
          const SizedBox(width: 10),
          Text(
            '$unread 条未读消息 · $convs 个会话',
            style: GlassText.body(p).copyWith(
              color: p.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 6),
      child: Text(
        text,
        style: GlassText.caption(p).copyWith(
          color: p.textSecondary,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({
    required this.summary,
    required this.engine,
    required this.pinKey,
  });

  final ConvSummary summary;
  final LittleLawEngine engine;
  final String pinKey;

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
    final pinned = Pins.isPinned(pinKey);
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 5, 20, 5),
      decoration: BoxDecoration(
        gradient: p.cardGradient,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: p.cardBorder, width: 0.8),
        boxShadow: [
          BoxShadow(
            color: p.cardShadowSoft,
            blurRadius: 18,
            offset: const Offset(0, 7),
          ),
        ],
      ),
      child: Column(
        children: [
          GlassRow(
          minHeight: 72,
          leading: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 52,
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: p.chipFill,
                  borderRadius: BorderRadius.circular(17),
                  image: avatar != null
                      ? DecorationImage(image: avatar, fit: BoxFit.cover)
                      : null,
                ),
                child: avatar == null
                    ? Icon(
                        isGroup ? Icons.groups_outlined : Icons.person_outline,
                        color: p.textSecondary,
                        size: 23,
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
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (pinned)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Icon(Icons.push_pin_rounded,
                          size: 13, color: p.accent),
                    ),
                  Text(_timeText(summary.atMs), style: GlassText.caption2(p)),
                ],
              ),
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
          onLongPress: () => Pins.toggle(pinKey),
          ),
        ],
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

/// 列表入场:淡入 + 上移,stagger 40ms/行(上限 8 行)。
class _StaggerIn extends StatefulWidget {
  const _StaggerIn({required this.index, required this.child});
  final int index;
  final Widget child;
  @override
  State<_StaggerIn> createState() => _StaggerInState();
}

class _StaggerInState extends State<_StaggerIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 560),
  );
  Timer? _delay;
  @override
  void initState() {
    super.initState();
    _delay = Timer(
      Duration(milliseconds: 40 * widget.index.clamp(0, 8)),
      () {
        if (mounted) _c.forward();
      },
    );
  }

  @override
  void dispose() {
    _delay?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final anim = CurvedAnimation(
      parent: _c,
      curve: const Cubic(0.22, 1.25, 0.36, 1),
    );
    return FadeTransition(
      opacity: CurvedAnimation(parent: _c, curve: Curves.easeOut),
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.10),
          end: Offset.zero,
        ).animate(anim),
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1).animate(anim),
          child: widget.child,
        ),
      ),
    );
  }
}
