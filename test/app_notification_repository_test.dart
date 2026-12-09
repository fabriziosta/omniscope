import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/notifications/app_notification.dart';
import 'package:omniscope/data/notifications/app_notification_repository.dart';
import 'package:omniscope/data/notifications/notification_preferences.dart';
import 'package:omniscope/data/notifications/os_notification_bridge.dart';
import 'package:omniscope/data/settings/user_config_keys.dart';

import 'support/memory_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NotificationPreferences', () {
    test('defaults allow every kind including sticky', () {
      const prefs = NotificationPreferences.defaults;
      for (final kind in AppNotificationKind.values) {
        expect(prefs.allows(kind), isTrue, reason: kind.name);
      }
    });

    test('category toggles map to kinds; sticky always allowed', () {
      const muted = NotificationPreferences(
        agentRepliesEnabled: false,
        scheduledRunsEnabled: false,
        confirmAutopilotEnabled: false,
        autopilotHaltEnabled: false,
      );
      expect(muted.allows(AppNotificationKind.agentChatReply), isFalse);
      expect(muted.allows(AppNotificationKind.scheduledRunCompleted), isFalse);
      expect(muted.allows(AppNotificationKind.scheduledRunFailed), isFalse);
      expect(
        muted.allows(AppNotificationKind.scheduledProposalPending),
        isFalse,
      );
      expect(
        muted.allows(AppNotificationKind.scheduledAutopilotDone),
        isFalse,
      );
      expect(muted.allows(AppNotificationKind.autopilotRiskHalt), isFalse);
      expect(muted.allows(AppNotificationKind.configureAgents), isTrue);

      final onlyReplies = muted.copyWith(agentRepliesEnabled: true);
      expect(onlyReplies.allows(AppNotificationKind.agentChatReply), isTrue);
    });

    test('JSON round-trip and partial merge', () {
      const prefs = NotificationPreferences(
        androidSystemEnabled: false,
        scheduledRunsEnabled: false,
      );
      final roundTrip = NotificationPreferences.fromJson(prefs.toJson());
      expect(roundTrip, prefs);
      expect(
        NotificationPreferences.fromJson({'agentRepliesEnabled': false}),
        const NotificationPreferences(agentRepliesEnabled: false),
      );
      expect(
        NotificationPreferences.fromJson(null),
        NotificationPreferences.defaults,
      );
    });
  });

  group('AppNotificationRepository', () {
    test('enqueue, unread, markRead, dismiss, dedup', () async {
      final store = await memoryConfig();
      final repo = AppNotificationRepository(store: store);
      await repo.load();

      final first = await repo.enqueue(
        AppNotification(
          id: 'n1',
          kind: AppNotificationKind.scheduledRunCompleted,
          roleId: 'marketResearch',
          createdAt: DateTime.utc(2026, 7, 1, 10),
          title: 'Scheduled run finished',
          body: 'Market Research · AAPL',
          symbol: 'AAPL',
        ),
      );
      expect(first, isNotNull);
      expect(first!.read, isFalse);
      expect(repo.unreadCount, 1);
      expect(repo.active, hasLength(1));

      // Same role+symbol+kind replaces rather than stacking.
      await repo.enqueue(
        AppNotification(
          id: 'n2',
          kind: AppNotificationKind.scheduledRunCompleted,
          roleId: 'marketResearch',
          createdAt: DateTime.utc(2026, 7, 1, 11),
          title: 'Scheduled run finished',
          body: 'Market Research · AAPL (again)',
          symbol: 'AAPL',
        ),
      );
      expect(repo.active, hasLength(1));
      expect(repo.active.first.id, 'n2');
      expect(repo.unreadCount, 1);

      await repo.markRead('n2');
      expect(repo.unreadCount, 0);
      expect(repo.active.first.read, isTrue);

      await repo.dismiss('n2');
      expect(repo.active, isEmpty);

      // Different kind stacks.
      await repo.enqueue(
        AppNotification(
          id: 'n3',
          kind: AppNotificationKind.scheduledProposalPending,
          roleId: 'intradayTrading',
          createdAt: DateTime.utc(2026, 7, 1, 12),
          title: 'Confirm',
          body: 'Buy 1 AAPL',
          symbol: 'AAPL',
          proposalId: 'tp1',
        ),
      );
      await repo.enqueue(
        AppNotification(
          id: 'n4',
          kind: AppNotificationKind.scheduledAutopilotDone,
          roleId: 'intradayTrading',
          createdAt: DateTime.utc(2026, 7, 1, 13),
          title: 'Autopilot',
          body: 'Buy 1 AAPL',
          symbol: 'AAPL',
          proposalId: 'tp2',
        ),
      );
      expect(repo.active, hasLength(2));
      expect(repo.unreadCount, 2);

      await repo.dismissAll();
      expect(repo.active, isEmpty);
      // Earlier dismissed n2 remains in the retained list with n3/n4.
      expect(repo.items.length, greaterThanOrEqualTo(2));

      await repo.clearAll();
      expect(repo.items, isEmpty);
    });

    test('agentChatReply coalesces per chatId', () async {
      final store = await memoryConfig();
      final repo = AppNotificationRepository(store: store);
      await repo.load();

      await repo.enqueue(
        AppNotification(
          id: 'r1',
          kind: AppNotificationKind.agentChatReply,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 7, 1, 10),
          title: 'New reply · Alpha',
          body: 'First',
          chatId: 'c_a',
        ),
      );
      await repo.enqueue(
        AppNotification(
          id: 'r2',
          kind: AppNotificationKind.agentChatReply,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 7, 1, 11),
          title: 'New reply · Alpha',
          body: 'Second',
          chatId: 'c_a',
        ),
      );
      await repo.enqueue(
        AppNotification(
          id: 'r3',
          kind: AppNotificationKind.agentChatReply,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 7, 1, 12),
          title: 'New reply · Beta',
          body: 'Other chat',
          chatId: 'c_b',
        ),
      );

      expect(repo.active, hasLength(2));
      expect(
        repo.active.map((n) => n.chatId).toSet(),
        {'c_a', 'c_b'},
      );
      expect(
        repo.active.firstWhere((n) => n.chatId == 'c_a').body,
        'Second',
      );
      expect(repo.unreadAgentChatReplyCount, 2);
      expect(repo.unreadAgentChatReplyCountForChat('c_a'), 1);
      expect(repo.unreadAgentChatReplyCountForChat('c_b'), 1);

      await repo.markAgentChatRepliesRead('c_a');
      expect(repo.unreadAgentChatReplyCountForChat('c_a'), 0);
      expect(repo.unreadAgentChatReplyCount, 1);
      expect(repo.active.firstWhere((n) => n.chatId == 'c_a').read, isTrue);
    });

    test('sticky configure-Agents reminder stays unread and undismissable',
        () async {
      final store = await memoryConfig();
      final repo = AppNotificationRepository(store: store);
      await repo.load();

      expect(repo.active, isEmpty);
      expect(repo.unreadCount, 0);

      repo.setConfigureAgentsNeeded(true);
      expect(repo.active, hasLength(1));
      expect(repo.active.first.kind, AppNotificationKind.configureAgents);
      expect(repo.active.first.read, isFalse);
      expect(repo.unreadCount, 1);
      expect(repo.dismissibleActive, isEmpty);

      await repo.markRead(AppNotification.configureAgentsId);
      expect(repo.active.first.read, isFalse);
      expect(repo.unreadCount, 1);

      await repo.dismiss(AppNotification.configureAgentsId);
      expect(repo.active, hasLength(1));
      expect(repo.unreadCount, 1);

      await repo.enqueue(
        AppNotification(
          id: 'n_other',
          kind: AppNotificationKind.scheduledRunCompleted,
          roleId: 'marketResearch',
          createdAt: DateTime.utc(2026, 7, 2),
          title: 'Done',
          body: 'AAPL',
          symbol: 'AAPL',
        ),
      );
      expect(repo.active, hasLength(2));
      expect(repo.active.first.kind, AppNotificationKind.configureAgents);
      expect(repo.unreadCount, 2);
      expect(repo.dismissibleActive, hasLength(1));

      await repo.dismissAll();
      expect(repo.active, hasLength(1));
      expect(repo.active.first.kind, AppNotificationKind.configureAgents);
      expect(repo.unreadCount, 1);

      await repo.clearAll();
      expect(repo.items, isEmpty);
      expect(repo.active, hasLength(1));
      expect(repo.unreadCount, 1);

      repo.setConfigureAgentsNeeded(false);
      expect(repo.active, isEmpty);
      expect(repo.unreadCount, 0);
    });

    test('JSON round-trip via store', () async {
      final store = await memoryConfig();
      final repo = AppNotificationRepository(store: store);
      await repo.load();
      await repo.enqueue(
        AppNotification(
          id: 'persist1',
          kind: AppNotificationKind.scheduledRunFailed,
          roleId: 'marketResearch',
          createdAt: DateTime.utc(2026, 8, 1),
          title: 'Failed',
          body: 'oops',
          symbol: 'MSFT',
          chatId: 'c_sched_1',
          proposalId: 'tp_9',
        ),
      );

      final reloaded = AppNotificationRepository(store: store);
      await reloaded.load();
      expect(reloaded.active, hasLength(1));
      expect(reloaded.active.first.id, 'persist1');
      expect(
        reloaded.active.first.kind,
        AppNotificationKind.scheduledRunFailed,
      );
      expect(reloaded.active.first.chatId, 'c_sched_1');
      expect(reloaded.active.first.proposalId, 'tp_9');
    });

    test('prefs disable enqueue for that category', () async {
      final store = await memoryConfig();
      final repo = AppNotificationRepository(store: store);
      await repo.load();

      await repo.updatePrefs(
        const NotificationPreferences(scheduledRunsEnabled: false),
      );
      final skipped = await repo.enqueue(
        AppNotification(
          id: 'skip_sched',
          kind: AppNotificationKind.scheduledRunCompleted,
          roleId: 'marketResearch',
          createdAt: DateTime.utc(2026, 9, 1),
          title: 'Done',
          body: 'AAPL',
          symbol: 'AAPL',
        ),
      );
      expect(skipped, isNull);
      expect(repo.items, isEmpty);

      final accepted = await repo.enqueue(
        AppNotification(
          id: 'keep_reply',
          kind: AppNotificationKind.agentChatReply,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 9, 1, 1),
          title: 'Reply',
          body: 'hi',
          chatId: 'c1',
        ),
      );
      expect(accepted, isNotNull);
      expect(repo.active, hasLength(1));

      final batch = await repo.enqueueAll([
        AppNotification(
          id: 'batch_fail',
          kind: AppNotificationKind.scheduledRunFailed,
          roleId: 'marketResearch',
          createdAt: DateTime.utc(2026, 9, 1, 2),
          title: 'Failed',
          body: 'MSFT',
          symbol: 'MSFT',
        ),
        AppNotification(
          id: 'batch_halt',
          kind: AppNotificationKind.autopilotRiskHalt,
          roleId: 'intradayTrading',
          createdAt: DateTime.utc(2026, 9, 1, 3),
          title: 'Halt',
          body: 'loss',
          chatId: 'c1',
        ),
      ]);
      expect(batch.map((n) => n.id), ['batch_halt']);
      expect(repo.active.map((n) => n.id), ['batch_halt', 'keep_reply']);
    });

    test('prefs persist with items and survive reload', () async {
      final store = await memoryConfig();
      final repo = AppNotificationRepository(store: store);
      await repo.load();
      await repo.updatePrefs(
        const NotificationPreferences(
          androidSystemEnabled: false,
          agentRepliesEnabled: false,
        ),
      );
      await repo.enqueue(
        AppNotification(
          id: 'keep_sched',
          kind: AppNotificationKind.scheduledRunCompleted,
          roleId: 'marketResearch',
          createdAt: DateTime.utc(2026, 9, 2),
          title: 'Done',
          body: 'ok',
          symbol: 'SPY',
        ),
      );

      final slice = store.getSlice(UserConfigKeys.notifications);
      expect(slice, isA<Map>());
      final map = Map<String, dynamic>.from(slice as Map);
      expect(map.containsKey('prefs'), isTrue);
      expect(map.containsKey('items'), isTrue);

      final reloaded = AppNotificationRepository(store: store);
      await reloaded.load();
      expect(reloaded.prefs.androidSystemEnabled, isFalse);
      expect(reloaded.prefs.agentRepliesEnabled, isFalse);
      expect(reloaded.prefs.scheduledRunsEnabled, isTrue);
      expect(reloaded.active, hasLength(1));
      expect(
        await reloaded.enqueue(
          AppNotification(
            id: 'blocked_reply',
            kind: AppNotificationKind.agentChatReply,
            roleId: 'orchestrator',
            createdAt: DateTime.utc(2026, 9, 2, 1),
            title: 'Reply',
            body: 'nope',
            chatId: 'c2',
          ),
        ),
        isNull,
      );
    });

    test('androidSystemEnabled false skips OS mirror but still stores',
        () async {
      final store = await memoryConfig();
      final bridge = _RecordingOsBridge();
      final repo = AppNotificationRepository(store: store, osBridge: bridge);
      await repo.load();
      await repo.updatePrefs(
        const NotificationPreferences(androidSystemEnabled: false),
      );
      await repo.enqueue(
        AppNotification(
          id: 'n_os',
          kind: AppNotificationKind.agentChatReply,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 9, 3),
          title: 'Reply',
          body: 'hi',
          chatId: 'c_os',
        ),
      );
      expect(repo.active, hasLength(1));
      expect(bridge.mirroredIds, isEmpty);

      await repo.updatePrefs(
        const NotificationPreferences(androidSystemEnabled: true),
      );
      await repo.enqueue(
        AppNotification(
          id: 'n_os2',
          kind: AppNotificationKind.agentChatReply,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 9, 3, 1),
          title: 'Reply 2',
          body: 'hi again',
          chatId: 'c_os2',
        ),
      );
      // Bridge.mirror is a no-op on non-Android hosts, but we still call it.
      expect(bridge.mirroredIds, ['n_os2']);

      await repo.dismiss('n_os2');
      expect(bridge.cancelledIds, ['n_os2']);
    });
  });
}

/// Test double that records mirror/cancel without touching the platform plugin.
class _RecordingOsBridge extends OsNotificationBridge {
  _RecordingOsBridge() : super.forTests();

  final mirroredIds = <String>[];
  final cancelledIds = <String>[];

  @override
  bool get isAndroid => true;

  @override
  Future<void> mirror(AppNotification notification) async {
    mirroredIds.add(notification.id);
  }

  @override
  Future<void> mirrorAll(Iterable<AppNotification> notifications) async {
    for (final n in notifications) {
      await mirror(n);
    }
  }

  @override
  Future<void> cancelForNotificationId(String notificationId) async {
    cancelledIds.add(notificationId);
  }
}
