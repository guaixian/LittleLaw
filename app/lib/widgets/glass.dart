import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kDebugMode, kIsWeb, TargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

import '../theme/glass_tokens.dart';

/// ---------------------------------------------------------------------------
/// 液态玻璃组件库
///
/// 规则(页面迁移必须遵守):
///  * 滚动列表里的卡片一律 flat(不做 BackdropFilter);
///  * 每屏最多一个实时模糊层(导航 / AppBar / Sheet 三者择一为主);
///  * 颜色/字号/圆角/间距全部取自 token,禁止裸写;
///  * 不使用水波纹;按压只做 0.985 缩放 + 触感反馈。
/// ---------------------------------------------------------------------------

/// 页面背景:极光(aurora)——冷调蓝紫青渐变 + 四团光晕缓慢漂移,
/// 玻璃卡浮在其上透出色彩。漂移周期 28s、幅度小,不抢内容;
/// 降低特效/测试环境下静止(测试环境静止避免 pumpAndSettle 永不收敛)。
class GlassBackground extends StatefulWidget {
  const GlassBackground({super.key, this.child, this.repaint = true});

  final Widget? child;
  final bool repaint;

  @override
  State<GlassBackground> createState() => _GlassBackgroundState();
}

class _GlassBackgroundState extends State<GlassBackground>
    with SingleTickerProviderStateMixin {
  // debug(含 widget test)下静止:无限漂移动画会让 pumpAndSettle
  // 永不收敛;profile/release 正常流动。
  static const _animate = !kDebugMode;
  late final AnimationController _drift = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 28),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = GlassEffectsScope.reducedOf(context) ||
        MediaQuery.disableAnimationsOf(context);
    if (reduced || !_animate) {
      _drift.stop();
    } else if (!_drift.isAnimating) {
      _drift.repeat();
    }
  }

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    Widget bg = DecoratedBox(
      decoration: BoxDecoration(gradient: p.backgroundGradient),
      child: AnimatedBuilder(
        animation: _drift,
        builder: (context, child) {
          final t = _drift.value * math.pi * 2;
          Alignment drift(double x, double y, double phase, double amp) =>
              Alignment(x + math.sin(t + phase) * amp,
                  y + math.cos(t * 0.8 + phase) * amp);
          return Stack(
            fit: StackFit.expand,
            children: [
              _blob(p.blobBlue, drift(-1.05, -0.95, 0, 0.16), 0.92),
              _blob(p.blobPurple, drift(1.15, -0.45, 2.1, 0.14), 0.82),
              _blob(p.blobPink, drift(0.65, 1.15, 4.2, 0.15), 0.82),
              _blob(
                const Color(0xFF22D3EE).withValues(alpha: p.isDark ? 0.30 : 0.24),
                drift(-0.85, 0.85, 1.2, 0.12),
                0.8,
              ),
              ?child,
            ],
          );
        },
        child: widget.child,
      ),
    );
    if (widget.repaint) bg = RepaintBoundary(child: bg);
    return bg;
  }

  Widget _blob(Color color, Alignment align, double scale) {
    return Align(
      alignment: align,
      child: FractionallySizedBox(
        widthFactor: scale,
        heightFactor: scale,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [color, color.withValues(alpha: 0)],
              stops: const [0, 0.72],
            ),
          ),
        ),
      ),
    );
  }
}

