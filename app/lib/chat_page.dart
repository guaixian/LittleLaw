import 'dart:async';
import 'dart:io';
import 'dart:math' show max, min;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:media_kit/media_kit.dart';
import 'package:record/record.dart';

import 'avatar.dart';
import 'media_viewers.dart';
import 'profile_setup.dart';
import 'globals.dart';
import 'call_page.dart';
import 'forward_picker.dart';
import 'group_info_page.dart';
import 'i18n.dart';
import 'remote_pair_page.dart';
import 'share_out.dart';
import 'theme/glass_tokens.dart';
import 'toast.dart';
import 'voice_message_files.dart';
import 'widgets/glass.dart';

/// 聊天页:气泡消息、长按/右键菜单、多选删除、图片/视频内联显示、
/// 时间分隔条、空状态、输入栏附件面板。
/// 支持两种目标:1:1(peer)与群聊(group);移动端整页 / 桌面嵌入式。
class ChatPage extends StatefulWidget {
  const ChatPage({
    super.key,
    required this.peer,
    required this.engine,
    this.group,
    this.embedded = false,
    this.onClose,
    this.highlightMsgId,
    this.visible = true,
  });
  final Peer peer;
  final LittleLawEngine engine;

  /// 搜索定位:打开时加载足够多历史直到包含该消息,滚动到其附近并
  /// 短暂高亮。为空 = 普通打开(滚到底部)。
  final String? highlightMsgId;

  /// 非空 = 群聊模式。
  final Group? group;

  /// 桌面三栏嵌入模式(关闭按钮替代返回)。
  final bool embedded;
  final VoidCallback? onClose;

  /// 当前是否真正可见。桌面 IndexedStack 保活切 Tab 后本页仍挂载,
  /// visible=false 时不得占 activeChat 注册表(否则压通知)、不得
  /// markRead 清未读、不得把对端剪贴板写进本机剪贴板;恢复可见时
  /// 重新注册并 markRead 一次。整页 push / 普通嵌入恒为 true。
  final bool visible;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();

  /// 输入框是否有可发送文本(驱动发送钮置灰)。
  bool _hasText = false;
  bool _inputFocused = false;

  /// 聊天列实际宽度(消息列表 LayoutBuilder 写入):气泡最大宽按列宽
  /// 算而非整窗宽,桌面三栏下气泡不再占满右栏。0 = 尚未布局。
  double _columnWidth = 0;
  final _chatMenuButtonKey = GlobalKey();
  final _subscriptions = <StreamSubscription>[];

  List<Message> _messages = [];
  final _transfers = <String, TransferProgress>{};
  final _selection = <String>{};
  bool _online = false;
  bool _attachOpen = false; // 附件面板展开态(输入栏上方内联撑开)
  bool _emojiOpen = false; // 表情面板展开态
  bool _dragOver = false; // 桌面拖拽文件悬停高亮
  bool _recording = false; // 语音录制中
  bool _recordStarting = false; // 录音启动中(权限/建文件/start 未完成)
  bool _disposed = false; // dispose 已开始:async 回调不得再 setState/启录音
  Object? _chatToken;
  bool _sendingText = false; // 文本发送中(防连点重复发送)
  int _recordMs = 0; // 录制时长(毫秒)
  Timer? _recordTicker;
  final AudioRecorder _recorder = AudioRecorder();
  VoiceRecordingTarget? _recordTarget;
  final Stopwatch _recordWatch = Stopwatch();

  VoiceMessageFiles get _voiceFiles => VoiceMessageFiles(widget.engine.dataDir);

  /// 在线状态防抖(迟滞):引擎已修根因(建连前不报在线、重试有上限),
  /// 这里再加 UI 滞回——离线→在线需稳定 3s 才点亮,在线→离线立即熄灭,
  /// 吸收 Android 唤醒等毫秒级抖动。
  Timer? _onlineConfirmTimer;

  /// 图片气泡解密 future 缓存(msgId → future):FutureBuilder 的 future
  /// 在 build 里反复创建会每次 setState 闪 spinner + 重复解密 IO。
  final _plainFutures = <String, Future<String>>{};

  /// 分页加载中标志(滚顶加载更多)。
  bool _loadingMore = false;
  bool _closingAfterUnpair = false;

  /// 滚顶加载历史的单页条数。
  static const _pageLimit = 200;

  /// 搜索定位时扩窗加载的上限(超过则放弃定位,避免全表拉取)。
  static const _highlightMaxLimit = 5000;

  /// 当前已加载窗口大小:所有重载都用它,事件重载不再把已翻到的
  /// 旧页截断回最新一页。滚顶加载更多时随 prepend 条数增大。
  int _loadedLimit = _pageLimit;

  /// 搜索定位目标(保留用于 GlobalKey 锚定)与高亮是否仍在展示。
  String? _highlightTargetId;
  bool _highlightActive = false;
  Timer? _highlightTimer;
  final _highlightKey = GlobalKey();

  bool get _selecting => _selection.isNotEmpty;

  /// 会话标识:群 ID 或对方设备 ID(事件流的 key)。
  String get _convKey => widget.group?.id ?? widget.peer.deviceId;

  bool get _isGroup => widget.group != null;

  /// 对端已解绑(墓碑会话):隐藏输入栏,提供"删除会话"入口。
  bool get _peerGone =>
      !_isGroup && widget.engine.peerById(widget.peer.deviceId) == null;

  /// 按指定 limit 加载最新窗口(群/1:1 统一入口)。
  List<Message> _loadWindow(int limit) => _isGroup
      ? widget.engine.loadGroupMessages(_convKey, limit: limit)
      : widget.engine.loadMessages(_convKey, limit: limit);

  /// 事件重载:用已加载窗口大小重载;新消息使窗口滑动、最旧条被挤出
  /// 时扩大 limit 保住锚点,已翻到的旧页不丢、阅读位置不跳。锚点
  /// 本身已被删除时不扩窗(避免为找不存在的消息全表扫描)。
  List<Message> _reloadWindow() {
    var limit = _loadedLimit;
    if (limit < _messages.length) limit = _messages.length;
    if (limit < _pageLimit) limit = _pageLimit;
    var msgs = _loadWindow(limit);
    final anchorId = _messages.isEmpty ? null : _messages.first.msgId;
    while (anchorId != null &&
        msgs.length >= limit &&
        !msgs.any((m) => m.msgId == anchorId) &&
        widget.engine.store.getMessage(anchorId) != null) {
      limit += _pageLimit;
      msgs = _loadWindow(limit);
    }
    _loadedLimit = limit;
    return msgs;
  }

  /// 搜索定位:循环扩窗(200→400→…→5000)直到窗口包含目标消息。
  /// store 无按 msgId 的位置 API,先用 getMessage 确认目标存在且
  /// 属于本会话,再扩窗;找不到返回 null 且不改变当前窗口。
  List<Message>? _loadWindowIncluding(String msgId) {
    final stored = widget.engine.store.getMessage(msgId);
    if (stored == null) return null;
    final expectedConv = _isGroup
        ? Group.convIdOf(_convKey)
        : widget.engine.convIdOf(_convKey);
    if (stored.convId != expectedConv) return null;
    var limit = _pageLimit;
    var msgs = _loadWindow(limit);
    while (!msgs.any((m) => m.msgId == msgId) &&
        msgs.length >= limit &&
        limit < _highlightMaxLimit) {
      limit = limit * 2 > _highlightMaxLimit ? _highlightMaxLimit : limit * 2;
      msgs = _loadWindow(limit);
    }
    if (!msgs.any((m) => m.msgId == msgId)) return null;
    _loadedLimit = limit;
    return msgs;
  }

