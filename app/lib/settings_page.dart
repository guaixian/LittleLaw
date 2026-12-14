import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:littlelaw_core/littlelaw_core.dart' show runLlBench;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup.dart';
import 'globals.dart';
import 'theme/glass_tokens.dart';
import 'toast.dart';
import 'webrtc_link.dart';
import 'widgets/glass.dart';

/// 设置页:WebRTC ICE 服务器(STUN/TURN)配置。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.rtc});
  final WebRtcLinkManager rtc;

  static const _keyIceServers = 'ice_servers';
  static const _keyTurnUsername = 'turn_username';
  static const _keyTurnCredential = 'turn_credential';
  static const _keyRendezvousUrl = 'rendezvous_url';
  static const _keyUpnpEnabled = 'upnp_enabled';

  /// 启动时加载持久化配置。
  static Future<List<String>> loadIceServers() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_keyIceServers) ??
        WebRtcLinkManager.defaultIceServers;
  }

  /// 启动时加载中转服务器地址(空 = 内置公共服务)。
  static Future<String> loadRendezvousUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyRendezvousUrl) ?? '';
  }

  /// UPnP 端口映射开关(默认关,隐私自决)。
  static Future<bool> loadUpnpEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyUpnpEnabled) ?? false;
  }

  /// TURN 用户名/密码(启动时加载,供 WebRTC 链路与音视频通话共用)。
  static Future<(String?, String?)> loadTurnCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    String? norm(String? v) =>
        (v == null || v.trim().isEmpty) ? null : v.trim();
    return (
      norm(prefs.getString(_keyTurnUsername)),
      norm(prefs.getString(_keyTurnCredential)),
    );
  }

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _benchBusy = false;
  List<String> _benchLines = const [];
  // 急切初始化:_load 完成前离开页面时 dispose 无条件释放,
  // 不依赖 _loaded 标志猜控制器是否已创建。
  final _iceCtrl = TextEditingController();
  final _turnUserCtrl = TextEditingController();
  final _turnPassCtrl = TextEditingController();
  final _rendezvousCtrl = TextEditingController();
  bool _loaded = false;

  /// 备份创建/恢复进行中:防连点重入(重复打包/重复覆盖恢复)。
  bool _backupBusy = false;
  bool _rcConnected = false;
  bool _upnpEnabled = false;
  StreamSubscription? _rcSub;

  @override
  void initState() {
    super.initState();
    _load();
    // 中转服务器连接状态指示。
    final rc = widget.rtc.engine.rendezvous;
    _rcConnected = rc?.connected ?? false;
    _rcSub = rc?.connectionState.listen((up) {
      if (mounted) setState(() => _rcConnected = up);
    });
  }

  @override
  void dispose() {
    _rcSub?.cancel();
    _iceCtrl.dispose();
    _turnUserCtrl.dispose();
    _turnPassCtrl.dispose();
    _rendezvousCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    // 加载期间离开页面:控制器已 dispose,不再写入/setState。
    if (!mounted) return;
    final servers =
        prefs.getStringList(SettingsPage._keyIceServers) ??
        WebRtcLinkManager.defaultIceServers;
    _iceCtrl.text = servers.join('\n');
    _turnUserCtrl.text = prefs.getString(SettingsPage._keyTurnUsername) ?? '';
    _turnPassCtrl.text = prefs.getString(SettingsPage._keyTurnCredential) ?? '';
    _rendezvousCtrl.text =
        prefs.getString(SettingsPage._keyRendezvousUrl) ?? '';
    _upnpEnabled = prefs.getBool(SettingsPage._keyUpnpEnabled) ?? false;
    setState(() => _loaded = true);
  }

  Future<void> _save() async {
    final servers = _iceCtrl.text
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (servers.isEmpty) {
      showToast('至少保留一个 STUN 服务器', type: ToastType.error);
      return;
    }
    // await 前捕获全部输入:保存期间离开页面控制器会被 dispose,
    // 之后只能用捕获值;保存本身照常完成,不因离开而丢失。
    final turnUser = _turnUserCtrl.text.trim();
    final turnPass = _turnPassCtrl.text.trim();
    final rendezvousUrl = _rendezvousCtrl.text.trim();
    final upnpEnabled = _upnpEnabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(SettingsPage._keyIceServers, servers);
    await prefs.setString(SettingsPage._keyTurnUsername, turnUser);
    await prefs.setString(SettingsPage._keyTurnCredential, turnPass);
    await prefs.setString(SettingsPage._keyRendezvousUrl, rendezvousUrl);
    await prefs.setBool(SettingsPage._keyUpnpEnabled, upnpEnabled);
    widget.rtc.iceServers = servers;
    widget.rtc.configureTurn(
      username: turnUser.isEmpty ? null : turnUser,
      credential: turnPass.isEmpty ? null : turnPass,
    );
    // 通话与链路共用同一份 TURN 凭据(旧版通话侧拿不到,打洞失败即断)。
    callManager?.configureTurn(
      username: turnUser.isEmpty ? null : turnUser,
      credential: turnPass.isEmpty ? null : turnPass,
    );
    showToast('已保存,中转服务器与 UPnP 设置在下次启动生效', type: ToastType.success);
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const GlassScaffold(
        title: '设置',
        body: Center(child: CircularProgressIndicator()),
      );
    }
    final p = GlassPalette.of(context);
    return GlassScaffold(
      title: '设置',
      body: ListView(
        padding: const EdgeInsets.only(bottom: 0),
        children: [
          const SectionHeader('中转服务器'),
          GlassGroup(
            children: [
              GlassRow(
                icon: Icons.cloud_outlined,
                iconColor: const Color(0xFF2AABEE),
                title: '中转服务器(可选)',
                subtitle: _rcConnected ? '已连接' : '未连接',
                trailing: StatusDot(
                  color: _rcConnected ? p.good : p.textMuted,
                  size: 9,
                  ring: false,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  GlassSpace.lg,
                  4,
                  GlassSpace.lg,
                  GlassSpace.md,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '配置后:重启自动重连远程设备、离线消息经服务器暂存送达、'
                      '远程配对一扫即成。留空 = 内置公共服务 littlelaw.joywiki.cc;'
                      '填 off = 关闭(纯 NoServer);或填自建地址。',
                      style: GlassText.caption(p),
                    ),
                    const SizedBox(height: GlassSpace.sm),
                    GlassTextField(
                      controller: _rendezvousCtrl,
                      hint: '留空默认 wss://littlelaw.joywiki.cc/ws',
                      style: GlassText.mono(p),
                    ),
                  ],
                ),
              ),
              GlassRow(
                icon: Icons.router_outlined,
                iconColor: const Color(0xFF5AC8FA),
                title: 'UPnP 端口映射',
                subtitle:
                    '在路由器上映射端口,获得公网直连端点。会公布当前公网 IP:端口,'
                    '内容仍全程加密。默认关闭。',
                trailing: Switch.adaptive(
                  value: _upnpEnabled,
                  activeThumbColor: p.accent,
                  onChanged: (v) => setState(() => _upnpEnabled = v),
                ),
              ),
            ],
          ),
          const SectionHeader('STUN / TURN'),
          GlassGroup(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  GlassSpace.lg,
                  GlassSpace.sm,
                  GlassSpace.lg,
                  GlassSpace.sm,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'STUN 用于跨互联网打洞时获取本机公网地址(无状态"照妖镜",'
                      '不经手数据);TURN 是 CGNAT 下打洞失败时的兜底中继。',
                      style: GlassText.caption(p),
                    ),
                    const SizedBox(height: GlassSpace.sm),
                    GlassTextField(
                      controller: _iceCtrl,
                      hint: 'stun:stun.l.google.com:19302',
                      minLines: 5,
                      maxLines: 8,
                      style: GlassText.mono(p),
                    ),
                    const SizedBox(height: GlassSpace.md),
                    GlassTextField(
                      controller: _turnUserCtrl,
                      hint: 'TURN 用户名(可选)',
                    ),
                    const SizedBox(height: GlassSpace.sm),
                    GlassTextField(
                      controller: _turnPassCtrl,
                      hint: 'TURN 密码(可选)',
                      obscureText: true,
                    ),
                  ],
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              GlassSpace.gutter,
              GlassSpace.md,
              GlassSpace.gutter,
              0,
            ),
            child: GlassButton(
              label: '保存',
              icon: Icons.check_rounded,
              expand: true,
              onPressed: _save,
            ),
          ),
          const SectionHeader('备份与恢复'),
          GlassGroup(
            children: [
              GlassRow(
                icon: Icons.backup_outlined,
                iconColor: const Color(0xFF0ACF83),
                title: '创建备份',
                subtitle: '打包身份、配对与聊天记录,口令加密',
                chevron: !_backupBusy,
                trailing: _backupBusy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
                onTap: _backupBusy ? null : _createBackup,
              ),
              GlassRow(
                icon: Icons.restore_outlined,
                iconColor: const Color(0xFFFF9500),
                title: '恢复备份',
                subtitle: '沿用原身份,好友无需重新配对',
                chevron: !_backupBusy,
                onTap: _backupBusy ? null : _restoreBackup,
              ),
            ],
          ),
          const SectionHeader('性能诊断'),
          GlassGroup(
            children: [
              GlassRow(
                icon: Icons.speed_outlined,
                iconColor: const Color(0xFFFF9500),
                title: '运行性能基准',
                subtitle: '哈希 / 加密 / 签名吞吐与主线程阻塞(约 10 秒)',
                chevron: !_benchBusy,
                trailing: _benchBusy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
                onTap: _benchBusy ? null : _runBench,
              ),
              for (final line in _benchLines)
                GlassRow(
                  icon: Icons.bar_chart_outlined,
                  iconColor: const Color(0xFFAF52DE),
                  title: line,
                ),
            ],
          ),
          const SizedBox(height: GlassSpace.xxl),
        ],
      ),
    );
  }

  Future<void> _runBench() async {
    if (_benchBusy) return;
    setState(() {
      _benchBusy = true;
      _benchLines = const [];
    });
    try {
      final results = await runLlBench();
      if (!mounted) return;
      setState(() => _benchLines = [for (final r in results) '$r']);
    } catch (e) {
      showToast('性能基准失败: $e', type: ToastType.error);
    } finally {
      _benchBusy = false;
      if (mounted) setState(() {});
    }
  }

  // ------------------------------------------------------------ 备份 / 恢复

  Future<void> _createBackup() async {
    if (_backupBusy) return;
    setState(() => _backupBusy = true);
    try {
      final pass = await _askPassphrase(confirm: true);
      if (pass == null || pass.isEmpty || !mounted) return;
      await BackupManager(widget.rtc.engine).createBackup(pass);
    } catch (e) {
      showToast('备份失败: $e', type: ToastType.error);
    } finally {
      _backupBusy = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _restoreBackup() async {
    if (_backupBusy) return;
    setState(() => _backupBusy = true);
    try {
      final files = await FilePicker.pickFiles(type: FileType.any);
      if (files.isEmpty || !mounted) return;
      final path = files.single.path;
      if (path == null) return;
      final pass = await _askPassphrase(confirm: false);
      if (pass == null || pass.isEmpty || !mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('确认恢复?'),
          content: const Text(
            '当前设备上的身份、配对与聊天记录将被备份内容'
            '完全覆盖,恢复完成后应用将退出,重新打开即生效。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('覆盖恢复'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      final restored = await BackupManager(
        widget.rtc.engine,
      ).restoreBackup(path, pass);
      if (restored) {
        showToast('恢复完成,应用即将退出', type: ToastType.success);
        await Future<void>.delayed(const Duration(seconds: 2));
        exit(0);
      }
    } catch (e) {
      // 解密失败(口令错/文件坏)在这里兜底。
      showToast('恢复失败: $e', type: ToastType.error);
    } finally {
      _backupBusy = false;
      if (mounted) setState(() {});
    }
  }

  /// 口令输入对话框。[confirm] = true 时二次确认 + 长度校验,
  /// 两次一致且 >= 6 字符才放行(旧版只有警告文案,输错一位
  /// 备份就永远打不开)。恢复时不校验长度:旧备份口令可能更短。
  Future<String?> _askPassphrase({required bool confirm}) {
    if (!mounted) return Future.value(null);
    return showDialog<String>(
      context: context,
      builder: (_) => _PassphraseDialog(confirm: confirm),
    );
  }
}

/// 备份口令对话框。控制器由自身 State 持有并在 dispose 释放:
/// showDialog 的 Future 在 pop 时即完成、退场动画尚未结束,
/// 在 await 后立刻 dispose 控制器会撞上仍挂载的 TextField。
class _PassphraseDialog extends StatefulWidget {
  const _PassphraseDialog({required this.confirm});
  final bool confirm;

  @override
  State<_PassphraseDialog> createState() => _PassphraseDialogState();
}

class _PassphraseDialogState extends State<_PassphraseDialog> {
  final _ctrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  void _clearError() {
    if (_error != null) setState(() => _error = null);
  }

  void _submit() {
    final pass = _ctrl.text;
    if (pass.isEmpty) {
      setState(() => _error = '请输入口令');
      return;
    }
    if (widget.confirm && pass.length < 6) {
      setState(() => _error = '口令至少 6 个字符');
      return;
    }
    if (widget.confirm && pass != _confirmCtrl.text) {
      setState(() => _error = '两次输入的口令不一致');
      return;
    }
    Navigator.pop(context, pass);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(widget.confirm ? '设置备份口令' : '输入备份口令'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _ctrl,
            obscureText: true,
            autofocus: true,
            textInputAction: widget.confirm
                ? TextInputAction.next
                : TextInputAction.done,
            onChanged: (_) => _clearError(),
            onSubmitted: widget.confirm ? null : (_) => _submit(),
            decoration: InputDecoration(
              labelText: widget.confirm ? '口令(至少 6 个字符)' : '口令',
            ),
          ),
          if (widget.confirm) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _confirmCtrl,
              obscureText: true,
              textInputAction: TextInputAction.done,
              onChanged: (_) => _clearError(),
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(labelText: '再次输入口令'),
            ),
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                '口令丢失将无法恢复备份,请务必牢记。',
                style: TextStyle(fontSize: 12, color: Colors.red),
              ),
            ),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _error!,
                  style: const TextStyle(fontSize: 12, color: Colors.red),
                ),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('确定')),
      ],
    );
  }
}
