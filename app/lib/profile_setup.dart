import 'dart:convert';
import 'dart:typed_data';

import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'assets_data.dart';
import 'avatar.dart';
import 'theme/glass_tokens.dart';
import 'widgets/glass.dart';

/// 内置图片资产目录:默认头像包(二次元男/女各 2)、聊天壁纸、App icon。
/// 图片以 base64 文本内嵌(assets_data.dart),运行时解码缓存。
class BuiltinAssets {
  static final Map<String, Uint8List> _cache = {};

  static Uint8List bytesOf(String b64) =>
      _cache.putIfAbsent(b64, () => base64Decode(b64));

  static ImageProvider imageOf(String b64) => MemoryImage(bytesOf(b64));

  static ImageProvider get appIcon => imageOf(appIconB64);
}

class AvatarChoice {
  const AvatarChoice(this.id, this.name, this.b64, this.female);
  final String id;
  final String name;
  final String b64;
  final bool female;
  ImageProvider get image => BuiltinAssets.imageOf(b64);
}

const avatarPack = <AvatarChoice>[
  AvatarChoice('male_1', '阿澈', avatarMale1B64, false),
  AvatarChoice('male_2', '凛', avatarMale2B64, false),
  AvatarChoice('female_1', '晚晴', avatarFemale1B64, true),
  AvatarChoice('female_3', '棠梨', avatarFemale3B64, true),
];

class WallpaperChoice {
  const WallpaperChoice(this.id, this.name, this.b64);
  final String id;
  final String name;
  final String b64;
  ImageProvider get image => BuiltinAssets.imageOf(b64);
}

const wallpaperPack = <WallpaperChoice>[
  WallpaperChoice('wall_1', '晨雾山峦', wallpaper1B64),
  WallpaperChoice('wall_2', '黄昏海面', wallpaper2B64),
  WallpaperChoice('wall_3', '深蓝夜空', wallpaper3B64),
  WallpaperChoice('wall_4', '玻璃流体', wallpaper4B64),
];

/// 个人资料本地项:个性签名(协议暂无签名字段,先本地展示)、
/// 选过的默认头像 id、聊天壁纸 id、首次资料设置完成标记。
class ProfilePrefs {
  static const _kSignature = 'profile_signature';
  static const _kAvatarId = 'profile_avatar_id';
  static const _kWallpaper = 'chat_wallpaper';
  static const _kSetupDone = 'profile_setup_done';

  static final ValueNotifier<String> signature = ValueNotifier('');
  static final ValueNotifier<String?> wallpaperId = ValueNotifier(null);

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      signature.value = prefs.getString(_kSignature) ?? '';
      wallpaperId.value = prefs.getString(_kWallpaper);
    } catch (_) {}
  }

  static Future<bool> setupDone() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_kSetupDone) == true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> save({
    String? signatureText,
    String? avatarId,
    bool markDone = false,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (signatureText != null) {
        await prefs.setString(_kSignature, signatureText);
        signature.value = signatureText;
      }
      if (avatarId != null) await prefs.setString(_kAvatarId, avatarId);
      if (markDone) await prefs.setBool(_kSetupDone, true);
    } catch (_) {}
  }

  static Future<void> setWallpaper(String? id) async {
    wallpaperId.value = id;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (id == null) {
        await prefs.remove(_kWallpaper);
      } else {
        await prefs.setString(_kWallpaper, id);
      }
    } catch (_) {}
  }

  static WallpaperChoice? get wallpaper {
    final id = wallpaperId.value;
    for (final w in wallpaperPack) {
      if (w.id == id) return w;
    }
    return null;
  }
}

/// 把选中的默认头像真正设为我的头像:原图落盘 + 生成同步档 +
/// broadcastProfile 同步给已配对设备(与手动选图同一通道)。
Future<void> applyAvatarChoice(
  LittleLawEngine engine,
  AvatarChoice choice,
) async {
  final raw = BuiltinAssets.bytesOf(choice.b64);
  final bytes = await Avatars.toPng(raw) ?? raw;
  final syncBytes = await Avatars.encodeCapped(bytes);
  Avatars.invalidate();
  await engine.setMyAvatar(bytes, syncBytes: syncBytes);
  await ProfilePrefs.save(avatarId: choice.id);
}

/// 首次资料设置 / 更换默认头像页:选头像 + 昵称 + 个性签名。
class ProfileSetupPage extends StatefulWidget {
  const ProfileSetupPage({
    super.key,
    required this.engine,
    this.firstRun = false,
  });

  final LittleLawEngine engine;

  /// 首次启动引导形态:可跳过;设置里进入则为更换形态。
  final bool firstRun;

  @override
  State<ProfileSetupPage> createState() => _ProfileSetupPageState();
}

