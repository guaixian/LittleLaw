import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'theme/glass_tokens.dart';
import 'widgets/app_icon.dart';

/// ---------------------------------------------------------------------------
/// Telegram 级媒体消息组件层(独立组件,不依赖 engine)
///
/// 全部数据用普通参数传入,集成方(chat_page)负责把消息模型映射进来:
///  * [MediaAlbumGrid]    多图拼图网格(1/2/3/4/5+)
///  * [InlineVideoBubble] 视频封面气泡(中央玻璃播放钮 + 时长胶囊)
///  * [FileCardBubble]    文件卡(类型图标 / 传输进度 / 暂停 / 重试)
///  * [MediaCaptionBubble] 媒体 + caption 同气泡组合
///  * [SpoilerMedia]      剧透模糊遮罩,点击显现
///  * [formatBytes] / [formatDurationMs] 格式化工具
///
/// 样式:圆角 18、皮肤色走 [GlassPalette]、图标走液态玻璃
/// ([AppIconTile]/[AppGlyph]),深浅色自动适配。
///
/// 视频方案说明:[InlineVideoBubble] 只做封面 + 点击回调,不内嵌播放器。
/// 原因:聊天列表滚动中若每条视频各持一个 media_kit Player,原生播放器
/// 实例数与解码资源不可控,且与全屏 [VideoPlayerPage] 的播放状态会互相
/// 打架;Telegram 的内嵌播放依赖其自研播放器池。点击后由父级打开
/// VideoPlayerPage 是当前最稳的路径;日后若要真内嵌,应在父级做
/// 「同时只允许一个内嵌 Player」的池化管理后再接入本组件。
/// ---------------------------------------------------------------------------

/// 媒体气泡统一圆角。
const double kMediaBubbleRadius = 18;

/// 字节数格式化:512 B / 1.5 KB / 2 MB / 1.2 GB。
String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  if (unit == 0) return '$bytes B';
  // >=100 不留小数,否则一位小数并去掉尾随 .0(2 MB 而非 2.0 MB)。
  var text = value >= 100 ? value.toStringAsFixed(0) : value.toStringAsFixed(1);
  if (text.endsWith('.0')) text = text.substring(0, text.length - 2);
  return '$text ${units[unit]}';
}

/// 毫秒时长格式化:0:07 / 1:05 / 1:01:01(Telegram 式)。
String formatDurationMs(int ms) {
  final totalSeconds = math.max(0, ms) ~/ 1000;
  final seconds = totalSeconds % 60;
  final minutes = (totalSeconds ~/ 60) % 60;
  final hours = totalSeconds ~/ 3600;
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:$ss';
  }
  return '$minutes:$ss';
}

/// 本地图片(降采样 + 失败兜底占位),相册/封面共用。
class _LocalImage extends StatelessWidget {
  const _LocalImage({
    required this.path,
    required this.cacheWidth,
    this.fallbackIcon = Icons.broken_image_rounded,
  });

  final String path;

  /// 降采样目标像素宽,避免原图整张解码进内存。
  final int cacheWidth;
  final IconData fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      cacheWidth: cacheWidth,
      errorBuilder: (context, error, stackTrace) => ColoredBox(
        color: p.fieldFill,
        child: Center(
          child: AppGlyph(fallbackIcon, size: 28, color: p.textMuted),
        ),
      ),
    );
  }
}

/// ---------------------------------------------------------------------------
/// 剧透遮罩:高斯模糊 + 眼睛图标 +「点击查看」,点击显现后不再遮。
/// ---------------------------------------------------------------------------
class SpoilerMedia extends StatefulWidget {
  const SpoilerMedia({
    super.key,
    required this.child,
    this.spoiler = true,
    this.borderRadius = kMediaBubbleRadius,
  });

  final Widget child;

  /// false 时直接透传 child(方便父级无条件包裹)。
  final bool spoiler;
  final double borderRadius;

  @override
  State<SpoilerMedia> createState() => _SpoilerMediaState();
}

