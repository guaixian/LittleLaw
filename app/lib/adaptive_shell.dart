import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:littlelaw_core/littlelaw_core.dart';

import 'avatar.dart';
import 'chat_page.dart';
import 'globals.dart';
import 'group_create_page.dart';
import 'group_info_page.dart';
import 'i18n.dart';
import 'main.dart' show ContactsPage, DevicesPage, DevicesView, ProfilePage;
import 'pins.dart';
import 'profile_setup.dart';
import 'search_page.dart';
import 'theme/glass_tokens.dart';
import 'widgets/glass.dart';
import 'widgets/app_icon.dart';
import 'widgets/home_header.dart';
import 'feature_pages.dart';
import 'feature_store.dart';
import 'quick_pair_page.dart';

/// 桌面端外壳(Telegram Desktop 式):
/// 会话栏(汉堡菜单+搜索+文件夹) | 聊天区,实色无悬浮面板。
class AdaptiveHomeShell extends StatefulWidget {
  const AdaptiveHomeShell({super.key, this.visible = true});

  /// 外壳当前是否可见(宽屏)。窄屏时外壳被 Offstage 保活以保留
  /// _activeKey/_tab/列表滚动,但嵌入 ChatPage 必须真正卸载:
  /// Offstage 只是不绘制,ChatPage 的事件监听照常 markRead 并占用
  /// activeChatKey,会把用户没在看的会话未读清掉、抑制通知。
  /// 取舍:卸载即丢嵌入会话草稿/滚动(靠 _activeKey 在恢复宽屏时
  /// 重建会话);壳内切 Tab 则用 IndexedStack 保活,并以 ChatPage 的
  /// visible 标志告知其当前不在前台,不丢草稿也不清未读。
  final bool visible;

  @override
  State<AdaptiveHomeShell> createState() => _AdaptiveHomeShellState();
}

class _AdaptiveHomeShellState extends State<AdaptiveHomeShell> {
  int _tab = 0;
  double _paneWidth = 320; // 会话栏宽,可拖拽 280–420
  bool _detailOpen = false; // 0=聊天 1=发现 2=联系人 3=设置(汉堡菜单)
  int _folder = 0; // 文件夹过滤 0全部 1私聊 2群聊 3未读
  String? _activeKey; // 打开的会话(群 ID 或对方设备 ID)

  /// 搜索定位目标消息(requestDesktopChat 携带);传给 ChatPage 并
  /// 拼进其 key,使同会话再次搜索定位时能重建并重新滚动高亮。
  String? _highlightMsgId;

  /// 已访问过的 Tab(IndexedStack 保活;未访问的不提前构建,
  /// 避免启动即拉起发现/联系人/设置的订阅与静默检查更新)。
  final _visitedTabs = <int>{0};
  final _subscriptions = <StreamSubscription>[];

  /// 事件风暴下的刷新合并:群消息高峰每条事件全量 setState + 重建
  /// (每次 build 重查 conversationSummaries),改为 120ms 合并一次。
  Timer? _refreshTimer;

  LittleLawEngine get engine => activeEngine!;

