import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';

import '../avatar.dart';
import '../profile_setup.dart';
import '../theme/glass_tokens.dart';
import 'glass.dart';
import 'app_icon.dart';

/// 首页头(移动/桌面共用):个人渐变卡 + 快捷功能横滑。
/// 样式走当前原版皮肤体系(accent 渐变/玻璃),布局取 ui3 首页的丰富度。
class HomeQuickAction {
  const HomeQuickAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
}

/// 个人渐变卡:[shrink] 0=展开(头像昵称签名+徽章),1=收缩(紧凑行)。
class HomeProfileCard extends StatelessWidget {
  const HomeProfileCard({
    super.key,
    required this.engine,
    this.shrink = 0,
    this.onTap,
    this.onScan,
    this.onSearch,
    this.compact = false,
  });

  final LittleLawEngine engine;
  final double shrink;
  final VoidCallback? onTap;
  final VoidCallback? onScan;
  final VoidCallback? onSearch;

  /// 桌面左栏版:更矮,徽章一行小字。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final avatar = Avatars.imageOf(engine);
    final name = engine.identity.deviceName;
    final signature = ProfilePrefs.signature.value;
    final peers = engine.peers;
    final online = peers.where((e) => engine.isOnline(e.deviceId)).length;
    final avatarR = compact ? 26.0 : (34 - 12 * shrink);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: EdgeInsets.fromLTRB(16, compact ? 10 : 8, 16, 4),
        padding: EdgeInsets.fromLTRB(
          18,
          compact ? 14 : 18 - 6 * shrink,
          14,
          compact ? 14 : 16 - 6 * shrink,
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(p.accent, Colors.white, 0.10)!,
              p.accent,
              p.accentAlt,
            ],
            stops: const [0.0, 0.55, 1.0],
          ),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.45),
            width: 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: p.accent.withValues(alpha: 0.38),
              blurRadius: 26,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(2.5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.85),
                      width: 2,
                    ),
                  ),
                  child: CircleAvatar(
                    radius: avatarR,
                    backgroundColor: Colors.white.withValues(alpha: 0.25),
                    backgroundImage: avatar,
                    child: avatar == null
                        ? Text(
                            name.characters.firstOrNull ?? 'L',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: avatarR * 0.8,
                              fontWeight: FontWeight.w700,
                            ),
                          )
                        : null,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: compact ? 19 : 24 - 5 * shrink,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                      if (signature.isNotEmpty && shrink < 0.7)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            signature,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.85),
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (onScan != null)
                  _cardIconBtn(Icons.qr_code_scanner_rounded, onScan!),
                if (onSearch != null) ...[
                  const SizedBox(width: 8),
                  _cardIconBtn(Icons.search_rounded, onSearch!),
                ],
              ],
            ),
            if (shrink < 0.7) ...[
              SizedBox(height: compact ? 12 : 16),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _badge(Icons.lock_outline_rounded, '端到端加密'),
                    const SizedBox(width: 8),
                  _badge(
                    Icons.circle,
                    online > 0 ? '$online 台在线' : '设备离线',
                    dot: online > 0,
                  ),
                    const SizedBox(width: 8),
                    _badge(Icons.devices_other, '已配对 ${peers.length} 台'),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _cardIconBtn(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.20),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
        ),
        child: AppGlyph(icon, size: 19, color: Colors.white),
      ),
    );
  }

  Widget _badge(IconData icon, String label, {bool dot = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.32)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot)
            Container(
              width: 8,
              height: 8,
              decoration: const BoxDecoration(
                color: Color(0xFF4ADE80),
                shape: BoxShape.circle,
              ),
            )
          else
            AppGlyph(icon, size: 13, color: Colors.white),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// 快捷功能:单行横向滑动,露出下一个按钮的半个提示可滑,
/// 边缘渐隐 + 底部指示点。移动/桌面左栏共用。
class HomeQuickGrid extends StatefulWidget {
  const HomeQuickGrid({
    super.key,
    required this.actions,
    this.compact = false,
  });

  final List<HomeQuickAction> actions;
  final bool compact;

  @override
  State<HomeQuickGrid> createState() => _HomeQuickGridState();
}

class _HomeQuickGridState extends State<HomeQuickGrid> {
  final _controller = ScrollController();
  double _progress = 0; // 0..1 滚动进度,驱动指示点与边缘渐隐

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_controller.hasClients) return;
    final max = _controller.position.maxScrollExtent;
    final next = max <= 0 ? 0.0 : (_controller.offset / max).clamp(0.0, 1.0);
    if ((next - _progress).abs() > 0.01) {
      setState(() => _progress = next);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final actions = widget.actions;
    final compact = widget.compact;
    // 一屏露出约 4.5 个(桌面窄栏 3.5 个),半个按钮提示可左右滑。
    final visible = compact ? 3.5 : 4.5;
    final dots = (actions.length / visible.floor()).ceil().clamp(1, 4);
    final activeDot = dots <= 1
        ? 0
        : (_progress * (dots - 1)).round().clamp(0, dots - 1);
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 6, 0, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 10.0;
              const sidePad = 16.0;
              final itemWidth =
                  (constraints.maxWidth - sidePad - spacing * visible.ceil()) /
                  visible;
              return ShaderMask(
                shaderCallback: (rect) {
                  // 左缘滑过后渐隐,右缘未滑到底时渐隐。
                  final leftFade = _progress > 0.02 ? 0.06 : 0.0;
                  final rightFade = _progress < 0.98 ? 0.94 : 1.0;
                  return LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: const [
                      Colors.transparent,
                      Colors.black,
                      Colors.black,
                      Colors.transparent,
                    ],
                    stops: [0.0, leftFade, rightFade, 1.0],
                  ).createShader(rect);
                },
                blendMode: BlendMode.dstIn,
                child: SizedBox(
                  height: compact ? 88 : 98,
                  child: ListView.separated(
                    controller: _controller,
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: sidePad),
                    itemCount: actions.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(width: spacing),
                    itemBuilder: (context, i) {
                      final a = actions[i];
                      return GestureDetector(
                        onTap: a.onTap,
                        child: SizedBox(
                          width: itemWidth,
                          child: GlassContainer(
                            radius: 22,
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                AppIconTile(
                                  a.icon,
                                  size: compact ? 36 : 44,
                                  circle: true,
                                  color: a.color,
                                ),
                                const SizedBox(height: 7),
                                Text(
                                  a.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GlassText.caption(p).copyWith(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              );
            },
          ),
          if (dots > 1) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < dots; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == activeDot ? 16 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: i == activeDot
                          ? p.accent
                          : p.textMuted.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
