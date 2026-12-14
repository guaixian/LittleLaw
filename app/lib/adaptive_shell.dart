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

/// 桌面端三栏外壳(Telegram/微信 PC 式):
/// 玻璃图标栏 | 会话列表(或连接/我的) | 聊天面板。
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
  bool _detailOpen = false; // 0=首页 1=发现 2=联系人 3=设置(底部头像)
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
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => SearchPage(engine: engine)));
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
          body: GlassBackground(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _FloatIn(child: _iconRail(p)),
                  const SizedBox(width: 12),
                  Expanded(child: _tabBody(p)),
                ],
              ),
            ),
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
    return IndexedStack(
      index: _tab,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: _paneWidth,
              child: _FloatIn(
                delayMs: 60,
                child: _panel(p, child: _conversationPane(p)),
              ),
            ),
            _dragHandle(p),
            Expanded(
              child: _FloatIn(delayMs: 120, child: _panel(p, child: _rightPane(p))),
            ),
            if (_detailOpen && _activeKey != null) ...[
              const SizedBox(width: 12),
              _FloatIn(child: _panel(p, child: _detailDrawer(p))),
            ],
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
        child: Container(width: 12, color: Colors.transparent),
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
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: p.isDark ? 0.08 : 0.48),
            Colors.white.withValues(alpha: p.isDark ? 0.04 : 0.26),
          ],
        ),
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
                  ? Icon(
                      g != null
                          ? Icons.groups_outlined
                          : Icons.smartphone,
                      size: 32,
                      color: p.textSecondary,
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 12),
          Text(title,
              textAlign: TextAlign.center, style: GlassText.title3(p)),
          const SizedBox(height: 4),
          Text(
            g != null
                ? '${g.memberIds.length} 位成员'
                : (online ? '在线' : '离线'),
            textAlign: TextAlign.center,
            style: GlassText.caption(p),
          ),
          const SizedBox(height: 20),
          Divider(height: 0.5, thickness: 0.5, color: p.separator),
          if (g != null)
            GlassRow(
              icon: Icons.info_outline_rounded,
              title: L10n.t('group.info'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => GroupInfoPage(engine: engine, groupId: key))),
            ),
          GlassRow(
            icon: Icons.delete_sweep_outlined,
            title: L10n.t('chat.clearAll'),
            onTap: () => _confirmClear(_ConvEntry(
                key: key,
                isGroup: g != null,
                title: title,
                atMs: 0,
                unread: 0,
                preview: '')),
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
    return _FloatIn(
      delayMs: 60,
      child: _panel(
        p,
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.white.withValues(alpha: p.isDark ? 0.07 : 0.42),
                Colors.white.withValues(alpha: p.isDark ? 0.03 : 0.22),
              ],
            ),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: child,
            ),
          ),
        ),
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
          child: _HoverBuilder(
            builder: (context, hovered) => GestureDetector(
              onTap: () => _selectTab(index),
              child: AnimatedContainer(
                duration: GlassMotion.tint,
                width: 42,
                height: 42,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected
                      ? Colors.white.withValues(alpha: 0.20)
                      : (hovered
                            ? Colors.white.withValues(alpha: 0.10)
                            : Colors.transparent),
                  borderRadius: BorderRadius.circular(13),
                  border: selected
                      ? Border.all(
                          color: Colors.white.withValues(alpha: 0.35),
                          width: 0.8,
                        )
                      : null,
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
                          color: selected
                              ? Colors.white
                              : Colors.white.withValues(
                                  alpha: hovered ? 0.92 : 0.58,
                                ),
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
        ),
      );
    }

    // 设置入口只留底部头像一个(删齿轮图标项,避免双入口);
    // 选中态:accentTint 底 + accent 描边环;hover:fieldFill 底。
    final avatar = Avatars.imageOf(engine);
    final settingsSelected = _tab == 3;
    final settingsEntry = Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Tooltip(
        message: '我的 · 设置',
        child: _HoverBuilder(
          builder: (context, hovered) => GestureDetector(
            onTap: () => _selectTab(3),
            child: AnimatedContainer(
              duration: GlassMotion.tint,
              width: 46,
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: settingsSelected
                    ? Colors.white.withValues(alpha: 0.20)
                    : (hovered
                          ? Colors.white.withValues(alpha: 0.10)
                          : Colors.transparent),
              ),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(11),
                  color: avatar == null ? p.accent : null,
                  border: Border.all(
                    color: Colors.white.withValues(
                      alpha: settingsSelected ? 0.9 : 0.45,
                    ),
                    width: settingsSelected ? 2 : 1.5,
                  ),
                  image: avatar != null
                      ? DecorationImage(image: avatar, fit: BoxFit.cover)
                      : null,
                ),
                child: avatar == null
                    ? Icon(Icons.person, color: p.onAccent, size: 22)
                    : null,
              ),
            ),
          ),
        ),
      ),
    );

    return Container(
      width: 68,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            p.navRail.withValues(alpha: 0.88),
            Color.alphaBlend(p.accentAlt.withValues(alpha: 0.40), p.navRail)
                .withValues(alpha: 0.88),
          ],
        ),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.20),
          width: 0.9,
        ),
        boxShadow: [
          BoxShadow(
            color: p.navRail.withValues(alpha: 0.45),
            blurRadius: 32,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        children: [
          item(Icons.home_outlined, L10n.t('nav.home'), 0),
          item(Icons.explore_outlined, L10n.t('nav.discovery'), 1),
          item(Icons.people_outline_rounded, L10n.t('nav.contacts'), 2),
          const Spacer(),
          settingsEntry,
        ],
      ),
    );
  }

  // ------------------------------------------------------------ 中栏

  /// 会话列表:只列会话条目——全部群 + 有消息的 1:1,按最后消息
  /// 时间排序。已配对无会话设备归联系人页、附近设备归发现页,
  /// 中栏不再各复制一份(解绑入口在联系人页与会话右键菜单)。

  /// 会话分组:置顶 / 群聊 / 单聊(组内保持最近优先)。
  List<(String, List<_ConvEntry>)> _grouped(List<_ConvEntry> entries) {
    final pinned = entries.where((e) => Pins.isPinned(e.key)).toList();
    final groups = entries
        .where((e) => e.isGroup && !Pins.isPinned(e.key))
        .toList();
    final chats = entries
        .where((e) => !e.isGroup && !Pins.isPinned(e.key))
        .toList();
    return [
      if (pinned.isNotEmpty) ('置顶', pinned),
      if (groups.isNotEmpty) ('群聊', groups),
      if (chats.isNotEmpty) ('单聊', chats),
    ];
  }

  /// 中栏顶部个人卡:头像 + 昵称 + 签名 + 在线/加密状态。
  Widget _personalCard(GlassPalette p) {
    final avatar = Avatars.imageOf(engine);
    final online = engine.peers.where((e) => engine.isOnline(e.deviceId)).length;
    final sig = ProfilePrefs.signature.value;
    return GestureDetector(
      onTap: () => _selectTab(3),
      child: Container(
        margin: const EdgeInsets.fromLTRB(14, 14, 14, 4),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: p.heroGradient,
          borderRadius: BorderRadius.circular(26),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.28),
            width: 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: p.accent.withValues(alpha: 0.40),
              blurRadius: 30,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.85),
                  width: 2,
                ),
                color: Colors.white.withValues(alpha: 0.22),
                image: avatar != null
                    ? DecorationImage(image: avatar, fit: BoxFit.cover)
                    : null,
              ),
              child: avatar == null
                  ? const Icon(Icons.person, color: Colors.white, size: 26)
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    engine.identity.deviceName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GlassText.title3(p).copyWith(color: Colors.white),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    sig.isNotEmpty ? sig : '端到端加密 · $online 台在线',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GlassText.caption(p).copyWith(
                      color: Colors.white.withValues(alpha: 0.86),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.lock_rounded,
              size: 16,
              color: Colors.white.withValues(alpha: 0.85),
            ),
          ],
        ),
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
    entries.sort((a, b) => b.atMs.compareTo(a.atMs));

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: p.isDark ? 0.07 : 0.42),
            Colors.white.withValues(alpha: p.isDark ? 0.03 : 0.22),
          ],
        ),
      ),
      child: Column(
        children: [
          _personalCard(p),
          // 头部:标题 + 搜索 + 新建群。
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
                  child: Text(L10n.t('nav.home'), style: GlassText.headline(p)),
                ),
                GlassIconButton(
                  tooltip: L10n.t('devices.newGroup'),
                  icon: Icons.group_add_outlined,
                  size: 38,
                  iconSize: 19,
                  color: p.textSecondary,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => GroupCreatePage(engine: engine),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
            child: GestureDetector(
              onTap: _openSearch,
              child: Container(
                height: 36,
                decoration: BoxDecoration(
                  color: p.fieldFill,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: p.cardBorder, width: 0.8),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.search_rounded, size: 16, color: p.textMuted),
                    const SizedBox(width: 5),
                    Text(L10n.t('common.search'),
                        style: GlassText.label(p).copyWith(color: p.textMuted)),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: entries.isEmpty
                ? EmptyState(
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
                  )
                : ListView(
                    padding: const EdgeInsets.only(bottom: 12),
                    children: [
                      for (final (label, group) in _grouped(entries)) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
                          child: Text(
                            label,
                            style: GlassText.caption(p).copyWith(
                              color: p.textSecondary,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ),
                        for (final e in group)
                          _convTile(e, _activeKey == e.key && _tab == 0, p),
                      ],
                    ],
                  ),
          ),
        ],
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
    final isPhone = e.platform == 'android' || e.platform == 'ios';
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
          margin: const EdgeInsets.fromLTRB(10, 3, 10, 3),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: selected
                ? p.selectedRow
                : (hovered ? p.hoverRow : p.cardBottom),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected
                  ? p.accent.withValues(alpha: 0.45)
                  : p.cardBorder,
              width: 0.8,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: p.accent.withValues(alpha: 0.30),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: p.chipFill,
                      borderRadius: BorderRadius.circular(14),
                      image: img != null
                          ? DecorationImage(image: img, fit: BoxFit.cover)
                          : null,
                    ),
                    child: img == null
                        ? Icon(
                            e.isGroup
                                ? Icons.groups_outlined
                                : (isPhone
                                      ? Icons.smartphone
                                      : Icons.computer_outlined),
                            size: 21,
                            color: p.textSecondary,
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
                            style: GlassText.body(p)
                                .copyWith(fontWeight: FontWeight.w600),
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
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: p.isDark ? 0.07 : 0.42),
              Colors.white.withValues(alpha: p.isDark ? 0.03 : 0.22),
            ],
          ),
        ),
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

/// visionOS 式悬浮玻璃面板:大圆角 + 高光描边 + 深柔影,浮在极光上。
Widget _panel(GlassPalette p, {required Widget child}) {
  return Container(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(28),
      boxShadow: [
        BoxShadow(
          color: p.cardShadowSoft,
          blurRadius: 36,
          offset: const Offset(0, 16),
        ),
      ],
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: Stack(
        fit: StackFit.expand,
        children: [
          child,
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: p.cardBorder, width: 0.9),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// 面板入场:浮起 + 淡入(弹簧曲线),delay 做级联。
class _FloatIn extends StatelessWidget {
  const _FloatIn({required this.child, this.delayMs = 0});
  final Widget child;
  final int delayMs;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 640 + delayMs),
      curve: Interval(
        delayMs / (640 + delayMs),
        1,
        curve: const Cubic(0.22, 1.2, 0.36, 1),
      ),
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, 18 * (1 - t)),
          child: child,
        ),
      ),
      child: child,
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