  @override
  void initState() {
    super.initState();
    // 转发等场景请求在三栏内打开目标会话(见 globals.requestDesktopChat)。
    desktopChatRequest.addListener(_onDesktopChatRequest);
    Pins.load();
    Pins.pinned.addListener(_onPinsChanged);
    ProfilePrefs.signature.addListener(_onPinsChanged);
    final e = activeEngine!;
    _subscriptions.add(
      e.events.listen((ev) {
        if (ev is PeerRemoved && _activeKey == ev.peerId && mounted) {
          // 不再进入墓碑面板：立即销毁 ChatPage、草稿、选择与播放器。
          setState(() {
            _activeKey = null;
            _highlightMsgId = null;
          });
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
  }

  void _onPinsChanged() {
    if (mounted) setState(() {});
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
      // 同会话且无新定位目标时保留旧 highlight:ChatPage 的 key 不变,
      // 不重建、不丢草稿;切换会话则清掉上一个会话的定位目标。
      _highlightMsgId =
          req.highlightMsgId ??
          (_activeKey == req.key ? _highlightMsgId : null);
      _activeKey = req.key;
    });
  }

  void _selectTab(int index) {
    if (_tab != index) setState(() => _tab = index);
  }

  void _openSearch() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => SearchPage(engine: engine)));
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
    // 桌面快捷键:Ctrl/Cmd+1..4 切 Tab,Ctrl/Cmd+K 搜索。activator
    // 都带 control/meta 修饰键,输入框正常打字(无修饰键)不会被拦截;
    // 输入框聚焦时按键沿焦点链冒泡到这里的 CallbackShortcuts。
    // 搜索/建群等 push 出的整页不在本子树内,快捷键不会叠开第二层。
    final bindings = <ShortcutActivator, VoidCallback>{};
    const digitKeys = [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
    ];
    for (var i = 0; i < digitKeys.length; i++) {
      final index = i;
      bindings[SingleActivator(digitKeys[i], control: true)] = () =>
          _selectTab(index);
      bindings[SingleActivator(digitKeys[i], meta: true)] = () =>
          _selectTab(index);
    }
    bindings[const SingleActivator(LogicalKeyboardKey.keyK, control: true)] =
        _openSearch;
    bindings[const SingleActivator(LogicalKeyboardKey.keyK, meta: true)] =
        _openSearch;
    return CallbackShortcuts(
      bindings: bindings,
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: p.canvas,
          body: Stack(
            children: [
              const Positioned.fill(child: GlassBackground()),
              Positioned.fill(child: _tabBody(p)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tabBody(GlassPalette p) {
    // IndexedStack 保活各 Tab:切走再回来,列表滚动/设置页状态/
    // 嵌入 ChatPage 的草稿与滚动都不丢(旧版 switch 直接销毁)。
    // 非当前 Tab 的 ChatPage 仍挂载,但 visible=false 告知其不在
    // 前台,不 markRead/不压通知;壳整体不可见时则卸载(见 visible)。
    _visitedTabs.add(_tab); // 幂等,build 中记录即可,无需 setState
    Widget pane(int index, Widget Function() build) =>
        _visitedTabs.contains(index) ? build() : const SizedBox.shrink();
    // 左侧可见导航栏:联系人/发现/设置不再只藏在汉堡菜单里。
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _navRail(p),
        Expanded(child: _tabStack(p, pane)),
      ],
    );
  }

  Widget _navRail(GlassPalette p) {
    final avatar = Avatars.imageOf(engine);
    Widget item(int index, IconData icon, String label) {
      final selected = _tab == index;
      return Tooltip(
        message: label,
        child: InkWell(
          onTap: () => _selectTab(index),
          borderRadius: BorderRadius.circular(16),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          splashFactory: NoSplash.splashFactory,
          child: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: selected ? p.accentTint : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Center(
              child: AppIconTile(
                icon,
                size: AppIconSize.medium,
                selected: selected,
                color: selected ? null : p.textMuted,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      width: 68,
      decoration: BoxDecoration(
        color: p.isDark
            ? p.cardTop.withValues(alpha: 0.55)
            : Colors.white.withValues(alpha: 0.55),
        border: Border(right: BorderSide(color: p.separator, width: 0.5)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 14),
          Tooltip(
            message: engine.identity.deviceName,
            child: InkWell(
              onTap: () => _selectTab(3),
              customBorder: const CircleBorder(),
              overlayColor: const WidgetStatePropertyAll(Colors.transparent),
              splashFactory: NoSplash.splashFactory,
              child: CircleAvatar(
                radius: 21,
                backgroundColor: p.accentTint,
                backgroundImage: avatar,
                child: avatar == null
                    ? Text(
                        engine.identity.deviceName.characters.firstOrNull ??
                            '?',
                        style: TextStyle(
                          color: p.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      )
                    : null,
              ),
            ),
          ),
          const SizedBox(height: 18),
          item(0, Icons.home_outlined, L10n.t('nav.home')),
          const SizedBox(height: 6),
          item(1, Icons.explore_outlined, L10n.t('nav.discovery')),
          const SizedBox(height: 6),
          item(2, Icons.person_outline_rounded, L10n.t('nav.contacts')),
          const Spacer(),
          item(3, Icons.settings_outlined, L10n.t('nav.settings')),
          const SizedBox(height: 14),
        ],
      ),
    );
  }

  Widget _tabStack(
    GlassPalette p,
    Widget Function(int, Widget Function()) pane,
  ) {
    return IndexedStack(
      index: _tab,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: _paneWidth, child: _conversationPane(p)),
            _dragHandle(p),
            Expanded(child: _rightPane(p)),
            if (_detailOpen && _activeKey != null) _detailDrawer(p),
          ],
        ),
        pane(
          1,
          () => _standalonePane(
            p,
            child: DevicesPage(
              engine: engine,
              view: DevicesView.discovery,
              embedded: true,
            ),
          ),
        ),
        pane(
          2,
          () => _standalonePane(
            p,
            child: ContactsPage(engine: engine, embedded: true),
          ),
        ),
        pane(
          3,
          () => _standalonePane(p, child: const ProfilePage(embedded: true)),
        ),
      ],
    );
  }

  Widget _dragHandle(GlassPalette p) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => setState(() {
          _paneWidth = (_paneWidth + d.delta.dx).clamp(280.0, 420.0);
        }),
        child: Container(width: 5, color: p.separator),
      ),
    );
  }

  /// 详情抽屉(QQ/微信式右侧资料栏):头像/名称/状态 + 常用操作。
  Widget _detailDrawer(GlassPalette p) {
    final key = _activeKey!;
    final g = engine.groupById(key);
    final peer = g == null ? engine.peerById(key) : null;
    final title = g?.name ?? peer?.deviceName ?? '';
    final img = g != null
        ? Avatars.imageOf(engine, groupId: key)
        : Avatars.imageOf(engine, peerId: key);
    final online = peer != null && engine.isOnline(peer.deviceId);
    return Container(
      width: 280,
      decoration: BoxDecoration(
        color: p.cardTop,
        border: Border(left: BorderSide(color: p.separator, width: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
            child: Row(
              children: [
                Expanded(child: Text('详情', style: GlassText.headline(p))),
                GlassIconButton(
                  icon: Icons.close_rounded,
                  size: 34,
                  iconSize: 18,
                  onPressed: () => setState(() => _detailOpen = false),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: CircleAvatar(
              radius: 36,
              backgroundColor: p.chipFill,
              backgroundImage: img,
              child: img == null
                  ? AppGlyph(
                      g != null ? Icons.groups_outlined : Icons.smartphone,
                      size: 32,
                      color: p.textSecondary,
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 12),
          Text(title, textAlign: TextAlign.center, style: GlassText.title3(p)),
          const SizedBox(height: 4),
          Text(
            g != null ? '${g.memberIds.length} 位成员' : (online ? '在线' : '离线'),
            textAlign: TextAlign.center,
            style: GlassText.caption(p),
          ),
          const SizedBox(height: 20),
          Divider(height: 0.5, thickness: 0.5, color: p.separator),
          if (g != null)
            GlassRow(
              icon: Icons.info_outline_rounded,
              title: L10n.t('group.info'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => GroupInfoPage(engine: engine, groupId: key),
                ),
              ),
            ),
          GlassRow(
            icon: Icons.delete_sweep_outlined,
            title: L10n.t('chat.clearAll'),
            onTap: () => _confirmClear(
              _ConvEntry(
                key: key,
                isGroup: g != null,
                title: title,
                atMs: 0,
                unread: 0,
                preview: '',
              ),
            ),
          ),
          if (peer != null)
            GlassRow(
              icon: Icons.link_off_outlined,
              title: L10n.t('devices.unpair'),
              onTap: () => _confirmUnpair(key, title),
            ),
        ],
      ),
    );
  }

  /// 发现/联系人/设置页:独占剩余宽度,玻璃壳内限宽 760 居中。
  /// 不再自带标题行——页内(embedded)自带标题,外壳重复一遍只会
  /// 层层叠标题;三页统一同一限宽,不再 860/760 两套标准。
  Widget _standalonePane(GlassPalette p, {required Widget child}) {
    return Container(
      color: p.canvas,
      child: Column(
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
              tooltip: '返回聊天',
              icon: AppIconTile(Icons.arrow_back_rounded, size: 32, circle: true, color: p.textMuted),
              onPressed: () => _selectTab(0),
            ),
          ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: child,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ 汉堡菜单

  /// Telegram Desktop 汉堡菜单:个人资料头 + 发现/联系人/设置/新建群。
  void _hamburgerMenu(BuildContext anchorContext) {
    final avatar = Avatars.imageOf(engine);
    final sig = ProfilePrefs.signature.value;
    showGlassPopover<void>(
      context: context,
      anchor: glassAnchorOf(anchorContext) ?? const Offset(16, 56),
      builder: (_) => GlassPopoverMenu(
        width: 260,
        headerAvatar: avatar,
        headerTitle: engine.identity.deviceName,
        headerSubtitle: sig.isNotEmpty ? sig : '端到端加密 · 局域网私聊',
        onHeaderTap: () => _selectTab(3),
        actions: [
          GlassMenuAction(
            label: L10n.t('nav.discovery'),
            icon: Icons.explore_outlined,
            onTap: () => _selectTab(1),
          ),
          GlassMenuAction(
            label: L10n.t('nav.contacts'),
            icon: Icons.people_outline_rounded,
            onTap: () => _selectTab(2),
          ),
          GlassMenuAction(
            label: L10n.t('nav.settings'),
            icon: Icons.settings_outlined,
            onTap: () => _selectTab(3),
          ),
          GlassMenuAction(
            label: L10n.t('devices.newGroup'),
            icon: Icons.group_add_outlined,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => GroupCreatePage(engine: engine),
              ),
            ),
          ),
        ],
      ),
    );
  }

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
          platform: peer.platform,
          subtitle: peer.deviceModel.isNotEmpty
              ? peer.deviceModel
              : peer.platform,
        ),
      );
    }
    entries.sort((a, b) {
      final ap = Pins.isPinned(a.key) ? 0 : 1;
      final bp = Pins.isPinned(b.key) ? 0 : 1;
      return ap != bp ? ap.compareTo(bp) : b.atMs.compareTo(a.atMs);
    });
    final counts = <int>[
      entries.fold<int>(0, (a, e) => a + e.unread),
      entries.where((e) => !e.isGroup).fold<int>(0, (a, e) => a + e.unread),
      entries.where((e) => e.isGroup).fold<int>(0, (a, e) => a + e.unread),
      entries.where((e) => e.unread > 0).length,
    ];
    final customFolders = FeatureStore.folders.value;
    final visible = entries
        .where((e) {
          if (_folder >= 4) {
            final idx = _folder - 4;
            if (idx >= customFolders.length) return true;
            return customFolders[idx].convKeys.contains(e.key);
          }
          return switch (_folder) {
            1 => !e.isGroup,
            2 => e.isGroup,
            3 => e.unread > 0,
            _ => true,
          };
        })
        .toList();

    return Container(
      color: p.isDark ? p.cardTop : Colors.white.withValues(alpha: 0.72),
      child: CustomScrollView(
        slivers: [
          // 汉堡菜单 + 搜索胶囊。
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 12, 4),
              child: Row(
                children: [
                  Builder(
                    builder: (btnContext) => IconButton(
                      tooltip: '菜单',
                      icon: AppIconTile(
                        Icons.menu_rounded,
                        size: 32,
                        circle: true,
                        color: p.textMuted,
                      ),
                      onPressed: () => _hamburgerMenu(btnContext),
                    ),
                  ),
                  Expanded(
                    child: GestureDetector(
                      onTap: _openSearch,
                      child: Container(
                        height: 36,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: p.fieldFill,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          children: [
                            AppGlyph(
                              Icons.search_rounded,
                              size: 17,
                              color: p.textMuted,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              L10n.t('common.search'),
                              style: TextStyle(
                                fontSize: 14,
                                color: p.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // 个人卡 + 快捷功能(与移动首页同构,紧凑版)。
          SliverToBoxAdapter(
            child: HomeProfileCard(
              engine: engine,
              compact: true,
              onTap: () => _selectTab(3),
              onScan: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => QuickPairPage(engine: engine),
                ),
              ),
              onSearch: _openSearch,
            ),
          ),
          SliverToBoxAdapter(
            child: HomeQuickGrid(actions: _quickActions(), compact: true),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
              child: Text(
                '最近会话',
                style: GlassText.label(
                  p,
                ).copyWith(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          SliverToBoxAdapter(child: _folderBar(p, counts)),
          if (visible.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 36),
                child: EmptyState(
                icon: Icons.chat_bubble_outline_rounded,
                title: '还没有会话',
                message: '发现附近的设备配对,或从联系人打开会话',
                action: Wrap(
                  spacing: GlassSpace.md,
                  runSpacing: GlassSpace.sm,
                  alignment: WrapAlignment.center,
                  children: [
                    GlassButton(
                      label: '发现设备',
                      icon: Icons.explore_outlined,
                      height: 40,
                      onPressed: () => _selectTab(1),
                    ),
                    GlassButton(
                      label: '联系人',
                      icon: Icons.people_outline_rounded,
                      kind: GlassButtonKind.secondary,
                      height: 40,
                      onPressed: () => _selectTab(2),
                    ),
                  ],
                ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.only(bottom: 12),
              sliver: SliverList.builder(
                itemCount: visible.length,
                itemBuilder: (context, i) => _convTile(
                  visible[i],
                  _activeKey == visible[i].key && _tab == 0,
                  p,
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<HomeQuickAction> _quickActions() {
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

  Widget _folderBar(GlassPalette p, List<int> counts) {
    final labels = [
      '全部',
      '私聊',
      '群聊',
      '未读',
      for (final f in FeatureStore.folders.value) f.name,
    ];
    final folderIcons = [
      Icons.inbox_outlined,
      Icons.person_outline_rounded,
      Icons.groups_outlined,
      Icons.mark_chat_unread_outlined,
      for (final _ in FeatureStore.folders.value) Icons.folder_outlined,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++) ...[
              GestureDetector(
                onTap: () => setState(() => _folder = i),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: _folder == i ? p.accentTint : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppGlyph(
                        folderIcons[i],
                        size: 14,
                        color: _folder == i ? p.accent : p.textMuted,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        labels[i],
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: _folder == i
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: _folder == i ? p.accent : p.textSecondary,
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
              const SizedBox(width: 4),
            ],
          ],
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
    // 无头像图标按平台:手机 smartphone,桌面 computer(与联系人页同口径,
    // 不再桌面 peer 也显示手机图标)。
    return _HoverBuilder(
      key: ValueKey('${e.isGroup ? 'g' : 'p'}:${e.key}'),
      builder: (context, hovered) => GestureDetector(
        onTap: () => setState(() {
          _tab = 0;
          // 点当前会话不换 key:不清 highlight,避免 ChatPage 重建丢草稿。
          if (_activeKey != e.key) {
            _activeKey = e.key;
            _highlightMsgId = null;
          }
        }),
        onLongPressStart: (d) => _convMenu(e, d.globalPosition),
        onSecondaryTapDown: (d) => _convMenu(e, d.globalPosition),
        child: AnimatedContainer(
          duration: GlassMotion.tint,
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            // 原版选中态:皮肤色淡染玻璃 + 大圆角。
            color: selected
                ? p.selectedRow
                : (hovered ? p.hoverRow : Colors.transparent),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  CircleAvatar(
                    radius: 23,
                    backgroundColor: Color(
                      const [
                        0xFF2AABEE,
                        0xFF0ACF83,
                        0xFFFF9500,
                        0xFFAF52DE,
                        0xFFFF2D55,
                        0xFF5AC8FA,
                      ][e.title.hashCode.abs() % 6],
                    ),
                    backgroundImage: img,
                    child: img == null
                        ? Text(
                            e.title.characters.firstOrNull ?? '?',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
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
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                        if (e.atMs > 0)
                          Text(
                            _timeText(e.atMs),
                            style: TextStyle(fontSize: 11, color: p.textMuted),
                          ),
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
                            style: TextStyle(
                              fontSize: 13,
                              color: p.textSecondary,
                            ),
                          ),
                        ),
                        if (e.unread > 0)
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: GlassBadge(count: e.unread, color: p.accent),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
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
            GlassMenuAction(
              label: Pins.isPinned(e.key) ? '取消置顶' : '置顶会话',
              icon: Icons.push_pin_outlined,
              onTap: () => Pins.toggle(e.key),
            ),
            GlassMenuAction(
              label: '详情',
              icon: Icons.info_outline_rounded,
              onTap: () => setState(() {
                _activeKey = e.key;
                _detailOpen = true;
              }),
            ),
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
                  if (_activeKey == e.key) {
                    setState(() {
                      _activeKey = null;
                      _highlightMsgId = null;
                    });
                  }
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
      setState(() {
        _activeKey = null;
        _highlightMsgId = null;
      });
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
    if (mounted && _activeKey == e.key) {
      setState(() {
        _activeKey = null;
        _highlightMsgId = null;
      });
    }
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
      return Container(
        color: p.chatCanvas,
        child: const EmptyState(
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
      // (标题 B、消息列表却是 A 的内容)——按会话 key 强制重建;
      // highlight 一并拼进 key,同会话再次搜索定位也能重建重滚。
      return ChatPage(
        key: ValueKey('g:$key:${_highlightMsgId ?? ''}'),
        peer: peerForGroupChat(engine, g),
        engine: engine,
        group: g,
        embedded: true,
        visible: _tab == 0,
        highlightMsgId: _highlightMsgId,
        onClose: () => setState(() {
          _activeKey = null;
          _highlightMsgId = null;
        }),
      );
    }
    final peer = engine.peerById(key);
    if (peer != null) {
      return ChatPage(
        key: ValueKey('p:$key:${_highlightMsgId ?? ''}'),
        peer: peer,
        engine: engine,
        embedded: true,
        visible: _tab == 0,
        highlightMsgId: _highlightMsgId,
        onClose: () => setState(() {
          _activeKey = null;
          _highlightMsgId = null;
        }),
      );
    }
    // PeerRemoved 通常会先把 _activeKey 置空；这里兜底保证旧状态或
    // 竞态下也不会重新打开一个已解绑会话。
    return const EmptyState(
      icon: Icons.link_off_outlined,
      title: '会话已关闭',
      message: '配对关系与本地聊天记录已清除',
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
    this.platform = '',
    this.subtitle,
  });

  final String key;
  final bool isGroup;
  final String title;
  final int atMs;
  final int unread;
  final String preview;
  final bool? online;

  /// 对方平台(android/ios/windows/macos/linux);群为空串。
  /// 无头像时据此选 smartphone/computer 图标。
  final String platform;
  final String? subtitle;
}

/// hover 背景 + 手型光标的最小封装:hover 状态收在自己 State 里,
/// 鼠标进出只重建这一行/这一项,不触发整壳 setState 重查会话列表。
class _HoverBuilder extends StatefulWidget {
  const _HoverBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, bool hovered) builder;

  @override
  State<_HoverBuilder> createState() => _HoverBuilderState();
}

class _HoverBuilderState extends State<_HoverBuilder> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: widget.builder(context, _hovered),
    );
  }
}
