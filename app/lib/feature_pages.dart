import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'avatar.dart';
import 'chat_page.dart';
import 'connection_status.dart';
import 'feature_store.dart';
import 'globals.dart';
import 'media_bubble.dart';
import 'share_out.dart';
import 'theme/glass_tokens.dart';
import 'toast.dart';
import 'widgets/glass.dart';
import 'widgets/app_icon.dart';

/// 产品功能页面集(P0 设备中心/通知设置,P1 文件中心/收藏/剪贴板历史/
/// 文件夹管理,P2 本地 API/换机迁移/备份到 NAS)。统一玻璃样式+液态图标。

Widget _page(BuildContext context, String title, List<Widget> children) {
  return GlassScaffold(
    title: title,
    body: ListView(
      padding: const EdgeInsets.only(bottom: 40),
      children: children,
    ),
  );
}

Widget _group(GlassPalette p, String title, List<Widget> rows) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionHeader(title),
      GlassContainer(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        radius: 22,
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(children: rows),
      ),
    ],
  );
}

Widget _switchRow({
  required IconData icon,
  required Color color,
  required String title,
  String? subtitle,
  required bool value,
  required ValueChanged<bool>? onChanged,
}) {
  return GlassRow(
    icon: icon,
    iconColor: color,
    title: title,
    subtitle: subtitle,
    trailing: Switch(value: value, onChanged: onChanged),
    onTap: onChanged == null ? null : () => onChanged(!value),
  );
}

String _fmtTime(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  final hh = d.hour.toString().padLeft(2, '0');
  final mm = d.minute.toString().padLeft(2, '0');
  if (d.year == now.year && d.month == now.month && d.day == now.day) {
    return '$hh:$mm';
  }
  return '${d.month}/${d.day} $hh:$mm';
}

// ---------------------------------------------------------------- 设备中心

class DeviceCenterPage extends StatefulWidget {
  const DeviceCenterPage({super.key, required this.engine});

  final LittleLawEngine engine;

  @override
  State<DeviceCenterPage> createState() => _DeviceCenterPageState();
}

