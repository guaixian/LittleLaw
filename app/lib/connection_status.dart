import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';

import 'globals.dart';
import 'theme/glass_tokens.dart';
import 'widgets/app_icon.dart';

/// 连接路径可视化:直连 / 远程直连(WebRTC) / 离线邮箱 / 离线队列。
/// 顶栏、首页徽章、设备行共用同一判定,保证状态一致。
enum LinkLabel { direct, remoteDirect, mailbox, offline }

LinkLabel linkLabelOf(LittleLawEngine engine, String peerId) {
  if (engine.isOnline(peerId)) return LinkLabel.direct;
  final rtc = rtcManager;
  if (rtc != null && rtc.isLinked(peerId)) return LinkLabel.remoteDirect;
  if (engine.linkKind(peerId) == PeerLinkKind.mailbox) {
    return LinkLabel.mailbox;
  }
  return LinkLabel.offline;
}

extension LinkLabelInfo on LinkLabel {
  String get text => switch (this) {
    LinkLabel.direct => '局域网直连',
    LinkLabel.remoteDirect => '远程直连',
    LinkLabel.mailbox => '离线邮箱',
    LinkLabel.offline => '离线 · 排队中',
  };

  String get shortText => switch (this) {
    LinkLabel.direct => '直连',
    LinkLabel.remoteDirect => '远程直连',
    LinkLabel.mailbox => '邮箱',
    LinkLabel.offline => '离线',
  };

  IconData get icon => switch (this) {
    LinkLabel.direct => Icons.lan_outlined,
    LinkLabel.remoteDirect => Icons.public,
    LinkLabel.mailbox => Icons.mark_email_unread_outlined,
    LinkLabel.offline => Icons.cloud_off_outlined,
  };

  Color color(GlassPalette p) => switch (this) {
    LinkLabel.direct => const Color(0xFF22C55E),
    LinkLabel.remoteDirect => const Color(0xFF2AABEE),
    LinkLabel.mailbox => const Color(0xFFF5A623),
    LinkLabel.offline => p.textMuted,
  };

  bool get isLive =>
      this == LinkLabel.direct || this == LinkLabel.remoteDirect;
}

/// 小胶囊状态徽章(设备行/顶栏副标题旁)。
class LinkBadge extends StatelessWidget {
  const LinkBadge({super.key, required this.label, this.compact = false});

  final LinkLabel label;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final c = label.color(p);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9,
        vertical: compact ? 2.5 : 4,
      ),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.withValues(alpha: 0.35), width: 0.7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: c, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            compact ? label.shortText : label.text,
            style: TextStyle(
              fontSize: compact ? 11 : 12,
              fontWeight: FontWeight.w600,
              color: c,
            ),
          ),
        ],
      ),
    );
  }
}

/// 断线重连提示条:离线/邮箱时在聊天顶部出现,恢复直连自动消失。
class ReconnectBanner extends StatelessWidget {
  const ReconnectBanner({super.key, required this.label});

  final LinkLabel label;

  @override
  Widget build(BuildContext context) {
    if (label.isLive) return const SizedBox.shrink();
    final p = GlassPalette.of(context);
    final c = label.color(p);
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 8, 14, 2),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: c.withValues(alpha: p.isDark ? 0.20 : 0.13),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.withValues(alpha: 0.35), width: 0.7),
      ),
      child: Row(
        children: [
          AppGlyph(label.icon, size: 17, color: c),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label == LinkLabel.mailbox
                  ? '对方离线,消息经加密邮箱兜底送达'
                  : '连接已断开,正在自动重连…消息先排队,恢复后补发',
              style: TextStyle(fontSize: 12.5, color: p.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}
