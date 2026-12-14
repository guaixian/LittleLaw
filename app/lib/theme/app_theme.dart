import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'glass_tokens.dart';

/// 皮肤定义:主色 + 渐变辅色。主色用于主按钮/选中态,
/// 渐变用于我方气泡、身份卡、关键按钮。
///
/// 迁移到液态玻璃后用 [GlassPalette] 承载实际色值;Skin 只保留品牌色,
/// 其余(背景、玻璃、文字层级)全部由亮/暗色板派生。
class Skin {
  const Skin({
    required this.id,
    required this.name,
    required this.primary,
    required this.accent,
  });

  final String id;
  final String name;
  final Color primary;
  final Color accent;

  LinearGradient get gradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [primary, accent],
  );
}

/// 内置皮肤:双色只出现在气泡/个人卡/主按钮与辉光,底色是极光冷调。
class Skins {
  /// 默认皮肤:Telegram 蓝。旧皮肤保留可选;已存选择不受影响。
  static const telegram = Skin(
    id: 'telegram',
    name: 'Telegram',
    primary: Color(0xFF2AABEE),
    accent: Color(0xFF229ED9),
  );
  static const aurora = Skin(
    id: 'aurora',
    name: '极光',
    primary: Color(0xFF4F7CFF),
    accent: Color(0xFF9B5CFF),
  );
  static const melon = Skin(
    id: 'melon',
    name: '薄荷汽水',
    primary: Color(0xFF0BB5A0),
    accent: Color(0xFF0EA5D6),
  );
  static const soda = Skin(
    id: 'soda',
    name: '蜜桃汽水',
    primary: Color(0xFFFF7A59),
    accent: Color(0xFFF43F6E),
  );
  static const blueberry = Skin(
    id: 'blueberry',
    name: '晴空蓝',
    primary: Color(0xFF2E9BFF),
    accent: Color(0xFF6366F1),
  );
  static const grape = Skin(
    id: 'grape',
    name: '葡萄汽水',
    primary: Color(0xFF8B5CF6),
    accent: Color(0xFFD946A6),
  );
  static const peach = Skin(
    id: 'peach',
    name: '樱花粉',
    primary: Color(0xFFF0609A),
    accent: Color(0xFFFB923C),
  );
  static const forest = Skin(
    id: 'forest',
    name: '青柠森林',
    primary: Color(0xFF10B981),
    accent: Color(0xFF65A30D),
  );

  static const all = [
    telegram,
    aurora,
    melon,
    soda,
    blueberry,
    grape,
    peach,
    forest,
  ];

  static Skin byId(String? id) =>
      all.firstWhere((s) => s.id == id, orElse: () => telegram);
}

/// 主题控制器:皮肤 + 明暗模式,持久化到本地。
class ThemeController extends ChangeNotifier {
  static const _keySkin = 'theme_skin';
  static const _keyMode = 'theme_mode';

  Skin _skin = Skins.telegram;
  ThemeMode _mode = ThemeMode.system;

  Skin get skin => _skin;
  ThemeMode get mode => _mode;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _skin = Skins.byId(prefs.getString(_keySkin));
      _mode = ThemeMode.values[prefs.getInt(_keyMode) ?? 0];
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setSkin(Skin skin) async {
    _skin = skin;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keySkin, skin.id);
    } catch (_) {}
  }

  Future<void> setMode(ThemeMode mode) async {
    _mode = mode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_keyMode, mode.index);
    } catch (_) {}
  }

  /// 强制全局重建(语言切换等非主题状态变化时复用此通知)。
  void refresh() => notifyListeners();

  ThemeData light() => GlassThemeFactory.build(_skin, Brightness.light);
  ThemeData dark() => GlassThemeFactory.build(_skin, Brightness.dark);
}

/// 全局主题控制器实例(main.dart 初始化时 load)。
final themeController = ThemeController();