  /// 滚动到高亮消息附近:懒加载列表里目标可能尚未 build,先按
  /// 索引比例估算跳转,待其 build 后用 ensureVisible 精确对齐。
  void _scrollToHighlight({int attempt = 0}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _disposed || !_scroll.hasClients) return;
      final targetContext = _highlightKey.currentContext;
      if (targetContext != null) {
        unawaited(
          Scrollable.ensureVisible(
            targetContext,
            alignment: 0.4,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut,
          ),
        );
        return;
      }
      final targetId = _highlightTargetId;
      if (targetId == null || attempt >= 3) return;
      final index = _messages.indexWhere((m) => m.msgId == targetId);
      if (index < 0) return;
      final position = _scroll.position;
      final fraction = _messages.length <= 1
          ? 0.0
          : index / (_messages.length - 1);
      _scroll.jumpTo(
        (position.maxScrollExtent * fraction).clamp(
          0.0,
          position.maxScrollExtent,
        ),
      );
      _scrollToHighlight(attempt: attempt + 1);
    });
  }

  /// 高亮展示一段时间后自动熄灭(目标锚点保留,避免 item 身份变化)。
  void _scheduleHighlightClear() {
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !_disposed) {
        setState(() => _highlightActive = false);
      }
    });
  }

  /// 注册到 activeChat 栈(压通知用);已注册时不重复入栈。
  void _registerActiveChat() {
    if (_chatToken != null) return;
    _chatToken = registerActiveChat(
      _isGroup ? groupChatKey(_convKey) : peerChatKey(_convKey),
    );
  }

  /// 注销自己那一条注册(栈式注册表按 token 精确移除,不动他人)。
  void _unregisterActiveChat() {
    final token = _chatToken;
    if (token == null) return;
    _chatToken = null;
    unregisterActiveChat(token);
  }

  /// 输入变化:只在空/非空翻转时 setState,避免每敲一字整页重绘。
  /// 输入栏聚焦 → Apple Intelligence 式彩虹辉光描边。
  void _onFocusChanged() {
    if (!mounted || _disposed) return;
    if (_inputFocus.hasFocus != _inputFocused) {
      setState(() => _inputFocused = _inputFocus.hasFocus);
    }
  }

  void _onInputChanged() {
    final has = _input.text.trim().isNotEmpty;
    if (has == _hasText || !mounted || _disposed) return;
    setState(() => _hasText = has);
  }

  @override
  void initState() {
    super.initState();
    _input.addListener(_onInputChanged);
    _inputFocus.addListener(_onFocusChanged);
    final engine = widget.engine;
    _highlightTargetId = widget.highlightMsgId;
    final highlighted = widget.highlightMsgId == null
        ? null
        : _loadWindowIncluding(widget.highlightMsgId!);
    _highlightActive = highlighted != null;
    _messages = highlighted ?? _loadWindow(_pageLimit);
    if (highlighted == null) _loadedLimit = _pageLimit;
    _online = !_isGroup && engine.isOnline(_convKey);
    // 隐藏保活(visible=false)时不注册、不清未读:切走的 Tab 里的
    // 会话行为上不算"打开",新消息应正常计未读/弹通知。
    if (widget.visible) {
      _registerActiveChat();
      engine.markRead(_convKey); // 打开即已读
    }

    _subscriptions.add(
      engine.events.listen((e) {
        if (e is PeerRemoved && !_isGroup && e.peerId == _convKey) {
          _closeAfterUnpair();
          return;
        }
        var changed = false;
        if (e is MessageAdded && e.peerId == _convKey) {
          changed = true;
          // 隐藏保活时不清未读,等切回来(visible 变 true)再 markRead。
          if (widget.visible) engine.markRead(_convKey);
        } else if (e is MessagesDeleted && e.peerId == _convKey) {
          if (e.clearAll) {
            _selection.clear();
            _loadedLimit = _pageLimit; // 历史已清空,窗口回到单页
          } else {
            // 多选时对端删除:选中集同步移除,避免把不存在的 id 传给引擎。
            _selection.removeAll(e.msgIds);
          }
          changed = true;
        } else if (e is PeerStatusChanged &&
            !_isGroup &&
            e.peerId == _convKey) {
          _onOnlineChanged(e.online);
        } else if (e is MessageStateChanged &&
            _messages.any((m) => m.msgId == e.msgId)) {
          changed = true; // 发送状态变化(发送中/待投递/成功)
        } else if (e is ReceiptsUpdated && e.convKey == _convKey) {
          changed = true; // 自己的消息被对方读了
        } else if (e is ReactionsChanged && e.convKey == _convKey) {
          changed = true; // 表情回应更新
        } else if (e is ProfileUpdated) {
          // 对端头像/名称到达:刷新顶栏与气泡头像。
          Avatars.invalidate();
          changed = true;
        } else if (e is GroupSynced && _isGroup && e.groupId == _convKey) {
          // 群解散/被移出:关闭嵌入面板/整页(旧版桌面右栏永久空白)。
          changed = true;
          if (widget.engine.groupById(_convKey) == null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              widget.onClose?.call();
              if (!widget.embedded && Navigator.of(context).canPop()) {
                Navigator.of(context).pop();
              }
            });
          }
        } else if (e is ClipboardReceived &&
            widget.visible &&
            !_isGroup &&
            e.peerId == _convKey) {
          // 隐藏保活时不写本机剪贴板,避免切走后剪贴板被悄悄改掉。
          Clipboard.setData(ClipboardData(text: e.text));
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(L10n.t('chat.clipRecvToast'))),
            );
          }
        }
        if (changed && mounted) {
          // 用已加载窗口重载:新消息/回应/回执不截断已翻到的旧页。
          setState(() => _messages = _reloadWindow());
          _scrollToBottom();
        }
      }),
    );

    // 传输进度:运行态只更新 _transfers 定向重绘(旧版每个进度事件都
    // 全量 SQL 重载 + 整页 setState,4GB 文件 ≈ 4000 次);终态才重载
    // 消息(刷新 fileState),并移除已完成条目。
    _subscriptions.add(
      widget.engine.transferProgress.listen((p) {
        if (!mounted || _disposed) return;
        if (p.peerId != _convKey && !_messages.any((m) => m.msgId == p.msgId)) {
          return;
        }
        final terminal = p.state != TransferProgress.stateRunning;
        setState(() {
          _transfers[p.msgId] = p;
          if (terminal) {
            _messages = _reloadWindow();
            _transfers.remove(p.msgId);
          }
        });
      }),
    );

    // 滚顶分页:接近顶部时加载更早的历史。
    _scroll.addListener(_maybeLoadMore);

    if (_highlightActive) {
      // 搜索定位:滚到目标消息附近并短暂高亮,不滚到底部。
      _scrollToHighlight();
      _scheduleHighlightClear();
    } else {
      if (widget.highlightMsgId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_disposed) {
            showToast('未定位到该消息,可能已被删除', type: ToastType.info);
          }
        });
      }
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _forceScrollToBottom(),
      );
    }
  }

  @override
  void didUpdateWidget(covariant ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 可见性翻转(桌面切 Tab 保活):隐藏时注销 activeChat 并释放
    // 输入焦点(否则 Enter/Esc/Ctrl+V 还会打到隐藏页);恢复可见时
    // 重新注册、markRead 一次清掉期间积累的未读,嵌入式顺带聚焦。
    if (widget.visible != oldWidget.visible) {
      if (widget.visible) {
        _registerActiveChat();
        widget.engine.markRead(_convKey);
        if (widget.embedded) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_disposed && widget.visible) {
              _inputFocus.requestFocus();
            }
          });
        }
      } else {
        _unregisterActiveChat();
        if (_inputFocus.hasFocus) _inputFocus.unfocus();
      }
    }
    // 同一 State 被复用时收到新的搜索定位目标:扩窗加载并滚动高亮。
    final target = widget.highlightMsgId;
    if (target == null || target == oldWidget.highlightMsgId) return;
    _highlightTargetId = target;
    // didUpdateWidget 后紧跟 build,直接赋值即可,不调用 setState。
    if (_messages.any((m) => m.msgId == target)) {
      _highlightActive = true;
    } else {
      final highlighted = _loadWindowIncluding(target);
      if (highlighted == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_disposed) {
            showToast('未定位到该消息,可能已被删除', type: ToastType.info);
          }
        });
        return;
      }
      _messages = highlighted;
      _highlightActive = true;
    }
    _scrollToHighlight();
    _scheduleHighlightClear();
  }

  /// 任一端解绑后立即退出当前聊天。若聊天上方还有通话/图片查看等
  /// 路由，removeRoute 移除的是 ChatPage 自己，而不是误 pop 最上层页面。
  void _closeAfterUnpair() {
    if (_closingAfterUnpair) return;
    _closingAfterUnpair = true;
    _messages = const [];
    _selection.clear();
    _transfers.clear();
    _plainFutures.clear();
    _unregisterActiveChat();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.embedded) {
        widget.onClose?.call();
        return;
      }
      final navigator = Navigator.of(context);
      final route = ModalRoute.of(context);
      if (route != null) {
        if (route.isCurrent) {
          if (navigator.canPop()) navigator.pop();
        } else {
          navigator.removeRoute(route);
        }
      } else if (navigator.canPop()) {
        navigator.pop();
      }
    });
  }

  /// 在线状态迟滞。
  void _onOnlineChanged(bool online) {
    _onlineConfirmTimer?.cancel();
    if (online) {
      _onlineConfirmTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _online = true);
      });
    } else {
      if (mounted) setState(() => _online = false);
    }
  }

  /// 接近顶部 → 加载上一页(保持阅读位置不跳)。
  void _maybeLoadMore() {
    if (_loadingMore || !_scroll.hasClients) return;
    if (_scroll.position.pixels > 120) return;
    if (_messages.isEmpty) return;
    _loadingMore = true;
    final firstMessage = _messages.first;
    final firstMsgId = firstMessage.msgId;
    Future<void>.microtask(() async {
      try {
        final older = _isGroup
            ? widget.engine.loadGroupMessages(
                _convKey,
                limit: _pageLimit,
                beforeMessage: firstMessage,
              )
            : widget.engine.loadMessages(
                _convKey,
                limit: _pageLimit,
                beforeMessage: firstMessage,
              );
        if (!mounted || _disposed || older.isEmpty) return;
        // 读取期间列表被事件重载过(新消息到达等):放弃本次拼接,
        // 否则会把重载后已包含的旧页重复插入,出现消息重复/错位。
        if (_messages.isEmpty || _messages.first.msgId != firstMsgId) {
          return;
        }
        // 记录加载前的滚动几何,加载后补偿高度差,阅读位置不跳。
        final oldMax = _scroll.hasClients
            ? _scroll.position.maxScrollExtent
            : 0.0;
        final oldPixels = _scroll.hasClients ? _scroll.position.pixels : 0.0;
        // 窗口随 prepend 增大:之后所有事件重载都保留这一页。
        _loadedLimit += older.length;
        setState(() => _messages = [...older, ..._messages]);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_scroll.hasClients) return;
          final newMax = _scroll.position.maxScrollExtent;
          _scroll.jumpTo(
            (oldPixels + (newMax - oldMax)).clamp(
              0.0,
              _scroll.position.maxScrollExtent,
            ),
          );
        });
      } finally {
        _loadingMore = false;
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    // 隐藏保活状态下被卸载同样不清未读(期间的消息用户还没看过)。
    if (widget.visible) widget.engine.markRead(_convKey);
    _unregisterActiveChat();
    _recordTicker?.cancel();
    _onlineConfirmTimer?.cancel();
    _highlightTimer?.cancel();
    if (_recording || _recordStarting) {
      // 录音中/启动中离开页面:停止录音器释放麦克风并删草稿。启动
      // 尚未完成的由 _startRecord 的 mounted 检查再兜底 stop 一次。
      // Stop first, then remove the draft: deleting while AVAudioRecorder is
      // still closing can leave a recreated orphan behind on iOS.
      unawaited(_stopAndDisposeRecording(_voiceFiles, _recordTarget));
      _recordTarget = null;
      _recording = false;
    } else {
      // 空闲也要释放录音器句柄(不删已发送语音的源文件)。
      unawaited(_disposeRecorder());
    }
    for (final s in _subscriptions) {
      s.cancel();
    }
    _input.removeListener(_onInputChanged);
    _inputFocus.removeListener(_onFocusChanged);
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _stopAndDisposeRecording(
    VoiceMessageFiles files,
    VoiceRecordingTarget? target,
  ) async {
    try {
      await _recorder.stop();
    } catch (_) {}
    if (target != null) files.discard(target);
    try {
      await _recorder.dispose();
    } catch (_) {}
  }

  Future<void> _disposeRecorder() async {
    try {
      await _recorder.dispose();
    } catch (_) {}
  }

  /// 自动滚底(仅当用户已接近底部时跟随;上翻读历史时不强拉)。
  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final pos = _scroll.position;
      final nearBottom = pos.pixels >= pos.maxScrollExtent - 80;
      if (!nearBottom) return;
      pos.animateTo(
        pos.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  /// 强制滚到底(用户主动发送/打开会话时用)。
  void _forceScrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  // ------------------------------------------------------------ 发送

  /// 通话钮点击:离线时按钮置灰但仍可点,给 toast 说明而非无反应。
  void _callPressed({required bool video}) {
    if (!_online) {
      showToast('对方离线,无法发起通话', type: ToastType.info);
      return;
    }
    unawaited(_startCall(video: video));
  }

  /// 发起音视频通话。
  Future<void> _startCall({required bool video}) async {
    final calls = callManager;
    if (calls == null) return;
    if (_isGroup) return;
    final ok = await calls.startCall(_convKey, video: video);
    if (!mounted) return;
    if (!ok) {
      showToast('对方当前不可直连,无法发起通话', type: ToastType.error);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => CallPage(manager: calls),
      ),
    );
  }

  /// Enter 发送入口:隐藏保活 / IME 组合态(拼音选词确认)时不发送。
  void _sendOnEnter() {
    if (!widget.visible) return;
    if (_input.value.composing.isValid) return;
    unawaited(_sendText());
  }

  Future<void> _sendText() async {
    if (_sendingText) return;
    final draft = _input.text;
    final text = draft.trim();
    if (text.isEmpty) return;
    _sendingText = true;
    try {
      _isGroup
          ? await widget.engine.sendGroupText(_convKey, text)
          : await widget.engine.sendText(_convKey, text);
      if (!mounted || _disposed) return;
      // 发送成功才清空;发送期间用户又输入了新内容则不误删。
      if (_input.text == draft) _input.clear();
      _forceScrollToBottom();
    } catch (_) {
      if (!mounted || _disposed) return;
      // 发送失败不丢稿:输入框已被清空/改动时恢复原稿。
      if (_input.text.trim().isEmpty) {
        _input.text = draft;
        _input.selection = TextSelection.collapsed(offset: draft.length);
      }
      showToast('发送失败,草稿已保留', type: ToastType.error);
    } finally {
      _sendingText = false;
      // 发送后保持/夺回输入焦点:点发送钮或 Enter 后都能直接接着打。
      if (mounted && !_disposed && widget.visible) {
        _inputFocus.requestFocus();
      }
    }
  }

  Future<void> _pickAndSend(FileType type) async {
    final files = await FilePicker.pickFiles(type: type);
    if (!mounted || _disposed || files.isEmpty) return;
    final path = files.single.path;
    if (path == null) return;
    await _sendPath(path);
  }

  Future<void> _sendPath(String path) async {
    try {
      _isGroup
          ? await widget.engine.sendGroupFile(_convKey, path)
          : await widget.engine.sendFile(_convKey, path);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('发送失败: $e')));
      }
    }
  }

  // ------------------------------------------------------------ 语音消息

  Future<void> _toggleRecord() async {
    if (_recording) {
      await _stopRecord(send: true);
    } else {
      await _startRecord();
    }
  }

  Future<void> _startRecord() async {
    if (_recording || _recordStarting) return;
    _recordStarting = true;
    try {
      final granted = await _recorder.hasPermission();
      if (!mounted || _disposed) return;
      if (!granted) {
        showToast('缺少麦克风权限,无法录音', type: ToastType.error);
        return;
      }
      // iOS 的 engine.dataDir 是 Application Support。录音从第一字节起就
      // 写入持久目录，不能放系统临时目录或会被启动 TTL 清扫的 dataDir/tmp。
      final target = await _voiceFiles.createRecordingTarget();
      if (!mounted || _disposed) {
        _voiceFiles.discard(target);
        return;
      }
      _recordTarget = target;
      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc, numChannels: 1),
        path: target.draftPath,
      );
      if (!mounted || _disposed) {
        // 启动期间页面已离开:立即停录释放麦克风,不留草稿。
        try {
          await _recorder.stop();
        } catch (_) {}
        _discardRecordFile();
        return;
      }
      _recordWatch
        ..reset()
        ..start();
      _recordTicker?.cancel();
      _recordTicker = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (mounted && !_disposed) {
          setState(() => _recordMs = _recordWatch.elapsedMilliseconds);
        }
      });
      setState(() {
        _recording = true;
        _recordMs = 0;
      });
    } catch (_) {
      _discardRecordFile();
      if (mounted && !_disposed) {
        showToast('无法启动录音(缺少麦克风权限)', type: ToastType.error);
      }
    } finally {
      _recordStarting = false;
    }
  }

  Future<void> _stopRecord({required bool send}) async {
    _recordTicker?.cancel();
    _recordWatch.stop();
    final ms = _recordWatch.elapsedMilliseconds;
    if (mounted && !_disposed) setState(() => _recording = false);
    try {
      final reportedPath = await _recorder.stop();
      if (send && ms >= 600) {
        final target = _recordTarget;
        if (target == null) throw StateError('missing voice recording target');
        // 先完成原子落盘，再让 core 计算哈希、登记发送源并保存 file_path。
        // 之后播放和重启后的对端拉取都只会看到同一个持久路径。
        final path = await _voiceFiles.completeRecording(target, reportedPath);
        _isGroup
            ? await widget.engine.sendGroupVoice(_convKey, path, ms)
            : await widget.engine.sendVoice(_convKey, path, ms);
        // 已发送：文件是历史播放及后续拉取的源，永久保留，不走 tmp TTL。
        _recordTarget = null;
        return;
      }
      // 取消/误触：立即删除，不留私密语音草稿。
      _discardRecordFile();
    } catch (_) {
      _discardRecordFile();
    }
  }

  void _discardRecordFile() {
    final target = _recordTarget;
    _recordTarget = null;
    if (target != null) _voiceFiles.discard(target);
  }

  // ------------------------------------------------------------ 粘贴发送

  /// Ctrl+V(输入框内或页面任意处):
  /// 1) 剪贴板是图片(截图/复制图片)→ 直接发送图片;
  /// 2) 剪贴板是文件(资源管理器复制)→ 弹窗确认 发送/取消;
  /// 3) 纯文本 → 按原生行为插入输入框。
  Future<void> _handlePasteKey() async {
    // 隐藏保活时不响应粘贴(焦点已释放,这里再兜一层)。
    if (!widget.visible) return;
    // 图片优先(复制图片时通常同时带文本,以图片为准)。
    final imagePath = await ShareOut.clipboardImagePath();
    if (imagePath != null && File(imagePath).existsSync()) {
      await _sendPath(imagePath);
      _forceScrollToBottom();
      return;
    }
    final files = await ShareOut.clipboardFiles();
    final exist = files.where((p) => File(p).existsSync()).toList();
    if (exist.isNotEmpty) {
      await _confirmPasteFiles(exist);
      return;
    }
    // 纯文本:模拟原生粘贴(插入光标处)。
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || _disposed) return;
    final text = data?.text;
    if (text != null && text.isNotEmpty) {
      final sel = _input.selection;
      setState(() {
        if (sel.isValid && sel.start >= 0) {
          _input.text = _input.text.replaceRange(sel.start, sel.end, text);
          _input.selection = TextSelection.collapsed(
            offset: sel.start + text.length,
          );
        } else {
          _input.text += text;
        }
      });
    }
  }

  /// 粘贴文件确认弹窗:列出文件名,发送/取消。
  Future<void> _confirmPasteFiles(List<String> paths) async {
    final p = GlassPalette.of(context);
    final send = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        scrollable: true,
        title: Text(L10n.t('chat.pasteFilesTitle', {'n': paths.length})),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final path in paths.take(8))
                Row(
                  children: [
                    Icon(
                      Icons.insert_drive_file_outlined,
                      size: 18,
                      color: p.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        path.split(Platform.pathSeparator).last,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              if (paths.length > 8)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '… ${paths.length - 8} more',
                    style: GlassText.caption(p),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: Text(L10n.t('common.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dctx, true),
            child: Text(L10n.t('chat.send')),
          ),
        ],
      ),
    );
    if (send == true && mounted && !_disposed) {
      for (final p in paths) {
        await _sendPath(p);
      }
      if (mounted && !_disposed) _forceScrollToBottom();
    }
  }

  static bool get _isDesktopPlatform =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  /// 菜单按当前主题平台适配；ThemeData.platform 也让桌面/移动布局可独立测试。
  bool _usesDesktopMenus(BuildContext context) {
    final platform = Theme.of(context).platform;
    return platform == TargetPlatform.windows ||
        platform == TargetPlatform.macOS ||
        platform == TargetPlatform.linux;
  }

  /// 桌面输入框右键菜单:恢复系统菜单项(剪切/复制/全选等按选区状态
  /// 由 EditableText 给出),唯独"粘贴"改走统一入口(图片直接发送、
  /// 文件弹窗确认、文本插入)。剪贴板只有图片/文件时系统项可能不含
  /// 粘贴(无文本),此时手动补一项,免得右键粘贴图/文件入口消失。
  Widget _pasteContextMenu(BuildContext ctx, EditableTextState editable) {
    ContextMenuButtonItem pasteItem(String? label) => ContextMenuButtonItem(
      type: ContextMenuButtonType.paste,
      label: label ?? L10n.t('common.paste'),
      onPressed: () {
        ContextMenuController.removeAny();
        unawaited(_handlePasteKey());
      },
    );
    final items = <ContextMenuButtonItem>[];
    var hasPaste = false;
    for (final item in editable.contextMenuButtonItems) {
      if (item.type == ContextMenuButtonType.paste) {
        hasPaste = true;
        items.add(pasteItem(item.label));
      } else {
        items.add(item);
      }
    }
    if (!hasPaste) {
      final selectAllAt = items.indexWhere(
        (item) => item.type == ContextMenuButtonType.selectAll,
      );
      if (selectAllAt >= 0) {
        items.insert(selectAllAt, pasteItem(null));
      } else {
        items.add(pasteItem(null));
      }
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editable.contextMenuAnchors,
      buttonItems: items,
    );
  }

  /// Esc 分层退出:多选态 → 附件面板 → 关闭嵌入面板。返回是否已处理;
  /// 无可退层时返回 false 让事件继续传播(不吞系统/上层 Esc)。
  /// 弹窗在上层路由时本页不处理(焦点本就不在本页,isCurrent 再兜底)。
  bool _handleEscape() {
    if (!widget.visible) return false;
    if (ModalRoute.of(context)?.isCurrent != true) return false;
    if (_selecting) {
      setState(() => _selection.clear());
      return true;
    }
    if (_attachOpen) {
      setState(() => _attachOpen = false);
      return true;
    }
    if (widget.embedded && widget.onClose != null) {
      widget.onClose!();
      return true;
    }
    return false;
  }

  void _showAttachSheet() {
    setState(() => _attachOpen = !_attachOpen);
  }

  /// 输入栏上方内联展开的附件面板(不弹窗,直接撑开)。
  /// 剪贴板/粘贴发送已移到 Ctrl+V / 长按输入框,面板只保留发送入口。
  Widget _attachPanel() {
    final p = GlassPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(top: GlassSpace.xs),
      padding: const EdgeInsets.symmetric(
        vertical: GlassSpace.sm,
        horizontal: 4,
      ),
      decoration: BoxDecoration(
        color: p.fieldFill,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          _attachAction(
            Icons.photo_outlined,
            L10n.t('chat.image'),
            () => _pickAndSend(FileType.image),
          ),
          _attachAction(
            Icons.videocam_outlined,
            L10n.t('chat.video'),
            () => _pickAndSend(FileType.video),
          ),
          _attachAction(
            Icons.attach_file_outlined,
            L10n.t('chat.file'),
            () => _pickAndSend(FileType.any),
          ),
        ],
      ),
    );
  }

  Widget _attachAction(IconData icon, String label, VoidCallback onTap) {
    final p = GlassPalette.of(context);
    return Expanded(
      child: InkWell(
        onTap: () {
          setState(() => _attachOpen = false);
          onTap();
        },
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: p.accentTint,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 24, color: p.accent),
              ),
              const SizedBox(height: 5),
              Text(label, style: GlassText.caption2(p)),
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ 消息操作

  void _toggleSelect(String msgId) {
    setState(() {
      if (_selection.contains(msgId)) {
        _selection.remove(msgId);
      } else {
        _selection.add(msgId);
      }
    });
  }

  void _copyMessage(Message m) {
    Clipboard.setData(ClipboardData(text: m.text));
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(L10n.t('chat.copiedToast'))));
  }

  void _copySelection() {
    final texts = _messages
        .where(
          (m) => _selection.contains(m.msgId) && m.kind == Message.kindText,
        )
        .map((m) => m.text)
        .join('\n');
    if (texts.isNotEmpty) {
      Clipboard.setData(ClipboardData(text: texts));
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(L10n.t('chat.copiedToast'))));
    }
    setState(() => _selection.clear());
  }

  Future<void> _deleteSelection() async {
    final ids = _selection.toList();
    setState(() => _selection.clear());
    _isGroup
        ? await widget.engine.deleteGroupMessages(_convKey, ids)
        : await widget.engine.deleteMessages(_convKey, ids);
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已在双端删除 ${ids.length} 条消息')));
    }
  }

  /// 供查看/打开/转发/分享的明文路径(vault 开启时解密到缓存)。
  Future<String?> _plainPathOf(Message m) async {
    if (m.filePath == null || m.fileState != Message.fileStateDone) {
      return null;
    }
    try {
      return await widget.engine.plaintextPathFor(m);
    } catch (_) {
      return null;
    }
  }

  void _openMessage(Message m) async {
    final path = await _plainPathOf(m);
    if (!mounted || path == null) return;
    if (m.kind == Message.kindImage) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ImageViewerPage(path: path, heroTag: m.msgId),
        ),
      );
    } else if (m.kind == Message.kindVideo) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => VideoPlayerPage(
            path: path,
            title: m.fileName ?? L10n.t('chat.video'),
          ),
        ),
      );
    }
  }

  /// 长按/右键菜单共享同一份 action model 与执行入口，避免桌面和移动端
  /// 的功能可见性、操作语义逐渐漂移。桌面和移动端都是贴着消息气泡弹出的
  /// 玻璃浮层（微信式浮动工具栏），不再从屏幕底部滑出；浮层只发出命令，
  /// 不直接操作消息。
  void _showMessageMenu(Message m, Offset position) {
    unawaited(_presentMessageMenu(m, position));
  }

  Future<void> _presentMessageMenu(Message m, Offset position) async {
    final actions = _messageActionsFor(m);
    final compact = _usesDesktopMenus(context);
    final myReaction = m.reactions[widget.engine.identity.deviceId];
    final result =
        await showGlassPopover<({String? emoji, _MessageActionId? action})>(
          context: context,
          anchor: position,
          builder: (menuContext) => _MessageMenu(
            compact: compact,
            actions: actions,
            myReaction: myReaction,
            onAction: (selected) =>
                Navigator.of(menuContext).pop((emoji: null, action: selected)),
            onReaction: (emoji) =>
                Navigator.of(menuContext).pop((emoji: emoji, action: null)),
          ),
        );
    if (result == null || !mounted || _disposed) return;
    if (result.emoji != null) {
      // 再点同一 emoji 取消回应(空串);ReactionsChanged 事件会重载
      // 窗口刷新气泡角标。
      final next = myReaction == result.emoji ? '' : result.emoji!;
      widget.engine.setReaction(_convKey, m.msgId, next);
      return;
    }
    if (result.action != null) {
      await _performMessageAction(m, result.action!);
    }
  }

  /// 动作列表是唯一事实来源：桌面和移动纯图标布局都消费它。
  List<_MenuAction<_MessageActionId>> _messageActionsFor(Message m) {
    final text = m.kind == Message.kindText;
    final fileReady =
        Message.hasFilePayload(m.kind) && m.fileState == Message.fileStateDone;
    return [
      if (text)
        _MenuAction(
          id: _MessageActionId.copy,
          label: L10n.t('chat.copy'),
          icon: Icons.content_copy_outlined,
          section: _MenuSection.common,
        ),
      if (fileReady)
        _MenuAction(
          id: _MessageActionId.open,
          label: L10n.t('chat.open'),
          icon: Icons.open_in_new_rounded,
          section: _MenuSection.common,
        ),
      if (fileReady && _usesDesktopMenus(context))
        _MenuAction(
          id: _MessageActionId.reveal,
          label: L10n.t('chat.reveal'),
          icon: Icons.folder_open_outlined,
          section: _MenuSection.common,
        ),
      if (fileReady && Platform.isAndroid)
        _MenuAction(
          id: _MessageActionId.openWith,
          label: L10n.t('chat.openWith'),
          icon: Icons.launch_rounded,
          section: _MenuSection.common,
        ),
      if (text || fileReady) ...[
        _MenuAction(
          id: _MessageActionId.forward,
          label: L10n.t('chat.forward'),
          icon: Icons.shortcut_rounded,
          section: _MenuSection.sharing,
        ),
        _MenuAction(
          id: _MessageActionId.share,
          label: L10n.t('chat.share'),
          icon: Icons.ios_share_rounded,
          section: _MenuSection.sharing,
        ),
      ],
      _MenuAction(
        id: _MessageActionId.select,
        label: L10n.t('chat.multiSelect'),
        icon: Icons.checklist_outlined,
        section: _MenuSection.management,
      ),
      _MenuAction(
        id: _MessageActionId.delete,
        label: L10n.t('common.delete'),
        icon: Icons.delete_outline_rounded,
        section: _MenuSection.danger,
        destructive: true,
      ),
    ];
  }

  Future<void> _performMessageAction(Message m, _MessageActionId action) async {
    switch (action) {
      case _MessageActionId.copy:
        _copyMessage(m);
        return;
      case _MessageActionId.open:
        _openMessage(m);
        return;
      case _MessageActionId.forward:
        if (m.kind == Message.kindText) {
          await showForwardPicker(widget.engine, text: m.text);
        } else {
          final plain = await _plainPathOf(m);
          if (plain != null) {
            await showForwardPicker(widget.engine, filePath: plain);
          }
        }
        return;
      case _MessageActionId.share:
        if (m.kind == Message.kindText) {
          await ShareOut.shareText(m.text);
        } else {
          final plain = await _plainPathOf(m);
          if (plain != null) await ShareOut.shareFile(plain);
        }
        return;
      case _MessageActionId.reveal:
        final plain = await _plainPathOf(m);
        if (plain != null) await ShareOut.revealInFolder(plain);
        return;
      case _MessageActionId.openWith:
        final plain = await _plainPathOf(m);
        if (plain != null) await ShareOut.openWithOther(plain);
        return;
      case _MessageActionId.select:
        if (!_selecting) _toggleSelect(m.msgId);
        return;
      case _MessageActionId.delete:
        _isGroup
            ? await widget.engine.deleteGroupMessages(_convKey, [m.msgId])
            : await widget.engine.deleteMessages(_convKey, [m.msgId]);
        return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final myId = widget.engine.identity.deviceId;
    final engine = widget.engine;
    final p = GlassPalette.of(context);
    Widget page = GlassScaffold(
      appBar: _selecting ? _selectionBar() : _normalBar(),
      showBack: false,
      paintBackground: true,
      backgroundColor: p.chatCanvas,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 聊天壁纸(设置/菜单可选)+ 柔和罩层保证文字可读。
          ValueListenableBuilder<String?>(
            valueListenable: ProfilePrefs.wallpaperId,
            builder: (context, _, _) {
              final wall = ProfilePrefs.wallpaper;
              if (wall == null) return const SizedBox.shrink();
              return Stack(
                fit: StackFit.expand,
                children: [
                  Image(image: wall.image, fit: BoxFit.cover),
                  ColoredBox(
                    color: p.chatCanvas.withValues(
                      alpha: p.isDark ? 0.55 : 0.42,
                    ),
                  ),
                ],
              );
            },
          ),
          Center(
        child: ConstrainedBox(
          // 宽屏下聊天列限宽居中,避免气泡被拉成超长横条。
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            children: [
              Expanded(
                // 量出聊天列实际宽存字段,气泡最大宽按列宽算(见
                // _bubbleMaxWidth);窗口/栏宽变化时 LayoutBuilder
                // 重建,列表项随之用新列宽重排。
                child: LayoutBuilder(
                  builder: (ctx, constraints) {
                    _columnWidth = constraints.maxWidth;
                    return _messages.isEmpty
                        ? _emptyState()
                        : GestureDetector(
                            onTap: () => setState(() {}),
                            behavior: HitTestBehavior.translucent,
                            child: ListView.builder(
                              controller: _scroll,
                              padding: const EdgeInsets.fromLTRB(
                                GlassSpace.md,
                                GlassSpace.sm,
                                GlassSpace.md,
                                4,
                              ),
                              itemCount: _messages.length,
                              itemBuilder: (ctx, i) =>
                                  _buildItem(ctx, i, myId, engine),
                            ),
                          );
                  },
                ),
              ),
              // 墓碑会话(对端已解绑):不显示输入栏,给"删除会话"提示条。
              SafeArea(
                top: false,
                child: _peerGone ? _tombstoneBar() : _inputBar(),
              ),
            ],
          ),
        ),
          ),
        ],
      ),
    );
    // Ctrl+V:输入框内粘贴(PasteTextIntent 覆盖)与页面级快捷键都走同一入口
    // (图片→直接发送;文件→确认弹窗;文本→插入输入框)。
    final withPaste = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyV, control: true): () =>
            unawaited(_handlePasteKey()),
      },
      child: Actions(
        actions: {
          PasteTextIntent: CallbackAction<PasteTextIntent>(
            onInvoke: (_) {
              unawaited(_handlePasteKey());
              return null;
            },
          ),
        },
        child: page,
      ),
    );
    // Esc 分层退出(多选→附件面板→关嵌入面板)。用 Focus onKeyEvent
    // 而非 CallbackShortcuts:无可退层时返回 ignored 不吞事件;弹窗
    // 在上层路由时焦点不在本页子树,天然不触发,_handleEscape 里
    // 再用 ModalRoute.isCurrent 兜底。
    final withShortcuts = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent ||
            event.logicalKey != LogicalKeyboardKey.escape) {
          return KeyEventResult.ignored;
        }
        final keyboard = HardwareKeyboard.instance;
        if (keyboard.isShiftPressed ||
            keyboard.isControlPressed ||
            keyboard.isAltPressed ||
            keyboard.isMetaPressed) {
          return KeyEventResult.ignored;
        }
        return _handleEscape()
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      },
      child: withPaste,
    );
    // 桌面:拖拽文件进窗口直接发送。
    return DropTarget(
      onDragDone: (details) {
        for (final f in details.files) {
          unawaited(_sendPath(f.path));
        }
      },
      onDragEntered: (_) => setState(() => _dragOver = true),
      onDragExited: (_) => setState(() => _dragOver = false),
      onDragUpdated: (_) {},
      child: Stack(
        children: [
          withShortcuts,
          if (_dragOver)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: p.accent.withValues(alpha: 0.08),
                  child: Center(
                    child: Icon(
                      Icons.download_rounded,
                      size: 64,
                      color: p.accent.withValues(alpha: 0.5),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  PreferredSizeWidget _normalBar() {
    final p = GlassPalette.of(context);
    final group = widget.group;
    // 群模式头部信息。
    final title = group?.name ?? widget.peer.deviceName;
    final subtitle = group != null
        ? '${group.memberIds.length} 名成员'
        : (_online ? L10n.t('common.online') : L10n.t('chat.offlineHint'));
    final avatarImg = group != null
        ? Avatars.imageOf(widget.engine, groupId: group.id)
        : Avatars.imageOf(widget.engine, peerId: widget.peer.deviceId);
    final avatarIcon = group != null
        ? Icons.groups_outlined
        : (widget.peer.platform == 'android' || widget.peer.platform == 'ios'
              ? Icons.smartphone
              : Icons.computer);

    final canReconnect =
        !_isGroup &&
        !_peerGone &&
        !_online &&
        (widget.peer.lastHost == null || widget.peer.lastHost!.isEmpty);

    return GlassAppBar(
      showBack: !widget.embedded,
      leading: widget.embedded
          ? IconButton(
              tooltip: '关闭',
              icon: Icon(Icons.close_rounded, size: 22, color: p.textPrimary),
              onPressed: widget.onClose,
            )
          : null,
      titleWidget: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 17,
            backgroundColor: p.accentTint,
            backgroundImage: avatarImg,
            child: avatarImg == null
                ? Icon(avatarIcon, size: 18, color: p.accent)
                : null,
          ),
          const SizedBox(width: GlassSpace.sm),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GlassText.headline(p),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (group == null) ...[
                      StatusDot(
                        color: _online ? p.good : p.textMuted,
                        size: 7,
                        ring: false,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                      child: Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GlassText.caption2(p),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        // 语音/视频通话(仅 1:1):常驻渲染,离线置灰而非消失,避免
        // 在线状态翻转时顶栏布局跳变;离线点击给 toast 说明。
        if (!_isGroup) ...[
          GlassIconButton(
            icon: Icons.call_outlined,
            tooltip: _online
                ? L10n.t('chat.audioCall')
                : '${L10n.t('chat.audioCall')}(对方离线)',
            size: 40,
            iconSize: 20,
            color: _online ? null : p.textMuted,
            onPressed: () => _callPressed(video: false),
          ),
          GlassIconButton(
            icon: Icons.videocam_outlined,
            tooltip: _online
                ? L10n.t('chat.videoCall')
                : '${L10n.t('chat.videoCall')}(对方离线)',
            size: 40,
            iconSize: 20,
            color: _online ? null : p.textMuted,
            onPressed: () => _callPressed(video: true),
          ),
        ],
        // 远程设备(WebRTC 配对,无局域网地址)且离线:提供重连入口。
        if (canReconnect)
          GlassIconButton(
            icon: Icons.link_outlined,
            tooltip: L10n.t('chat.reconnect'),
            size: 40,
            iconSize: 20,
            onPressed: () {
              final rtc = rtcManager;
              if (rtc == null) return;
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => RemotePairPage(rtc: rtc)),
              );
            },
          ),
        GlassIconButton(
          key: _chatMenuButtonKey,
          icon: Icons.more_horiz_rounded,
          tooltip: '更多',
          size: 40,
          iconSize: 20,
          onPressed: _chatMenu,
        ),
      ],
    );
  }

  void _chatMenu() {
    unawaited(_presentChatMenu());
  }

  Future<void> _presentChatMenu() async {
    final group = widget.group;
    final actions = <_MenuAction<_ChatActionId>>[
      _MenuAction(
        id: _ChatActionId.info,
        label: group != null ? L10n.t('group.info') : '聊天资料',
        icon: group != null
            ? Icons.groups_outlined
            : Icons.person_outline_rounded,
        section: _MenuSection.common,
      ),
      _MenuAction(
        id: _ChatActionId.clearAll,
        label: L10n.t('chat.clearAll'),
        icon: Icons.delete_sweep_outlined,
        section: _MenuSection.danger,
        destructive: true,
      ),
    ];

    _ChatActionId? action;
    // 所有平台都锚定"更多"按钮的右下角弹出，移动端同样不再从底部滑出。
    final anchor = glassAnchorOf(_chatMenuButtonKey.currentContext!);
    if (anchor == null) return;
    action = await showGlassPopover<_ChatActionId>(
      context: context,
      anchor: anchor,
      alignEnd: true,
      builder: (menuContext) => _ChatMenuContent(
        actions: actions,
        floating: true,
        onAction: (value) => Navigator.of(menuContext).pop(value),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case _ChatActionId.info:
        if (group != null) {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  GroupInfoPage(engine: widget.engine, groupId: group.id),
            ),
          );
        } else {
          await _showDirectChatInfo();
        }
        return;
      case _ChatActionId.clearAll:
        await _confirmClearAll();
        return;
    }
  }

  Future<void> _showDirectChatInfo() {
    final p = GlassPalette.of(context);
    final peer = widget.peer;
    final avatarImage = Avatars.imageOf(widget.engine, peerId: peer.deviceId);
    return showGlassDialog<void>(
      context: context,
      width: 360,
      builder: (dialogContext) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 28,
            backgroundColor: p.accentTint,
            backgroundImage: avatarImage,
            child: avatarImage == null
                ? Icon(
                    peer.platform == 'android' || peer.platform == 'ios'
                        ? Icons.smartphone
                        : Icons.computer_outlined,
                    color: p.accent,
                  )
                : null,
          ),
          const SizedBox(height: GlassSpace.sm),
          Text(
            peer.deviceName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GlassText.title3(p),
          ),
          const SizedBox(height: 4),
          Text(
            _online ? L10n.t('common.online') : L10n.t('chat.offlineHint'),
            style: GlassText.caption(p),
          ),
          const SizedBox(height: GlassSpace.md),
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.fingerprint, color: p.accent),
            title: const Text('设备 ID'),
            subtitle: Text(
              peer.deviceId,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.lock_outline_rounded, color: p.accent),
            title: const Text('端到端加密'),
            subtitle: const Text('消息与文件只存储在彼此设备上'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(L10n.t('common.done')),
          ),
        ],
      ),
    );
  }

  PreferredSizeWidget _selectionBar() {
    final p = GlassPalette.of(context);
    return GlassAppBar(
      showBack: false,
      leading: IconButton(
        icon: Icon(Icons.close_rounded, size: 22, color: p.textPrimary),
        onPressed: () => setState(() => _selection.clear()),
      ),
      title: '已选 ${_selection.length} 条',
      actions: [
        GlassIconButton(
          icon: Icons.copy_rounded,
          tooltip: '复制所选文本',
          size: 40,
          iconSize: 19,
          onPressed: _copySelection,
        ),
        GlassIconButton(
          icon: Icons.shortcut_rounded,
          tooltip: L10n.t('chat.forward'),
          size: 40,
          iconSize: 19,
          onPressed: () => _forwardSelection(),
        ),
        GlassIconButton(
          icon: Icons.ios_share_rounded,
          tooltip: L10n.t('chat.share'),
          size: 40,
          iconSize: 19,
          onPressed: () => _shareSelection(),
        ),
        GlassIconButton(
          icon: Icons.delete_outline_rounded,
          tooltip: '删除(双端)',
          size: 40,
          iconSize: 19,
          color: p.critical,
          onPressed: () => _deleteSelection(),
        ),
      ],
    );
  }

  /// 批量转发:文本按条转发,文件(已完成)按解密路径转发。
  Future<void> _forwardSelection() async {
    final sel = _messages.where((m) => _selection.contains(m.msgId)).toList();
    final texts = <String>[];
    final files = <String>[];
    for (final m in sel) {
      if (m.kind == Message.kindText) {
        texts.add(m.text);
      } else if (Message.hasFilePayload(m.kind) &&
          m.fileState == Message.fileStateDone) {
        final plain = await _plainPathOf(m);
        if (plain != null) files.add(plain);
      }
    }
    if (!mounted || _disposed) return;
    if (texts.isEmpty && files.isEmpty) {
      showToast('所选消息没有可转发的内容', type: ToastType.info);
      return;
    }
    setState(() => _selection.clear());
    await showForwardPicker(
      widget.engine,
      texts: texts,
      filePaths: files.isEmpty ? null : files,
    );
  }

  /// 批量分享:文本合并复制/分享,多文件一次写入剪贴板(Windows)。
  Future<void> _shareSelection() async {
    final sel = _messages.where((m) => _selection.contains(m.msgId)).toList();
    final texts = <String>[];
    final files = <String>[];
    for (final m in sel) {
      if (m.kind == Message.kindText) {
        texts.add(m.text);
      } else if (Message.hasFilePayload(m.kind) &&
          m.fileState == Message.fileStateDone) {
        final plain = await _plainPathOf(m);
        if (plain != null) files.add(plain);
      }
    }
    if (!mounted || _disposed) return;
    if (files.isNotEmpty) {
      await ShareOut.shareFiles(files);
      if (mounted && !_disposed) {
        showToast('已复制 ${files.length} 个文件到剪贴板', type: ToastType.success);
      }
      return;
    }
    if (texts.isNotEmpty) {
      await ShareOut.shareText(texts.join('\n'));
      if (mounted && !_disposed) {
        showToast('已分享 ${texts.length} 条文本', type: ToastType.success);
      }
      return;
    }
    showToast('所选消息没有可分享的内容', type: ToastType.info);
  }

  Widget _emptyState() {
    return const EmptyState(
      icon: Icons.lock_outline_rounded,
      title: '端到端加密会话',
      message: '消息与文件只存储在彼此设备上',
    );
  }

  /// 图片气泡解密 future(按 msgId 缓存;失败缓存空串避免反复重试)。
  Future<String> _plainFutureFor(Message m) {
    return _plainFutures.putIfAbsent(m.msgId, () async {
      try {
        return await widget.engine.plaintextPathFor(m);
      } catch (_) {
        return '';
      }
    });
  }

  Widget _buildItem(
    BuildContext ctx,
    int i,
    String myId,
    LittleLawEngine engine,
  ) {
    final m = _messages[i];
    // 本地系统消息(解绑墓碑等):居中提示条,无头像/菜单/长按。
    if (m.kind == Message.kindSystem) {
      final p = GlassPalette.of(ctx);
      final highlighted = _highlightActive && m.msgId == _highlightTargetId;
      Widget systemItem = Container(
        margin: const EdgeInsets.symmetric(vertical: GlassSpace.sm),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: highlighted ? p.accentTint : p.chipFill,
          borderRadius: BorderRadius.circular(GlassRadius.pill),
          border: Border.all(
            color: highlighted ? p.accent : p.cardBorder,
            width: highlighted ? 1.2 : 0.8,
          ),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: _bubbleMaxWidth(
              _columnWidth > 0 ? _columnWidth : MediaQuery.sizeOf(ctx).width,
              0.7,
              560,
            ),
          ),
          child: Text(
            m.text,
            textAlign: TextAlign.center,
            style: GlassText.caption2(p),
          ),
        ),
      );
      if (m.msgId == _highlightTargetId) {
        systemItem = KeyedSubtree(key: _highlightKey, child: systemItem);
      }
      return Center(key: ValueKey(m.msgId), child: systemItem);
    }
    final children = <Widget>[];
    final mine = engine.isFromMe(m.senderId);
    // 消息分组:与上一条同发送者且间隔 < 4 分钟 → 隐藏发送者名与头像间距收紧。
    final grouped =
        i > 0 &&
        _messages[i - 1].senderId == m.senderId &&
        m.createdAtMs - _messages[i - 1].createdAtMs <
            const Duration(minutes: 4).inMilliseconds;
    // 时间分隔条:首条或与上一条间隔超过 30 分钟。
    if (i == 0 ||
        m.createdAtMs - _messages[i - 1].createdAtMs >
            const Duration(minutes: 30).inMilliseconds) {
      children.add(_TimeDivider(ms: m.createdAtMs));
    }
    final bubble = _MessageBubble(
      message: m,
      mine: mine,
      columnWidth: _columnWidth,
      showSender: !grouped,
      senderName: _isGroup && !mine
          ? (engine.peerById(m.senderId)?.deviceName ?? '群成员')
          : null,
      progress: _transfers[m.msgId],
      selected: _selection.contains(m.msgId),
      highlighted: _highlightActive && m.msgId == _highlightTargetId,
      selecting: _selecting,
      avatarIcon: _avatarIcon(mine, m.senderId),
      avatarImage: mine
          ? Avatars.imageOf(engine)
          : Avatars.imageOf(engine, peerId: m.senderId),
      engine: engine,
      plainFuture:
          (m.kind == Message.kindImage && m.fileState == Message.fileStateDone)
          ? _plainFutureFor(m)
          : null,
      onResend: mine ? () => widget.engine.resendMessage(m.msgId) : null,
      onTap: () {
        if (_selecting) {
          _toggleSelect(m.msgId);
        } else {
          _openMessage(m);
        }
      },
      onLongPress: (pos) {
        if (!_selecting) _showMessageMenu(m, pos);
      },
    );
    // 搜索定位锚点:GlobalKey 只挂在目标 item 内层,根 widget 仍用
    // ValueKey(msgId) 保身份,高亮熄灭后语音播放状态不重置。
    children.add(
      _BubbleIn(
        msgId: m.msgId,
        mine: mine,
        child: m.msgId == _highlightTargetId
            ? KeyedSubtree(key: _highlightKey, child: bubble)
            : bubble,
      ),
    );
    // item 根 key 按 msgId:分页 prepend/删消息时 State 跟随消息,
    // 语音播放进度等不串到相邻消息。
    return Column(key: ValueKey(m.msgId), children: children);
  }

  IconData _avatarIcon(bool mine, String senderId) {
    if (mine) return Icons.person;
    final p = widget.engine.peerById(senderId);
    return (p?.platform == 'android' || p?.platform == 'ios')
        ? Icons.smartphone
        : Icons.computer_outlined;
  }

  Widget _inputBar() {
    final p = GlassPalette.of(context);
    if (_recording) {
      // 录音态:红色脉冲 + 时长 + 取消/发送。
      return Container(
        margin: const EdgeInsets.fromLTRB(
          GlassSpace.md,
          GlassSpace.xs,
          GlassSpace.md,
          GlassSpace.md,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: GlassSpace.lg,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: p.critical.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: p.critical.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            Icon(Icons.fiber_manual_record, color: p.critical, size: 16),
            const SizedBox(width: 8),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '录音中 ${(_recordMs / 1000).toStringAsFixed(1)}s',
                  maxLines: 1,
                  style: GlassText.body(p)
                      .copyWith(fontWeight: FontWeight.w600, color: p.critical),
                ),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => _stopRecord(send: false),
              child: Text(L10n.t('common.cancel')),
            ),
            const SizedBox(width: 4),
            FilledButton.icon(
              onPressed: () => _stopRecord(send: true),
              icon: const Icon(Icons.send_rounded, size: 16),
              label: Text(L10n.t('chat.send')),
            ),
          ],
        ),
      );
    }
    // 移动端输入栏玻璃悬浮(iOS 功能层),桌面嵌入实色(QQ/微信桌面式)。
    final inputColumn = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // + 按钮:展开/收起附件面板。
              GlassIconButton(
                tooltip: L10n.t('chat.attach'),
                icon: Icons.add_rounded,
                size: 40,
                iconSize: 24,
                color: p.textSecondary,
                onPressed: _showAttachSheet,
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  // Enter 发送、Shift+Enter 换行:SingleActivator 默认
                  // 要求修饰键全部释放,Shift+Enter 不匹配、自然换行。
                  // 只绑硬件键盘事件,移动软键盘 Enter 仍是换行;
                  // 外接键盘同样受益。IME 组合态(拼音选词)的 Enter
                  // 不发送,交给输入法确认。
                  child: CallbackShortcuts(
                    bindings: {
                      const SingleActivator(
                        LogicalKeyboardKey.enter,
                        includeRepeats: false,
                      ): _sendOnEnter,
                      const SingleActivator(
                        LogicalKeyboardKey.numpadEnter,
                        includeRepeats: false,
                      ): _sendOnEnter,
                    },
                    child: TextField(
                      controller: _input,
                      focusNode: _inputFocus,
                      // 嵌入式切会话按 key 重建即聚焦;隐藏保活时不抢焦点。
                      autofocus: widget.embedded && widget.visible,
                      minLines: 1,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      style: GlassText.body(p),
                      decoration: InputDecoration(
                        hintText: widget.embedded
                            ? 'Enter 发送，Shift+Enter 换行'
                            : L10n.t('chat.inputHint'),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 2,
                          vertical: 8,
                        ),
                        hintStyle: GlassText.body(p)
                            .copyWith(color: p.textMuted),
                      ),
                      // 桌面右键:系统菜单项,粘贴走统一入口(图/文件/文本)。
                      contextMenuBuilder: _isDesktopPlatform
                          ? (ctx, editable) => _pasteContextMenu(ctx, editable)
                          : null,
                      onTap: () {
                        if (_attachOpen) {
                          setState(() => _attachOpen = false);
                        }
                      },
                      onSubmitted: (_) => _sendText(),
                    ),
                  ),
                ),
              ),
              GlassIconButton(
                tooltip: '表情',
                icon: Icons.emoji_emotions_outlined,
                size: 40,
                iconSize: 22,
                color: _emojiOpen ? p.accent : p.textSecondary,
                onPressed: () => setState(() {
                  _emojiOpen = !_emojiOpen;
                  if (_emojiOpen) _attachOpen = false;
                }),
              ),
              // 麦克风:点击开始录音,再点完成发送。
              GlassIconButton(
                tooltip: L10n.t('chat.voiceMsg'),
                icon: Icons.mic_none_rounded,
                size: 40,
                iconSize: 21,
                color: p.textSecondary,
                onPressed: _toggleRecord,
              ),
              const SizedBox(width: 2),
              // 发送:圆形渐变按钮;空输入置灰且不可点。
              MouseRegion(
                cursor: _hasText
                    ? SystemMouseCursors.click
                    : SystemMouseCursors.basic,
                child: GestureDetector(
                  onTap: _hasText ? _sendText : null,
                  child: AnimatedContainer(
                    duration: GlassMotion.tint,
                    width: 40,
                    height: 40,
                    margin: const EdgeInsets.only(bottom: 1),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: _hasText ? p.accentGradient : null,
                      color: _hasText ? null : p.fieldFill,
                      boxShadow: _hasText
                          ? [
                              BoxShadow(
                                color: p.accent.withValues(alpha: 0.50),
                                blurRadius: 18,
                                offset: const Offset(0, 6),
                              ),
                              BoxShadow(
                                color: const Color(0xFFE879F9)
                                    .withValues(alpha: 0.35),
                                blurRadius: 12,
                                offset: const Offset(0, 2),
                              ),
                            ]
                          : null,
                    ),
                    child: Icon(
                      Icons.arrow_upward_rounded,
                      color: _hasText ? p.onAccent : p.textMuted,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ],
          ),
          // 附件面板:在输入栏内联撑开。
          AnimatedCrossFade(
            duration: GlassMotion.sheet,
            sizeCurve: Curves.easeOutCubic,
            crossFadeState: _attachOpen
                ? CrossFadeState.showFirst
                : CrossFadeState.showSecond,
            firstChild: _attachPanel(),
            secondChild: const SizedBox.shrink(),
          ),
          AnimatedCrossFade(
            duration: GlassMotion.sheet,
            sizeCurve: Curves.easeOutCubic,
            crossFadeState: _emojiOpen
                ? CrossFadeState.showFirst
                : CrossFadeState.showSecond,
            firstChild: _emojiPanel(p),
            secondChild: const SizedBox.shrink(),
          ),
        ],
    );
    final bar = widget.embedded
        ? GlassContainer(
            padding: const EdgeInsets.fromLTRB(4, 4, 5, 4),
            radius: 26,
            blur: true,
            child: inputColumn,
          )
        : GlassContainer(
            padding: const EdgeInsets.fromLTRB(4, 4, 5, 4),
            radius: 28,
            blur: true,
            child: inputColumn,
          );
    // 聚焦辉光:外层彩虹渐变描边 + 柔光晕,AnimatedContainer 平滑进出。
    return AnimatedContainer(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      margin: const EdgeInsets.fromLTRB(
        GlassSpace.md,
        GlassSpace.xs,
        GlassSpace.md,
        GlassSpace.md,
      ),
      padding: const EdgeInsets.all(1.6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        gradient: _inputFocused ? p.glowGradient : null,
        boxShadow: _inputFocused
            ? [
                BoxShadow(
                  color: const Color(0xFF9B5CFF).withValues(alpha: 0.35),
                  blurRadius: 26,
                  offset: const Offset(0, 8),
                ),
                BoxShadow(
                  color: const Color(0xFF38BDF8).withValues(alpha: 0.25),
                  blurRadius: 18,
                  offset: const Offset(0, 2),
                ),
              ]
            : null,
      ),
      child: bar,
    );
  }

  static const _emojis = [
    '😀', '😂', '🥰', '😍', '😎', '🤔', '😴', '🥳',
    '👍', '👏', '🙏', '💪', '❤️', '🔥', '🎉', '✨',
    '😢', '😭', '😡', '🤯', '👀', '🫡', '🤝', '💯',
    '🐱', '🐶', '🌸', '🍰', '☕', '🎮', '📷', '🚀',
  ];

  Widget _emojiPanel(GlassPalette p) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      child: GridView.count(
        crossAxisCount: 8,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        children: [
          for (final e in _emojis)
            GestureDetector(
              onTap: () {
                final text = _input.text + e;
                _input.value = TextEditingValue(
                  text: text,
                  selection: TextSelection.collapsed(offset: text.length),
                );
              },
              child: Center(
                child: Text(e, style: const TextStyle(fontSize: 26)),
              ),
            ),
        ],
      ),
    );
  }

  /// 墓碑会话尾部:说明 + 删除会话按钮(移除后列表不再显示)。
  Widget _tombstoneBar() {
    final p = GlassPalette.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(
        GlassSpace.md,
        GlassSpace.xs,
        GlassSpace.md,
        GlassSpace.md,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: GlassSpace.lg,
        vertical: GlassSpace.sm,
      ),
      decoration: BoxDecoration(
        color: p.cardTop,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: p.cardBorder, width: 0.8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text('对方已解除配对,无法继续发送消息', style: GlassText.caption(p)),
          ),
          TextButton.icon(
            icon: const Icon(Icons.delete_outline, size: 16),
            label: const Text('删除会话'),
            onPressed: () async {
              await widget.engine.removeConversation(widget.peer.deviceId);
              if (!mounted) return;
              widget.onClose?.call();
              if (!widget.embedded && Navigator.of(context).canPop()) {
                Navigator.of(context).pop();
              }
            },
          ),
        ],
      ),
    );
  }

  Future<void> _confirmClearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空聊天记录?'),
        content: const Text('将同时在两台设备上删除全部消息,不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('双端清空'),
          ),
        ],
      ),
    );
    if (ok == true) {
      _isGroup
          ? await widget.engine.deleteGroupMessages(
              _convKey,
              const [],
              clearAll: true,
            )
          : await widget.engine.deleteMessages(
              _convKey,
              const [],
              clearAll: true,
            );
    }
  }
}

