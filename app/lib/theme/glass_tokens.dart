import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// ---------------------------------------------------------------------------
/// 设计 token(皮肤只控制背景/个人卡/氛围色;图标与 accent 固定蓝色,不跟皮肤变)
///
/// 页面里禁止再写死颜色/字号/圆角:一律走 [GlassPalette]、[GlassText]、
/// [GlassRadius]、[GlassSpace]。调色板通过 ThemeExtension 挂在 ThemeData 上,
/// 由 context 取用(见 `GlassPalette.of`)。
/// ---------------------------------------------------------------------------

/// 圆角尺度。
class GlassRadius {
  /// 内容卡/分组卡。
  static const double card = 24;

  /// 底部浮层(Sheet)。
  static const double sheet = 34;

  /// 输入框/搜索框。
  static const double field = 12;

  /// 行内图标底座。
  static const double iconBase = 9;

  /// 胶囊(按钮/Chip/分段控件)。
  static const double pill = 999;
}

/// 间距尺度(4 的倍数)。
class GlassSpace {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double gutter = 20;

  /// 触控最小可点尺寸(iOS HIG)。
  static const double touch = 44;

  /// 底部 Tab Bar 让位之外的收尾间距。
  static const double bottomSpacer = 28;
}

/// 导航几何(iOS 27 实测值)。
class GlassNavMetrics {
  static const double barHeight = 62;
  static const double barInset = 20;
  static const double barRadius = 31;
  static const double topBarInset = 8;
  static const double wideBreakpoint = 700;
  static const double contentMaxWidth = 960;
}

/// 动效时长。
class GlassMotion {
  static const Duration press = Duration(milliseconds: 120);
  static const Duration tint = Duration(milliseconds: 200);
  static const Duration sheet = Duration(milliseconds: 260);
}

/// 亮/暗两套玻璃色板。所有取值集中在这里,页面只读不写。
@immutable
class GlassPalette extends ThemeExtension<GlassPalette> {
  const GlassPalette({
    required this.brightness,
    required this.canvas,
    required this.gradientTop,
    required this.gradientMid,
    required this.gradientBottom,
    required this.blobBlue,
    required this.blobPurple,
    required this.blobPink,
    required this.accent,
    required this.accentAlt,
    required this.skin,
    required this.skinAlt,
    required this.accentTint,
    required this.onAccent,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.separator,
    required this.cardTop,
    required this.cardBottom,
    required this.cardBorder,
    required this.cardShadowSoft,
    required this.cardShadowTight,
    required this.blurVeil,
    required this.fieldFill,
    required this.chipFill,
    required this.good,
    required this.warn,
    required this.serious,
    required this.critical,
    required this.chatCanvas,
    required this.navRail,
    required this.selectedRow,
    required this.hoverRow,
    required this.bubbleMine,
    required this.bubbleTheirs,
    required this.onBubbleMine,
  });

  final Brightness brightness;

  // 背景
  final Color canvas;
  final Color gradientTop;
  final Color gradientMid;
  final Color gradientBottom;
  final Color blobBlue;
  final Color blobPurple;
  final Color blobPink;

  // 强调色
  final Color accent;
  final Color accentAlt;

  /// 皮肤氛围色:只用于背景渐变/光晕/个人卡/我方气泡,不染图标。
  final Color skin;
  final Color skinAlt;
  final Color accentTint;
  final Color onAccent;

  // 文字
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color separator;

  // 玻璃面
  final Color cardTop;
  final Color cardBottom;
  final Color cardBorder;
  final Color cardShadowSoft;
  final Color cardShadowTight;
  final Color blurVeil;
  final Color fieldFill;
  final Color chipFill;

  // 状态色(必须配文字/图标,不能只靠颜色)
  final Color good;
  final Color warn;
  final Color serious;
  final Color critical;

