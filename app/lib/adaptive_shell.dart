import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:littlelaw_core/littlelaw_core.dart';

import 'avatar.dart';
import 'chat_page.dart';
import 'globals.dart';
import 'group_create_page.dart';
import 'group_info_page.dart';
import 'i18n.dart';
import 'main.dart'
    show ContactsPage, DevicesPage, DevicesView, ProfilePage, startPairFlow;
import 'search_page.dart';
import 'theme/glass_tokens.dart';
import 'widgets/glass.dart';

/// 桌面端三栏外壳(Telegram/微信 PC 式):
/// 玻璃图标栏 | 会话列表(或连接/我的) | 聊天面板。
class AdaptiveHomeShell extends StatefulWidget {
  const AdaptiveHomeShell({super.key, this.visible = true});

  /// 外壳当前是否可见(宽屏)。窄屏时外壳被 Offstage 保活以保留
  /// _activeKey/_tab/列表滚动,但嵌入 ChatPage 必须真正卸载:
  /// Offstage 只是不绘制,ChatPage 的事件监听照常 markRead 并占用
  /// activeChatKey,会把用户没在看的会话未读清掉、抑制通知。
  /// 取舍:卸载即丢嵌入会话草稿/滚动(靠 _activeKey 在恢复宽屏时
  /// 重建会话);壳内切 Tab 则用 IndexedStack 保活,不丢草稿。
  /// 彻底解法需 ChatPage 支持 visible 标志/草稿持久化(见集成说明)。
  final bool visible;

  @override
  State<AdaptiveHomeShell> createState() => _AdaptiveHomeShellState();
}

class _AdaptiveHomeShellState extends State<AdaptiveHomeShell> {
  int _tab = 0; // 0=首页 1=发现 2=联系人 3=设置
  String? _activeKey; // 打开的会话(群 ID 或对方设备 ID)

  /// 已访问过的 Tab(IndexedStack 保活;未访问的不提前构建,
  /// 避免启动即拉起发现/联系人/设置的订阅与静默检查更新)。
  final _visitedTabs = <int>{0};
  final _subscriptions = <StreamSubscription>[];
  final _discovered = <String, DiscoveredDevice>{};

  /// 当前网络组播是否被禁(禁用时发现依赖子网扫描,提示用户)。
  bool _mcastOk = true;

  /// 事件风暴下的刷新合并:群消息高峰每条事件全量 setState + 重建
  /// (每次 build 重查 conversationSummaries),改为 120ms 合并一次。
  Timer? _refreshTimer;

  LittleLawEngine get engine => activeEngine!;

  @override
  void initState() {
    super.initState();
    // 转发等场景请求在三栏内打开目标会话(见 globals.requestDesktopChat)。
    desktopChatRequest.addListener(_onDesktopChatRequest);
    final e = activeEngine!;
    _subscriptions.add(
      e.events.listen((ev) {
        if (ev is PeerRemoved) {
          _discovered.remove(ev.peerId);
          if (_activeKey == ev.peerId && mounted) {
            // 不再进入墓碑面板：立即销毁 ChatPage、草稿、选择与播放器。
            setState(() => _activeKey = null);
          }
        }
        if (ev is MessageAdded ||
            ev is MessagesDeleted ||
            ev is PeerStatusChanged ||
            ev is PeerRemoved ||
            ev is GroupSynced ||
            ev is ReceiptsUpdated ||
            ev is ReactionsChanged ||
            ev is ProfileUpdated) {
          if (ev is ProfileUpdated) Avatars.invalidate();
          _scheduleRefresh();
        }
      }),
    );
    // 附近的设备(未配对):桌面端配对入口。
    _subscriptions.add(
      e.discoveredDevices.listen((d) {
        if (e.peerById(d.deviceId) != null) return;
        if (mounted) setState(() => _discovered[d.deviceId] = d);
      }),
    );
    _subscriptions.add(
      e.discovery.expiredDevices.listen((id) {
        if (_discovered.remove(id) != null && mounted) setState(() {});
      }),
    );
    // 组播健康:被禁时提示(发现退化为子网扫描,大子网可能遗漏)。
    _mcastOk = e.discovery.multicastJoined;
    _subscriptions.add(
      e.discovery.multicastHealth.listen((ok) {
        if (mounted) setState(() => _mcastOk = ok);
      }),
    );
  }