// ---------------------------------------------------------------------------
// 菜单共享模型与轻量玻璃组件
// ---------------------------------------------------------------------------

enum _MessageActionId {
  copy,
  open,
  forward,
  share,
  reveal,
  openWith,
  select,
  delete,
}

enum _ChatActionId { info, clearAll }

enum _MenuSection { common, sharing, management, danger }

class _MenuAction<T> {
  const _MenuAction({
    required this.id,
    required this.label,
    required this.icon,
    required this.section,
    this.destructive = false,
  });

  final T id;
  final String label;
  final IconData icon;
  final _MenuSection section;
  final bool destructive;
}

/// 消息浮层：贴着长按点/光标弹出（桌面与移动端同一形态）。上排为
/// 表情回应（再点同一 emoji 取消），下排为紧凑图标动作。
class _MessageMenu extends StatelessWidget {
  const _MessageMenu({
    required this.actions,
    required this.onAction,
    required this.onReaction,
    this.myReaction,
    this.compact = false,
  });

  final List<_MenuAction<_MessageActionId>> actions;
  final ValueChanged<_MessageActionId> onAction;
  final ValueChanged<String> onReaction;

  /// 我当前对该消息的回应（高亮对应 emoji），无则为 null。
  final String? myReaction;
  final bool compact;