class _DeviceCenterPageState extends State<DeviceCenterPage> {
  StreamSubscription<EngineEvent>? _sub;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _sub = widget.engine.events.listen((_) {
      if (mounted) setState(() {});
    });
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine;
    final p = GlassPalette.of(context);
    final peers = engine.peers;
    final mine = peers.where((e) => engine.isSelfDevice(e.deviceId)).toList();
    final others = peers
        .where((e) => !engine.isSelfDevice(e.deviceId))
        .toList();
    final online = peers
        .where((e) => linkLabelOf(engine, e.deviceId).isLive)
        .length;
    return _page(context, '设备中心', [
      GlassPageTitle(
        title: '设备中心',
        subtitle: '已配对 ${peers.length} 台 · $online 台直连中',
      ),
      _group(p, '本机', [
        GlassRow(
          icon: Icons.smartphone,
          iconColor: p.accent,
          title: engine.identity.deviceName,
          subtitle: '设备 ID ${engine.identity.deviceId.substring(0, 8)}…',
          trailing: const LinkBadge(label: LinkLabel.direct, compact: true),
        ),
        GlassRow(
          icon: Icons.fingerprint,
          iconColor: const Color(0xFF9B5DE5),
          title: '本机安全码',
          subtitle: _groupFingerprint(engine.identity.fingerprint),
          chevron: true,
          onTap: () => _showSafetyCode(context, null),
        ),
      ]),
      if (mine.isNotEmpty)
        _group(p, '我的设备', [for (final peer in mine) _peerRow(p, peer)]),
      _group(p, '好友设备', [
        if (others.isEmpty)
          const GlassRow(
            icon: Icons.devices_other,
            title: '还没有好友设备',
            subtitle: '去发现页扫码配对',
          ),
        for (final peer in others) _peerRow(p, peer),
      ]),
      const SizedBox(height: 8),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Text(
          '安全码由双方证书指纹派生,当面或电话核对一致即可确认没有中间人。'
          '解除配对后双方信任关系与会话将移除。',
          style: GlassText.caption(p),
        ),
      ),
    ]);
  }

  Widget _peerRow(GlassPalette p, Peer peer) {
    final engine = widget.engine;
    final label = linkLabelOf(engine, peer.deviceId);
    final image = Avatars.imageOf(engine, peerId: peer.deviceId);
    return GlassRow(
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: p.accentTint,
        backgroundImage: image,
        child: image == null
            ? Text(
                peer.deviceName.characters.firstOrNull ?? '?',
                style: TextStyle(color: p.accent, fontWeight: FontWeight.w700),
              )
            : null,
      ),
      title: peer.deviceName,
      subtitle: [
        if (peer.deviceModel.isNotEmpty) peer.deviceModel,
        peer.platform,
        if (peer.lastSeenMs != null) '上次在线 ${_fmtTime(peer.lastSeenMs!)}',
      ].join(' · '),
      trailing: LinkBadge(label: label, compact: true),
      onTap: () => _peerSheet(peer),
    );
  }

  void _peerSheet(Peer peer) {
    final engine = widget.engine;
    showGlassDialog<void>(
      context: context,
      builder: (dialogContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            peer.deviceName,
            style: GlassText.headline(GlassPalette.of(context)),
          ),
          const SizedBox(height: 8),
          GlassRow(
            icon: Icons.chat_bubble_outline_rounded,
            title: '发消息',
            chevron: true,
            onTap: () {
              Navigator.of(dialogContext).pop();
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ChatPage(peer: peer, engine: engine),
                ),
              );
            },
          ),
          GlassRow(
            icon: Icons.fingerprint,
            iconColor: const Color(0xFF9B5DE5),
            title: '安全码核对',
            subtitle: 'PIN ${engine.pinFor(peer.certFingerprint)}',
            chevron: true,
            onTap: () {
              Navigator.of(dialogContext).pop();
              _showSafetyCode(context, peer);
            },
          ),
          GlassRow(
            icon: Icons.devices_other,
            title: engine.isSelfDevice(peer.deviceId) ? '取消标记为我的设备' : '标记为我的设备',
            subtitle: '我的设备之间自动镜像消息',
            onTap: () {
              engine.setSelfDevice(
                peer.deviceId,
                !engine.isSelfDevice(peer.deviceId),
              );
              Navigator.of(dialogContext).pop();
              setState(() {});
            },
          ),
          GlassRow(
            icon: Icons.link_off,
            title: '解除配对',
            danger: true,
            onTap: () async {
              Navigator.of(dialogContext).pop();
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('解除配对'),
                  content: Text(
                    '与 ${peer.deviceName} 解除配对?双方将删除全部聊天记录与信任关系。',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('解除'),
                    ),
                  ],
                ),
              );
              if (ok != true || !mounted) return;
              await engine.unpair(peer.deviceId);
              if (mounted) {
                setState(() {});
                showToast('已解除与 ${peer.deviceName} 的配对');
              }
            },
          ),
        ],
      ),
    );
  }

  void _showSafetyCode(BuildContext context, Peer? peer) {
    final engine = widget.engine;
    final fp = peer?.certFingerprint ?? engine.identity.fingerprint;
    final pin = peer == null ? null : engine.pinFor(peer.certFingerprint);
    showGlassDialog<void>(
      context: context,
      builder: (dialogContext) {
        final p = GlassPalette.of(dialogContext);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              peer == null ? '本机安全码' : '与 ${peer.deviceName} 核对',
              style: GlassText.headline(p),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
              ),
              child: QrImageView(data: fp, size: 180),
            ),
            const SizedBox(height: 14),
            if (pin != null)
              Text(
                '核对 PIN:$pin',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: p.accent,
                  letterSpacing: 2,
                ),
              ),
            const SizedBox(height: 8),
            SelectableText(
              _groupFingerprint(fp),
              textAlign: TextAlign.center,
              style: GlassText.caption(p).copyWith(fontFamily: 'monospace'),
            ),
            const SizedBox(height: 8),
            Text(
              '让对方扫码或报出 PIN,一致即证明端到端加密无中间人。',
              textAlign: TextAlign.center,
              style: GlassText.caption(p),
            ),
          ],
        );
      },
    );
  }
}

String _groupFingerprint(String fp) {
  final clean = fp.replaceAll(RegExp(r'[^0-9a-fA-F]'), '').toUpperCase();
  final parts = <String>[];
  for (var i = 0; i < clean.length && i < 64; i += 4) {
    parts.add(clean.substring(i, min(i + 4, clean.length)));
  }
  return parts.join(' ');
}