class _SpoilerMediaState extends State<SpoilerMedia> {
  bool _revealed = false;

  @override
  void didUpdateWidget(SpoilerMedia oldWidget) {
    super.didUpdateWidget(oldWidget);
    // spoiler 重新打开(换了一条消息复用 State)时恢复遮罩。
    if (widget.spoiler && !oldWidget.spoiler) _revealed = false;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.spoiler || _revealed) return widget.child;
    final radius = BorderRadius.circular(widget.borderRadius);
    return Semantics(
      button: true,
      label: '剧透内容，点击查看',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _revealed = true),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            widget.child,
            Positioned.fill(
              child: ClipRRect(
                borderRadius: radius,
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.28),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.white.withValues(alpha: 0.22),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.4),
                              ),
                            ),
                            child: const Icon(
                              Icons.visibility_rounded,
                              size: 22,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            '点击查看',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                              shadows: [
                                Shadow(color: Colors.black45, blurRadius: 6),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// ---------------------------------------------------------------------------
/// 多图拼图网格(Telegram 式):
///  1 张:单图 4:3;2 张:并排;3 张:左大右二;4 张:田字;
///  5+ 张:田字 + 最后一格「+N」角标(N = 总数 - 4),点角标回调 index=3,
///  父级据此打开相册查看器即可。
/// ---------------------------------------------------------------------------
class MediaAlbumGrid extends StatelessWidget {
  const MediaAlbumGrid({
    super.key,
    required this.paths,
    this.onTap,
    this.spoiler = false,
    this.maxWidth = 320,
    this.spacing = 2,
    this.borderRadius = kMediaBubbleRadius,
    this.singleAspectRatio = 4 / 3,
  });

  final List<String> paths;

  /// 点击第 index 张图(5+ 时角标格回调 3)。
  final ValueChanged<int>? onTap;
  final bool spoiler;
  final double maxWidth;

  /// 格子间隙(露出气泡底色,Telegram 式细缝)。
  final double spacing;
  final double borderRadius;

  /// 单图时的宽高比(无图片尺寸信息时的约定值)。
  final double singleAspectRatio;

  @override
  Widget build(BuildContext context) {
    if (paths.isEmpty) return const SizedBox.shrink();
    final grid = LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : maxWidth;
        final width = math.min(maxWidth, available);
        final dpr = MediaQuery.devicePixelRatioOf(context);
        int cacheFor(double cellWidth) =>
            (cellWidth * dpr).round().clamp(64, 1024);

        Widget cell(int index, double cellWidth, {int extra = 0}) {
          return GestureDetector(
            key: ValueKey('media-album-cell-$index'),
            behavior: HitTestBehavior.opaque,
            onTap: onTap == null ? null : () => onTap!(index),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _LocalImage(
                  path: paths[index],
                  cacheWidth: cacheFor(cellWidth),
                ),
                if (extra > 0)
                  ColoredBox(
                    color: Colors.black.withValues(alpha: 0.45),
                    child: Center(
                      child: Text(
                        '+$extra',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        }

        final gap = SizedBox(width: spacing);
        final gapV = SizedBox(height: spacing);
        final count = paths.length;
        final Widget body;
        if (count == 1) {
          body = SizedBox(
            width: width,
            height: width / singleAspectRatio,
            child: cell(0, width),
          );
        } else if (count == 2) {
          final cellW = (width - spacing) / 2;
          body = SizedBox(
            width: width,
            height: width * 0.66,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: cell(0, cellW)),
                gap,
                Expanded(child: cell(1, cellW)),
              ],
            ),
          );
        } else if (count == 3) {
          final leftW = width * 0.62;
          final rightW = width - spacing - leftW;
          body = SizedBox(
            width: width,
            height: width * 0.72,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: leftW, child: cell(0, leftW)),
                gap,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: cell(1, rightW)),
                      gapV,
                      Expanded(child: cell(2, rightW)),
                    ],
                  ),
                ),
              ],
            ),
          );
        } else {
          // 4 张田字;5+ 同布局,最后一格叠 +N。
          final cellW = (width - spacing) / 2;
          final extra = count > 4 ? count - 4 : 0;
          body = SizedBox(
            width: width,
            height: width * 0.82,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: cell(0, cellW)),
                      gap,
                      Expanded(child: cell(1, cellW)),
                    ],
                  ),
                ),
                gapV,
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: cell(2, cellW)),
                      gap,
                      Expanded(child: cell(3, cellW, extra: extra)),
                    ],
                  ),
                ),
              ],
            ),
          );
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(borderRadius),
          child: body,
        );
      },
    );
    return SpoilerMedia(
      spoiler: spoiler,
      borderRadius: borderRadius,
      child: grid,
    );
  }
}

