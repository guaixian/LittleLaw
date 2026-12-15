import 'package:material_ui/material_ui.dart';

import 'theme/glass_tokens.dart';
import 'widgets/glass.dart';
import 'widgets/app_icon.dart';

/// 全局 ScaffoldMessenger 句柄(挂在 MaterialApp 上)。
final rootScaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

enum ToastType { success, error, info }

/// 全局 toast:任意位置调用,无需 BuildContext。
/// success=绿色对勾 / error=红色叉(展示更久)/ info=中性。
void showToast(
  String message, {
  ToastType type = ToastType.info,
  Duration? duration,
}) {
  final messenger = rootScaffoldMessengerKey.currentState;
  if (messenger == null) return;

  final ctx = rootScaffoldMessengerKey.currentContext;
  final palette = ctx == null
      ? null
      : (Theme.of(ctx).extension<GlassPalette>() ??
          GlassPalette.light(const Color(0xFF6553E0), const Color(0xFFA78BFA)));
  final accent = switch (type) {
    ToastType.success => palette?.good ?? const Color(0xFF248A52),
    ToastType.error => palette?.critical ?? const Color(0xFFD70015),
    ToastType.info => palette?.textSecondary ?? const Color(0xFF5C5C66),
  };
  final icon = switch (type) {
    ToastType.success => Icons.check_circle_rounded,
    ToastType.error => Icons.error_rounded,
    ToastType.info => Icons.info_rounded,
  };

  // 桌面宽窗口下限制最大宽度,避免 toast 横贯全屏。
  final maxWidth =
      (ctx != null ? MediaQuery.sizeOf(ctx).width * 0.85 : 560.0)
          .clamp(320.0, 600.0)
          .toDouble();

  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        width: maxWidth,
        elevation: 0,
        backgroundColor: Colors.transparent,
        padding: EdgeInsets.zero,
        margin: const EdgeInsets.only(bottom: 8),
        duration: duration ??
            Duration(seconds: type == ToastType.error ? 5 : 2),
        content: GlassContainer(
          radius: 20,
          blur: true,
          padding: const EdgeInsets.symmetric(
              horizontal: GlassSpace.lg, vertical: GlassSpace.md),
          child: Row(
            children: [
              AppGlyph(icon, color: accent, size: 20),
              const SizedBox(width: GlassSpace.sm),
              Expanded(
                child: Text(
                  message,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                    color: palette?.textPrimary ?? Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
}