  void _onDesktopChatRequest() {
    final req = desktopChatRequest.value;
    if (req == null || !mounted) return;
    // 目标已不存在(刚解绑/退群)则不切换,避免右栏落入墓碑空态。
    final exists = req.isGroup
        ? engine.groupById(req.key) != null
        : engine.peerById(req.key) != null;
    if (!exists) return;
    setState(() {
      _tab = 0;
      _activeKey = req.key;
    });
  }

  void _scheduleRefresh() {
    if (!mounted) return;
    _refreshTimer?.cancel();
    _refreshTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    desktopChatRequest.removeListener(_onDesktopChatRequest);
    _refreshTimer?.cancel();
    for (final s in _subscriptions) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Scaffold(
      backgroundColor: p.canvas,
      body: Stack(
        children: [
          const Positioned.fill(child: GlassBackground()),
          Positioned.fill(
            child: Row(
              children: [
                _iconRail(p),
                Expanded(child: _tabBody(p)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabBody(GlassPalette p) {
    // IndexedStack 保活各 Tab:切走再回来,列表滚动/设置页状态/
    // 嵌入 ChatPage 的草稿与滚动都不丢(旧版 switch 直接销毁)。
    // 代价:非当前 Tab 的 ChatPage 仍挂载、仍 markRead——壳内视为
    // "会话保持打开",与保草稿二选一;壳整体不可见时则卸载(见 visible)。
    _visitedTabs.add(_tab); // 幂等,build 中记录即可,无需 setState
    Widget pane(int index, Widget Function() build) =>
        _visitedTabs.contains(index) ? build() : const SizedBox.shrink();
    return IndexedStack(
      index: _tab,
      children: [
        Row(
          children: [
            SizedBox(width: 328, child: _conversationPane(p)),
            Expanded(child: _rightPane(p)),
          ],
        ),
        pane(
          1,
          () => _standalonePane(
            p,
            title: L10n.t('nav.discovery'),
            child: DevicesPage(engine: engine, view: DevicesView.discovery),
            maxWidth: 860,
          ),
        ),
        pane(
          2,
          () => _standalonePane(
            p,
            title: L10n.t('nav.contacts'),
            child: ContactsPage(engine: engine),
            maxWidth: 860,
          ),
        ),
        pane(
          3,
          () => _standalonePane(
            p,
            title: L10n.t('nav.settings'),
            child: const ProfilePage(),
            maxWidth: 760,
          ),
        ),
      ],
    );
  }

  /// 发现/联系人/设置页:独占剩余宽度,玻璃壳内限宽居中。
  Widget _standalonePane(
    GlassPalette p, {
    required String title,
    required Widget child,
    required double maxWidth,
  }) {
    return GlassContainer(
      margin: const EdgeInsets.fromLTRB(4, 10, 10, 10),
      radius: GlassRadius.card + 2,
      borderColor: p.separator,
      shadow: false,
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              GlassSpace.xl,
              GlassSpace.lg,
              GlassSpace.lg,
              GlassSpace.sm,
            ),
            child: Row(
              children: [
                Expanded(child: Text(title, style: GlassText.title2(p))),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: child,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ 图标栏

  Widget _iconRail(GlassPalette p) {
    Widget item(IconData icon, String label, int index) {
      final selected = _tab == index;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Tooltip(
          message: label,
          child: GestureDetector(
            onTap: () => setState(() => _tab = index),
            child: AnimatedContainer(
              duration: GlassMotion.tint,
              width: 46,
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? p.accentTint : Colors.transparent,
                borderRadius: BorderRadius.circular(15),
              ),
              child: ValueListenableBuilder<int>(
                valueListenable: unreadCount,
                builder: (context, count, _) => Stack(
                  clipBehavior: Clip.none,
                  children: [
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: Icon(
                        icon,
                        size: 22,
                        color: selected ? p.accent : p.textSecondary,
                      ),
                    ),
                    if (index == 0 && count > 0)
                      Positioned(
                        top: -8,
                        right: -18,
                        child: GlassBadge(count: count),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final avatar = Avatars.imageOf(engine);
    return Container(
      width: 78,
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        children: [
          // 顶部:我的头像(点击跳设置修改)。
          GestureDetector(
            onTap: () => setState(() => _tab = 3),
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: avatar == null ? p.accentGradient : null,
                border: Border.all(color: p.cardBorder, width: 1.5),
                image: avatar != null
                    ? DecorationImage(image: avatar, fit: BoxFit.cover)
                    : null,
              ),
              child: avatar == null
                  ? Icon(Icons.person, color: p.onAccent, size: 22)
                  : null,
            ),
          ),
          const SizedBox(height: 18),
          item(Icons.home_outlined, L10n.t('nav.home'), 0),
          item(Icons.explore_outlined, L10n.t('nav.discovery'), 1),
          item(Icons.people_outline_rounded, L10n.t('nav.contacts'), 2),
          item(Icons.settings_outlined, L10n.t('nav.settings'), 3),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ 中栏

  /// 会话列表:群 + 已配对设备,按最后消息时间排序。
  Widget _conversationPane(GlassPalette p) {
    final summaries = engine.conversationSummaries();
    final summaryByConv = {for (final s in summaries) s.convId: s};

    final entries = <_ConvEntry>[];
    for (final g in engine.groups) {
      final s = summaryByConv[Group.convIdOf(g.id)];
      entries.add(
        _ConvEntry(
          key: g.id,
          isGroup: true,
          title: g.name,
          atMs: s?.atMs ?? g.createdAtMs,
          unread: s?.unread ?? 0,
          preview: s == null ? '' : _previewOf(s),
        ),
      );
    }
    for (final peer in engine.peers) {
      final s =
          summaryByConv[Store.convIdFor(
            engine.identity.deviceId,
            peer.deviceId,
          )];
      if (s == null) continue; // 无消息的 1:1 不显示(删除会话后即消失)
      entries.add(
        _ConvEntry(
          key: peer.deviceId,
          isGroup: false,
          title: peer.deviceName,
          atMs: s.atMs,
          unread: s.unread,
          preview: _previewOf(s),
          online: engine.isOnline(peer.deviceId),
          subtitle: peer.deviceModel.isNotEmpty
              ? peer.deviceModel
              : peer.platform,
        ),
      );
    }
    entries.sort((a, b) => b.atMs.compareTo(a.atMs));
    // 已配对但还没有会话的设备(刚配对完/清空过记录):常驻区块,点开即聊。
    final pairedNoConv = <Peer>[];
    for (final peer in engine.peers) {
      final s =
          summaryByConv[Store.convIdFor(
            engine.identity.deviceId,
            peer.deviceId,
          )];
      if (s == null) pairedNoConv.add(peer);
    }
    // 渲染时过滤:已配对设备绝不出现在"附近"列表(配对瞬间即消失)。
    _discovered.removeWhere((id, d) => engine.peerById(id) != null);
    final discovered = _discovered.values.toList();

    return GlassContainer(
      margin: const EdgeInsets.fromLTRB(4, 10, 8, 10),
      radius: GlassRadius.card + 2,
      borderColor: p.separator,
      shadow: false,
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          // 头部:标题 + 新建群 + 搜索。
          Padding(
            padding: const EdgeInsets.fromLTRB(
              GlassSpace.lg,
              GlassSpace.md,
              GlassSpace.sm,
              GlassSpace.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(L10n.t('nav.home'), style: GlassText.title3(p)),
                ),
                GlassIconButton(
                  tooltip: L10n.t('common.search'),
                  icon: Icons.search_rounded,
                  size: 38,
                  iconSize: 19,
                  color: p.accent,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SearchPage(engine: engine),
                    ),
                  ),
                ),
                GlassIconButton(
                  tooltip: L10n.t('devices.newGroup'),
                  icon: Icons.group_add_outlined,
                  size: 38,
                  iconSize: 19,
                  color: p.accent,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => GroupCreatePage(engine: engine),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 0.5, thickness: 0.5, color: p.separator),
          Expanded(
            child: ListView.builder(
              itemCount:
                  entries.length +
                  (pairedNoConv.isEmpty ? 0 : 1 + pairedNoConv.length) +
                  1 +
                  discovered.length,
              itemBuilder: (ctx, i) {
                if (i < entries.length) {
                  final e = entries[i];
                  final selected = _activeKey == e.key && _tab == 0;
                  return _convTile(e, selected, p);
                }
                var j = i - entries.length;
                // 已配对设备(无会话)。
                if (pairedNoConv.isNotEmpty && j < 1 + pairedNoConv.length) {
                  if (j == 0) {
                    return _paneSectionLabel(p, L10n.t('devices.paired'));
                  }
                  final peer = pairedNoConv[j - 1];
                  final avatar = Avatars.imageOf(engine, peerId: peer.deviceId);
                  return GestureDetector(
                    onLongPressStart: (d) =>
                        _linkedPeerMenu(peer, d.globalPosition),
                    onSecondaryTapDown: (d) =>
                        _linkedPeerMenu(peer, d.globalPosition),
                    child: _simpleRow(
                      p,
                      avatar: avatar,
                      title: peer.deviceName,
                      subtitle: L10n.t('devices.tapToChat'),
                      online: engine.isOnline(peer.deviceId),
                      onTap: () => setState(() {
                        _tab = 0;
                        _activeKey = peer.deviceId;
                      }),
                    ),
                  );
                }
                if (pairedNoConv.isNotEmpty) j -= 1 + pairedNoConv.length;
                if (j == 0) {
                  // 附近的设备:常驻区块(空态显示提示 + 手动刷新)。
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(
                      GlassSpace.lg,
                      GlassSpace.md,
                      GlassSpace.xs,
                      0,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            L10n.t('devices.nearby'),
                            style: GlassText.sectionHeader(p),
                          ),
                        ),
                        GlassIconButton(
                          tooltip: '重新扫描',
                          icon: Icons.refresh_rounded,
                          size: 34,
                          iconSize: 17,
                          color: p.accent,
                          onPressed: () {
                            engine.discovery.rescan();
                            if (mounted) setState(() {});
                          },
                        ),
                      ],
                    ),
                  );
                }
                final d = discovered[j - 1];
                final avatar = Avatars.imageOf(engine, peerId: d.deviceId);
                return _simpleRow(
                  p,
                  avatar: avatar,
                  fallbackIcon: avatar == null ? Icons.add : null,
                  title: d.info.deviceName,
                  subtitle: d.info.deviceModel.isNotEmpty
                      ? d.info.deviceModel
                      : (d.info.platform.isNotEmpty ? d.info.platform : d.host),
                  trailing: GlassButton(
                    label: '配对',
                    kind: GlassButtonKind.secondary,
                    height: 32,
                    onPressed: () async {
                      await startPairFlow(d);
                      if (mounted && engine.peerById(d.deviceId) != null) {
                        setState(() {
                          _discovered.remove(d.deviceId);
                          // 只有真正配对成功才删除并进入会话；取消/拒绝保留。
                          _activeKey = d.deviceId;
                        });
                      }
                    },
                  ),
                );
              },
            ),
          ),
          if (discovered.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                GlassSpace.lg,
                0,
                GlassSpace.lg,
                GlassSpace.md,
              ),
              child: Text(
                _mcastOk
                    ? '正在搜索同一网络内未配对的设备…\n手机端:设备页下拉刷新即可被搜索到'
                    : '当前网络组播被禁,发现依赖子网扫描(可能较慢或不全)\n可在对端设备页输入本机 IP 手动添加',
                style: GlassText.caption2(p),
              ),
            ),
        ],
      ),
    );
  }

  Widget _paneSectionLabel(GlassPalette p, String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        GlassSpace.lg,
        GlassSpace.md,
        GlassSpace.lg,
        GlassSpace.xs,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(text, style: GlassText.sectionHeader(p)),
      ),
    );
  }

  Widget _simpleRow(
    GlassPalette p, {
    required String title,
    String? subtitle,
    ImageProvider? avatar,
    IconData? fallbackIcon,
    bool? online,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: GlassSpace.sm,
          vertical: 2,
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: GlassSpace.sm,
            vertical: GlassSpace.sm,
          ),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(16)),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: p.accentTint,
                    backgroundImage: avatar,
                    child: avatar == null
                        ? Icon(
                            fallbackIcon ?? Icons.devices,
                            size: 19,
                            color: p.accent,
                          )
                        : null,
                  ),
                  if (online == true)
                    Positioned(
                      right: -1,
                      bottom: -1,
                      child: StatusDot(color: p.good, size: 10),
                    ),
                ],
              ),
              const SizedBox(width: GlassSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GlassText.body(
                        p,
                      ).copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GlassText.caption2(p),
                      ),
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }

  String _previewOf(ConvSummary s) {
    return switch (s.kind) {
      Message.kindImage => '[${L10n.t('chat.image')}]',
      Message.kindVideo => '[${L10n.t('chat.video')}]',
      Message.kindVoice => '[${L10n.t('chat.voiceMsg')}]',
      Message.kindFile => '[${L10n.t('chat.file')}] ${s.fileName ?? s.text}',
      // 解绑墓碑:列表预览用短标签(完整句子在列表里又长又扎眼)。
      Message.kindSystem => '[已解除配对]',
      _ => s.text,
    };
  }

  Widget _convTile(_ConvEntry e, bool selected, GlassPalette p) {
    final img = e.isGroup
        ? Avatars.imageOf(engine, groupId: e.key)
        : Avatars.imageOf(engine, peerId: e.key);
    return GestureDetector(
      onTap: () => setState(() {
        _tab = 0;
        _activeKey = e.key;
      }),
      onLongPressStart: (d) => _convMenu(e, d.globalPosition),
      onSecondaryTapDown: (d) => _convMenu(e, d.globalPosition),
      child: Container(
        margin: const EdgeInsets.symmetric(
          horizontal: GlassSpace.sm,
          vertical: 1,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: GlassSpace.sm,
          vertical: GlassSpace.sm,
        ),
        decoration: BoxDecoration(
          color: selected ? p.accentTint : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                CircleAvatar(
                  radius: 21,
                  backgroundColor: e.isGroup ? p.accentTint : p.chipFill,
                  backgroundImage: img,
                  child: img == null
                      ? Icon(
                          e.isGroup ? Icons.groups_outlined : Icons.smartphone,
                          size: 20,
                          color: p.accent,
                        )
                      : null,
                ),
                if (!e.isGroup && (e.online ?? false))
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: StatusDot(color: p.good, size: 11),
                  ),
              ],
            ),
            const SizedBox(width: GlassSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          e.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GlassText.body(
                            p,
                          ).copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (e.atMs > 0)
                        Text(_timeText(e.atMs), style: GlassText.caption2(p)),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          e.preview.isEmpty
                              ? (e.subtitle ?? L10n.t('devices.tapToChat'))
                              : e.preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GlassText.caption(p),
                        ),
                      ),
                      if (e.unread > 0)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: GlassBadge(count: e.unread),
                        ),
                    ],
                  ),
                ],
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

