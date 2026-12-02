import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/app.dart';
import 'package:omniscope/core/shell_navigation.dart';
import 'package:omniscope/data/agents/chat_models.dart';
import 'package:omniscope/data/notifications/app_notification.dart';
import 'package:omniscope/data/notifications/app_notification_repository.dart';
import 'package:omniscope/features/agents/agent_schedule_coordinator.dart';
import 'package:provider/provider.dart';

import 'support/omniscope_test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'assistant reply while not viewing that chat enqueues alert',
    (tester) async {
      final ctx = await pumpOmniscope(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final element = tester.element(find.byType(OmniscopeApp));
      final schedule = element.read<AgentScheduleCoordinator>();
      schedule.pause();
      addTearDown(schedule.dispose);

      final notifications = element.read<AppNotificationRepository>();

      expect(
        ctx.shellNav.tabIndex,
        ShellNavigationController.homeTabIndex,
      );

      final before = notifications.unreadAgentChatReplyCount;
      final thread = await ctx.chats.createChat(title: 'Badge probe');
      await ctx.chats.append(
        chatId: thread.chatId,
        message: AgentChatMessage(
          id: AgentChatMessage.newId(),
          role: AgentChatRole.assistant,
          content: 'pong from agent',
          createdAt: DateTime.now().toUtc(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        notifications.active.any(
          (n) =>
              n.kind == AppNotificationKind.agentChatReply &&
              n.chatId == thread.chatId,
        ),
        isTrue,
      );
      expect(notifications.unreadAgentChatReplyCount, greaterThan(before));
    },
  );
}