/// 玻璃面基座。[blur] 仅在需要实时折射的浮层(导航/Sheet/AppBar)打开。
class GlassContainer extends StatelessWidget {
  const GlassContainer({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.radius = GlassRadius.card,
    this.blur = false,
    this.tint,
    this.gradient,
    this.border = true,
    this.borderColor,
    this.shadow = true,
    this.width,
    this.height,
    this.alignment,
    this.clip = true,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double radius;
  final bool blur;

  /// 在玻璃面上叠一层色调(如 accent tint 的选中卡)。
  final Color? tint;
  final Gradient? gradient;
  final bool border;
  final Color? borderColor;
  final bool shadow;
  final double? width;
  final double? height;
  final AlignmentGeometry? alignment;
  final bool clip;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final reduced = GlassEffectsScope.reducedOf(context);
    final useBlur = blur && !reduced;
    final br = BorderRadius.circular(radius);

    Widget core;
    // Flutter GPU(真折射)目前只在 Apple 平台与 Android 上可用;Windows/
    // Linux/Web 上包内会退回 FakeGlass,而 FakeGlass 在桌面端有采样色带
    // 瑕疵。桌面端继续用成熟的 BackdropFilter 玻璃面(与上一版视觉一致),
    // 移动端/Apple 桌面端走真实液态玻璃。
    final nativeGlass =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS);

    if (useBlur && clip && nativeGlass) {
      // 真·液态玻璃:由 liquid_glass_renderer 完成折射/霜化/高光/描边。
      final shape = radius <= 0.5
          ? const LiquidRoundedRectangle(borderRadius: 0)
          : radius >= 60
          ? const LiquidOval()
          : LiquidRoundedSuperellipse(borderRadius: radius);
      core = LiquidGlass.withOwnLayer(
        shape: shape,
        settings: p.isDark
            ? LiquidGlassSettings.ios27RegularDark(tintAmount: 0.18)
            : LiquidGlassSettings.ios27RegularLight(tintAmount: 0.18),
        appearance: LiquidGlassAppearance.ios27Regular(
          brightness: p.brightness,
          tint: (tint ?? p.cardTop).withValues(alpha: p.isDark ? 0.08 : 0.10),
        ),
        child: Container(
          width: width,
          height: height,
          alignment: alignment,
          padding: padding,
          child: child,
        ),
      );
    } else {
      LinearGradient grad;
      if (gradient is LinearGradient) {
        grad = gradient as LinearGradient;
      } else {
        grad = p.cardGradient;
      }
      if (tint != null) {
        grad = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.alphaBlend(tint!, grad.colors.first),
            Color.alphaBlend(tint!, grad.colors.last),
          ],
        );
      }
      // 桌面回退:实时模糊 + 半透明玻璃面(非 nativeGlass 时才有 useBlur)。
      final gradientColors = useBlur
          ? [
              Color.alphaBlend(
                p.blurVeil.withValues(alpha: 0.72),
                grad.colors.first,
              ),
              Color.alphaBlend(
                p.blurVeil.withValues(alpha: 0.72),
                grad.colors.last,
              ),
            ]
          : grad.colors;
      Widget panel = Container(
        width: width,
        height: height,
        alignment: alignment,
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: br,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: gradientColors,
          ),
          border: border
              ? Border.all(
                  color:
                      borderColor ??
                      (useBlur
                          ? p.cardBorder.withValues(alpha: 0.7)
                          : p.cardBorder),
                  width: 0.8,
                )
              : null,
        ),
        // 顶部镜面高光:玻璃的标志性反光带,上缘亮、下渐隐。
        foregroundDecoration: BoxDecoration(
          borderRadius: br,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: p.isDark ? 0.10 : 0.34),
              Colors.white.withValues(alpha: 0),
            ],
            stops: const [0, 0.42],
          ),
        ),
        child: child,
      );
      if (useBlur && clip) {
        panel = ClipRRect(
          borderRadius: br,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: panel,
          ),
        );
      }
      core = panel;
    }

    final shadows = (!reduced && shadow)
        ? [
            BoxShadow(
              color: p.cardShadowSoft,
              blurRadius: 28,
              offset: const Offset(0, 10),
            ),
            BoxShadow(
              color: p.cardShadowTight,
              blurRadius: 3,
              offset: const Offset(0, 1),
            ),
          ]
        : null;

    Widget outer = Container(
      decoration: BoxDecoration(borderRadius: br, boxShadow: shadows),
      child: core,
    );
    if (margin != null) {
      outer = Padding(padding: margin!, child: outer);
    }
    return outer;
  }
}

/// 可点击的玻璃卡:按压缩放 0.985,无水波纹。
class GlassCard extends StatefulWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.padding = const EdgeInsets.all(GlassSpace.lg),
    this.margin,
    this.radius = GlassRadius.card,
    this.tint,
    this.blur = false,
    this.shadow = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double radius;
  final Color? tint;
  final bool blur;
  final bool shadow;

  @override
  State<GlassCard> createState() => _GlassCardState();
}

class _GlassCardState extends State<GlassCard> {
  bool _pressed = false;
  bool _hovered = false;

  void _setPressed(bool v) {
    if (_pressed == v) return;
    setState(() => _pressed = v);
  }

  void _setHovered(bool v) {
    if (_hovered == v) return;
    setState(() => _hovered = v);
  }

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final interactive = widget.onTap != null || widget.onLongPress != null;
    return MouseRegion(
      cursor: interactive ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: interactive ? (_) => _setHovered(true) : null,
      onExit: interactive ? (_) => _setHovered(false) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: interactive ? (_) => _setPressed(true) : null,
        onTapCancel: interactive ? () => _setPressed(false) : null,
        onTapUp: interactive ? (_) => _setPressed(false) : null,
        onTap: widget.onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                widget.onTap!();
              },
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                HapticFeedback.mediumImpact();
                widget.onLongPress!();
              },
        child: AnimatedScale(
          scale: _pressed ? 0.985 : 1.0,
          duration: GlassMotion.press,
          curve: Curves.easeOut,
          child: GlassContainer(
            margin: widget.margin,
            radius: widget.radius,
            // hover:在原 tint 上叠一层低透明 accent,桌面可点卡有反馈。
            tint: _hovered && interactive
                ? Color.alphaBlend(
                    p.hoverRow.withValues(alpha: 0.8),
                    widget.tint ?? Colors.transparent,
                  )
                : widget.tint,
            blur: widget.blur,
            shadow: widget.shadow,
            padding: widget.padding,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// 一张卡多行 + 自动发丝分隔线(iOS 分组列表)。
class GlassGroup extends StatelessWidget {
  const GlassGroup({
    super.key,
    required this.children,
    this.margin = const EdgeInsets.symmetric(
      horizontal: GlassSpace.gutter,
      vertical: 6,
    ),
    this.radius = GlassRadius.card,
    this.dividerIndent = GlassSpace.lg,
    this.blur = false,
    this.padding = const EdgeInsets.symmetric(vertical: 4),
  });

  final List<Widget> children;
  final EdgeInsetsGeometry margin;
  final double radius;
  final double dividerIndent;
  final bool blur;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rows.add(
          Divider(
            height: 0.5,
            thickness: 0.5,
            indent: dividerIndent,
            color: p.separator,
          ),
        );
      }
      rows.add(children[i]);
    }
    return GlassContainer(
      margin: margin,
      radius: radius,
      blur: blur,
      padding: padding,
      child: Column(mainAxisSize: MainAxisSize.min, children: rows),
    );
  }
}