/// 全应用统一主题:Material 组件作为兜底(遗留页面/对话框),
/// 页面自身一律使用 glass 组件 + token。
class GlassThemeFactory {
  static ThemeData build(Skin skin, Brightness brightness) {
    final palette = brightness == Brightness.dark
        ? GlassPalette.dark(skin.primary, skin.accent)
        : GlassPalette.light(skin.primary, skin.accent);
    final p = palette;

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: p.accent,
            brightness: brightness,
          ).copyWith(
            primary: p.accent,
            onPrimary: p.onAccent,
            secondary: p.accentAlt,
            surface: p.cardTop,
            onSurface: p.textPrimary,
            onSurfaceVariant: p.textSecondary,
            outline: p.separator,
            error: p.critical,
          ),
      splashFactory: NoSplash.splashFactory,
      scaffoldBackgroundColor: p.canvas,
      canvasColor: p.canvas,
      dividerColor: p.separator,
    );

    return base.copyWith(
      textTheme: base.textTheme.copyWith(
        displayLarge: GlassText.largeTitle(p),
        headlineMedium: GlassText.title2(p),
        titleLarge: GlassText.title3(p),
        titleMedium: GlassText.headline(p),
        bodyLarge: GlassText.bodyLarge(p),
        bodyMedium: GlassText.body(p),
        bodySmall: GlassText.label(p),
        labelLarge: GlassText.headline(p),
        labelMedium: GlassText.label(p),
        labelSmall: GlassText.caption2(p),
      ),
      extensions: [palette],
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        foregroundColor: p.textPrimary,
        titleTextStyle: GlassText.headline(p),
        iconTheme: IconThemeData(color: p.textPrimary, size: 22),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.cardTop,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(GlassRadius.card + 4),
        ),
        titleTextStyle: GlassText.title3(p),
        contentTextStyle: GlassText.body(p),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        modalBarrierColor: Colors.black.withValues(alpha: 0.28),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(GlassRadius.sheet),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: p.isDark
            ? const Color(0xFF2A2D38)
            : const Color(0xFF1F2129),
        contentTextStyle: const TextStyle(fontSize: 14, color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        insetPadding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: p.cardTop,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(GlassRadius.card),
          side: BorderSide(color: p.cardBorder, width: 0.8),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.accent,
          foregroundColor: p.onAccent,
          minimumSize: const Size(0, GlassSpace.touch),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          textStyle: GlassText.headline(p),
          shape: const StadiumBorder(),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.accent,
          minimumSize: const Size(0, GlassSpace.touch),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          textStyle: GlassText.headline(p),
          side: BorderSide(color: p.cardBorder, width: 0.8),
          shape: const StadiumBorder(),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.accent,
          minimumSize: const Size(0, GlassSpace.touch),
          textStyle: GlassText.body(p),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: p.textPrimary,
          minimumSize: const Size(GlassSpace.touch, GlassSpace.touch),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.fieldFill,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        hintStyle: GlassText.body(p).copyWith(color: p.textMuted),
        labelStyle: GlassText.label(p),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(GlassRadius.field),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(GlassRadius.field),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(GlassRadius.field),
          borderSide: BorderSide(color: p.accent, width: 1.4),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: p.textSecondary,
        textColor: p.textPrimary,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(GlassRadius.card),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: p.separator,
        thickness: 0.5,
        space: 0.5,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: p.cardTop,
        surfaceTintColor: Colors.transparent,
        elevation: 12,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: GlassText.body(p),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: p.accent,
        linearTrackColor: p.separator,
        circularTrackColor: p.separator,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: p.isDark ? const Color(0xFF2A2D38) : const Color(0xFF1F2129),
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: const TextStyle(fontSize: 12, color: Colors.white),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: SpringPageTransitionsBuilder(),
          TargetPlatform.iOS: SpringPageTransitionsBuilder(),
          TargetPlatform.windows: SpringPageTransitionsBuilder(),
          TargetPlatform.macOS: SpringPageTransitionsBuilder(),
          TargetPlatform.linux: SpringPageTransitionsBuilder(),
          TargetPlatform.fuchsia: SpringPageTransitionsBuilder(),
        },
      ),
    );
  }
}

/// iOS 式弹簧转场:右滑入 + 旧页视差压暗,曲线带轻微过冲。
class SpringPageTransitionsBuilder extends PageTransitionsBuilder {
  const SpringPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: const Cubic(0.32, 0.94, 0.42, 1),
      reverseCurve: const Cubic(0.42, 0, 0.68, 0.28),
    );
    final slide = Tween<Offset>(
      begin: const Offset(1, 0),
      end: Offset.zero,
    ).animate(curved);
    final parallax =
        Tween<Offset>(begin: Offset.zero, end: const Offset(-0.28, 0)).animate(
          CurvedAnimation(
            parent: secondaryAnimation,
            curve: const Cubic(0.32, 0.94, 0.42, 1),
          ),
        );
    return SlideTransition(
      position: parallax,
      child: SlideTransition(
        position: slide,
        child: DecoratedBox(
          decoration: BoxDecoration(
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 24,
                offset: const Offset(-6, 0),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}