  // 中性面(去塑料重构:内容区实色,玻璃只在功能层)
  final Color chatCanvas;
  final Color navRail;
  final Color selectedRow;
  final Color hoverRow;
  final Color bubbleMine;
  final Color bubbleTheirs;
  final Color onBubbleMine;

  bool get isDark => brightness == Brightness.dark;

  /// 背景:皮肤色调的柔和渐变(底色仍近白/深空,带一点颜色)。
  LinearGradient get backgroundGradient => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [gradientTop, gradientMid, gradientBottom],
    stops: const [0.0, 0.55, 1.0],
  );

  /// 氛围渐变:我方气泡/关键按钮走皮肤双色。
  LinearGradient get accentGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [skin, skinAlt],
  );

  LinearGradient get glowGradient => accentGradient;

  /// 个人卡/身份区:皮肤双色渐变,白字可读。
  LinearGradient get heroGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color.lerp(skin, Colors.white, 0.10)!, skin, skinAlt],
    stops: const [0.0, 0.55, 1.0],
  );

  /// 内容卡:半透明玻璃面,极光底色透上来;顶部高光由组件叠加。
  LinearGradient get cardGradient => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [cardTop, cardBottom],
  );

  /// 浮层(Sheet/导航)用的半透明玻璃渐变。
  LinearGradient get veilGradient => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      blurVeil,
      blurVeil.withValues(alpha: (blurVeil.a * 0.92).clamp(0.0, 1.0)),
    ],
  );

  /// 浅色皮肤的主色亮度 → 决定渐变上的前景色。
  static Color onColorOf(Color base) =>
      ThemeData.estimateBrightnessForColor(base) == Brightness.dark
      ? Colors.white
      : const Color(0xFF2E2A28);

  static GlassPalette light(Color primary, Color accent) {
    // 皮肤只染背景/光晕/个人卡/气泡;accent 与图标固定蓝色。
    const canvas = Color(0xFFF4F5FA);
    const accentColor = Color(0xFF007AFF);
    return GlassPalette(
      brightness: Brightness.light,
      canvas: canvas,
      gradientTop: Color.lerp(Colors.white, accent, 0.10)!,
      gradientMid: Color.lerp(const Color(0xFFEAEFFA), primary, 0.14)!,
      gradientBottom: Color.lerp(const Color(0xFFF8EEF5), accent, 0.16)!,
      blobBlue: primary.withValues(alpha: 0.22),
      blobPurple: Color.lerp(primary, accent, 0.5)!.withValues(alpha: 0.18),
      blobPink: accent.withValues(alpha: 0.16),
      accent: accentColor,
      accentAlt: accentColor,
      skin: primary,
      skinAlt: accent,
      accentTint: accentColor.withValues(alpha: 0.10),
      onAccent: Colors.white,
      textPrimary: const Color(0xFF1C1C1E),
      textSecondary: const Color(0xFF636366),
      textMuted: const Color(0xFFAEAEB2),
      separator: const Color(0xFF3C3C43).withValues(alpha: 0.12),
      cardTop: Colors.white,
      cardBottom: Colors.white,
      cardBorder: const Color(0xFF3C3C43).withValues(alpha: 0.10),
      cardShadowSoft: Colors.black.withValues(alpha: 0.05),
      cardShadowTight: Colors.black.withValues(alpha: 0.03),
      blurVeil: Colors.white.withValues(alpha: 0.85),
      fieldFill: const Color(0xFFF2F2F7),
      chipFill: const Color(0xFFF2F2F7),
      good: const Color(0xFF248A52),
      warn: const Color(0xFFB26A00),
      serious: const Color(0xFFC2571F),
      critical: const Color(0xFFD70015),
      chatCanvas: const Color(0xFFF5F5F7),
      navRail: Colors.white,
      selectedRow: const Color(0xFFF2F2F7),
      hoverRow: const Color(0xFFF7F7F9),
      bubbleMine: primary,
      bubbleTheirs: Colors.white,
      onBubbleMine: onColorOf(primary),
    );
  }

  static GlassPalette dark(Color primary, Color accent) {
    // 深色:深空底 + 皮肤光晕;accent 与图标固定蓝色。
    const accentColor = Color(0xFF0A84FF);
    final lifted = Color.alphaBlend(
      Colors.white.withValues(alpha: 0.12),
      primary,
    );
    return GlassPalette(
      brightness: Brightness.dark,
      canvas: const Color(0xFF08090D),
      gradientTop: Color.lerp(const Color(0xFF0B0D14), primary, 0.10)!,
      gradientMid: Color.lerp(const Color(0xFF10131C), primary, 0.14)!,
      gradientBottom: Color.lerp(const Color(0xFF16121D), accent, 0.14)!,
      blobBlue: primary.withValues(alpha: 0.20),
      blobPurple: Color.lerp(primary, accent, 0.5)!.withValues(alpha: 0.16),
      blobPink: accent.withValues(alpha: 0.13),
      accent: accentColor,
      accentAlt: accentColor,
      skin: lifted,
      skinAlt: accent,
      accentTint: accentColor.withValues(alpha: 0.20),
      onAccent: Colors.white,
      textPrimary: const Color(0xFFF5F5F7),
      textSecondary: const Color(0xFFAEAEB2),
      textMuted: const Color(0xFF636366),
      separator: Colors.white.withValues(alpha: 0.12),
      cardTop: const Color(0xFF1C1C1E),
      cardBottom: const Color(0xFF1C1C1E),
      cardBorder: Colors.white.withValues(alpha: 0.10),
      cardShadowSoft: Colors.black.withValues(alpha: 0.36),
      cardShadowTight: Colors.black.withValues(alpha: 0.22),
      blurVeil: const Color(0xFF1C1C1E).withValues(alpha: 0.85),
      fieldFill: Colors.white.withValues(alpha: 0.08),
      chipFill: Colors.white.withValues(alpha: 0.08),
      good: const Color(0xFF3DD68C),
      warn: const Color(0xFFFFB020),
      serious: const Color(0xFFFF8A4C),
      critical: const Color(0xFFFF453A),
      chatCanvas: Colors.black,
      navRail: const Color(0xFF1C1C1E),
      selectedRow: Colors.white.withValues(alpha: 0.10),
      hoverRow: Colors.white.withValues(alpha: 0.06),
      bubbleMine: lifted,
      bubbleTheirs: const Color(0xFF1C1C1E),
      onBubbleMine: Colors.white,
    );
  }

  static GlassPalette of(BuildContext context) {
    final p = Theme.of(context).extension<GlassPalette>();
    if (p != null) return p;
    // 极端兜底(脱离 Theme 的预览/测试):默认浅色。
    return light(const Color(0xFF0EBB9C), const Color(0xFF5EE7C8));
  }

  @override
  GlassPalette copyWith({
    Brightness? brightness,
    Color? canvas,
    Color? gradientTop,
    Color? gradientMid,
    Color? gradientBottom,
    Color? blobBlue,
    Color? blobPurple,
    Color? blobPink,
    Color? accent,
    Color? accentAlt,
    Color? skin,
    Color? skinAlt,
    Color? accentTint,
    Color? onAccent,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? separator,
    Color? cardTop,
    Color? cardBottom,
    Color? cardBorder,
    Color? cardShadowSoft,
    Color? cardShadowTight,
    Color? blurVeil,
    Color? fieldFill,
    Color? chipFill,
    Color? good,
    Color? warn,
    Color? serious,
    Color? critical,
    Color? chatCanvas,
    Color? navRail,
    Color? selectedRow,
    Color? hoverRow,
    Color? bubbleMine,
    Color? bubbleTheirs,
    Color? onBubbleMine,
  }) {
    return GlassPalette(
      brightness: brightness ?? this.brightness,
      canvas: canvas ?? this.canvas,
      gradientTop: gradientTop ?? this.gradientTop,
      gradientMid: gradientMid ?? this.gradientMid,
      gradientBottom: gradientBottom ?? this.gradientBottom,
      blobBlue: blobBlue ?? this.blobBlue,
      blobPurple: blobPurple ?? this.blobPurple,
      blobPink: blobPink ?? this.blobPink,
      accent: accent ?? this.accent,
      accentAlt: accentAlt ?? this.accentAlt,
      skin: skin ?? this.skin,
      skinAlt: skinAlt ?? this.skinAlt,
      accentTint: accentTint ?? this.accentTint,
      onAccent: onAccent ?? this.onAccent,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      separator: separator ?? this.separator,
      cardTop: cardTop ?? this.cardTop,
      cardBottom: cardBottom ?? this.cardBottom,
      cardBorder: cardBorder ?? this.cardBorder,
      cardShadowSoft: cardShadowSoft ?? this.cardShadowSoft,
      cardShadowTight: cardShadowTight ?? this.cardShadowTight,
      blurVeil: blurVeil ?? this.blurVeil,
      fieldFill: fieldFill ?? this.fieldFill,
      chipFill: chipFill ?? this.chipFill,
      good: good ?? this.good,
      warn: warn ?? this.warn,
      serious: serious ?? this.serious,
      critical: critical ?? this.critical,
      chatCanvas: chatCanvas ?? this.chatCanvas,
      navRail: navRail ?? this.navRail,
      selectedRow: selectedRow ?? this.selectedRow,
      hoverRow: hoverRow ?? this.hoverRow,
      bubbleMine: bubbleMine ?? this.bubbleMine,
      bubbleTheirs: bubbleTheirs ?? this.bubbleTheirs,
      onBubbleMine: onBubbleMine ?? this.onBubbleMine,
    );
  }

  @override
  GlassPalette lerp(ThemeExtension<GlassPalette>? other, double t) {
    if (other is! GlassPalette) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return GlassPalette(
      brightness: t < 0.5 ? brightness : other.brightness,
      canvas: c(canvas, other.canvas),
      gradientTop: c(gradientTop, other.gradientTop),
      gradientMid: c(gradientMid, other.gradientMid),
      gradientBottom: c(gradientBottom, other.gradientBottom),
      blobBlue: c(blobBlue, other.blobBlue),
      blobPurple: c(blobPurple, other.blobPurple),
      blobPink: c(blobPink, other.blobPink),
      accent: c(accent, other.accent),
      accentAlt: c(accentAlt, other.accentAlt),
      skin: c(skin, other.skin),
      skinAlt: c(skinAlt, other.skinAlt),
      accentTint: c(accentTint, other.accentTint),
      onAccent: c(onAccent, other.onAccent),
      textPrimary: c(textPrimary, other.textPrimary),
      textSecondary: c(textSecondary, other.textSecondary),
      textMuted: c(textMuted, other.textMuted),
      separator: c(separator, other.separator),
      cardTop: c(cardTop, other.cardTop),
      cardBottom: c(cardBottom, other.cardBottom),
      cardBorder: c(cardBorder, other.cardBorder),
      cardShadowSoft: c(cardShadowSoft, other.cardShadowSoft),
      cardShadowTight: c(cardShadowTight, other.cardShadowTight),
      blurVeil: c(blurVeil, other.blurVeil),
      fieldFill: c(fieldFill, other.fieldFill),
      chipFill: c(chipFill, other.chipFill),
      good: c(good, other.good),
      warn: c(warn, other.warn),
      serious: c(serious, other.serious),
      critical: c(critical, other.critical),
      chatCanvas: c(chatCanvas, other.chatCanvas),
      navRail: c(navRail, other.navRail),
      selectedRow: c(selectedRow, other.selectedRow),
      hoverRow: c(hoverRow, other.hoverRow),
      bubbleMine: c(bubbleMine, other.bubbleMine),
      bubbleTheirs: c(bubbleTheirs, other.bubbleTheirs),
      onBubbleMine: c(onBubbleMine, other.onBubbleMine),
    );
  }
}

