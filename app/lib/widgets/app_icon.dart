import 'package:material_ui/material_ui.dart';

import '../theme/glass_tokens.dart';

/// ---------------------------------------------------------------------------
/// 普通图标(Material/Cupertino 风格线性字形)
///
/// 两档形态:
///  * [AppIconTile]:无任何背景底座,只留字形本身(占位尺寸三档:
///    [AppIconSize.small]=28、[AppIconSize.medium]=34、
///    [AppIconSize.large]=46)。
///  * [AppGlyph]:普通 [Icon],尺寸语义与 Icon 一致。
///
/// 颜色:[color] 只染字形;不传则字形用单一强调色。
/// 中性色(灰/黑/白)字形走深灰(深色模式走浅灰)。
/// ---------------------------------------------------------------------------

abstract final class AppIconSize {
  static const double small = 28;
  static const double medium = 34;
  static const double large = 46;
}

bool _isNeutral(Color c) => HSLColor.fromColor(c).saturation < 0.18;

/// 平色图标底座。
class AppIconTile extends StatelessWidget {
  const AppIconTile(
    this.icon, {
    super.key,
    this.size = AppIconSize.medium,
    this.color,
    this.circle = false,
    this.selected = false,
    this.semanticLabel,
  });

  final IconData icon;

  /// 占位边长。字形约为 0.72 倍。
  final double size;

  /// 字形基色;null = 单一强调色。
  final Color? color;

  /// 兼容旧调用,无底座后不影响外观。
  final bool circle;

  /// 选中态:字形改强调色。
  final bool selected;

  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final base = color ?? p.accent;
    final neutral = color != null && _isNeutral(base);
    final glyph = selected
        ? p.accent
        : neutral
        ? (p.isDark ? Colors.white70 : const Color(0xFF3C4048))
        : base;
    return Semantics(
      label: semanticLabel,
      child: SizedBox(
        width: size,
        height: size,
        child: Center(
          child: Icon(icon, size: size * 0.72, color: glyph),
        ),
      ),
    );
  }
}

/// 无底座普通字形:[Icon] 的 drop-in 替换。
class AppGlyph extends StatelessWidget {
  const AppGlyph(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.semanticLabel,
  });

  final IconData? icon;
  final double? size;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    if (icon == null) return SizedBox(width: size ?? 24, height: size ?? 24);
    return Icon(icon, size: size, color: color, semanticLabel: semanticLabel);
  }
}