  static const _emojis = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    // 菜单宽度取动作排与表情排的较宽者，避免浮层比内容宽出一截。
    final tile = compact ? 34.0 : 42.0;
    final emojiTile = compact ? 36.0 : 44.0;
    final count = actions.length;
    final actionWidth = tile * count + 2.0 * (count - 1) + 11 + 20;
    final reactionWidth =
        emojiTile * _emojis.length + 2.0 * (_emojis.length - 1);
    final contentWidth = actionWidth > reactionWidth
        ? actionWidth
        : reactionWidth;
    return GlassContainer(
      key: const ValueKey('message-menu'),
      width: contentWidth + 16,
      radius: 20,
      blur: true,
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final emoji in _emojis)
                _ReactionTile(
                  key: ValueKey('message-reaction-$emoji'),
                  emoji: emoji,
                  selected: emoji == myReaction,
                  size: emojiTile,
                  onTap: () => onReaction(emoji),
                ),
            ],
          ),
          Container(
            height: 1,
            margin: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
            color: p.cardBorder,
          ),
          _MessageActionIcons(
            actions: actions,
            onSelected: onAction,
            compact: compact,
          ),
        ],
      ),
    );
  }
}

/// 表情回应按钮:选中态（我已回应该 emoji）显示强调底色与描边。
class _ReactionTile extends StatelessWidget {
  const _ReactionTile({
    super.key,
    required this.emoji,
    required this.selected,
    required this.size,
    required this.onTap,
  });