/// ---------------------------------------------------------------------------
/// 视频封面气泡:封面图(无封面走深色渐变 + 视频图标)、中央玻璃播放钮、
/// 右下时长胶囊。点击回调父级打开全屏播放器(方案说明见文件头)。
/// ---------------------------------------------------------------------------
class InlineVideoBubble extends StatelessWidget {
  const InlineVideoBubble({
    super.key,
    required this.path,
    this.coverPath,
    this.durationMs = 0,
    this.onTap,
    this.spoiler = false,
    this.maxWidth = 320,
    this.aspectRatio = 16 / 9,
    this.borderRadius = kMediaBubbleRadius,
  });

  /// 视频文件路径(本组件不播放,仅供父级语义/后续内嵌扩展)。
  final String path;
  final String? coverPath;
  final int durationMs;
  final VoidCallback? onTap;
  final bool spoiler;
  final double maxWidth;
  final double aspectRatio;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final bubble = LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : maxWidth;
        final width = math.min(maxWidth, available);
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final hasCover = coverPath != null && coverPath!.isNotEmpty;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(borderRadius),
            child: SizedBox(
              width: width,
              height: width / aspectRatio,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (hasCover)
                    _LocalImage(
                      path: coverPath!,
                      cacheWidth: (width * dpr).round().clamp(64, 1024),
                      fallbackIcon: Icons.movie_rounded,
                    )
                  else
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color.lerp(p.accent, Colors.black, 0.55)!,
                            const Color(0xFF101216),
                            Color.lerp(p.accentAlt, Colors.black, 0.7)!,
                          ],
                          stops: const [0.0, 0.55, 1.0],
                        ),
                      ),
                      child: Center(
                        child: Icon(
                          Icons.movie_rounded,
                          size: 96,
                          color: Colors.white.withValues(alpha: 0.14),
                        ),
                      ),
                    ),
                  // 底部渐隐,保证时长胶囊在亮封面上也可读。
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.center,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.black38],
                      ),
                    ),
                  ),
                  Center(child: _GlassPlayButton()),
                  if (durationMs > 0)
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: _DurationPill(durationMs: durationMs),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
    return SpoilerMedia(
      spoiler: spoiler,
      borderRadius: borderRadius,
      child: bubble,
    );
  }
}

