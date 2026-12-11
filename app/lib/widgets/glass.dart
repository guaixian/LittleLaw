import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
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

/// 页面背景:渐变 + 三团柔光。只画一次,并用 RepaintBoundary 隔离,
/// 滚动列表不会触发背景重绘。
class GlassBackground extends StatelessWidget {
  const GlassBackground({super.key, this.child, this.repaint = true});

  final Widget? child;
  final bool repaint;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    Widget bg = DecoratedBox(
      decoration: BoxDecoration(gradient: p.backgroundGradient),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 三团柔光:左上蓝、右中紫、左下粉,径向渐变到透明。
          Positioned(
            left: -140,
            top: -120,
            child: _Blob(color: p.blobBlue, size: 460),
          ),
          Positioned(
            right: -160,
            top: 180,
            child: _Blob(color: p.blobPurple, size: 520),
          ),
          Positioned(
            left: -80,
            bottom: -160,
            child: _Blob(color: p.blobPink, size: 420),
          ),
          ?child,
        ],
      ),
    );
    if (repaint) bg = RepaintBoundary(child: bg);
    return bg;
  }
}

class _Blob extends StatelessWidget {
  const _Blob({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color, color.withValues(alpha: 0)],
            stops: const [0.0, 1.0],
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
              offset: const Offset(0, 8),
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

  void _setPressed(bool v) {
    if (_pressed == v) return;
    setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final interactive = widget.onTap != null || widget.onLongPress != null;
    return GestureDetector(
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
          tint: widget.tint,
          blur: widget.blur,
          shadow: widget.shadow,
          padding: widget.padding,
          child: widget.child,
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
    final iconFg = danger ? p.critical : (iconColor ?? p.accent);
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
              color: iconFg.withValues(alpha: 0.12),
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
                style: GlassText.bodyLarge(
                  p,
                ).copyWith(color: fg, fontWeight: FontWeight.w500),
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
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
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
class GlassChip extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final fg = selected ? p.accent : p.textSecondary;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: GlassMotion.tint,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? p.accentTint : p.chipFill,
          borderRadius: BorderRadius.circular(GlassRadius.pill),
          border: Border.all(
            color: selected ? p.accent.withValues(alpha: 0.35) : p.cardBorder,
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: GlassText.label(p).copyWith(
                color: fg,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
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
class GlassButton extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final enabled = onPressed != null && !loading;

    Color fg;
    List<Color>? grad;
    Color? fill;
    Color? borderColor;
    switch (kind) {
      case GlassButtonKind.primary:
        fg = p.onAccent;
        grad = [p.accent, p.accentAlt];
      case GlassButtonKind.secondary:
        fg = p.accent;
        fill = p.accentTint;
        borderColor = p.accent.withValues(alpha: 0.28);
      case GlassButtonKind.ghost:
        fg = p.textSecondary;
      case GlassButtonKind.danger:
        fg = p.critical;
        fill = p.critical.withValues(alpha: 0.12);
        borderColor = p.critical.withValues(alpha: 0.25);
    }

    final child = loading
        ? SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: fg),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: fg),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GlassText.headline(p).copyWith(color: fg),
              ),
            ],
          );