  final String emoji;
  final bool selected;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: '回应 $emoji',
      child: InkWell(
        borderRadius: BorderRadius.circular(size / 2),
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: selected ? p.accentTint : Colors.transparent,
            shape: BoxShape.circle,
            border: selected
                ? Border.all(color: p.accent.withValues(alpha: 0.55))
                : null,
          ),
          alignment: Alignment.center,
          child: Text(emoji, style: TextStyle(fontSize: size * 0.52)),
        ),
      ),
    );
  }
}

/// 同一动作流用于桌面和移动端；空间不足时普通图标自动换成第二排。
class _MessageActionIcons extends StatelessWidget {
  const _MessageActionIcons({
    required this.actions,
    required this.onSelected,
    this.compact = false,
  });

  final List<_MenuAction<_MessageActionId>> actions;
  final ValueChanged<_MessageActionId> onSelected;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 2,
            runSpacing: 2,
            children: [
              for (final action in actions.where((entry) => !entry.destructive))
                _MenuIconTile(
                  key: ValueKey('message-action-${action.id.name}'),
                  action: action,
                  compact: compact,
                  onSelected: onSelected,
                ),
            ],
          ),
        ),
        for (final action in actions.where((entry) => entry.destructive)) ...[
          Container(
            key: const ValueKey('message-danger-divider'),
            width: 1,
            height: compact ? 24 : 28,
            margin: const EdgeInsets.symmetric(horizontal: 5),
            color: p.critical.withValues(alpha: 0.34),
          ),
          _MenuIconTile(
            key: ValueKey('message-action-${action.id.name}'),
            action: action,
            compact: compact,
            onSelected: onSelected,
          ),
        ],
      ],
    );
  }
}