/// 分组列表行:图标底座 + 标题/副标题 + trailing + chevron。
class GlassRow extends StatelessWidget {
  const GlassRow({
    super.key,
    this.icon,
    this.iconColor,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.chevron = false,
    this.onTap,
    this.onLongPress,
    this.danger = false,
    this.padding = const EdgeInsets.symmetric(
      horizontal: GlassSpace.lg,
      vertical: 10,
    ),
    this.minHeight = 52,
  });

  final IconData? icon;
  final Color? iconColor;
  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool chevron;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool danger;
  final EdgeInsetsGeometry padding;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final fg = danger ? p.critical : p.textPrimary;
    final iconFg = danger ? p.critical : (iconColor ?? p.textSecondary);
    final content = Row(
      children: [
        if (leading != null) ...[
          leading!,
          const SizedBox(width: GlassSpace.md),
        ] else if (icon != null) ...[
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: p.chipFill,
              borderRadius: BorderRadius.circular(GlassRadius.iconBase),
            ),
            child: Icon(icon, size: 18, color: iconFg),
          ),
          const SizedBox(width: GlassSpace.md),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                // 列表行标题 15 w600:旧版 bodyLarge 17 比聊天正文还大,
                // 层级倒挂;调用方均为普通列表行,无依赖大字者。
                style: GlassText.body(p)
                    .copyWith(color: fg, fontWeight: FontWeight.w600),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: GlassText.caption(p),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: GlassSpace.sm),
          trailing!,
        ],
        if (chevron) ...[
          const SizedBox(width: GlassSpace.xs),
          Icon(Icons.chevron_right_rounded, size: 20, color: p.textMuted),
        ],
      ],
    );

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap!();
              },
        onLongPress: onLongPress,
        mouseCursor: onTap == null && onLongPress == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        // hover/聚焦给低透明 accent 底,按下稍深;无水波纹保持不变。
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) {
            return p.selectedRow;
          }
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.focused)) {
            return p.hoverRow;
          }
          return Colors.transparent;
        }),
        splashFactory: NoSplash.splashFactory,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(padding: padding, child: content),
        ),
      ),
    );
  }
}

/// 分组小标题。
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        GlassSpace.gutter + 4,
        GlassSpace.xl,
        GlassSpace.gutter + 4,
        GlassSpace.xs,
      ),
      child: Row(
        children: [
          Expanded(child: Text(text, style: GlassText.sectionHeader(p))),
          ?trailing,
        ],
      ),
    );
  }
}

