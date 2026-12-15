import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:file_picker/file_picker.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'toast.dart';
import 'widgets/app_icon.dart';

/// 图片全屏预览:双击缩放 + 双指捏合缩放 + 拖动平移。
class ImageViewerPage extends StatefulWidget {
  const ImageViewerPage({
    super.key,
    required this.path,
    this.heroTag,
    this.paths,
    this.initialIndex = 0,
  });
  final String path;
  final String? heroTag;

  /// 相册滑动:同会话全部图片路径(空=单图)。
  final List<String>? paths;
  final int initialIndex;

  @override
  State<ImageViewerPage> createState() => _ImageViewerPageState();
}

class _ImageViewerPageState extends State<ImageViewerPage> {
  final _controller = TransformationController();
  var _zoomed = false;
  late int _index = widget.initialIndex;
  late final _pageController = PageController(initialPage: _index);

  List<String> get _paths =>
      (widget.paths == null || widget.paths!.isEmpty)
      ? [widget.path]
      : widget.paths!;

  Future<void> _saveCurrent() async {
    final path = _paths[_index];
    try {
      final bytes = await File(path).readAsBytes();
      final saved = await FilePicker.saveFile(
        dialogTitle: '保存图片',
        fileName: path.split('/').last,
        bytes: bytes,
      );
      if (saved != null) showToast('已保存到 $saved');
    } catch (e) {
      showToast('保存失败: $e', type: ToastType.error);
    }
  }

  void _toggleZoom(Offset focalPoint) {
    setState(() {
      if (_zoomed) {
        _controller.value = Matrix4.identity();
      } else {
        _controller.value = Matrix4.identity()
          ..translateByDouble(-focalPoint.dx * 1.5, -focalPoint.dy * 1.5, 0, 1)
          ..scaleByDouble(2.5, 2.5, 2.5, 1);
      }
      _zoomed = !_zoomed;
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final paths = _paths;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        iconTheme: const IconThemeData(color: Colors.white),
        title: paths.length > 1
            ? Text(
                '${_index + 1} / ${paths.length}',
                style: const TextStyle(color: Colors.white, fontSize: 14),
              )
            : null,
        actions: [
          IconButton(
            tooltip: '保存',
            icon: const AppGlyph(
              Icons.download_outlined,
              color: Colors.white,
              size: 22,
            ),
            onPressed: _saveCurrent,
          ),
        ],
      ),
      body: PageView.builder(
        controller: _pageController,
        itemCount: paths.length,
        physics: _zoomed
            ? const NeverScrollableScrollPhysics()
            : const PageScrollPhysics(),
        onPageChanged: (i) => setState(() {
          _index = i;
          _zoomed = false;
          _controller.value = Matrix4.identity();
        }),
        itemBuilder: (context, i) => GestureDetector(
          onDoubleTapDown: (d) => _toggleZoom(d.localPosition),
          child: InteractiveViewer(
            transformationController: i == _index ? _controller : null,
            minScale: 0.5,
            maxScale: 6,
            child: Center(
              child: Hero(
                tag: i == widget.initialIndex
                    ? (widget.heroTag ?? paths[i])
                    : paths[i],
                child: Image.file(
                  File(paths[i]),
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const AppGlyph(
                    Icons.broken_image_outlined,
                    color: Colors.white54,
                    size: 80,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 视频全屏播放页(media_kit,全平台,自带控制条)。
class VideoPlayerPage extends StatefulWidget {
  const VideoPlayerPage({super.key, required this.path, required this.title});
  final String path;
  final String title;

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  late final _player = Player();
  late final _controller = VideoController(_player);
  String? _error;
  StreamSubscription? _errorSub;

  @override
  void initState() {
    super.initState();
    _init();
    // 视频打开失败经 error 流上报(open() 对损坏文件可能不抛异常),
    // 旧版只显示黑屏;同时 setState 前判 mounted。
    _errorSub = _player.stream.error.listen((e) {
      if (mounted && _error == null) {
        setState(() => _error = e);
      }
    });
  }

  Future<void> _init() async {
    try {
      await _player.open(Media(widget.path));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  void dispose() {
    unawaited(_errorSub?.cancel() ?? Future.value());
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(widget.title,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 14)),
        actions: [
          for (final rate in [1.0, 1.5, 2.0])
            TextButton(
              onPressed: () => _player.setRate(rate),
              child: Text(
                '${rate}x',
                style: const TextStyle(color: Colors.white),
              ),
            ),
        ],
      ),
      body: Center(
        child: _error != null
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Text('播放失败:\n$_error',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.redAccent)),
              )
            : Video(
                controller: _controller,
                fill: Colors.black,
              ),
      ),
    );
  }
}