  // ------------------------------------------------------------ 会话菜单

  /// 右键/长按会话:清空记录(双端);群聊另有退出/群资料。
  /// 菜单贴着长按点/光标弹出(微信式浮动菜单),不再从底部滑出。
  void _convMenu(_ConvEntry e, Offset position) {
    final p = GlassPalette.of(context);
    unawaited(
      showGlassPopover<void>(
        context: context,
        anchor: position,
        builder: (menuContext) => GlassPopoverMenu(
          title: e.title,
          width: 196,
          actions: [
            if (e.isGroup)
              GlassMenuAction(
                label: L10n.t('group.info'),
                icon: Icons.info_outline_rounded,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        GroupInfoPage(engine: engine, groupId: e.key),
                  ),
                ),
              ),
            GlassMenuAction(
              label: L10n.t('chat.clearAll'),
              icon: Icons.delete_sweep_outlined,
              color: p.critical,
              onTap: () => _confirmClear(e),
            ),
            if (e.isGroup)
              GlassMenuAction(
                label: L10n.t('group.leave'),
                icon: Icons.logout_outlined,
                onTap: () {
                  engine.leaveGroup(e.key);
                  if (_activeKey == e.key) setState(() => _activeKey = null);
                },
              ),
            if (!e.isGroup)
              GlassMenuAction(
                label: L10n.t('devices.unpair'),
                icon: Icons.link_off_outlined,
                color: p.critical,
                onTap: () => _confirmUnpair(e.key, e.title),
              ),
          ],
        ),
      ),
    );
  }

  /// 已配对但还没有会话的设备行:长按弹出解除配对。
  void _linkedPeerMenu(Peer peer, Offset position) {
    final p = GlassPalette.of(context);
    unawaited(
      showGlassPopover<void>(
        context: context,
        anchor: position,
        builder: (_) => GlassPopoverMenu(
          title: peer.deviceName,
          width: 196,
          actions: [
            GlassMenuAction(
              label: L10n.t('devices.unpair'),
              icon: Icons.link_off_outlined,
              color: p.critical,
              onTap: () => _confirmUnpair(peer.deviceId, peer.deviceName),
            ),
          ],
        ),
      ),
    );
  }

  /// 解除配对确认(双端清除聊天记录与信任关系)。
  Future<void> _confirmUnpair(String peerId, String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L10n.t('devices.unpair')),
        content: Text('与 $name 解除配对?双方设备将删除全部聊天记录与信任关系。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(L10n.t('common.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(L10n.t('common.confirm')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await engine.unpair(peerId);
    if (!mounted) return;
    // PeerRemoved 会关闭右栏；这里只兜底刷新会话列表。
    if (_activeKey == peerId) {
      setState(() => _activeKey = null);
    }
  }

  Future<void> _confirmClear(_ConvEntry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L10n.t('chat.clearAll')),
        content: Text(L10n.t('chat.clearConfirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(L10n.t('common.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(L10n.t('chat.deleteForAll')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (e.isGroup) {
      await engine.deleteGroupMessages(e.key, const [], clearAll: true);
    } else {
      await engine.deleteMessages(e.key, const [], clearAll: true);
    }
    if (mounted && _activeKey == e.key) setState(() => _activeKey = null);
  }

  // ------------------------------------------------------------ 右栏

  Widget _rightPane(GlassPalette p) {
    if (!widget.visible) {
      // 窄屏:真正卸载嵌入 ChatPage(不 markRead/不占 activeChatKey),
      // _activeKey 保留,恢复宽屏时按它重建。见 visible 字段注释。
      return const SizedBox.shrink();
    }
    if (_activeKey == null) {
      // 空态直接坐在页面渐变上:整块白玻璃会让宽屏看起来发灰。
      return const Padding(
        padding: EdgeInsets.fromLTRB(0, 10, 10, 10),
        child: EmptyState(
          icon: Icons.lock_outline_rounded,
          title: '端到端加密',
          message: '选择左侧会话开始聊天',
        ),
      );
    }
    final key = _activeKey!;
    final g = engine.groupById(key);
    if (g != null) {
      // peers 为空(群成员全解绑)也打开:peerForGroupChat 给占位 Peer。
      // key:桌面三栏切换会话时同类型 widget 会复用旧 State
      // (标题 B、消息列表却是 A 的内容)——按会话 key 强制重建。
      return Padding(
        padding: const EdgeInsets.fromLTRB(0, 10, 10, 10),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(GlassRadius.card + 2),
          child: ChatPage(
            key: ValueKey('g:$key'),
            peer: peerForGroupChat(engine, g),
            engine: engine,
            group: g,
            embedded: true,
            onClose: () => setState(() => _activeKey = null),
          ),
        ),
      );
    }
    final peer = engine.peerById(key);
    if (peer != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(0, 10, 10, 10),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(GlassRadius.card + 2),
          child: ChatPage(
            key: ValueKey('p:$key'),
            peer: peer,
            engine: engine,
            embedded: true,
            onClose: () => setState(() => _activeKey = null),
          ),
        ),
      );
    }
    // PeerRemoved 通常会先把 _activeKey 置空；这里兜底保证旧状态或
    // 竞态下也不会重新打开一个已解绑会话。
    return const Padding(
      padding: EdgeInsets.fromLTRB(0, 10, 10, 10),
      child: EmptyState(
        icon: Icons.link_off_outlined,
        title: '会话已关闭',
        message: '配对关系与本地聊天记录已清除',
      ),
    );
  }
}

class _ConvEntry {
  _ConvEntry({
    required this.key,
    required this.isGroup,
    required this.title,
    required this.atMs,
    required this.unread,
    required this.preview,
    this.online,
    this.subtitle,
  });

  final String key;
  final bool isGroup;
  final String title;
  final int atMs;
  final int unread;
  final String preview;
  final bool? online;
  final String? subtitle;
}
