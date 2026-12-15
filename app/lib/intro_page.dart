import 'package:material_ui/material_ui.dart';

import 'i18n.dart';
import 'theme/glass_tokens.dart';
import 'widgets/glass.dart';
import 'widgets/app_icon.dart';

/// 首次使用引导:4 页滑切,看完即不再出现(设置页可重看)。
class IntroPage extends StatefulWidget {
  const IntroPage({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  State<IntroPage> createState() => _IntroPageState();
}

class _IntroPageState extends State<IntroPage> {
  final _controller = PageController();
  int _page = 0;

  static const _pages = [
    (
      Icons.lock_outline,
      '端到端加密',
      '没有中心服务器。消息、文件只在你的设备之间直达并加密存放,'
          '第三方(包括中转服务器)只能看到密文。',
    ),
    (
      Icons.hub_outlined,
      '四种连接',
      '同一网络自动发现;碰一碰/扫一扫免 PIN;没有路由器用热点;'
          '跨互联网走 WebRTC 打洞,可自建中继补齐离线送达。',
    ),
    (
      Icons.forum_outlined,
      '聊天与群',
      '文字、语音、图片、视频、文件、剪贴板、表情回应、已读回执、'
          '消息搜索;建群拉群一样不落。',
    ),
    (
      Icons.folder_outlined,
      '文件自动归档',
      '收到的内容按设备/群自动分目录(图片/视频/语音/文件),'
          '磁盘上以密文存放,查看时自动解密。',
    ),
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _next() {
    if (_page == _pages.length - 1) {
      widget.onDone();
      return;
    }
    _controller.nextPage(
        duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const Positioned.fill(child: GlassBackground()),
          SafeArea(
            child: Column(
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4, right: 8),
                    child: TextButton(
                      onPressed: widget.onDone,
                      child: Text(L10n.t('intro.skip')),
                    ),
                  ),
                ),
                Expanded(
                  child: PageView.builder(
                    controller: _controller,
                    itemCount: _pages.length,
                    onPageChanged: (i) {
                      if (mounted) setState(() => _page = i);
                    },
                    itemBuilder: (ctx, i) {
                      final (icon, title, body) = _pages[i];
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 28, vertical: 8),
                        child: SingleChildScrollView(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: (MediaQuery.sizeOf(ctx).height -
                                      MediaQuery.paddingOf(ctx).vertical -
                                      180)
                                  .clamp(0.0, 560.0)
                                  .toDouble(),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  width: 96,
                                  height: 96,
                                  decoration: BoxDecoration(
                                    gradient: p.accentGradient,
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color:
                                            p.accent.withValues(alpha: 0.35),
                                        blurRadius: 28,
                                        offset: const Offset(0, 10),
                                      ),
                                    ],
                                  ),
                                  child: AppGlyph(icon,
                                      color: p.onAccent, size: 44),
                                ),
                                const SizedBox(height: 28),
                                Text(title, style: GlassText.title2(p)),
                                const SizedBox(height: 14),
                                Text(body,
                                    textAlign: TextAlign.center,
                                    style: GlassText.body(p).copyWith(
                                      color: p.textSecondary,
                                      height: 1.6,
                                    )),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < _pages.length; i++)
                      AnimatedContainer(
                        duration: GlassMotion.tint,
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: i == _page ? 22 : 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: i == _page ? p.accent : p.separator,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      GlassSpace.gutter, GlassSpace.xl, GlassSpace.gutter, GlassSpace.xl),
                  child: GlassButton(
                    label: _page == _pages.length - 1
                        ? L10n.t('intro.start')
                        : L10n.t('intro.next'),
                    expand: true,
                    onPressed: _next,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