/// 字号/行高/字距(iOS 系统字阶的中文适配版)。
class GlassText {
  static const double _tight = -0.4;

  static TextStyle largeTitle(GlassPalette p) => TextStyle(
    fontSize: 34,
    height: 1.16,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.9,
    color: p.textPrimary,
  );

  static TextStyle title1(GlassPalette p) => TextStyle(
    fontSize: 28,
    height: 1.2,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.7,
    color: p.textPrimary,
  );

  static TextStyle title2(GlassPalette p) => TextStyle(
    fontSize: 22,
    height: 1.24,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.5,
    color: p.textPrimary,
  );

  static TextStyle title3(GlassPalette p) => TextStyle(
    fontSize: 20,
    height: 1.26,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.4,
    color: p.textPrimary,
  );

  static TextStyle headline(GlassPalette p) => TextStyle(
    fontSize: 17,
    height: 1.29,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.3,
    color: p.textPrimary,
  );

  static TextStyle bodyLarge(GlassPalette p) => TextStyle(
    fontSize: 17,
    height: 1.35,
    letterSpacing: -0.2,
    color: p.textPrimary,
  );

  static TextStyle body(GlassPalette p) => TextStyle(
    fontSize: 15,
    height: 1.4,
    letterSpacing: -0.1,
    color: p.textPrimary,
  );

