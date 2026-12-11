import 'dart:io';

import 'package:littlelaw_core/littlelaw_core.dart';
import 'package:test/test.dart';

Message message(String id, String convId, int lamport, int createdAtMs) =>
    Message(
      msgId: id,
      convId: convId,
      senderId: id.startsWith('local') ? 'me' : 'peer',
      lamport: lamport,
      createdAtMs: createdAtMs,
      kind: Message.kindText,
      text: id,
    );

void main() {
  test('消息排序与完整游标分页在数据库重开后保持一致', () {
    final dir = Directory.systemTemp.createTempSync('ll_message_order_');
    final path = '${dir.path}/chat.db';
    const convId = 'device-a:device-b';
    var store = Store()..open(path);
    try {
      store.ensureConversation(convId, 'device-b');
      // 三条并发消息共享 Lamport，其中两条连毫秒时间戳也相同。
      // 必须由完整 (lamport, created_at_ms, msg_id) 游标稳定排序。
      for (final m in [
        message('remote-a', convId, 1, 100),
        message('local-a', convId, 1, 200),
        message('local-c', convId, 1, 200),
        message('remote-b', convId, 2, 150),
      ]) {
        expect(store.insertMessage(m), isTrue);
      }
      final latest = store.listMessages(convId, limit: 3);
      expect(latest.map((m) => m.msgId), ['local-a', 'local-c', 'remote-b']);
      final older = store.listMessages(
        convId,
        limit: 3,
        beforeMessage: latest.first,
      );
      expect(older.map((m) => m.msgId), ['remote-a']);
      final beforeRestart = store.listMessages(convId).map((m) => m.msgId);
      store.dispose();
      store = Store()..open(path);
      expect(store.listMessages(convId).map((m) => m.msgId), beforeRestart);
    } finally {
      store.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  test('接收高位 Lamport 后即使删除消息并重启也不会复用旧序号', () {
    final dir = Directory.systemTemp.createTempSync('ll_lamport_restart_');
    final path = '${dir.path}/chat.db';
    const convId = 'device-a:device-b';
    var store = Store()..open(path);
    try {
      store.ensureConversation(convId, 'device-b');
      store.observeLamport(convId, 100);
      expect(
        store.insertMessage(message('remote-high', convId, 100, 100)),
        isTrue,
      );
      store.deleteMessages(convId, ['remote-high']);
      expect(store.listMessages(convId), isEmpty);
      store.dispose();
      store = Store()..open(path);
      expect(store.nextLamport(convId), 101);
      expect(
        store.insertMessage(message('local-next', convId, 101, 200)),
        isTrue,
      );
      expect(store.listMessages(convId).single.msgId, 'local-next');
    } finally {
      store.dispose();
      dir.deleteSync(recursive: true);
    }
  });
}
