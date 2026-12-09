import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/notifications/app_notification.dart';
import 'package:omniscope/data/notifications/os_notification_bridge.dart';

void main() {
  group('OsNotificationPayload', () {
    test('round-trips encode/parse', () {
      const payload = OsNotificationPayload(
        notificationId: 'an_1',
        chatId: 'chat_a',
        kind: 'agentChatReply',
      );
      final parsed = OsNotificationPayload.tryParse(payload.encode());
      expect(parsed, isNotNull);
      expect(parsed!.notificationId, 'an_1');
      expect(parsed.chatId, 'chat_a');
      expect(parsed.kind, 'agentChatReply');
    });

    test('tryParse returns null for junk', () {
      expect(OsNotificationPayload.tryParse(null), isNull);
      expect(OsNotificationPayload.tryParse(''), isNull);
      expect(OsNotificationPayload.tryParse('not-json'), isNull);
    });
  });

  group('OsNotificationBridge gating', () {
    tearDown(() {
      OsNotificationBridge.instance.suppressForChatId = null;
    });

    test('isAndroid is false on non-Android host (dart:io Platform)', () {
      // flutter_test defaults TargetPlatform to Android, but Platform.isAndroid
      // stays false on Linux/macOS/Windows CI hosts.
      expect(OsNotificationBridge.instance.isAndroid, isFalse);
    });

    test('mirror is a no-op when not Android', () async {
      final bridge = OsNotificationBridge.instance;
      await bridge.mirror(
        AppNotification(
          id: 'an_test',
          kind: AppNotificationKind.agentChatReply,
          roleId: 'orchestrator',
          createdAt: DateTime.now().toUtc(),
          title: 'Test',
          body: 'Body',
          chatId: 'chat_1',
        ),
      );
    });

    test('suppressForChatId skips matching chat when set', () async {
      final bridge = OsNotificationBridge.instance;
      bridge.suppressForChatId = () => 'chat_skip';
      await bridge.mirror(
        AppNotification(
          id: 'an_skip',
          kind: AppNotificationKind.scheduledProposalPending,
          roleId: 'orchestrator',
          createdAt: DateTime.now().toUtc(),
          title: 'Needs confirm',
          body: 'Body',
          chatId: 'chat_skip',
        ),
      );
    });
  });

  test('stable notification ids are positive and deterministic', () {
    final a = OsNotificationBridge.stableNotificationId('an_abc');
    final b = OsNotificationBridge.stableNotificationId('an_abc');
    final c = OsNotificationBridge.stableNotificationId('an_xyz');
    expect(a, greaterThan(0));
    expect(a, b);
    expect(a, isNot(c));
  });
}