/// 胶囊筛选 Chip。
class GlassChip extends StatefulWidget {
  const GlassChip({
    super.key,
    required this.label,
    this.selected = false,
    this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  State<GlassChip> createState() => _GlassChipState();
}

class _GlassChipState extends State<GlassChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final enabled = widget.onTap != null;
    final fg = widget.selected ? p.accent : p.textSecondary;
    final base = widget.selected ? p.accentTint : p.chipFill;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: enabled ? (_) => setState(() => _hovered = true) : null,
      onExit: enabled ? (_) => setState(() => _hovered = false) : null,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: GlassMotion.tint,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            // hover:底色向 accentTint 靠拢一档,不突兀。
            color: _hovered && enabled
                ? Color.alphaBlend(p.accentTint.withValues(alpha: 0.55), base)
                : base,
            borderRadius: BorderRadius.circular(GlassRadius.pill),
            border: Border.all(
              color: widget.selected
                  ? p.accent.withValues(alpha: 0.35)
                  : p.cardBorder,
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: 15, color: fg),
                const SizedBox(width: 5),
              ],
              Text(
                widget.label,
                style: GlassText.label(p).copyWith(
                  color: fg,
                  fontWeight: widget.selected
                      ? FontWeight.w600
                      : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// iOS 分段控件(胶囊底 + 滑动选中块)。
class GlassSegmentedControl<T> extends StatelessWidget {
  const GlassSegmentedControl({
    super.key,
    required this.values,
    required this.labelOf,
    required this.selected,
    required this.onChanged,
  });

  final List<T> values;
  final String Function(T) labelOf;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: p.fieldFill,
        borderRadius: BorderRadius.circular(GlassRadius.pill),
        border: Border.all(color: p.separator, width: 0.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final v in values)
            GestureDetector(
              onTap: () => onChanged(v),
              child: AnimatedContainer(
                duration: GlassMotion.tint,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: v == selected ? p.cardTop : Colors.transparent,
                  borderRadius: BorderRadius.circular(GlassRadius.pill),
                  border: v == selected
                      ? Border.all(color: p.cardBorder, width: 0.8)
                      : null,
                  boxShadow: v == selected
                      ? [
                          BoxShadow(
                            color: p.cardShadowSoft,
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ]
                      : null,
                ),
                child: Text(
                  labelOf(v),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GlassText.label(p).copyWith(
                    color: v == selected ? p.accent : p.textSecondary,
                    fontWeight: v == selected
                        ? FontWeight.w600
                        : FontWeight.w500,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

enum GlassButtonKind { primary, secondary, ghost, danger }

/// 主/次/幽灵/危险 四种按钮。
class GlassButton extends StatefulWidget {
  const GlassButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.kind = GlassButtonKind.primary,
    this.expand = false,
    this.height = 48,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final GlassButtonKind kind;
  final bool expand;
  final double height;
  final bool loading;

  @override
  State<GlassButton> createState() => _GlassButtonState();
}

class _GlassButtonState extends State<GlassButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final enabled = widget.onPressed != null && !widget.loading;
    final hovered = _hovered && enabled;

    Color fg;
    List<Color>? grad;
    Color? fill;
    Color? borderColor;
    switch (widget.kind) {
      case GlassButtonKind.primary:
        fg = p.onAccent;
        grad = [p.accent, p.accentAlt];
        if (hovered) {
          // hover:渐变整体向白提亮一档。
          grad = [for (final c in grad) Color.lerp(c, Colors.white, 0.10)!];
        }
      case GlassButtonKind.secondary:
        fg = p.accent;
        fill = p.accentTint;
        borderColor = p.accent.withValues(alpha: 0.28);
      case GlassButtonKind.ghost:
        fg = p.textSecondary;
        if (hovered) fill = p.fieldFill;
      case GlassButtonKind.danger:
        fg = p.critical;
        fill = p.critical.withValues(alpha: 0.12);
        borderColor = p.critical.withValues(alpha: 0.25);
    }
    if (hovered && fill != null && widget.kind != GlassButtonKind.ghost) {
      // secondary/danger hover:底色 alpha 加深一档。
      fill = fill.withValues(alpha: (fill.a + 0.07).clamp(0.0, 1.0));
    }

    final child = widget.loading
        ? SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: fg),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: 18, color: fg),
                const SizedBox(width: 6),
              ],
              Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GlassText.headline(p).copyWith(color: fg),
              ),
            ],
          );

    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: enabled ? (_) => setState(() => _hovered = true) : null,
      onExit: enabled ? (_) => setState(() => _hovered = false) : null,
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: GestureDetector(
          onTap: enabled ? widget.onPressed : null,
          child: AnimatedContainer(
            duration: GlassMotion.tint,
            height: widget.height,
            width: widget.expand ? double.infinity : null,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(
              gradient: grad == null
                  ? null
                  : LinearGradient(
                      colors: grad,
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
              color: fill,
              borderRadius: BorderRadius.circular(GlassRadius.pill),
              border: borderColor == null
                  ? null
                  : Border.all(color: borderColor, width: 0.8),
              boxShadow: widget.kind == GlassButtonKind.primary
                  ? [
                      BoxShadow(
                        color: p.accent.withValues(alpha: 0.28),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ]
                  : null,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 44pt 触控图标按钮。圆底默认半透明玻璃,可用于 AppBar。
class GlassIconButton extends StatefulWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.tooltip,
    this.color,
    this.glass = false,
    this.size = GlassSpace.touch,
    this.iconSize = 22,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final Color? color;
  final bool glass;
  final double size;
  final double iconSize;

  @override
  State<GlassIconButton> createState() => _GlassIconButtonState();
}

class _GlassIconButtonState extends State<GlassIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final enabled = widget.onPressed != null;
    final hovered = _hovered && enabled;
    final fg = enabled ? (widget.color ?? p.textPrimary) : p.textMuted;
    final btn = Semantics(
      button: true,
      label: widget.tooltip,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: enabled ? (_) => setState(() => _hovered = true) : null,
        onExit: enabled ? (_) => setState(() => _hovered = false) : null,
        child: InkResponse(
          onTap: widget.onPressed,
          mouseCursor: enabled
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          radius: widget.size / 2,
          containedInkWell: true,
          highlightShape: BoxShape.circle,
          highlightColor: Colors.transparent,
          child: AnimatedContainer(
            duration: GlassMotion.tint,
            width: widget.size,
            height: widget.size,
            alignment: Alignment.center,
            decoration: (widget.glass || hovered)
                ? BoxDecoration(
                    // hover:圆形 accentTint 底;glass 态 hover 时叠加深。
                    color: hovered
                        ? Color.alphaBlend(
                            p.accentTint.withValues(alpha: 0.65),
                            widget.glass ? p.chipFill : Colors.transparent,
                          )
                        : p.chipFill,
                    shape: BoxShape.circle,
                    border: widget.glass
                        ? Border.all(color: p.cardBorder, width: 0.8)
                        : null,
                  )
                : null,
            child: Icon(widget.icon, size: widget.iconSize, color: fg),
          ),
        ),
      ),
    );
    return widget.tooltip == null
        ? btn
        : Tooltip(message: widget.tooltip!, child: btn);
  }
}

/// 悬浮主操作按钮(自动放到 Tab Bar 之上,由页面自行定位)。
class GlassFab extends StatelessWidget {
  const GlassFab({super.key, required this.icon, this.onPressed, this.tooltip});

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final btn = GestureDetector(
      onTap: onPressed,
      child: Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: p.accentGradient,
          boxShadow: [
            BoxShadow(
              color: p.accent.withValues(alpha: 0.34),
              blurRadius: 22,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Icon(icon, color: p.onAccent, size: 26),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
  }
}

/// 页面大标题(34pt)+ 副标题,不占固定高度。
class GlassPageTitle extends StatelessWidget {
  const GlassPageTitle({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.padding = const EdgeInsets.fromLTRB(
      GlassSpace.gutter,
      GlassSpace.lg,
      GlassSpace.gutter,
      GlassSpace.md,
    ),
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: GlassText.largeTitle(p)),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: GlassText.secondary(p),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(width: GlassSpace.sm),
            Row(mainAxisSize: MainAxisSize.min, children: actions),
          ],
        ],
      ),
    );
  }
}

/// 二级页玻璃导航栏(44pt 工具条,标题居中,返回只用一个 chevron)。
class GlassAppBar extends StatelessWidget implements PreferredSizeWidget {
  const GlassAppBar({
    super.key,
    this.title,
    this.titleWidget,
    this.leading,
    this.actions = const [],
    this.dark = false,
    this.showBack = false,
    this.onBack,
  });