  static TextStyle secondary(GlassPalette p) => TextStyle(
    fontSize: 14,
    height: 1.38,
    letterSpacing: 0,
    color: p.textSecondary,
  );

  static TextStyle label(GlassPalette p) => TextStyle(
    fontSize: 13,
    height: 1.35,
    letterSpacing: 0.1,
    color: p.textSecondary,
  );

  static TextStyle caption(GlassPalette p) => TextStyle(
    fontSize: 12,
    height: 1.35,
    letterSpacing: 0.1,
    color: p.textMuted,
  );

  static TextStyle caption2(GlassPalette p) => TextStyle(
    fontSize: 11,
    height: 1.3,
    letterSpacing: 0.2,
    fontFeatures: const [FontFeature.tabularFigures()],
    color: p.textMuted,
  );

  static TextStyle sectionHeader(GlassPalette p) => TextStyle(
    fontSize: 13,
    height: 1.3,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.4,
    color: p.textMuted,
  );

  static TextStyle mono(GlassPalette p, {double size = 13, Color? color}) =>
      TextStyle(
        fontSize: size,
        height: 1.35,
        fontFamily: 'monospace',
        fontFamilyFallback: const ['Consolas', 'Menlo', 'Courier New'],
        letterSpacing: _tight * 0.2,
        color: color ?? p.textSecondary,
      );
}

/// ---------------------------------------------------------------------------
/// 性能模式:关闭玻璃时整体退回高不透明度玻璃面,层级不变。
/// 偏好持久化,设置页可切换。
/// ---------------------------------------------------------------------------

class GlassEffects extends ChangeNotifier {
  static const _key = 'glass_reduce_effects';

  bool _reduced = false;
  bool get reduced => _reduced;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getBool(_key);
      if (v != null && v != _reduced) {
        _reduced = v;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> setReduced(bool value) async {
    if (_reduced == value) return;
    _reduced = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, value);
    } catch (_) {}
  }

  void toggle() => setReduced(!_reduced);
}

final glassEffects = GlassEffects();

/// 向下传递"是否降低特效"。放在 MaterialApp 之上,任何页面都能读到。
class GlassEffectsScope extends InheritedNotifier<GlassEffects> {
  const GlassEffectsScope({
    super.key,
    required GlassEffects effects,
    required super.child,
  }) : super(notifier: effects);

  static bool reducedOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<GlassEffectsScope>();
    return scope?.notifier?.reduced ?? false;
  }
}