class _ProfileSetupPageState extends State<ProfileSetupPage> {
  bool _female = false;
  AvatarChoice _selected = avatarPack.first;
  late final TextEditingController _name;
  late final TextEditingController _sig;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.engine.identity.deviceName);
    _sig = TextEditingController(text: ProfilePrefs.signature.value);
  }

  @override
  void dispose() {
    _name.dispose();
    _sig.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await applyAvatarChoice(widget.engine, _selected);
      final name = _name.text.trim();
      if (name.isNotEmpty && name != widget.engine.identity.deviceName) {
        await widget.engine.renameDevice(name);
        widget.engine.sync.broadcastProfile();
      }
      await ProfilePrefs.save(
        signatureText: _sig.text.trim(),
        markDone: true,
      );
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _skip() async {
    await ProfilePrefs.save(markDone: true);
    if (mounted) Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final choices = avatarPack.where((c) => c.female == _female).toList();
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const Positioned.fill(child: GlassBackground()),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.firstRun ? '先认识一下' : '更换头像',
                                style: GlassText.largeTitle(p),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '选一张头像,起个昵称——配对的设备会看到它',
                                style: GlassText.body(p)
                                    .copyWith(color: p.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        if (widget.firstRun)
                          TextButton(
                            onPressed: _busy ? null : _skip,
                            child: Text(
                              '跳过',
                              style: GlassText.body(p)
                                  .copyWith(color: p.accent),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    // 大预览:选中头像 + 渐变光环,切换带弹簧缩放。
                    Center(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 380),
                        switchInCurve: const Cubic(0.32, 1.35, 0.42, 1),
                        transitionBuilder: (child, anim) => ScaleTransition(
                          scale: Tween(begin: 0.82, end: 1.0).animate(anim),
                          child: FadeTransition(opacity: anim, child: child),
                        ),
                        child: Container(
                          key: ValueKey(_selected.id),
                          width: 132,
                          height: 132,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: p.accentGradient,
                            boxShadow: [
                              BoxShadow(
                                color: p.accent.withValues(alpha: 0.38),
                                blurRadius: 36,
                                offset: const Offset(0, 14),
                              ),
                            ],
                          ),
                          padding: const EdgeInsets.all(3.5),
                          child: ClipOval(
                            child: Image(
                              image: _selected.image,
                              fit: BoxFit.cover,
                              width: double.infinity,
                              height: double.infinity,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Center(
                      child: Text(_selected.name, style: GlassText.title3(p)),
                    ),
                    const SizedBox(height: 20),
                    Center(
                      child: GlassSegmentedControl<bool>(
                      values: const [false, true],
                      labelOf: (v) => v ? '女生' : '男生',
                      selected: _female,
                      onChanged: (v) => setState(() {
                        _female = v;
                        _selected = avatarPack.firstWhere(
                          (c) => c.female == v,
                        );
                      }),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 280),
                        child: GridView.count(
                          crossAxisCount: 2,
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          mainAxisSpacing: 14,
                          crossAxisSpacing: 14,
                          childAspectRatio: 0.82,
                          children: [
                            for (final c in choices)
                              _AvatarTile(
                                choice: c,
                                selected: c.id == _selected.id,
                                onTap: () => setState(() => _selected = c),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    Text('昵称', style: GlassText.label(p)),
                    const SizedBox(height: 8),
                    GlassTextField(
                      controller: _name,
                      hint: '对方看到的名字',
                      prefixIcon: Icons.badge_outlined,
                    ),
                    const SizedBox(height: 14),
                    Text('个性签名', style: GlassText.label(p)),
                    const SizedBox(height: 8),
                    GlassTextField(
                      controller: _sig,
                      hint: '一句话介绍自己(可选)',
                      prefixIcon: Icons.auto_awesome_outlined,
                    ),
                    const SizedBox(height: 26),
                    GlassButton(
                      label: _busy ? '正在设置…' : '就用这个',
                      icon: Icons.check_rounded,
                      expand: true,
                      onPressed: _busy ? null : _confirm,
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

class _AvatarTile extends StatelessWidget {
  const _AvatarTile({
    required this.choice,
    required this.selected,
    required this.onTap,
  });

  final AvatarChoice choice;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 260),
              curve: const Cubic(0.32, 1.2, 0.42, 1),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: selected ? p.accentGradient : null,
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: p.accent.withValues(alpha: 0.35),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ]
                    : null,
              ),
              padding: EdgeInsets.all(selected ? 3 : 0),
              child: ClipOval(
                child: Image(
                  image: choice.image,
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: double.infinity,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            choice.name,
            style: GlassText.caption(p).copyWith(
              color: selected ? p.accent : p.textSecondary,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