    final button = Opacity(
      opacity: enabled ? 1 : 0.45,
      child: GestureDetector(
        onTap: enabled ? onPressed : null,
        child: Container(
          height: height,
          width: expand ? double.infinity : null,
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
            boxShadow: kind == GlassButtonKind.primary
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
    );
    return button;
  }
}

/// 44pt 触控图标按钮。圆底默认半透明玻璃,可用于 AppBar。
class GlassIconButton extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final fg = onPressed == null ? p.textMuted : (color ?? p.textPrimary);
    final btn = Semantics(
      button: true,
      label: tooltip,
      child: InkResponse(
        onTap: onPressed,
        radius: size / 2,
        containedInkWell: true,
        highlightShape: BoxShape.circle,
        highlightColor: Colors.transparent,
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: glass
              ? BoxDecoration(
                  color: p.chipFill,
                  shape: BoxShape.circle,
                  border: Border.all(color: p.cardBorder, width: 0.8),
                )
              : null,
          child: Icon(icon, size: iconSize, color: fg),
        ),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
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
          border: Border(bottom: BorderSide(color: p.separator, width: 0.5)),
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
                        tooltip: MaterialLocalizations.of(
                          context,
                        ).backButtonTooltip,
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
                            style: GlassText.headline(
                              p,
                            ).copyWith(color: fg, fontSize: 17),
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
  });

  final List<GlassNavItem> items;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return GlassContainer(
      height: GlassNavMetrics.barHeight,
      radius: GlassNavMetrics.barRadius,
      blur: true,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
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
                child: AnimatedContainer(
                  duration: GlassMotion.tint,
                  curve: Curves.easeOut,
                  height: 46,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: i == index ? p.accentTint : Colors.transparent,
                    borderRadius: BorderRadius.circular(23),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _GlassNavIcon(
                        icon: items[i].icon,
                        size: 22,
                        color: i == index ? p.accent : p.textSecondary,
                        count: items[i].count,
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
                          color: i == index ? p.accent : p.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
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
/// 浮层(Sheet / 动作表):四边内缩 10、圆角 34、拖拽条 36×5。
/// ---------------------------------------------------------------------------

Future<T?> showGlassSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool showHandle = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.28),
    isScrollControlled: isScrollControlled,
    useSafeArea: false,
    builder: (ctx) {
      final mq = MediaQuery.of(ctx);
      return Padding(
        padding: EdgeInsets.fromLTRB(10, 0, 10, 10 + mq.padding.bottom * 0.2),
        child: GlassContainer(
          radius: GlassRadius.sheet,
          blur: true,
          padding: const EdgeInsets.fromLTRB(
            GlassSpace.lg,
            GlassSpace.sm,
            GlassSpace.lg,
            GlassSpace.sm,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showHandle)
                Container(
                  width: 36,
                  height: 5,
                  margin: const EdgeInsets.only(bottom: GlassSpace.sm),
                  decoration: BoxDecoration(
                    color: GlassPalette.of(
                      ctx,
                    ).textMuted.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
                ),
                child: SingleChildScrollView(child: builder(ctx)),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class GlassSheetAction {
  const GlassSheetAction({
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

/// iOS 动作表:一行一动作 + 独立取消按钮。
class GlassActionSheet extends StatelessWidget {
  const GlassActionSheet({
    super.key,
    this.title,
    this.message,
    required this.actions,
    this.cancelLabel = '取消',
  });

  final String? title;
  final String? message;
  final List<GlassSheetAction> actions;
  final String cancelLabel;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title != null || message != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
            child: Column(
              children: [
                if (title != null)
                  Text(
                    title!,
                    textAlign: TextAlign.center,
                    style: GlassText.headline(p),
                  ),
                if (message != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    message!,
                    textAlign: TextAlign.center,
                    style: GlassText.caption(p),
                  ),
                ],
              ],
            ),
          ),
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0) Divider(height: 0.5, thickness: 0.5, color: p.separator),
          GlassRow(
            icon: actions[i].icon,
            iconColor: actions[i].color,
            title: actions[i].label,
            subtitle: actions[i].subtitle,
            danger: actions[i].color == p.critical,
            onTap: () {
              Navigator.of(context).pop();
              actions[i].onTap?.call();
            },
            padding: const EdgeInsets.symmetric(
              horizontal: GlassSpace.sm,
              vertical: 12,
            ),
          ),
        ],
        const SizedBox(height: GlassSpace.sm),
        GlassButton(
          label: cancelLabel,
          kind: GlassButtonKind.secondary,
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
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

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final hasBar =
        appBar != null || title != null || titleWidget != null || showBack;
    // 二级页安全区交给 Scaffold/AppBar 一次处理:不要再在 body 前
    // 额外加 kToolbarHeight,否则实际导航栏会被状态栏和内容重复让位,
    // 在 iOS 刘海/灵动岛机型上出现重叠。
    return Scaffold(
      backgroundColor: paintBackground ? p.canvas : Colors.transparent,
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