  final String? title;
  final Widget? titleWidget;
  final Widget? leading;
  final List<Widget> actions;
  final bool dark;
  final bool showBack;
  final VoidCallback? onBack;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final fg = dark ? Colors.white : p.textPrimary;
    final canPop = Navigator.of(context).canPop();
    final back = showBack && (canPop || onBack != null);

    return GlassContainer(
      radius: 0,
      blur: true,
      shadow: false,
      border: false,
      // Scaffold 的 preferredSize 只算 44pt 工具条,状态栏由 Scaffold 另行
      // 预留。把控件放在这个预留区里,背景同时铺满状态栏,返回键不会落进
      // iOS 刘海/灵动岛的通知栏区域。
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top),
      child: Container(
        height: kToolbarHeight,
        decoration: BoxDecoration(
          // 极薄的一层色膜只用来保证文字可读,折射/高光交给玻璃层。
          color: dark
              ? Colors.black.withValues(alpha: 0.10)
              : Colors.white.withValues(alpha: 0.06),
          border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: p.isDark ? 0.12 : 0.5), width: 0.8)),
        ),
        child: Row(
          children: [
            if (leading != null || back)
              SizedBox(
                width: 56,
                child:
                    leading ??
                    Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton(
                        tooltip: MaterialLocalizations.of(context)
                            .backButtonTooltip,
                        icon: Icon(
                          Icons.chevron_left_rounded,
                          size: 28,
                          color: fg,
                        ),
                        onPressed:
                            onBack ?? () => Navigator.of(context).maybePop(),
                      ),
                    ),
              )
            else
              const SizedBox(width: 8),
            Expanded(
              child: Center(
                child:
                    titleWidget ??
                    (title == null
                        ? const SizedBox.shrink()
                        : Text(
                            title!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GlassText.headline(p)
                                .copyWith(color: fg, fontSize: 17),
                          )),
              ),
            ),
            Row(mainAxisSize: MainAxisSize.min, children: actions),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}

class _GlassNavIcon extends StatelessWidget {
  const _GlassNavIcon({
    required this.icon,
    required this.color,
    required this.size,
    required this.count,
  });

  final IconData icon;
  final Color color;
  final double size;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        SizedBox(
          width: size,
          height: size,
          child: Icon(icon, size: size, color: color),
        ),
        if (count > 0)
          Positioned(top: -7, right: -17, child: GlassBadge(count: count)),
      ],
    );
  }
}

/// 手机底部胶囊导航(iOS 27:高 62、左右 20、圆角 31)。
class GlassNavItem {
  const GlassNavItem({required this.icon, required this.label, this.count = 0});

  final IconData icon;
  final String label;
  final int count;
}

class GlassNavBar extends StatelessWidget {
  const GlassNavBar({
    super.key,
    required this.items,
    required this.index,
    required this.onChanged,
    this.shrunk = false,
    this.onExpand,
  });

  final List<GlassNavItem> items;
  final int index;
  final ValueChanged<int> onChanged;

