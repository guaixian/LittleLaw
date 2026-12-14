import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:littlelaw_core/littlelaw_core.dart';

import 'call.dart';
import 'webrtc_link.dart';

/// 全局导航键(弹页/事件直接跳转)。
final navigatorKey = GlobalKey<NavigatorState>();

/// 桌面三栏外壳的宽度阈值:窗口宽度达到此值才用三栏壳,
/// 窄于此值退回移动端底部胶囊导航。各处统一用此常量,勿再写死数字。
const double desktopShellBreakpoint = 850;

/// 当前是否处于桌面三栏外壳(桌面平台 + 宽屏):打开会话时走
/// requestDesktopChat 嵌入右栏,而不是 push 全屏聊天页盖住三栏。
bool get isDesktopShell {
  final ctx = navigatorKey.currentContext;
  if (ctx == null) return false;
  if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
    return false;
  }
  return MediaQuery.sizeOf(ctx).width >= desktopShellBreakpoint;
}

/// 全局引擎引用(BootPage 初始化;气泡等无 context 组件用)。
LittleLawEngine? activeEngine;

/// 全局 WebRTC 链路管理器(BootPage 初始化)。
WebRtcLinkManager? rtcManager;

/// 全局通话管理器(BootPage 初始化)。
CallManager? callManager;

// ---------------------------------------------------------------------------
// 当前打开的聊天会话注册表(栈式,带 token)
//
// 旧版是单个全局变量 activeChatKey:桌面嵌入会话 A 打开时再 push 整页
// 会话 B,B 关闭时把变量清成 null,A 明明还开着却被当成"没在看",
// 通知/未读口径随之错乱。现在每个 ChatPage 实例 register 拿到自己的
// token,dispose 时凭 token unregister,只摘掉自己那一条,栈里其余
// (如仍打开的嵌入会话)不受影响。
//
// key 统一带前缀区分群/设备,避免 groupId 与 deviceId 撞值:
//   1:1 -> peerChatKey(deviceId)  = 'p:<deviceId>'
//   群聊 -> groupChatKey(groupId) = 'g:<groupId>'
// ---------------------------------------------------------------------------

String peerChatKey(String deviceId) => 'p:$deviceId';
String groupChatKey(String groupId) => 'g:$groupId';

String _rawChatKey(String key) =>
    (key.startsWith('p:') || key.startsWith('g:')) ? key.substring(2) : key;

class _ActiveChatEntry {
  _ActiveChatEntry(this.token, this.key, {this.legacy = false});

  final Object token;

  /// 带前缀的会话 key;legacy 条目为旧代码写入的裸 id(无从区分群/设备)。
  final String key;

  final bool legacy;
}

final _activeChats = <_ActiveChatEntry>[];

/// 注册一个打开中的聊天页,返回注销用的 token。
/// [key] 须为 peerChatKey/groupChatKey 生成的带前缀 key。
Object registerActiveChat(String key) {
  final token = Object();
  _activeChats.add(_ActiveChatEntry(token, key));
  return token;
}

/// 注销 [registerActiveChat] 返回的 token 对应的那一条;重复注销无副作用。
void unregisterActiveChat(Object token) {
  _activeChats.removeWhere((e) => identical(e.token, token));
}

/// 该会话当前是否有打开中的聊天页(嵌入面板或整页均算)。
bool isChatActive(String key) => _activeChats.any(
  (e) => e.key == key || (e.legacy && e.key == _rawChatKey(key)),
);

/// 栈顶聊天页的会话裸 id(1:1 为对方 deviceId,群聊为 groupId)。
///
/// 兼容 getter:message_notifications 等旧调用点仍按裸 id 比较。
/// 新代码请用 isChatActive(peerChatKey(...)/groupChatKey(...))。
String? get activeChatKey =>
    _activeChats.isEmpty ? null : _rawChatKey(_activeChats.last.key);

/// 兼容 setter:仅供存量测试重置/模拟打开状态,生产代码请用
/// registerActiveChat/unregisterActiveChat。写入非空以 legacy 条目
/// 入栈;写入 null 只摘栈顶 legacy 条目,不清除 register 条目。
set activeChatKey(String? value) {
  if (value != null) {
    _activeChats.add(_ActiveChatEntry(Object(), value, legacy: true));
    return;
  }
  if (_activeChats.isNotEmpty && _activeChats.last.legacy) {
    _activeChats.removeLast();
  }
}

/// 群聊 ChatPage 的 peer 参数:群模式下 peer 仅作占位(标题/头像/发送
/// 都走 group),但签名要求非空。统一口径,四处入口共用:
/// 优先群内已配对成员,其次任意已配对设备;peers 为空(成员全解绑但
/// 群还在)时构造占位 Peer,群聊仍可打开看历史,而不是崩溃/无反应。
/// 占位 Peer 的 token/指纹为空,绝不能用于 1:1 发送——仅限 group 非空时传。
Peer peerForGroupChat(LittleLawEngine engine, Group group) {
  for (final id in group.memberIds) {
    if (id == engine.identity.deviceId) continue;
    final peer = engine.peerById(id);
    if (peer != null) return peer;
  }
  if (engine.peers.isNotEmpty) return engine.peers.first;
  final memberId = group.memberIds.firstWhere(
    (id) => id != engine.identity.deviceId,
    orElse: () => group.id,
  );
  return Peer(
    deviceId: memberId,
    deviceName: group.name,
    platform: '',
    certFingerprint: '',
    token: '',
    pairedAtMs: group.createdAtMs,
  );
}

// ---------------------------------------------------------------------------
// 桌面三栏外壳"打开某会话"请求(转发等场景用)
//
// forward_picker 等无外壳 State 引用的代码经此通知 AdaptiveHomeShell
// 切换 _activeKey,而不是 push 全屏聊天页盖住三栏。seq 保证连续转发到
// 同一会话也能再次触发监听。
// ---------------------------------------------------------------------------

class DesktopChatRequest {
  const DesktopChatRequest(
    this.key, {
    required this.isGroup,
    required this.seq,
    this.highlightMsgId,
  });

  /// 会话裸 id:群为 groupId,1:1 为对方 deviceId(与外壳 _activeKey 同口径)。
  final String key;
  final bool isGroup;
  final int seq;

  /// 搜索定位:打开会话后滚动到该消息并短暂高亮(见 ChatPage.highlightMsgId)。
  final String? highlightMsgId;
}

final desktopChatRequest = ValueNotifier<DesktopChatRequest?>(null);

int _desktopChatSeq = 0;

void requestDesktopChat(
  String key, {
  required bool isGroup,
  String? highlightMsgId,
}) {
  desktopChatRequest.value = DesktopChatRequest(
    key,
    isGroup: isGroup,
    seq: ++_desktopChatSeq,
    highlightMsgId: highlightMsgId,
  );
}

/// 全部会话的未读消息总数，供外层导航红色角标使用。
final unreadCount = ValueNotifier<int>(0);