/// 中央玻璃播放钮:磨砂圆 + 白描边 + 播放字形。
class _GlassPlayButton extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return ClipOval(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          key: const ValueKey('inline-video-play'),
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: 0.22),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.45),
              width: 1.2,
            ),
          ),
          child: const Icon(
            Icons.play_arrow_rounded,
            size: 32,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

class _DurationPill extends StatelessWidget {
  const _DurationPill({required this.durationMs});

  final int durationMs;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(GlassRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.videocam_rounded, size: 12, color: Colors.white),
          const SizedBox(width: 3),
          Text(
            formatDurationMs(durationMs),
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: Colors.white,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// ---------------------------------------------------------------------------
/// 文件卡
/// ---------------------------------------------------------------------------

/// 文件传输状态。
enum FileTransferState { pending, transferring, done, failed }

/// 文件类型视觉:图标 + 玻璃瓷砖基色 + 类型名(按扩展名推断)。
class FileTypeStyle {
  const FileTypeStyle({
    required this.icon,
    required this.color,
    required this.label,
  });

  final IconData icon;
  final Color color;
  final String label;
}

/// 按扩展名推断文件类型样式(图片/视频/音频/压缩包/文档/PDF/代码/其他)。
FileTypeStyle fileTypeStyleFor(String fileName) {
  final dot = fileName.lastIndexOf('.');
  final ext = dot >= 0 && dot < fileName.length - 1
      ? fileName.substring(dot + 1).toLowerCase()
      : '';
  return switch (ext) {
    'jpg' ||
    'jpeg' ||
    'png' ||
    'gif' ||
    'webp' ||
    'heic' ||
    'heif' ||
    'bmp' ||
    'svg' ||
    'avif' => const FileTypeStyle(
      icon: Icons.image_rounded,
      color: Color(0xFF30B158),
      label: '图片',
    ),
    'mp4' || 'mov' || 'mkv' || 'avi' || 'webm' || 'm4v' => const FileTypeStyle(
      icon: Icons.movie_rounded,
      color: Color(0xFF7D5CFF),
      label: '视频',
    ),
    'mp3' ||
    'm4a' ||
    'aac' ||
    'wav' ||
    'flac' ||
    'ogg' ||
    'opus' => const FileTypeStyle(
      icon: Icons.music_note_rounded,
      color: Color(0xFFFF9F0A),
      label: '音频',
    ),
    'zip' ||
    'rar' ||
    '7z' ||
    'tar' ||
    'gz' ||
    'bz2' ||
    'xz' => const FileTypeStyle(
      icon: Icons.folder_zip_rounded,
      color: Color(0xFFA2845E),
      label: '压缩包',
    ),
    'pdf' => const FileTypeStyle(
      icon: Icons.picture_as_pdf_rounded,
      color: Color(0xFFFF453A),
      label: 'PDF',
    ),
    'doc' ||
    'docx' ||
    'txt' ||
    'md' ||
    'rtf' ||
    'xls' ||
    'xlsx' ||
    'ppt' ||
    'pptx' ||
    'csv' ||
    'odt' => const FileTypeStyle(
      icon: Icons.description_rounded,
      color: Color(0xFF0A84FF),
      label: '文档',
    ),
    'dart' ||
    'js' ||
    'ts' ||
    'py' ||
    'go' ||
    'rs' ||
    'java' ||
    'kt' ||
    'swift' ||
    'c' ||
    'cpp' ||
    'h' ||
    'json' ||
    'yaml' ||
    'yml' ||
    'html' ||
    'css' ||
    'sh' => const FileTypeStyle(
      icon: Icons.code_rounded,
      color: Color(0xFF5E5CE6),
      label: '代码',
    ),
    _ => const FileTypeStyle(
      icon: Icons.insert_drive_file_rounded,
      color: Color(0xFF8E8E93),
      label: '文件',
    ),
  };
}

/// 文件消息卡:类型玻璃图标、文件名(两行省略)、大小 + 状态文案、
/// 传输中环形 + 线性进度与暂停/继续钮、失败重试钮。
class FileCardBubble extends StatelessWidget {
  const FileCardBubble({
    super.key,
    required this.fileName,
    required this.fileSize,
    this.state = FileTransferState.done,
    this.progress = 0,
    this.speedLabel,
    this.errorLabel,
    this.paused = false,
    this.mine = false,
    this.onTap,
    this.onPauseResume,
    this.onRetry,
    this.maxWidth = 300,
  });

  final String fileName;

  /// 字节数。
  final int fileSize;
  final FileTransferState state;

  /// 0..1,transferring 时生效。
  final double progress;

  /// 如 '2.3 MB/s',transferring 时拼到状态文案后。
  final String? speedLabel;

  /// failed 时的明确失败原因(中继停滞/对方不可达等),显示在状态行下方。
  final String? errorLabel;

  /// transferring 且已暂停:按钮变继续、文案变「已暂停」。
  final bool paused;

  /// 我方气泡配色(皮肤渐变 + 反白文字)。
  final bool mine;

  final VoidCallback? onTap;

  /// transferring 时的暂停/继续(传 null 则不显示按钮)。
  final VoidCallback? onPauseResume;

  /// failed 时的重试(传 null 则不显示按钮)。
  final VoidCallback? onRetry;

  final double maxWidth;

  String get _subtitle {
    final size = formatBytes(fileSize);
    return switch (state) {
      FileTransferState.done => '$size · ${fileTypeStyleFor(fileName).label}',
      FileTransferState.pending => '$size · 等待中',
      FileTransferState.failed => '$size · 传输失败',
      FileTransferState.transferring => [
        size,
        if (paused) '已暂停',
        '${(progress.clamp(0.0, 1.0) * 100).round()}%',
        if (!paused && speedLabel != null && speedLabel!.isNotEmpty)
          speedLabel!,
      ].join(' · '),
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final style = fileTypeStyleFor(fileName);
    final fg = mine ? p.onBubbleMine : p.textPrimary;
    final fgSecondary = mine
        ? p.onBubbleMine.withValues(alpha: 0.75)
        : p.textSecondary;
    final clamped = progress.clamp(0.0, 1.0);
    final transferring = state == FileTransferState.transferring;

    return Semantics(
      button: onTap != null,
      label: '$fileName，$_subtitle',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(maxWidth: maxWidth),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            gradient: mine ? p.accentGradient : null,
            color: mine ? null : p.bubbleTheirs,
            borderRadius: BorderRadius.circular(kMediaBubbleRadius),
            border: mine
                ? null
                : Border.all(color: p.separator.withValues(alpha: 0.6)),
            boxShadow: [
              BoxShadow(
                color: p.cardShadowTight,
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // 类型图标 + 传输环形进度。
              Stack(
                alignment: Alignment.center,
                children: [
                  AppIconTile(
                    style.icon,
                    size: AppIconSize.large,
                    color: style.color,
                    semanticLabel: style.label,
                  ),
                  if (transferring || state == FileTransferState.pending)
                    SizedBox(
                      width: AppIconSize.large + 6,
                      height: AppIconSize.large + 6,
                      child: CircularProgressIndicator(
                        value: transferring ? clamped : null,
                        strokeWidth: 3,
                        color: mine ? p.onBubbleMine : p.accent,
                        backgroundColor: (mine ? p.onBubbleMine : p.accent)
                            .withValues(alpha: 0.18),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      fileName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: fg,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: state == FileTransferState.failed
                            ? (mine ? p.onBubbleMine : p.critical)
                            : fgSecondary,
                        fontWeight: state == FileTransferState.failed
                            ? FontWeight.w600
                            : FontWeight.normal,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (state == FileTransferState.failed &&
                        errorLabel != null &&
                        errorLabel!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        errorLabel!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.35,
                          color: mine ? p.onBubbleMine : p.critical,
                        ),
                      ),
                    ],
                    if (transferring) ...[
                      const SizedBox(height: 6),
                      LinearProgressIndicator(
                        value: clamped,
                        minHeight: 4,
                        borderRadius: BorderRadius.circular(2),
                        color: mine ? p.onBubbleMine : p.accent,
                        backgroundColor: (mine ? p.onBubbleMine : p.accent)
                            .withValues(alpha: 0.18),
                      ),
                    ],
                  ],
                ),
              ),
              if (transferring && onPauseResume != null) ...[
                const SizedBox(width: 8),
                _RoundActionButton(
                  key: const ValueKey('file-pause-resume'),
                  icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                  semanticLabel: paused ? '继续传输' : '暂停传输',
                  foreground: fg,
                  fill: (mine ? p.onBubbleMine : p.accent).withValues(
                    alpha: 0.16,
                  ),
                  onTap: onPauseResume,
                ),
              ] else if (state == FileTransferState.failed &&
                  onRetry != null) ...[
                const SizedBox(width: 8),
                _RoundActionButton(
                  key: const ValueKey('file-retry'),
                  icon: Icons.refresh_rounded,
                  semanticLabel: '重试',
                  foreground: mine ? p.onBubbleMine : p.critical,
                  fill: (mine ? p.onBubbleMine : p.critical).withValues(
                    alpha: 0.14,
                  ),
                  onTap: onRetry,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _RoundActionButton extends StatelessWidget {
  const _RoundActionButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.foreground,
    required this.fill,
    required this.onTap,
  });

  final IconData icon;
  final String semanticLabel;
  final Color foreground;
  final Color fill;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(shape: BoxShape.circle, color: fill),
          child: Icon(icon, size: 20, color: foreground),
        ),
      ),
    );
  }
}

/// ---------------------------------------------------------------------------
/// 媒体 + caption 同气泡:媒体在上、文字在下,共用一个气泡圆角与底色。
/// 无 caption 时时间以胶囊浮在媒体右下角(Telegram 式)。
/// ---------------------------------------------------------------------------
class MediaCaptionBubble extends StatelessWidget {
  const MediaCaptionBubble({
    super.key,
    required this.media,
    this.caption,
    this.captionWidget,
    this.timeLabel,
    this.mine = false,
    this.trailing,
    // 与媒体组件默认宽一致,caption 不会把气泡撑得比媒体宽;
    // 媒体改了 maxWidth 时这里同步传。
    this.maxWidth = 320,
    this.borderRadius = kMediaBubbleRadius,
  });

  /// 媒体组件(通常是 [MediaAlbumGrid]/[InlineVideoBubble])。
  final Widget media;

  /// 纯文本 caption;[captionWidget] 非空时优先用后者(富文本/链接等)。
  final String? caption;
  final Widget? captionWidget;

  /// 如 '12:30',显示在 caption 右下(或无 caption 时浮在媒体上)。
  final String? timeLabel;

  /// 我方气泡配色(皮肤渐变 + 反白文字)。
  final bool mine;

  /// 时间旁的附加标记(如已读对勾),父级自备。
  final Widget? trailing;

  final double maxWidth;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final hasCaption =
        captionWidget != null || (caption != null && caption!.isNotEmpty);
    final fg = mine ? p.onBubbleMine : p.textPrimary;
    final timeColor = mine
        ? p.onBubbleMine.withValues(alpha: 0.75)
        : p.textMuted;

    Widget timeRow({required bool onMedia}) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (timeLabel != null)
            Text(
              timeLabel!,
              style: TextStyle(
                fontSize: 11,
                color: onMedia ? Colors.white : timeColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          if (trailing != null) ...[const SizedBox(width: 3), trailing!],
        ],
      );
    }

    final Widget content;
    if (hasCaption) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          media,
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 7, 10, 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                captionWidget ??
                    Text(
                      caption!,
                      style: TextStyle(fontSize: 15, height: 1.4, color: fg),
                    ),
                if (timeLabel != null || trailing != null)
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: timeRow(onMedia: false),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    } else if (timeLabel != null || trailing != null) {
      content = Stack(
        children: [
          media,
          Positioned(
            right: 8,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(GlassRadius.pill),
              ),
              child: timeRow(onMedia: true),
            ),
          ),
        ],
      );
    } else {
      content = media;
    }

    // 定宽而非 IntrinsicWidth:媒体组件内部用 LayoutBuilder,不支持
    // intrinsic 测量;媒体气泡本来就是定宽形态。
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : maxWidth;
        final width = math.min(maxWidth, available);
        return Container(
          width: width,
          decoration: BoxDecoration(
            gradient: mine ? p.accentGradient : null,
            color: mine ? null : p.bubbleTheirs,
            borderRadius: BorderRadius.circular(borderRadius),
            border: mine
                ? null
                : Border.all(color: p.separator.withValues(alpha: 0.6)),
            boxShadow: [
              BoxShadow(
                color: p.cardShadowTight,
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(borderRadius),
            child: content,
          ),
        );
      },
    );
  }
}