  /// 滚动收缩态(iOS 26 minimize):只留选中项小胶囊,点击展开。
  final bool shrunk;
  final VoidCallback? onExpand;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    if (shrunk) {
      final item = items[index];
      return Align(
        alignment: Alignment.centerLeft,
        child: GestureDetector(
          onTap: onExpand,
          child: GlassContainer(
            height: 52,
            radius: 26,
            blur: true,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _GlassNavIcon(
                  icon: item.icon,
                  size: 22,
                  color: p.accent,
                  count: item.count,
                ),
                const SizedBox(width: 7),
                Text(
                  item.label,
                  style: GlassText.label(p).copyWith(
                    color: p.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return GlassContainer(
      height: GlassNavMetrics.barHeight,
      radius: GlassNavMetrics.barRadius,
      blur: true,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: LayoutBuilder(
        builder: (context, c) {
          final slot = c.maxWidth / items.length;
          return Stack(
            children: [
              // 选中滑块:弹簧曲线滑动(iOS 玻璃 tab 观感)。
              AnimatedPositioned(
                duration: const Duration(milliseconds: 420),
                curve: const Cubic(0.32, 1.25, 0.42, 1),
                left: slot * index + 3,
                top: 8,
                width: slot - 6,
                height: 46,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        p.accent.withValues(alpha: 0.20),
                        p.accentAlt.withValues(alpha: 0.20),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(23),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.45),
                      width: 0.8,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: p.accent.withValues(alpha: 0.28),
                        blurRadius: 16,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (i == index) return;
                          HapticFeedback.selectionClick();
                          onChanged(i);
                        },
                        child: SizedBox(
                          height: GlassNavMetrics.barHeight,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              AnimatedScale(
                                scale: i == index ? 1.08 : 1.0,
                                duration: const Duration(milliseconds: 320),
                                curve: const Cubic(0.32, 1.4, 0.42, 1),
                                child: _GlassNavIcon(
                                  icon: items[i].icon,
                                  size: 22,
                                  color: i == index
                                      ? p.accent
                                      : p.textSecondary,
                                  count: items[i].count,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                items[i].label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  height: 1.1,
                                  fontWeight: i == index
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: i == index
                                      ? p.accent
                                      : p.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 宽屏顶部玻璃胶囊标签栏。
class GlassTopTabBar extends StatelessWidget {
  const GlassTopTabBar({
    super.key,
    required this.items,
    required this.index,
    required this.onChanged,
    this.maxWidth = 620,
  });

  final List<GlassNavItem> items;
  final int index;
  final ValueChanged<int> onChanged;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: GlassContainer(
          height: 56,
          radius: GlassNavMetrics.barRadius,
          blur: true,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onChanged(i),
                    child: AnimatedContainer(
                      duration: GlassMotion.tint,
                      height: 42,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: i == index ? p.accentTint : Colors.transparent,
                        borderRadius: BorderRadius.circular(21),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _GlassNavIcon(
                            icon: items[i].icon,
                            size: 19,
                            color: i == index ? p.accent : p.textSecondary,
                            count: items[i].count,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              items[i].label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GlassText.label(p).copyWith(
                                color: i == index ? p.accent : p.textSecondary,
                                fontWeight: i == index
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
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
    );
  }
}

/// ---------------------------------------------------------------------------
/// 锚定浮层(Popover)与居中对话框
///
/// 规则:菜单/动作表一律贴着触发控件或触点弹出(微信式浮动菜单),不再从
/// 屏幕底部滑出;内容型面板(详情、选择器、转发列表)用居中玻璃对话框。
/// ---------------------------------------------------------------------------

/// 计算某个控件在屏幕坐标系里的锚点(默认右下角)。
/// 控件还没布局或已卸载时返回 null,调用方退化为点击位置。
Offset? glassAnchorOf(
  BuildContext anchorContext, {
  Alignment alignment = Alignment.bottomRight,
}) {
  final box = anchorContext.findRenderObject() as RenderBox?;
  if (box == null || !box.attached || !box.hasSize) return null;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  return Offset(
    rect.left + rect.width * alignment.x,
    rect.top + rect.height * alignment.y,
  );
}

/// 在 [anchor] 旁边弹出玻璃浮层;空间不足时自动翻转到上方/左侧,
/// 并始终保留 12px 安全边距。
Future<T?> showGlassPopover<T>({
  required BuildContext context,
  required Offset anchor,
  required WidgetBuilder builder,
  bool alignEnd = false,
  bool above = false,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 140),
    pageBuilder: (_, _, _) => CustomSingleChildLayout(
      delegate: GlassPopoverLayoutDelegate(
        anchor,
        alignEnd: alignEnd,
        above: above,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Builder(builder: builder),
      ),
    ),
    transitionBuilder: (_, animation, _, menu) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.97, end: 1).animate(curved),
          child: menu,
        ),
      );
    },
  );
}

/// 浮层定位:优先从锚点右下方展开,边缘处翻转到上方/左侧。
class GlassPopoverLayoutDelegate extends SingleChildLayoutDelegate {
  const GlassPopoverLayoutDelegate(
    this.anchor, {
    this.alignEnd = false,
    this.above = false,
    this.gap = 8,
    this.margin = 12,
  });

  final Offset anchor;
  final bool alignEnd;
  final bool above;
  final double gap;
  final double margin;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints(
      maxWidth: (constraints.maxWidth - margin * 2).clamp(0.0, double.infinity),
      maxHeight: (constraints.maxHeight - margin * 2).clamp(
        0.0,
        double.infinity,
      ),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxLeft = (size.width - childSize.width - margin)
        .clamp(margin, double.infinity)
        .toDouble();
    final maxTop = (size.height - childSize.height - margin)
        .clamp(margin, double.infinity)
        .toDouble();
    var left = alignEnd ? anchor.dx - childSize.width : anchor.dx + gap;
    var top = above ? anchor.dy - childSize.height - gap : anchor.dy + gap;
    if (left > maxLeft) left = anchor.dx - childSize.width - gap;
    if (left < margin) left = alignEnd ? anchor.dx + gap : left;
    if (top > maxTop) top = anchor.dy - childSize.height - gap;
    if (top < margin) top = above ? anchor.dy + gap : margin;
    return Offset(left.clamp(margin, maxLeft), top.clamp(margin, maxTop));
  }

  @override
  bool shouldRelayout(GlassPopoverLayoutDelegate oldDelegate) {
    return anchor != oldDelegate.anchor ||
        alignEnd != oldDelegate.alignEnd ||
        above != oldDelegate.above ||
        gap != oldDelegate.gap ||
        margin != oldDelegate.margin;
  }
}

/// 居中玻璃对话框:内容型面板(详情、选择器)用它,而不是底部 Sheet。
Future<T?> showGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double width = 380,
}) {
  return showDialog<T>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.32),
    builder: (dialogContext) {
      final size = MediaQuery.sizeOf(dialogContext);
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(GlassSpace.xxl),
          child: GlassContainer(
            key: const ValueKey('glass-dialog'),
            width: width.clamp(0.0, size.width - GlassSpace.xxl * 2),
            radius: GlassRadius.card,
            blur: true,
            padding: const EdgeInsets.all(GlassSpace.lg),
            child: Material(
              type: MaterialType.transparency,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: size.height * 0.72),
                child: SingleChildScrollView(child: Builder(builder: builder)),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// 锚定菜单内容:一行一个动作(图标 + 文字),宽度固定、高度自适应。
class GlassPopoverMenu extends StatelessWidget {
  const GlassPopoverMenu({
    super.key,
    required this.actions,
    this.width = 208,
    this.title,
  });

  final List<GlassMenuAction> actions;
  final double width;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return GlassContainer(
      key: const ValueKey('glass-popover-menu'),
      width: width,
      radius: 20,
      blur: true,
      padding: const EdgeInsets.all(6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
              child: Text(
                title!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GlassText.caption(p),
              ),
            ),
          for (final action in actions)
            _GlassPopoverActionRow(
              action: action,
              danger: action.color == p.critical,
            ),
        ],
      ),
    );
  }
}

class _GlassPopoverActionRow extends StatelessWidget {
  const _GlassPopoverActionRow({required this.action, required this.danger});

  final GlassMenuAction action;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final fg = danger ? p.critical : p.textPrimary;
    final iconFg = danger ? p.critical : (action.color ?? p.accent);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('popover-action-${action.label}'),
        borderRadius: BorderRadius.circular(GlassRadius.field),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        splashFactory: NoSplash.splashFactory,
        onTap: () {
          HapticFeedback.selectionClick();
          Navigator.of(context).pop();
          action.onTap?.call();
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 38),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p.chipFill,
                    borderRadius: BorderRadius.circular(GlassRadius.iconBase),
                  ),
                  child: Icon(action.icon, size: 17, color: iconFg),
                ),
                const SizedBox(width: GlassSpace.sm),
                Expanded(
                  child: Text(
                    action.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GlassText.label(p)
                        .copyWith(color: fg, fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class GlassMenuAction {
  const GlassMenuAction({
    required this.label,
    required this.icon,
    this.onTap,
    this.color,
    this.subtitle,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final Color? color;
  final String? subtitle;
}

/// 状态圆点:颜色 + 文字,不只靠颜色传达状态。
class StatusDot extends StatelessWidget {
  const StatusDot({
    super.key,
    required this.color,
    this.size = 8,
    this.ring = true,
    this.label,
    this.labelStyle,
  });

  final Color color;
  final double size;
  final bool ring;
  final String? label;
  final TextStyle? labelStyle;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final dot = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        border: ring ? Border.all(color: p.cardTop, width: 2) : null,
        boxShadow: [
          BoxShadow(color: color.withValues(alpha: 0.45), blurRadius: 6),
        ],
      ),
    );
    if (label == null) return dot;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        dot,
        const SizedBox(width: 5),
        Text(
          label!,
          style: (labelStyle ?? GlassText.caption(p)).copyWith(color: color),
        ),
      ],
    );
  }
}

/// 空态:图标 + 标题 + 说明 + 可选操作。
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(GlassSpace.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: compact ? 56 : 72,
              height: compact ? 56 : 72,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: p.accentTint,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: compact ? 26 : 32, color: p.accent),
            ),
            const SizedBox(height: GlassSpace.lg),
            Text(
              title,
              textAlign: TextAlign.center,
              style: GlassText.headline(p),
            ),
            if (message != null) ...[
              const SizedBox(height: GlassSpace.xs),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: GlassText.caption(p),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: GlassSpace.lg),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// 错误面板(引擎启动失败/加载失败)。
class ErrorPanel extends StatelessWidget {
  const ErrorPanel({super.key, required this.message, this.title = '出错了'});

  final String message;
  final String title;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return GlassContainer(
      margin: const EdgeInsets.all(GlassSpace.gutter),
      tint: p.critical.withValues(alpha: 0.08),
      padding: const EdgeInsets.all(GlassSpace.lg),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, color: p.critical, size: 22),
          const SizedBox(width: GlassSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GlassText.headline(p).copyWith(color: p.critical),
                ),
                const SizedBox(height: 4),
                SelectableText(message, style: GlassText.caption(p)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 胶囊输入框:内层 TextField 完全无填充/无边框,避免双层边框。
class GlassTextField extends StatelessWidget {
  const GlassTextField({
    super.key,
    this.controller,
    this.hint,
    this.prefixIcon,
    this.suffix,
    this.onChanged,
    this.onSubmitted,
    this.minLines = 1,
    this.maxLines = 1,
    this.autofocus = false,
    this.obscureText = false,
    this.keyboardType,
    this.textInputAction,
    this.focusNode,
    this.contextMenuBuilder,
    this.enabled = true,
    this.style,
    this.padding = const EdgeInsets.symmetric(
      horizontal: GlassSpace.md,
      vertical: 2,
    ),
  });

  final TextEditingController? controller;
  final String? hint;
  final IconData? prefixIcon;
  final Widget? suffix;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final int minLines;
  final int maxLines;
  final bool autofocus;
  final bool obscureText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final FocusNode? focusNode;
  final EditableTextContextMenuBuilder? contextMenuBuilder;
  final bool enabled;
  final TextStyle? style;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: p.fieldFill,
        borderRadius: BorderRadius.circular(GlassRadius.field),
        border: Border.all(color: p.separator, width: 0.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (prefixIcon != null) ...[
            Padding(
              padding: const EdgeInsets.only(left: 10),
              child: Icon(prefixIcon, size: 18, color: p.textMuted),
            ),
          ],
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              minLines: minLines,
              maxLines: maxLines,
              autofocus: autofocus,
              obscureText: obscureText,
              keyboardType: keyboardType,
              textInputAction: textInputAction,
              contextMenuBuilder: contextMenuBuilder,
              enabled: enabled,
              style: style ?? GlassText.body(p).copyWith(color: p.textPrimary),
              decoration: InputDecoration(
                hintText: hint,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                errorBorder: InputBorder.none,
                focusedErrorBorder: InputBorder.none,
                filled: false,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 11,
                ),
                hintStyle: GlassText.body(p).copyWith(color: p.textMuted),
              ),
              onChanged: onChanged,
              onSubmitted: onSubmitted,
            ),
          ),
          ?suffix,
        ],
      ),
    );
  }
}

/// 未读角标。
class GlassBadge extends StatelessWidget {
  const GlassBadge({super.key, required this.count, this.color});

  final int count;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    if (count <= 0) return const SizedBox.shrink();
    return Container(
      constraints: const BoxConstraints(minWidth: 20),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color ?? p.critical,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 11,
          height: 1.2,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
    );
  }
}

/// ---------------------------------------------------------------------------
/// Shell 让位:底部导航 / 宽屏顶部胶囊只让它一次。
/// ---------------------------------------------------------------------------

/// 壳层传下来的几何信息(只读)。
@immutable
class GlassShellMetrics {
  const GlassShellMetrics({
    this.topInset = 0,
    this.bottomInset = 0,
    this.wide = false,
    this.maxWidth = GlassNavMetrics.contentMaxWidth,
  });