// ---------------------------------------------------------------- 文件中心

class FileCenterPage extends StatefulWidget {
  const FileCenterPage({super.key, required this.engine});

  final LittleLawEngine engine;

  @override
  State<FileCenterPage> createState() => _FileCenterPageState();
}

class _FileCenterPageState extends State<FileCenterPage> {
  final _progress = <String, TransferProgress>{};
  final _speed = <String, String>{};
  final _lastSample = <String, (int, int)>{};
  StreamSubscription<TransferProgress>? _sub;
  int _tab = 0; // 0全部 1图片 2视频 3文件 4语音

  @override
  void initState() {
    super.initState();
    _sub = widget.engine.transferProgress.listen((tp) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final last = _lastSample[tp.fileId];
      if (last != null && now > last.$2) {
        final bps = (tp.doneBytes - last.$1) * 1000 / (now - last.$2);
        if (bps > 0) _speed[tp.fileId] = '${formatBytes(bps.round())}/s';
      }
      _lastSample[tp.fileId] = (tp.doneBytes, now);
      if (mounted) setState(() => _progress[tp.fileId] = tp);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine;
    final p = GlassPalette.of(context);
    final stats = engine.fileStorageStats();
    var files = engine.listFileMessages();
    files = files.where((m) {
      return switch (_tab) {
        1 => m.kind == Message.kindImage,
        2 => m.kind == Message.kindVideo,
        3 => m.kind == Message.kindFile,
        4 => m.kind == Message.kindVoice,
        _ => true,
      };
    }).toList();
    final active = _progress.values
        .where((t) => t.state == TransferProgress.stateRunning)
        .toList();
    return _page(context, '文件中心', [
      GlassPageTitle(
        title: '文件中心',
        subtitle:
            '已存 ${stats.count} 个文件 · 占用 ${formatBytes(stats.bytes)}',
      ),
      _group(p, '存储', [
        GlassRow(
          icon: Icons.storage_outlined,
          iconColor: const Color(0xFFF5A623),
          title: '本地文件占用',
          subtitle: '${stats.count} 个 · ${formatBytes(stats.bytes)}',
          trailing: TextButton(
            onPressed: _cleanup,
            child: const Text('清理已收文件'),
          ),
        ),
        GlassRow(
          icon: Icons.folder_outlined,
          iconColor: const Color(0xFF2AABEE),
          title: '数据目录',
          subtitle: engine.dataDir,
        ),
      ]),
      if (active.isNotEmpty)
        _group(p, '传输中', [
          for (final tp in active)
            GlassRow(
              icon: tp.direction == TransferProgress.directionSend
                  ? Icons.upload_outlined
                  : Icons.download_outlined,
              iconColor: p.accent,
              title: tp.fileName,
              subtitle:
                  '${formatBytes(tp.doneBytes)} / ${formatBytes(tp.totalBytes)}'
                  '${_speed[tp.fileId] != null ? ' · ${_speed[tp.fileId]}' : ''}'
                  '${tp.via == 'envelope' ? ' · 中继传输' : tp.via == 'grpc' ? ' · 直连传输' : ''}',
              trailing: SizedBox(
                width: 34,
                height: 34,
                child: CircularProgressIndicator(
                  value: tp.totalBytes > 0
                      ? tp.doneBytes / tp.totalBytes
                      : null,
                  strokeWidth: 3,
                  color: p.accent,
                ),
              ),
            ),
        ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Wrap(
          spacing: 8,
          children: [
            for (final (i, label) in ['全部', '图片', '视频', '文件', '语音'].indexed)
              ChoiceChip(
                label: Text(label),
                selected: _tab == i,
                onSelected: (_) => setState(() => _tab = i),
              ),
          ],
        ),
      ),
      _group(p, '已收 / 已发文件', [
        if (files.isEmpty)
          const GlassRow(icon: Icons.folder_open_outlined, title: '还没有文件'),
        for (final m in files.take(100)) _fileRow(p, m),
      ]),
    ]);
  }

  Widget _fileRow(GlassPalette p, Message m) {
    final engine = widget.engine;
    final failError = _progress[m.fileId]?.error;
    final stateText = switch (m.fileState) {
      Message.fileStateDone => '已完成',
      Message.fileStateTransferring => '传输中',
      Message.fileStateFailed =>
        (failError?.isNotEmpty ?? false)
            ? '失败:$failError · 点按重试'
            : '失败 · 点按重试',
      _ => '待下载 · 点按拉取',
    };
    return GlassRow(
      icon: switch (m.kind) {
        Message.kindImage => Icons.image_outlined,
        Message.kindVideo => Icons.videocam_outlined,
        Message.kindVoice => Icons.mic_none_rounded,
        _ => Icons.insert_drive_file_outlined,
      },
      iconColor: switch (m.kind) {
        Message.kindImage => const Color(0xFF0EBB9C),
        Message.kindVideo => const Color(0xFF9B5DE5),
        Message.kindVoice => const Color(0xFFFF2D78),
        _ => const Color(0xFFF5A623),
      },
      title: m.fileName ?? '文件',
      subtitle:
          '${formatBytes(m.fileSize ?? 0)} · $stateText · ${_fmtTime(m.createdAtMs)}',
      onTap: () async {
        if (m.fileState == Message.fileStateDone && m.filePath != null) {
          final plain = await engine.plaintextPathFor(m);
          if (Platform.isAndroid) {
            await ShareOut.openWithOther(plain);
          } else if (Platform.isWindows ||
              Platform.isMacOS ||
              Platform.isLinux) {
            await ShareOut.revealInFolder(plain);
          } else {
            showToast('该平台暂不支持直接打开,可在聊天里长按分享');
          }
        } else {
          final peerId = m.convId.startsWith('g:')
              ? m.senderId
              : engine.peers
                    .where(
                      (e) =>
                          Store.convIdFor(engine.identity.deviceId, e.deviceId) ==
                          m.convId,
                    )
                    .map((e) => e.deviceId)
                    .firstOrNull;
          if (peerId != null) {
            unawaited(engine.receiveFile(peerId, m));
            showToast('开始拉取 ${m.fileName}');
          } else {
            showToast('发送者已不在联系人中,无法拉取该文件', type: ToastType.info);
          }
        }
      },
    );
  }

  Future<void> _cleanup() async {
    final engine = widget.engine;
    var removed = 0;
    var freed = 0;
    for (final m in engine.listFileMessages()) {
      if (m.fileState == Message.fileStateDone && m.filePath != null) {
        try {
          final f = File(m.filePath!);
          if (await f.exists()) {
            freed += await f.length();
            await f.delete();
            removed++;
          }
        } catch (_) {}
      }
    }
    if (mounted) {
      setState(() {});
      showToast('已清理 $removed 个文件,释放 ${formatBytes(freed)}');
    }
  }
}

// ---------------------------------------------------------------- 收藏

class FavoritesPage extends StatelessWidget {
  const FavoritesPage({super.key, required this.engine, this.onOpenConv});

  final LittleLawEngine engine;
  final void Function(String convKey, String msgId)? onOpenConv;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return ValueListenableBuilder<List<FavoriteItem>>(
      valueListenable: FeatureStore.favorites,
      builder: (context, favs, _) => _page(context, '收藏', [
        GlassPageTitle(title: '收藏', subtitle: '稍后看 · ${favs.length} 条'),
        _group(p, '已收藏', [
          if (favs.isEmpty)
            const GlassRow(
              icon: Icons.bookmark_border,
              title: '还没有收藏',
              subtitle: '长按消息 → 收藏',
            ),
          for (final f in favs)
            GlassRow(
              icon: switch (f.kind) {
                Message.kindImage => Icons.image_outlined,
                Message.kindVideo => Icons.videocam_outlined,
                Message.kindFile => Icons.insert_drive_file_outlined,
                Message.kindVoice => Icons.mic_none_rounded,
                _ => Icons.bookmark,
              },
              iconColor: const Color(0xFFF5A623),
              title: f.preview.isEmpty ? f.title : f.preview,
              subtitle: '${f.title} · ${_fmtTime(f.atMs)}',
              chevron: true,
              onTap: () {
                if (onOpenConv != null) {
                  onOpenConv!(f.convKey, f.msgId);
                  return;
                }
                // 默认直接打开会话并定位(旧版回调从未传入,点了无反应)。
                final group = engine.groupById(f.convKey);
                final peer = group != null
                    ? peerForGroupChat(engine, group)
                    : engine.peerById(f.convKey);
                if (peer == null) {
                  showToast('该会话已不存在(可能已解除配对)', type: ToastType.info);
                  return;
                }
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ChatPage(
                      peer: peer,
                      engine: engine,
                      group: group,
                      highlightMsgId: f.msgId,
                    ),
                  ),
                );
              },
              onLongPress: () => FeatureStore.toggleFavorite(f),
            ),
        ]),
      ]),
    );
  }
}