/// 纯图标按钮：文字仅用于 Tooltip 与无障碍语义，不作为可见标签渲染。
class _MenuIconTile<T> extends StatelessWidget {
  const _MenuIconTile({
    super.key,
    required this.action,
    required this.onSelected,
    this.compact = false,
  });

  final _MenuAction<T> action;
  final ValueChanged<T> onSelected;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final size = compact ? 34.0 : 42.0;
    return Semantics(
      button: true,
      label: action.label,
      child: Tooltip(
        message: action.label,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => onSelected(action.id),
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              action.icon,
              size: compact ? 19 : 22,
              color: action.destructive ? p.critical : p.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _ChatMenuContent extends StatelessWidget {
  const _ChatMenuContent({
    required this.actions,
    required this.onAction,
    this.floating = false,
  });

  final List<_MenuAction<_ChatActionId>> actions;
  final ValueChanged<_ChatActionId> onAction;
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final action in actions.where((entry) => !entry.destructive))
          _MenuIconTile(
            key: ValueKey('chat-action-${action.id.name}'),
            action: action,
            compact: floating,
            onSelected: onAction,
          ),
        for (final action in actions.where((entry) => entry.destructive)) ...[
          Container(
            key: const ValueKey('chat-danger-divider'),
            width: 1,
            height: floating ? 24 : 28,
            margin: const EdgeInsets.symmetric(horizontal: 6),
            color: p.critical.withValues(alpha: 0.34),
          ),
          _MenuIconTile(
            key: ValueKey('chat-action-${action.id.name}'),
            action: action,
            compact: floating,
            onSelected: onAction,
          ),
        ],
      ],
    );
    if (!floating) {
      return Padding(
        key: const ValueKey('chat-menu'),
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Align(
          alignment: Alignment.center,
          widthFactor: 1,
          heightFactor: 1,
          child: content,
        ),
      );
    }
    return GlassContainer(
      key: const ValueKey('chat-menu'),
      width: 142,
      radius: 18,
      blur: true,
      padding: const EdgeInsets.all(7),
      child: Align(
        alignment: Alignment.center,
        widthFactor: 1,
        heightFactor: 1,
        child: content,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 时间分隔条
// ---------------------------------------------------------------------------

class _TimeDivider extends StatelessWidget {
  const _TimeDivider({required this.ms});
  final int ms;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final sameDay =
        t.year == now.year && t.month == now.month && t.day == now.day;
    final text = sameDay
        ? '${two(t.hour)}:${two(t.minute)}'
        : '${t.month}月${t.day}日 ${two(t.hour)}:${two(t.minute)}';
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: GlassSpace.md),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: p.chipFill,
          borderRadius: BorderRadius.circular(GlassRadius.pill),
          border: Border.all(color: p.cardBorder, width: 0.8),
        ),
        child: Text(text, style: GlassText.caption2(p)),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 消息气泡
// ---------------------------------------------------------------------------

/// 气泡最大宽:按聊天列宽的 [fraction] 算、封顶 [cap],下限 220
/// 但不超过列宽本身(窄列时气泡不溢出)。列宽未知(<=0)时退回封顶值,
/// 调用方应优先传实测列宽,整窗宽只作兜底。
double _bubbleMaxWidth(double columnWidth, double fraction, double cap) {
  if (columnWidth <= 0) return cap;
  return min(columnWidth, max(min(columnWidth * fraction, cap), 220.0));
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.mine,
    this.columnWidth = 0,
    required this.progress,
    required this.selected,
    this.highlighted = false,
    required this.selecting,
    required this.onTap,
    required this.onLongPress,
    required this.avatarIcon,
    this.avatarImage,
    this.onResend,
    this.senderName,
    this.showSender = true,
    this.engine,
    this.plainFuture,
  });

