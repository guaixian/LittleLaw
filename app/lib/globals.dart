import 'package:material_ui/material_ui.dart';
import 'package:littlelaw_core/littlelaw_core.dart';

import 'call.dart';
import 'webrtc_link.dart';

/// 全局导航键(弹页/事件直接跳转)。
final navigatorKey = GlobalKey<NavigatorState>();

/// 全局引擎引用(BootPage 初始化;气泡等无 context 组件用)。
LittleLawEngine? activeEngine;

/// 全局 WebRTC 链路管理器(BootPage 初始化)。
WebRtcLinkManager? rtcManager;

/// 全局通话管理器(BootPage 初始化)。
CallManager? callManager;

/// 当前栈顶聊天页的会话 key(1:1 为对方 deviceId,群聊为 groupId)。
/// 远程链路建立事件用它做导航去重,避免重复 push 聊天页。
String? activeChatKey;

/// 全部会话的未读消息总数，供外层导航红色角标使用。
final unreadCount = ValueNotifier<int>(0);