// ---------------------------------------------------------------- 剪贴板历史

class ClipboardHistoryPage extends StatelessWidget {
  const ClipboardHistoryPage({super.key, this.onSend});

  final void Function(String text)? onSend;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return ValueListenableBuilder<List<String>>(
      valueListenable: FeatureStore.clipboardHistory,
      builder: (context, items, _) => _page(context, '剪贴板历史', [
        GlassPageTitle(
          title: '剪贴板历史',
          subtitle: '本机与同步收到的剪贴板文本(最近 50 条)',
          actions: [
            if (items.isNotEmpty)
              TextButton(
                onPressed: FeatureStore.clearClipboardHistory,
                child: const Text('清空'),
              ),
          ],
        ),
        _group(p, '历史', [
          if (items.isEmpty)
            const GlassRow(
              icon: Icons.content_paste_rounded,
              title: '暂无记录',
              subtitle: '同步或复制文本后会出现在这里',
            ),
          for (final t in items)
            GlassRow(
              icon: Icons.content_paste_rounded,
              iconColor: const Color(0xFF5AC8FA),
              title: t,
              subtitle: '${t.length} 字',
              trailing: const AppGlyph(Icons.copy_outlined, size: 18),
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: t));
                showToast('已复制到剪贴板');
              },
              onLongPress: onSend == null ? null : () => onSend!(t),
            ),
        ]),
      ]),
    );
  }
}