  final double topInset;
  final double bottomInset;
  final bool wide;
  final double maxWidth;
}

class GlassShellScope extends InheritedWidget {
  const GlassShellScope({
    super.key,
    required this.metrics,
    required super.child,
  });

  final GlassShellMetrics metrics;

  static GlassShellMetrics of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<GlassShellScope>();
    return scope?.metrics ?? const GlassShellMetrics();
  }

  @override
  bool updateShouldNotify(GlassShellScope oldWidget) =>
      metrics.topInset != oldWidget.metrics.topInset ||
      metrics.bottomInset != oldWidget.metrics.bottomInset ||
      metrics.wide != oldWidget.metrics.wide ||
      metrics.maxWidth != oldWidget.metrics.maxWidth;
}

/// 内容区:宽屏居中并限制最大宽度,窄屏铺满。
class PageScaffold extends StatelessWidget {
  const PageScaffold({super.key, required this.child, this.maxWidth});

  final Widget child;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final m = GlassShellScope.of(context);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth ?? m.maxWidth),
        child: child,
      ),
    );
  }
}

/// 列表底部收尾:Tab Bar 让位 + 28pt 呼吸空间。页面禁止再写死 110/40。
class GlassBottomSpacer extends StatelessWidget {
  const GlassBottomSpacer({super.key, this.extra = 0});

