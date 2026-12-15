import 'package:material_ui/material_ui.dart';

import 'i18n.dart';
import 'theme/glass_tokens.dart';
import 'widgets/glass.dart';

/// 首次使用引导:4 页滑切,看完即不再出现(设置页可重看)。
/// 新风格:皮肤氛围背景 + 小号线性图标(无底座)+ 大标题 +
/// 特性行卡片,顶部品牌行与分段进度,右上跳过。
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
      Icons.lock_outline_rounded,
      '端到端加密',
      '没有账号,没有云端聊天记录。消息和文件只在你的设备之间直达,'
          '第三方(包括中转服务器)只能看到密文。',
      ['无账号注册,打开就能用', '聊天记录只存在自己设备上', '安全码可当面核对身份'],
    ),
    (
      Icons.hub_outlined,
      '四种连接',
      '在家、在公司、没网、出门在外,总有一条路能连上你的设备和好友。',
      ['同一网络自动发现,直连传输', '扫码 / 碰一碰免 PIN 配对', '热点直连与 WebRTC 远程打洞'],
    ),
    (
      Icons.forum_outlined,
      '聊天与群',
      '该有的都有:富文本、内嵌图片视频文件、语音通话,还有收藏、'
          '置顶和阅后即焚。',
      ['Telegram 级富文本与媒体气泡', '语音 / 视频通话与屏幕共享', '群聊、@提醒与已读回执'],
    ),
    (
      Icons.folder_outlined,
      '文件中心',
      '收到的文件自动归档,传一半断了能续上,磁盘上以密文存放,'
          '查看时自动解密。',
      ['按图片 / 视频 / 文件自动分类', '大文件断点续传带进度', '剪贴板在设备间同步'],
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
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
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
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  children: [
                    // 品牌行 + 跳过。
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 12, 0),
                      child: Row(
                        children: [
                          Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 20,
                            color: p.accent,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'LittleLaw',
                            style: GlassText.headline(p).copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: widget.onDone,
                            child: Text(
                              L10n.t('intro.skip'),
                              style: GlassText.body(p).copyWith(
                                color: p.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // 分段进度条。
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
                      child: Row(
                        children: [
                          for (var i = 0; i < _pages.length; i++) ...[
                            if (i > 0) const SizedBox(width: 6),
                            Expanded(
                              child: AnimatedContainer(
                                duration: GlassMotion.tint,
                                height: 3,
                                decoration: BoxDecoration(
                                  color: i <= _page ? p.accent : p.separator,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ],
                        ],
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
                          final (icon, title, body, features) = _pages[i];
                          return SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(24, 36, 24, 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(icon, size: 34, color: p.accent),
                                const SizedBox(height: 18),
                                Text(
                                  '${i + 1} / ${_pages.length}',
                                  style: GlassText.caption(p).copyWith(
                                    color: p.accent,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  title,
                                  style: GlassText.largeTitle(p).copyWith(
                                    fontSize: 34,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  body,
                                  style: GlassText.bodyLarge(p).copyWith(
                                    color: p.textSecondary,
                                    height: 1.6,
                                  ),
                                ),
                                const SizedBox(height: 26),
                                Container(
                                  decoration: BoxDecoration(
                                    color: p.cardTop.withValues(alpha: 0.82),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: p.separator,
                                      width: 0.5,
                                    ),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 6,
                                  ),
                                  child: Column(
                                    children: [
                                      for (var j = 0;
                                          j < features.length;
                                          j++) ...[
                                        if (j > 0)
                                          Divider(
                                            height: 0.5,
                                            color: p.separator,
                                          ),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 13,
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.check_rounded,
                                                size: 18,
                                                color: p.accent,
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: Text(
                                                  features[j],
                                                  style: GlassText.body(p),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        GlassSpace.gutter,
                        GlassSpace.md,
                        GlassSpace.gutter,
                        GlassSpace.xl,
                      ),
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
            ),
          ),
        ],
      ),
    );
  }
}