  final Message message;
  final bool mine;

  /// 聊天列实测宽度(父级 LayoutBuilder 量出);0 时退回整窗宽。
  final double columnWidth;
  final String? senderName; // 群消息:发送者名(自己为 null)
  final bool showSender; // 分组中隐藏发送者名(头像仍显示)
  final IconData avatarIcon;
  final ImageProvider? avatarImage;
  final VoidCallback? onResend; // 发送失败重发(仅自己消息)
  final TransferProgress? progress;
  final bool selected;

  /// 搜索定位短暂高亮。
  final bool highlighted;
  final bool selecting;
  final VoidCallback onTap;
  final void Function(Offset position) onLongPress;

  /// 引擎引用:图片气泡需要走解密缓存路径(vault 模式 filePath 是 .llenc)。
  final LittleLawEngine? engine;

  /// 解密 future(父 State 按 msgId 缓存,防 build 中反复创建闪 spinner)。
  final Future<String>? plainFuture;

  /// 有效列宽:优先父级实测值,未量到时退回整窗宽(旧行为)。
  double _column(BuildContext context) =>
      columnWidth > 0 ? columnWidth : MediaQuery.sizeOf(context).width;

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    return Row(
      mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (selecting)
          Padding(
            padding: const EdgeInsets.only(top: 14, right: 6),
            child: Icon(
              selected ? Icons.check_circle : Icons.radio_button_unchecked,
              size: 20,
              color: selected ? p.accent : p.textMuted,
            ),
          ),
        if (!mine)
          Padding(
            padding: const EdgeInsets.only(top: 2, right: 8),
            child: CircleAvatar(
              radius: 16,
              backgroundColor: p.accentTint,
              backgroundImage: avatarImage,
              child: avatarImage == null
                  ? Icon(avatarIcon, size: 16, color: p.accent)
                  : null,
            ),
          ),
        Flexible(
          child: GestureDetector(
            onTap: onTap,
            onLongPressStart: (d) => onLongPress(d.globalPosition),
            onSecondaryTapDown: (d) => onLongPress(d.globalPosition),
            child: Container(
              // 消息之间的呼吸感：不同发送者/带发送者名时留 10px，
              // 同一人连续消息（分组）留 6px；头像、表情回应角标与图片
              // 都不会再贴住上一条消息。
              margin: EdgeInsets.symmetric(
                vertical: showSender ? 10 : 6,
                horizontal: 2,
              ),
              decoration: BoxDecoration(
                color: selected || highlighted
                    ? p.accentTint
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(18),
                border: highlighted
                    ? Border.all(color: p.accent.withValues(alpha: 0.55))
                    : null,
              ),
              padding: selected || highlighted
                  ? const EdgeInsets.all(4)
                  : EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: mine
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (senderName != null && showSender)
                    Padding(
                      padding: const EdgeInsets.only(left: 8, bottom: 2),
                      child: Text(
                        senderName!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GlassText.caption2(p).copyWith(color: p.accent),
                      ),
                    ),
                  _content(context, p),
                  if (message.reactions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: _reactionBadge(p),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (mine)
          Padding(
            padding: const EdgeInsets.only(top: 2, left: 8),
            child: CircleAvatar(
              radius: 16,
              backgroundColor: p.accentTint,
              backgroundImage: avatarImage,
              child: avatarImage == null
                  ? Icon(avatarIcon, size: 16, color: p.accent)
                  : null,
            ),
          ),
      ],
    );
  }

  /// 表情回应聚合角标:按 emoji 计数,我回应的那枚描边强调。
  Widget _reactionBadge(GlassPalette p) {
    final counts = <String, int>{};
    for (final emoji in message.reactions.values) {
      if (emoji.isEmpty) continue;
      counts[emoji] = (counts[emoji] ?? 0) + 1;
    }
    final entries = counts.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        return byCount != 0 ? byCount : a.key.compareTo(b.key);
      });
    final myEmoji = message.reactions[engine?.identity.deviceId];
    return Wrap(
      key: ValueKey('message-reactions-${message.msgId}'),
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final entry in entries)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: entry.key == myEmoji ? p.accentTint : p.chipFill,
              borderRadius: BorderRadius.circular(GlassRadius.pill),
              border: Border.all(
                color: entry.key == myEmoji
                    ? p.accent.withValues(alpha: 0.55)
                    : p.cardBorder,
                width: 0.8,
              ),
            ),
            child: Text(
              entry.value > 1 ? '${entry.key} ${entry.value}' : entry.key,
              style: TextStyle(fontSize: 12, color: p.textPrimary),
            ),
          ),
      ],
    );
  }

  /// 自己消息的发送状态:⏱发送中 / 🕐待投递(离线已入队) /
  /// !失败(点击重发) / ✓送达 / ✓✓已读。
  Widget _statusIcon(BuildContext context) {
    if (!mine) return const SizedBox.shrink();
    final p = GlassPalette.of(context);
    final on = p.onAccent;
    if (message.sendState == Message.sendFailed) {
      return GestureDetector(
        onTap: onResend,
        child: Icon(Icons.error_outline, size: 14, color: p.critical),
      );
    }
    if (message.sendState == Message.sendSending) {
      return Icon(Icons.schedule, size: 12, color: on.withValues(alpha: 0.6));
    }
    if (message.sendState == Message.sendQueued) {
      // 离线存储转发:待投递(时钟描边),不是失败。
      return Icon(
        Icons.watch_later_outlined,
        size: 12,
        color: on.withValues(alpha: 0.6),
      );
    }
    return Icon(
      message.read ? Icons.done_all : Icons.done,
      size: 13,
      color: message.read
          ? (mine ? p.onAccent.withValues(alpha: 0.9) : p.accent)
          : on.withValues(alpha: 0.6),
    );
  }

  Widget _content(BuildContext context, GlassPalette p) {
    switch (message.kind) {
      case Message.kindImage:
        return _media(context, p, image: true);
      case Message.kindVideo:
        return _media(context, p, image: false);
      case Message.kindFile:
        return _fileCard(context, p);
      case Message.kindVoice:
        return _voiceBubble(context, p);
      default:
        return _textBubble(context, p);
    }
  }

  Widget _textBubble(BuildContext context, GlassPalette p) {
    final on = p.onAccent;
    return Container(
      constraints: BoxConstraints(
        maxWidth: _bubbleMaxWidth(_column(context), 0.72, 560),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      decoration: BoxDecoration(
        gradient: mine ? p.accentGradient : p.cardGradient,
        border: mine ? null : Border.all(color: p.cardBorder, width: 0.8),
        boxShadow: [
          BoxShadow(
            color: mine
                ? p.accent.withValues(alpha: 0.38)
                : p.cardShadowSoft,
            blurRadius: mine ? 18 : 14,
            offset: const Offset(0, 6),
          ),
        ],
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(mine ? 22 : 7),
          topRight: Radius.circular(mine ? 7 : 22),
          bottomLeft: const Radius.circular(22),
          bottomRight: const Radius.circular(22),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          SelectableText(
            message.text,
            style: GlassText.body(p).copyWith(color: mine ? on : p.textPrimary),
          ),
          const SizedBox(height: 2),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _timeText(message.createdAtMs),
                style: TextStyle(
                  fontSize: 10,
                  color: mine ? on.withValues(alpha: 0.78) : p.textMuted,
                ),
              ),
              if (mine) ...[const SizedBox(width: 3), _statusIcon(context)],
            ],
          ),
        ],
      ),
    );
  }

  /// 图片/视频气泡。
  Widget _media(BuildContext context, GlassPalette p, {required bool image}) {
    final path = message.filePath;
    // 传输中口径:有运行态进度事件,或 DB 记录的 fileState 就是
    // transferring(传输开始于打开页前/App 中途重启,进度事件已丢失,
    // 旧版此时只显示黑占位,与文件卡片口径不一致)。
    final transferring =
        (progress != null &&
            progress!.state == TransferProgress.stateRunning) ||
        message.fileState == Message.fileStateTransferring;
    final done = message.fileState == Message.fileStateDone && path != null;

    Widget inner;
    if (image && done) {
      // 落盘加密开启时 filePath 是 .llenc 密文,必须先解密到缓存再显示
      // (与全屏查看器同一路径),否则 Image 解码失败显示灰底占位。
      // future 由父 State 按 msgId 缓存,build 反复执行不重复解密。
      inner = FutureBuilder<String>(
        future:
            plainFuture ??
            (engine != null
                ? engine!.plaintextPathFor(message)
                : Future.value(path)),
        builder: (_, snap) {
          final plainPath = snap.data;
          if (plainPath == null || !File(plainPath).existsSync()) {
            return Container(
              color: p.fieldFill,
              alignment: Alignment.center,
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            );
          }
          return Image.file(
            File(plainPath),
            fit: BoxFit.cover,
            cacheWidth: 640, // 缩略解码,避免大图吃内存
            errorBuilder: (_, _, _) => _brokenMedia(context),
          );
        },
      );
    } else {
      inner = Container(
        color: Colors.black87,
        alignment: Alignment.center,
        child: image
            ? const Icon(Icons.image_outlined, color: Colors.white54, size: 40)
            : Container(
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black45,
                ),
                padding: const EdgeInsets.all(14),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 40,
                ),
              ),
      );
    }

    return Container(
      constraints: BoxConstraints(
        // 紧凑上限:大屏也不过分放大,避免盖住悬浮工具条。
        maxWidth: _bubbleMaxWidth(_column(context), 0.5, 380),
        maxHeight: 280,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(
              alignment: Alignment.center,
              children: [
                AspectRatio(aspectRatio: image ? 4 / 3 : 16 / 10, child: inner),
                if (transferring)
                  Positioned.fill(
                    child: Container(
                      color: Colors.black38,
                      alignment: Alignment.center,
                      child: CircularProgressIndicator(
                        // 重启后 fileState 仍是 transferring 但进度事件已丢失:
                        // 这里不能写 progress!(否则 build 直接空指针崩溃)。
                        value: (progress?.totalBytes ?? 0) > 0
                            ? progress!.doneBytes / progress!.totalBytes
                            : null,
                        color: Colors.white,
                      ),
                    ),
                  ),
                if (message.fileState == Message.fileStateFailed)
                  const Positioned.fill(
                    child: ColoredBox(
                      color: Colors.black38,
                      child: Center(
                        child: Text(
                          '传输失败',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '${_timeText(message.createdAtMs)} · ${_fileSizeText(message.fileSize)}',
              style: TextStyle(fontSize: 10, color: p.textMuted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _brokenMedia(BuildContext context) {
    final p = GlassPalette.of(context);
    return Container(
      color: p.fieldFill,
      alignment: Alignment.center,
      child: Icon(Icons.broken_image_outlined, size: 40, color: p.textMuted),
    );
  }

  /// 普通文件卡片。
  Widget _fileCard(BuildContext context, GlassPalette p) {
    final transferring =
        progress != null && progress!.state == TransferProgress.stateRunning;
    final on = p.onAccent;
    final fg = mine ? on : p.textPrimary;
    final fgDim = mine ? on.withValues(alpha: 0.78) : p.textMuted;
    return Container(
      constraints: BoxConstraints(
        maxWidth: _bubbleMaxWidth(_column(context), 0.72, 560),
      ),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: mine ? p.bubbleMine : p.bubbleTheirs,
        border: mine ? null : Border.all(color: p.cardBorder, width: 0.8),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.insert_drive_file_outlined,
                size: 32,
                color: mine ? on : p.accent,
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      message.fileName ?? '文件',
                      overflow: TextOverflow.ellipsis,
                      style: GlassText.body(p)
                          .copyWith(fontWeight: FontWeight.w500, color: fg),
                    ),
                    Text(
                      _fileSizeText(message.fileSize),
                      style: TextStyle(fontSize: 11, color: fgDim),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (transferring) ...[
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (progress?.via == 'envelope') ...[
                    Icon(Icons.cloud_sync_outlined, size: 11, color: fgDim),
                    const SizedBox(width: 2),
                    Text('中继传输', style: TextStyle(fontSize: 10, color: fgDim)),
                    const SizedBox(width: 6),
                  ],
                  if (progress!.totalBytes > 0)
                    Text(
                      '${(progress!.doneBytes / 1024 / 1024).toStringAsFixed(1)}'
                      '/${(progress!.totalBytes / 1024 / 1024).toStringAsFixed(1)}MB',
                      style: TextStyle(fontSize: 10, color: fgDim),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: LinearProgressIndicator(
                value: progress!.totalBytes > 0
                    ? progress!.doneBytes / progress!.totalBytes
                    : null,
              ),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _fileStateText(),
                    style: TextStyle(fontSize: 10, color: fgDim),
                  ),
                  if (mine) ...[const SizedBox(width: 3), _statusIcon(context)],
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// 语音气泡:播放按钮 + 时长 + 播放进度。
  Widget _voiceBubble(BuildContext context, GlassPalette p) {
    return _VoiceBubble(
      // 按 msgId 保身份:prepend/删除后播放状态跟随原消息不串位。
      key: ValueKey(message.msgId),
      message: message,
      mine: mine,
      transferring:
          progress != null && progress!.state == TransferProgress.stateRunning,
    );
  }

  String _fileStateText() {
    switch (message.fileState) {
      case Message.fileStateDone:
        return '${mine ? "已发送" : "已接收"} · ${_timeText(message.createdAtMs)}';
      case Message.fileStateFailed:
        return '传输失败';
      case Message.fileStateTransferring:
        return '传输中…';
      default:
        return '待传输';
    }
  }

  static String _fileSizeText(int? bytes) {
    if (bytes == null) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  static String _timeText(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}';
  }
}

// ---------------------------------------------------------------------------
// 语音气泡(独立 StatefulWidget:持有 media_kit 播放器)
// ---------------------------------------------------------------------------

class _VoiceBubble extends StatefulWidget {
  const _VoiceBubble({
    super.key,
    required this.message,
    required this.mine,
    required this.transferring,
  });
  final Message message;
  final bool mine;
  final bool transferring;

  @override
  State<_VoiceBubble> createState() => _VoiceBubbleState();
}

class _VoiceBubbleState extends State<_VoiceBubble> {
  Player? _player;
  bool _playing = false;
  double _progress = 0;
  StreamSubscription? _posSub;
  StreamSubscription? _stateSub;
  StreamSubscription? _complSub;

  /// 全局播放互斥:同一时刻只有一条语音在播(点另一条先停当前的)。
  static _VoiceBubbleState? _currentPlaying;

  static String _durationText(int ms) {
    final s = (ms / 1000).ceil();
    return '$s"';
  }

  Future<void> _toggle() async {
    final engine = activeEngine;
    if (engine == null || widget.message.fileState != Message.fileStateDone) {
      return;
    }
    if (_playing) {
      await _player?.pause();
      return;
    }
    String path;
    try {
      // 仅修复本机实际录制的语音。接收方/其他自有设备镜像可能保存为
      // vault .llenc，必须继续走原有 plaintextPathFor，不能搬移密文。
      if (widget.message.senderId == engine.identity.deviceId) {
        final storedPath = widget.message.filePath;
        final persistentPath = await VoiceMessageFiles(engine.dataDir)
            .resolveOutgoingPath(storedPath);
        if (persistentPath == null) return;
        if (persistentPath != storedPath) {
          // file_path 是本端簿记、不参与同步；同时修正 DB，重启后的
          // TransferManager._findSentFile 才能继续向接收方供源。
          engine.store.updateFileState(
            widget.message.msgId,
            Message.fileStateDone,
            filePath: persistentPath,
          );
          widget.message.filePath = persistentPath;
        }
      }
      path = await engine.plaintextPathFor(widget.message);
      if (!await File(path).exists()) return;
    } catch (_) {
      return;
    }
    if (!mounted) return;
    // 互斥:停掉正在播的其他气泡。
    final cur = _currentPlaying;
    if (cur != null && cur != this && cur.mounted) {
      await cur._player?.pause();
    }
    _player ??= _createPlayer();
    if (_player!.state.playlist.medias.isEmpty ||
        _player!.state.playlist.medias.first.uri != path) {
      await _player!.open(Media(path));
    } else {
      await _player!.play();
    }
  }

  /// 播放器状态流驱动(旧版 _playing 只被置 true 从不置 false,
  /// 暂停后永远无法续播、播完后无法重播)。
  Player _createPlayer() {
    final p = Player();
    _posSub = p.stream.position.listen((pos) {
      final dur = widget.message.durationMs > 0
          ? widget.message.durationMs / 1000
          : (p.state.duration.inMilliseconds / 1000);
      if (dur > 0 && mounted) {
        setState(
          () => _progress = (pos.inMilliseconds / 1000 / dur).clamp(0.0, 1.0),
        );
      }
    });
    _stateSub = p.stream.playing.listen((playing) {
      if (!mounted) return;
      if (playing) {
        _currentPlaying = this;
      } else if (_currentPlaying == this) {
        _currentPlaying = null;
      }
      setState(() => _playing = playing);
    });
    // 播完自动复位:进度归零,可再次点击重播。
    _complSub = p.stream.completed.listen((completed) {
      if (completed && mounted) {
        setState(() {
          _playing = false;
          _progress = 0;
        });
        if (_currentPlaying == this) _currentPlaying = null;
      }
    });
    return p;
  }

  @override
  void dispose() {
    if (_currentPlaying == this) _currentPlaying = null;
    unawaited(_posSub?.cancel() ?? Future.value());
    unawaited(_stateSub?.cancel() ?? Future.value());
    unawaited(_complSub?.cancel() ?? Future.value());
    unawaited(_player?.dispose() ?? Future.value());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = GlassPalette.of(context);
    final on = p.onAccent;
    final fgDim = widget.mine ? on.withValues(alpha: 0.78) : p.textMuted;
    final dur = _durationText(
      widget.message.durationMs > 0 ? widget.message.durationMs : 1000,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: widget.mine ? p.bubbleMine : p.bubbleTheirs,
        border: widget.mine
            ? null
            : Border.all(color: p.cardBorder, width: 0.8),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: _toggle,
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.mine ? on.withValues(alpha: 0.2) : p.accentTint,
              ),
              child: Icon(
                _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                color: widget.mine ? on : p.accent,
                size: 22,
              ),
            ),
          ),
          const SizedBox(width: 10),
          // 语音波形示意(静态条) + 进度高亮。
          SizedBox(
            width: 90,
            height: 22,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (final h in const [
                      8.0,
                      14.0,
                      10.0,
                      18.0,
                      12.0,
                      16.0,
                      9.0,
                    ])
                      Container(
                        width: 3,
                        height: h,
                        decoration: BoxDecoration(
                          color: fgDim,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                  ],
                ),
                FractionallySizedBox(
                  widthFactor: _progress,
                  child: Container(
                    height: 22,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          p.accent.withValues(alpha: 0.65),
                          p.accent.withValues(alpha: 0.2),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(dur, style: TextStyle(fontSize: 12, color: fgDim)),
          if (widget.mine) ...[
            const SizedBox(width: 4),
            widget.message.read
                ? Icon(
                    Icons.done_all,
                    size: 13,
                    color: p.isDark
                        ? Colors.lightBlueAccent
                        : const Color(0xFF0B6BCB),
                  )
                : Icon(Icons.done, size: 13, color: fgDim),
          ],
          if (widget.transferring)
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
        ],
      ),
    );
  }
}


/// 气泡弹簧入场:每条消息只播一次(静态已见集,滚动回看不重播),
/// 从发送侧下角缩放浮起,带轻微过冲。
class _BubbleIn extends StatefulWidget {
  const _BubbleIn({
    required this.msgId,
    required this.mine,
    required this.child,
  });

  final String msgId;
  final bool mine;
  final Widget child;

  static final _seen = <String>{};

  @override
  State<_BubbleIn> createState() => _BubbleInState();
}

class _BubbleInState extends State<_BubbleIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
  );
  late final bool _animate;

  @override
  void initState() {
    super.initState();
    if (_BubbleIn._seen.length > 600) _BubbleIn._seen.clear();
    _animate = _BubbleIn._seen.add(widget.msgId);
    if (_animate) {
      _c.forward();
    } else {
      _c.value = 1;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_animate) return widget.child;
    final anim = CurvedAnimation(
      parent: _c,
      curve: const Cubic(0.32, 1.35, 0.42, 1),
    );
    return FadeTransition(
      opacity: CurvedAnimation(parent: _c, curve: Curves.easeOut),
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.88, end: 1).animate(anim),
        alignment:
            widget.mine ? Alignment.bottomRight : Alignment.bottomLeft,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.08),
            end: Offset.zero,
          ).animate(anim),
          child: widget.child,
        ),
      ),
    );
  }
}