  final double extra;

  @override
  Widget build(BuildContext context) {
    final m = GlassShellScope.of(context);
    return SizedBox(height: m.bottomInset + GlassSpace.bottomSpacer + extra);
  }
}

/// 二级页统一骨架:背景只画一次 + 44pt 玻璃导航栏。
class GlassScaffold extends StatelessWidget {
  const GlassScaffold({
    super.key,
    required this.body,
    this.title,
    this.titleWidget,
    this.leading,
    this.actions = const [],
    this.showBack = true,
    this.onBack,
    this.bottomBar,
    this.floatingActionButton,
    this.resizeToAvoidBottomInset = true,
    this.dark = false,
    this.appBar,
    this.contentPadding = EdgeInsets.zero,
    this.paintBackground = true,
    this.backgroundColor,
  });

  final Widget body;
  final String? title;
  final Widget? titleWidget;
  final Widget? leading;
  final List<Widget> actions;
  final bool showBack;
  final VoidCallback? onBack;
  final Widget? bottomBar;
  final Widget? floatingActionButton;
  final bool resizeToAvoidBottomInset;
  final bool dark;
  final PreferredSizeWidget? appBar;
  final EdgeInsetsGeometry contentPadding;

  /// false = 嵌入已有背景的容器(桌面右栏),不重复绘制背景/光斑。
  final bool paintBackground;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final hasBar =
        appBar != null || title != null || titleWidget != null || showBack;
    // 二级页安全区交给 Scaffold/AppBar 一次处理:不要再在 body 前
    // 额外加 kToolbarHeight,否则实际导航栏会被状态栏和内容重复让位,
    // 在 iOS 刘海/灵动岛机型上出现重叠。
    return Scaffold(
      backgroundColor: backgroundColor ?? (paintBackground ? p.canvas : Colors.transparent),
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      extendBodyBehindAppBar: false,
      appBar:
          appBar ??
          (hasBar
              ? GlassAppBar(
                  title: title,
                  titleWidget: titleWidget,
                  leading: leading,
                  actions: actions,
                  showBack: showBack,
                  onBack: onBack,
                  dark: dark,
                )
              : null),
      body: Stack(
        children: [
          if (paintBackground)
            Positioned.fill(
              child: GlassBackground(
                child: dark ? const ColoredBox(color: Color(0xCC000000)) : null,
              ),
            ),
          Positioned.fill(
            child: Padding(padding: contentPadding, child: body),
          ),
        ],
      ),
      bottomNavigationBar: bottomBar,
      floatingActionButton: floatingActionButton,
    );
  }
}
