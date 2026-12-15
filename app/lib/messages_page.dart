import 'dart:async';

import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';

import 'avatar.dart';
import 'chat_page.dart';
import 'globals.dart';
import 'group_create_page.dart';
import 'feature_pages.dart';
import 'feature_store.dart';
import 'i18n.dart';
import 'pins.dart';
import 'profile_setup.dart';
import 'quick_pair_page.dart';
import 'search_page.dart';
import 'theme/glass_tokens.dart';
import 'widgets/glass.dart';
import 'widgets/app_icon.dart';
import 'widgets/home_header.dart';

/// 聊天列表(Telegram iOS 式):顶栏头像/标题/搜索/新建 +
/// 文件夹标签过滤 + 全幅会话行。个人资料在设置页与顶栏头像入口。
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
  int _folder = 0; // 0全部 1私聊 2群聊 3未读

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
    final p = GlassPalette.of(context);
    final summaries = engine.conversationSummaries().toList()
      ..sort((a, b) {
        final ap = Pins.isPinned(_pinKeyOf(a)) ? 0 : 1;
        final bp = Pins.isPinned(_pinKeyOf(b)) ? 0 : 1;
        if (ap != bp) return ap.compareTo(bp);
        return b.atMs.compareTo(a.atMs);
      });
    bool isGroup(ConvSummary s) => s.convId.startsWith('g:');
    final counts = <int>[
      summaries.fold<int>(0, (a, s) => a + s.unread),
      summaries.where((s) => !isGroup(s)).fold<int>(0, (a, s) => a + s.unread),
      summaries.where(isGroup).fold<int>(0, (a, s) => a + s.unread),
      summaries.where((s) => s.unread > 0).length,
    ];
    final customFolders = FeatureStore.folders.value;
    final visible = summaries
        .where((s) {
          if (_folder >= 4) {
            final idx = _folder - 4;
            if (idx >= customFolders.length) return true;
            return customFolders[idx].convKeys.contains(_pinKeyOf(s));
          }
          return switch (_folder) {
            1 => !isGroup(s),
            2 => isGroup(s),
            3 => s.unread > 0,
            _ => true,
          };
        })
        .toList();

    return PageScaffold(
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: SizedBox(height: GlassShellScope.of(context).topInset),
          ),
          // 个人渐变卡:随滚动收缩(头像昵称签名+徽章 → 紧凑行)。
          SliverPersistentHeader(
            pinned: true,
            delegate: _HomeCardDelegate(
              engine: engine,
              onTap: widget.onOpenProfile,
              onScan: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => QuickPairPage(engine: engine),
                ),
              ),
              onSearch: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => SearchPage(engine: engine),
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(child: HomeQuickGrid(actions: _quickActions(p))),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: Text(
                '最近会话',
                style: GlassText.label(
                  p,
                ).copyWith(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          SliverPersistentHeader(
            pinned: true,
            delegate: _FolderBarDelegate(child: _folderBar(p, counts)),
          ),
          if (visible.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 36),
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
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.only(bottom: 110),
              sliver: SliverList.builder(
                itemCount: visible.length,
                itemBuilder: (context, i) => _ConversationTile(
                  summary: visible[i],
                  engine: engine,
                  pinKey: _pinKeyOf(visible[i]),
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<HomeQuickAction> _quickActions(GlassPalette p) {
    final engine = widget.engine;
    void push(Widget page) => Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => page));
    return [
      HomeQuickAction(
        icon: Icons.group_add_outlined,
        label: '新建群聊',
        color: const Color(0xFF9B5DE5),
        onTap: () => push(GroupCreatePage(engine: engine)),
      ),
      HomeQuickAction(
        icon: Icons.folder_outlined,
        label: '文件中心',
        color: const Color(0xFFF5A623),
        onTap: () => push(FileCenterPage(engine: engine)),
      ),
      HomeQuickAction(
        icon: Icons.bookmark_border,
        label: '收藏',
        color: const Color(0xFFFF9500),
        onTap: () => push(FavoritesPage(engine: engine)),
      ),
      HomeQuickAction(
        icon: Icons.content_paste_rounded,
        label: '剪贴板',
        color: const Color(0xFF5AC8FA),
        onTap: () => push(const ClipboardHistoryPage()),
      ),
      HomeQuickAction(
        icon: Icons.devices_other,
        label: '设备中心',
        color: const Color(0xFF0EBB9C),
        onTap: () => push(DeviceCenterPage(engine: engine)),
      ),
    ];
  }

  /// 文件夹标签条(全部/私聊/群聊/未读 + 自定义文件夹),真过滤。
  Widget _folderBar(GlassPalette p, List<int> counts) {
    final labels = [
      '全部',
      '私聊',
      '群聊',
      '未读',
      for (final f in FeatureStore.folders.value) f.name,
    ];
    final icons = [
      Icons.inbox_outlined,
      Icons.person_outline_rounded,
      Icons.groups_outlined,
      Icons.mark_chat_unread_outlined,
      for (final _ in FeatureStore.folders.value) Icons.folder_outlined,
    ];
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: p.isDark ? p.cardTop : Colors.white.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.cardBorder, width: 0.8),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: GestureDetector(
                  onTap: () => setState(() => _folder = i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.symmetric(
                      vertical: 7,
                      horizontal: 12,
                    ),
                    decoration: BoxDecoration(
                      color: _folder == i
                          ? (p.isDark
                                ? Colors.white.withValues(alpha: 0.14)
                                : Colors.black.withValues(alpha: 0.07))
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppGlyph(
                          icons[i],
                          size: 15,
                          color: _folder == i ? p.accent : p.textMuted,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          labels[i],
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: _folder == i
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: p.textPrimary,
                          ),
                        ),
                        if (i < counts.length && counts[i] > 0) ...[
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: _folder == i
                                  ? p.accent
                                  : p.textMuted.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${counts[i]}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
          ],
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
    // Telegram 行:圆形头像 + 粗体名/两行预览 + 右侧时间/未读蓝胶囊,
    // 全幅白底 + 发丝分隔线(缩进对齐文字)。
    final hues = [
      0xFF2AABEE,
      0xFF0ACF83,
      0xFFFF9500,
      0xFFAF52DE,
      0xFFFF2D55,
      0xFF5AC8FA,
    ];
    final hue = Color(hues[title.hashCode.abs() % hues.length]);
    return InkWell(
      onTap: () {
        if (isGroup) {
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
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: hue,
                  backgroundImage: avatar,
                  child: avatar == null
                      ? Text(
                          title.characters.firstOrNull ?? '?',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        )
                      : null,
                ),
                if (online)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: StatusDot(color: p.good, size: 13),
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Container(
                padding: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: p.separator, width: 0.5),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: p.textPrimary,
                                  ),
                                ),
                              ),
                              if (pinned) ...[
                                const SizedBox(width: 4),
                                AppGlyph(
                                  Icons.push_pin_rounded,
                                  size: 13,
                                  color: p.textMuted,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _preview(summary),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.3,
                              color: p.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          _timeText(summary.atMs),
                          style: TextStyle(
                            fontSize: 12,
                            color: summary.unread > 0 ? p.accent : p.textMuted,
                          ),
                        ),
                        if (summary.unread > 0) ...[
                          const SizedBox(height: 5),
                          GlassBadge(count: summary.unread, color: p.accent),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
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


/// 个人卡收缩头:展开 168 → 收缩 92,徽章/签名随收缩淡出。
class _HomeCardDelegate extends SliverPersistentHeaderDelegate {
  const _HomeCardDelegate({
    required this.engine,
    this.onTap,
    this.onScan,
    this.onSearch,
  });

  final LittleLawEngine engine;
  final VoidCallback? onTap;
  final VoidCallback? onScan;
  final VoidCallback? onSearch;

  @override
  double get maxExtent => 176;

  @override
  double get minExtent => 96;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final shrink = (shrinkOffset / (maxExtent - minExtent)).clamp(0.0, 1.0);
    final extent = (maxExtent - shrinkOffset).clamp(minExtent, maxExtent);
    return SizedBox(
      height: extent,
      child: Align(
        alignment: Alignment.topCenter,
        child: HomeProfileCard(
      engine: engine,
      shrink: shrink,
          onTap: onTap,
          onScan: onScan,
          onSearch: onSearch,
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_HomeCardDelegate old) => engine != old.engine;
}

class _FolderBarDelegate extends SliverPersistentHeaderDelegate {
  const _FolderBarDelegate({required this.child});

  final Widget child;

  @override
  double get maxExtent => 52;

  @override
  double get minExtent => 52;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => SizedBox(height: maxExtent, child: Align(child: child));

  @override
  bool shouldRebuild(_FolderBarDelegate old) => child != old.child;
}
