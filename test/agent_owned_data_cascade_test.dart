import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/agents/agent_activity.dart';
import 'package:omniscope/data/agents/agent_activity_repository.dart';
import 'package:omniscope/data/agents/agent_chat_repository.dart';
import 'package:omniscope/data/agents/agent_owned_data_cascade.dart';
import 'package:omniscope/data/agents/invest_interest_proposal.dart';
import 'package:omniscope/data/agents/invest_interest_proposal_repository.dart';
import 'package:omniscope/data/agents/trade_proposal.dart';
import 'package:omniscope/data/agents/trade_proposal_repository.dart';
import 'package:omniscope/data/notifications/app_notification.dart';
import 'package:omniscope/data/notifications/app_notification_repository.dart';

import 'support/memory_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<
      ({
        AgentOwnedDataCascade cascade,
        AgentChatRepository chats,
        TradeProposalRepository trades,
        InvestInterestProposalRepository invest,
        AgentActivityRepository activity,
        AppNotificationRepository notifications,
      })> setup() async {
    final store = await memoryConfig();
    final chats = AgentChatRepository(store: store);
    final trades = TradeProposalRepository(store: store);
    final invest = InvestInterestProposalRepository(store: store);
    final activity = AgentActivityRepository(store: store);
    final notifications = AppNotificationRepository(store: store);
    await chats.load();
    await trades.load();
    await invest.load();
    await activity.load();
    await notifications.load();
    return (
      cascade: AgentOwnedDataCascade(
        notifications: notifications,
        activity: activity,
        trades: trades,
        investInterest: invest,
      ),
      chats: chats,
      trades: trades,
      invest: invest,
      activity: activity,
      notifications: notifications,
    );
  }

  group('AgentOwnedDataCascade', () {
    test('deleteForActivityEvent removes the event and linked alert', () async {
      final s = await setup();
      await s.activity.add(
        AgentActivityEvent(
          id: 'ae_1',
          kind: AgentActivityKind.scheduledRun,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 1, 1),
          chatId: 'chat_a',
          summary: 'run',
        ),
      );
      await s.notifications.enqueue(
        AppNotification(
          id: 'an_1',
          kind: AppNotificationKind.scheduledRunCompleted,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 1, 1),
          title: 'Scheduled',
          body: 'done',
          chatId: 'chat_a',
          activityEventId: 'ae_1',
        ),
      );
      await s.notifications.enqueue(
        AppNotification(
          id: 'an_keep',
          kind: AppNotificationKind.agentChatReply,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 1, 2),
          title: 'Reply',
          body: 'other',
          chatId: 'chat_b',
        ),
      );

      await s.cascade.deleteForActivityEvent('ae_1');
      expect(s.activity.events, isEmpty);
      expect(s.notifications.items.map((n) => n.id), ['an_keep']);
    });

    test('deleteForProposal removes events and proposal-linked alerts',
        () async {
      final s = await setup();
      const proposalId = 'tp_1';
      await s.trades.upsert(
        TradeProposal(
          id: proposalId,
          roleId: 'intradayTrading',
          exchangeId: 'practice',
          symbol: 'AAPL',
          side: TradeProposalSide.buy,
          quantity: 1,
          rationale: 'test',
          riskApproved: true,
          status: TradeProposalStatus.pending,
          createdAt: DateTime.utc(2026, 1, 1),
          chatId: 'chat_a',
        ),
      );
      await s.activity.add(
        AgentActivityEvent(
          id: 'ae_prop',
          kind: AgentActivityKind.proposalParsed,
          roleId: 'intradayTrading',
          createdAt: DateTime.utc(2026, 1, 1),
          proposalId: proposalId,
          chatId: 'chat_a',
          summary: 'parsed',
        ),
      );
      await s.notifications.enqueue(
        AppNotification(
          id: 'an_prop',
          kind: AppNotificationKind.scheduledProposalPending,
          roleId: 'intradayTrading',
          createdAt: DateTime.utc(2026, 1, 1),
          title: 'Confirm',
          body: 'Buy AAPL',
          proposalId: proposalId,
          activityEventId: 'ae_prop',
        ),
      );

      expect(await s.trades.delete(proposalId), isTrue);
      await s.cascade.deleteForProposal(proposalId);
      expect(s.activity.forProposal(proposalId), isEmpty);
      expect(s.notifications.items, isEmpty);
    });

    test('deleteForChat removes proposals, events, and alerts for that chat',
        () async {
      final s = await setup();
      const chatId = 'chat_owned';
      await s.trades.upsert(
        TradeProposal(
          id: 'tp_owned',
          roleId: 'intradayTrading',
          exchangeId: 'practice',
          symbol: 'MSFT',
          side: TradeProposalSide.buy,
          quantity: 2,
          rationale: 'test',
          riskApproved: true,
          status: TradeProposalStatus.pending,
          createdAt: DateTime.utc(2026, 1, 1),
          chatId: chatId,
        ),
      );
      await s.invest.upsert(
        InvestInterestProposal(
          id: 'ii_owned',
          roleId: 'marketResearch',
          add: const ['GOOG'],
          remove: const [],
          rationale: 'watch',
          status: InvestInterestProposalStatus.pending,
          createdAt: DateTime.utc(2026, 1, 1),
          chatId: chatId,
        ),
      );
      await s.activity.add(
        AgentActivityEvent(
          id: 'ae_sched',
          kind: AgentActivityKind.scheduledRun,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 1, 1),
          chatId: chatId,
          summary: 'scheduled',
        ),
      );
      await s.activity.add(
        AgentActivityEvent(
          id: 'ae_other',
          kind: AgentActivityKind.scheduledRun,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 1, 2),
          chatId: 'chat_other',
          summary: 'keep',
        ),
      );
      await s.notifications.enqueue(
        AppNotification(
          id: 'an_reply',
          kind: AppNotificationKind.agentChatReply,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 1, 1),
          title: 'Reply',
          body: 'hi',
          chatId: chatId,
        ),
      );
      await s.notifications.enqueue(
        AppNotification(
          id: 'an_sched',
          kind: AppNotificationKind.scheduledRunCompleted,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 1, 1),
          title: 'Run',
          body: 'ok',
          chatId: chatId,
          activityEventId: 'ae_sched',
        ),
      );
      await s.notifications.enqueue(
        AppNotification(
          id: 'an_keep',
          kind: AppNotificationKind.agentChatReply,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 1, 2),
          title: 'Other',
          body: 'keep',
          chatId: 'chat_other',
        ),
      );

      await s.cascade.deleteForChat(chatId);

      expect(s.trades.proposals, isEmpty);
      expect(s.invest.proposals, isEmpty);
      expect(s.activity.events.map((e) => e.id), ['ae_other']);
      expect(s.notifications.items.map((n) => n.id), ['an_keep']);
    });

    test('portfolio chat delete cascades owned alerts', () async {
      final s = await setup();
      final keep = await s.chats.createChat(
        title: 'Keep',
        autopilotExchangeId: 'practice',
      );
      final gone = await s.chats.createChat(
        title: 'Gone',
        autopilotExchangeId: 'practice_alt',
      );
      await s.notifications.enqueue(
        AppNotification(
          id: 'an_gone',
          kind: AppNotificationKind.agentChatReply,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 1, 1),
          title: 'Gone reply',
          body: 'x',
          chatId: gone.chatId,
        ),
      );
      await s.notifications.enqueue(
        AppNotification(
          id: 'an_keep',
          kind: AppNotificationKind.agentChatReply,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 1, 2),
          title: 'Keep reply',
          body: 'y',
          chatId: keep.chatId,
        ),
      );
      await s.activity.add(
        AgentActivityEvent(
          id: 'ae_gone',
          kind: AgentActivityKind.scheduledRun,
          roleId: 'orchestrator',
          createdAt: DateTime.utc(2026, 1, 1),
          chatId: gone.chatId,
          summary: 'gone',
        ),
      );

      final removedIds =
          await s.chats.deleteChatsForPortfolio('practice_alt');
      expect(removedIds, [gone.chatId]);
      await s.cascade.deleteForChats(removedIds);

      expect(s.chats.state.byId(gone.chatId), isNull);
      expect(s.chats.state.byId(keep.chatId), isNotNull);
      expect(s.notifications.items.map((n) => n.id), ['an_keep']);
      expect(s.activity.events, isEmpty);
    });
  });
}
