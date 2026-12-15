import 'package:material_ui/material_ui.dart';

import '../theme/glass_tokens.dart';

/// ---------------------------------------------------------------------------
/// 普通图标(Material/Cupertino 风格线性字形)
///
/// 两档形态:
///  * [AppIconTile]:无彩色背景——极浅灰/半透明白底座 + 彩色字形。
///    尺寸三档:[AppIconSize.small]=28、[AppIconSize.medium]=34、
///    [AppIconSize.large]=46。
///  * [AppGlyph]:无底座的普通 [Icon],尺寸语义与 Icon 一致。
///
/// 颜色:[color] 只染字形,不染背景;不传则字形用当前皮肤 accent。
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

  /// 底座边长(直径)。字形约为 0.58 倍。
  final double size;

  /// 字形基色(背景永远无彩色);null = 皮肤 accent。
  final Color? color;

  /// 圆形底座(tab/输入栏);默认圆角方形。
  final bool circle;

  /// 选中态:底座灰度加深一档。
  final bool selected;

  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final base = color ?? p.accent;
    final neutral = color != null && _isNeutral(base);
    // 背景无彩色:极浅灰(浅色)/半透明白(深色),选中加深一档。
    final bg = p.isDark
        ? Colors.white.withValues(alpha: selected ? 0.16 : 0.08)
        : Colors.black.withValues(alpha: selected ? 0.08 : 0.045);
    final glyph = neutral
        ? (p.isDark ? Colors.white70 : const Color(0xFF3C4048))
        : base;
    return Semantics(
      label: semanticLabel,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: bg,
          shape: circle ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: circle ? null : BorderRadius.circular(size * 0.28),
        ),
        child: Center(
          child: Icon(icon, size: size * 0.58, color: glyph),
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