// ---------------------------------------------------------------- 通知设置

class NotificationSettingsPage extends StatefulWidget {
  const NotificationSettingsPage({super.key, required this.engine});

  final LittleLawEngine engine;

  @override
  State<NotificationSettingsPage> createState() =>
      _NotificationSettingsPageState();
}

class _NotificationSettingsPageState extends State<NotificationSettingsPage> {
  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final engine = widget.engine;
    return _page(context, '通知与免打扰', [
      const GlassPageTitle(title: '通知与免打扰', subtitle: '本地通知 + 推送唤醒'),
      _group(p, '通知', [
        _switchRow(
          icon: Icons.notifications_outlined,
          color: const Color(0xFFFF2D78),
          title: '消息通知',
          subtitle: '新消息提示音与震动(后台经推送唤醒拉取)',
          value: FeatureStore.notifyEnabled.value,
          onChanged: (v) async {
            await FeatureStore.setNotify(v);
            setState(() {});
          },
        ),
      ]),
      _group(p, '免打扰', [
        _switchRow(
          icon: Icons.do_not_disturb_on_outlined,
          color: const Color(0xFF9B5DE5),
          title: '定时免打扰',
          subtitle: FeatureStore.inDndNow ? '当前处于免打扰时段' : '时段内静默,角标照常累计',
          value: FeatureStore.dndEnabled.value,
          onChanged: (v) async {
            await FeatureStore.setDnd(v);
            setState(() {});
          },
        ),
        GlassRow(
          icon: Icons.schedule,
          iconColor: const Color(0xFF9B5DE5),
          title: '免打扰时段',
          subtitle:
              '${FeatureStore.dndStartHour.value}:00 – ${FeatureStore.dndEndHour.value}:00',
          chevron: true,
          onTap: _pickDndHours,
        ),
      ]),
      _group(p, '会话免打扰', [
        if (engine.peers.isEmpty && engine.groups.isEmpty)
          const GlassRow(icon: Icons.chat_bubble_outline_rounded, title: '暂无会话'),
        for (final peer in engine.peers)
          _switchRow(
            icon: Icons.notifications_off_outlined,
            color: p.textMuted,
            title: peer.deviceName,
            value: FeatureStore.mutedConvs.value.contains(peer.deviceId),
            onChanged: (_) async {
              await FeatureStore.toggleMuted(peer.deviceId);
              setState(() {});
            },
          ),
        for (final g in engine.groups)
          _switchRow(
            icon: Icons.groups_outlined,
            color: p.textMuted,
            title: g.name,
            value: FeatureStore.mutedConvs.value.contains(g.id),
            onChanged: (_) async {
              await FeatureStore.toggleMuted(g.id);
              setState(() {});
            },
          ),
      ]),
    ]);
  }

  Future<void> _pickDndHours() async {
    var start = FeatureStore.dndStartHour.value;
    var end = FeatureStore.dndEndHour.value;
    await showGlassDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('免打扰时段', style: GlassText.headline(GlassPalette.of(context))),
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('开始'),
                Expanded(
                  child: Slider(
                    value: start.toDouble(),
                    min: 0,
                    max: 23,
                    divisions: 23,
                    label: '$start:00',
                    onChanged: (v) => setLocal(() => start = v.round()),
                  ),
                ),
                Text('$start:00'),
              ],
            ),
            Row(
              children: [
                const Text('结束'),
                Expanded(
                  child: Slider(
                    value: end.toDouble(),
                    min: 0,
                    max: 23,
                    divisions: 23,
                    label: '$end:00',
                    onChanged: (v) => setLocal(() => end = v.round()),
                  ),
                ),
                Text('$end:00'),
              ],
            ),
            const SizedBox(height: 8),
            GlassButton(
              label: '保存',
              onPressed: () async {
                await FeatureStore.setDndHours(start, end);
                if (dialogContext.mounted) Navigator.of(dialogContext).pop();
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 文件夹管理

class FolderManagePage extends StatefulWidget {
  const FolderManagePage({super.key, required this.engine});

  final LittleLawEngine engine;

  @override
  State<FolderManagePage> createState() => _FolderManagePageState();
}

class _FolderManagePageState extends State<FolderManagePage> {
  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return ValueListenableBuilder<List<CustomFolder>>(
      valueListenable: FeatureStore.folders,
      builder: (context, folders, _) => _page(context, '文件夹', [
        GlassPageTitle(
          title: '聊天文件夹',
          subtitle: '自定义分组,首页标签条中切换',
          actions: [
            TextButton(onPressed: () => _editFolder(null), child: const Text('新建')),
          ],
        ),
        _group(p, '我的文件夹', [
          if (folders.isEmpty)
            const GlassRow(
              icon: Icons.folder_outlined,
              title: '还没有自定义文件夹',
              subtitle: '如「家人」「工作设备」',
            ),
          for (final (i, f) in folders.indexed)
            GlassRow(
              icon: Icons.folder_outlined,
              iconColor: const Color(0xFF5C7CFA),
              title: f.name,
              subtitle: '${f.convKeys.length} 个会话',
              chevron: true,
              onTap: () => _editFolder(i),
            ),
        ]),
      ]),
    );
  }

  Future<void> _editFolder(int? index) async {
    final engine = widget.engine;
    final existing = index == null ? null : FeatureStore.folders.value[index];
    final nameCtl = TextEditingController(text: existing?.name ?? '');
    final selected = {...?existing?.convKeys};
    await showGlassDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              existing == null ? '新建文件夹' : '编辑文件夹',
              style: GlassText.headline(GlassPalette.of(context)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: nameCtl,
              decoration: const InputDecoration(hintText: '文件夹名称'),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 300),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final peer in engine.peers)
                    CheckboxListTile(
                      dense: true,
                      title: Text(peer.deviceName),
                      value: selected.contains(peer.deviceId),
                      onChanged: (v) => setLocal(() {
                        if (v == true) {
                          selected.add(peer.deviceId);
                        } else {
                          selected.remove(peer.deviceId);
                        }
                      }),
                    ),
                  for (final g in engine.groups)
                    CheckboxListTile(
                      dense: true,
                      title: Text('群 · ${g.name}'),
                      value: selected.contains(g.id),
                      onChanged: (v) => setLocal(() {
                        if (v == true) {
                          selected.add(g.id);
                        } else {
                          selected.remove(g.id);
                        }
                      }),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (existing != null)
                  TextButton(
                    onPressed: () async {
                      final next = [...FeatureStore.folders.value]
                        ..removeAt(index!);
                      await FeatureStore.saveFolders(next);
                      if (dialogContext.mounted) {
                        Navigator.of(dialogContext).pop();
                      }
                    },
                    child: const Text('删除', style: TextStyle(color: Colors.red)),
                  ),
                const Spacer(),
                GlassButton(
                  label: '保存',
                  onPressed: () async {
                    final name = nameCtl.text.trim();
                    if (name.isEmpty) return;
                    final next = [...FeatureStore.folders.value];
                    final folder = CustomFolder(name: name, convKeys: selected);
                    if (index == null) {
                      next.add(folder);
                    } else {
                      next[index] = folder;
                    }
                    await FeatureStore.saveFolders(next);
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- P2 页面

class LocalApiSettingsPage extends StatefulWidget {
  const LocalApiSettingsPage({super.key});

  @override
  State<LocalApiSettingsPage> createState() => _LocalApiSettingsPageState();
}

class _LocalApiSettingsPageState extends State<LocalApiSettingsPage> {
  String _newToken() {
    final r = Random.secure();
    return List.generate(
      32,
      (_) => '0123456789abcdef'[r.nextInt(16)],
    ).join();
  }

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final token = FeatureStore.localApiToken.value;
    return _page(context, '本地 API / 机器人', [
      const GlassPageTitle(
        title: '本地 API / 机器人',
        subtitle: '供本机脚本与 AI 助手接入(预留)',
      ),
      _group(p, '本地 API', [
        _switchRow(
          icon: Icons.api_outlined,
          color: const Color(0xFF0EBB9C),
          title: '启用本地 API',
          subtitle: '仅监听 127.0.0.1,Token 鉴权',
          value: FeatureStore.localApiEnabled.value,
          onChanged: (v) async {
            await FeatureStore.setLocalApi(
              v,
              token: token.isEmpty ? _newToken() : null,
            );
            setState(() {});
          },
        ),
        GlassRow(
          icon: Icons.key_outlined,
          iconColor: const Color(0xFFF5A623),
          title: '访问 Token',
          subtitle: token.isEmpty ? '未生成' : '${token.substring(0, 8)}…${token.substring(token.length - 4)}',
          trailing: Wrap(
            spacing: 4,
            children: [
              TextButton(
                onPressed: token.isEmpty
                    ? null
                    : () async {
                        await Clipboard.setData(ClipboardData(text: token));
                        showToast('Token 已复制');
                      },
                child: const Text('复制'),
              ),
              TextButton(
                onPressed: () async {
                  await FeatureStore.setLocalApi(
                    FeatureStore.localApiEnabled.value,
                    token: _newToken(),
                  );
                  setState(() {});
                },
                child: const Text('重置'),
              ),
            ],
          ),
        ),
        const GlassRow(
          icon: Icons.webhook_outlined,
          iconColor: Color(0xFF9B5DE5),
          title: 'Webhook',
          subtitle: '新消息回调到本机地址(随 API 服务上线)',
        ),
        const GlassRow(
          icon: Icons.smart_toy_outlined,
          iconColor: Color(0xFF2AABEE),
          title: 'AI 助手接入',
          subtitle: '自带 Key,经本地 API 收发(预留)',
        ),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
        child: Text(
          '说明:开关与 Token 已持久化;HTTP 服务本体尚未内嵌,'
          '启用后暂不会监听端口,避免误暴露。',
          style: GlassText.caption(p),
        ),
      ),
    ]);
  }
}

class MigrationWizardPage extends StatefulWidget {
  const MigrationWizardPage({super.key, required this.engine});

  final LittleLawEngine engine;

  @override
  State<MigrationWizardPage> createState() => _MigrationWizardPageState();
}

class _MigrationWizardPageState extends State<MigrationWizardPage> {
  int _step = 0;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final steps = [
      ('在旧设备创建加密备份', '设置 → 服务器设置 → 备份与恢复,设置口令并保存备份文件。'),
      ('把备份文件传到新设备', '可用 LittleLaw 文件传输、数据线或 NAS,文件已口令加密。'),
      ('在新设备恢复', '首次启动或设置 → 恢复备份,输入口令。身份沿用,好友无需重新配对。'),
      ('核对安全码', '恢复后到设备中心逐台核对安全码,确认身份未被冒用。'),
    ];
    return _page(context, '换机迁移', [
      const GlassPageTitle(title: '换机迁移向导', subtitle: '身份与聊天记录一起搬走'),
      _group(p, '步骤', [
        for (final (i, s) in steps.indexed)
          GlassRow(
            leading: AppIconTile(
              i < _step
                  ? Icons.check_rounded
                  : Icons.looks_one_outlined,
              size: 30,
              circle: true,
              color: i <= _step ? p.accent : p.textMuted,
            ),
            title: '${i + 1}. ${s.$1}',
            subtitle: s.$2,
            onTap: () => setState(() => _step = i),
          ),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: GlassButton(
          label: _step >= steps.length - 1 ? '完成' : '下一步',
          onPressed: () {
            if (_step < steps.length - 1) {
              setState(() => _step++);
            } else {
              Navigator.of(context).pop();
            }
          },
        ),
      ),
    ]);
  }
}

class BackupNasPage extends StatefulWidget {
  const BackupNasPage({super.key, required this.engine});

  final LittleLawEngine engine;

  @override
  State<BackupNasPage> createState() => _BackupNasPageState();
}

class _BackupNasPageState extends State<BackupNasPage> {
  String? _dir;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) setState(() => _dir = prefs.getString('backup_nas_dir'));
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return _page(context, '备份到文件 / NAS', [
      const GlassPageTitle(
        title: '加密备份到文件 / NAS',
        subtitle: '选择目录后在设置页创建备份时写入',
      ),
      _group(p, '目标目录', [
        GlassRow(
          icon: Icons.folder_outlined,
          iconColor: const Color(0xFFF5A623),
          title: _dir ?? '尚未选择',
          subtitle: '支持本地目录与已挂载的 NAS/SMB 路径',
          chevron: true,
          onTap: () async {
            final dir = await FilePicker.getDirectoryPath();
            if (dir != null) {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('backup_nas_dir', dir);
              if (mounted) setState(() => _dir = dir);
            }
          },
        ),
        GlassRow(
          icon: Icons.lock_outline_rounded,
          iconColor: const Color(0xFF0EBB9C),
          title: '口令加密',
          subtitle: '备份文件经口令加密,存 NAS 也无需信任存储方',
        ),
        GlassRow(
          icon: Icons.restore_outlined,
          iconColor: const Color(0xFF2AABEE),
          title: '恢复演练',
          subtitle: '建议定期在另一台设备试恢复一次,确认口令可用',
        ),
      ]),
      if (_dir != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Text(
            '已选目录:$_dir\n创建备份入口:设置 → 服务器设置 → 备份与恢复,保存时选择此目录。',
            style: GlassText.caption(p),
          ),
        ),
    ]);
  }
}

class DesktopDaemonSettingsPage extends StatefulWidget {
  const DesktopDaemonSettingsPage({super.key});

  @override
  State<DesktopDaemonSettingsPage> createState() =>
      _DesktopDaemonSettingsPageState();
}

class _DesktopDaemonSettingsPageState extends State<DesktopDaemonSettingsPage> {
  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final desktop =
        Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    return _page(context, '桌面常驻', [
      GlassPageTitle(
        title: '桌面常驻',
        subtitle: desktop ? '托盘常驻,关窗不断线' : '仅桌面端可用',
      ),
      _group(p, '常驻', [
        _switchRow(
          icon: Icons.inbox_outlined,
          color: const Color(0xFF5C7CFA),
          title: '关闭窗口最小化到托盘',
          subtitle: '保持连接与消息接收,托盘图标恢复窗口',
          value: FeatureStore.trayEnabled.value,
          onChanged: desktop
              ? (v) async {
                  await FeatureStore.setTray(v);
                  setState(() {});
                }
              : null,
        ),
        _switchRow(
          icon: Icons.power_settings_new,
          color: const Color(0xFF0EBB9C),
          title: '开机自启',
          subtitle: '登录后自动启动并常驻托盘',
          value: FeatureStore.launchAtLogin.value,
          onChanged: desktop
              ? (v) async {
                  await FeatureStore.setLaunchAtLogin(v);
                  setState(() {});
                }
              : null,
        ),
        const GlassRow(
          icon: Icons.keyboard_outlined,
          iconColor: Color(0xFF9B5DE5),
          title: '全局快捷键',
          subtitle: 'Ctrl/Cmd+K 搜索 · Ctrl/Cmd+1~4 切页(应用内)',
        ),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
        child: Text(
          '说明:偏好已保存;托盘与自启的系统级注册需桌面壳配合,'
          '当前构建未内嵌托盘插件时开关仅记录偏好。',
          style: GlassText.caption(p),
        ),
      ),
    ]);
  }
}
