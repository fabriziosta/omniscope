import '../notifications/app_notification_repository.dart';
import 'agent_activity_repository.dart';
import 'invest_interest_proposal_repository.dart';
import 'trade_proposal_repository.dart';

/// Cascades ownership cleanup across proposals, Activity events, and Alerts.
///
/// Portfolio → chats (via Autopilot portfolio) → owned proposals / events /
/// notifications. Alerts linked by [AppNotification.activityEventId] are
/// removed when their creator event is deleted.
class AgentOwnedDataCascade {
  const AgentOwnedDataCascade({
    required this.notifications,
    required this.activity,
    required this.trades,
    required this.investInterest,
  });

  final AppNotificationRepository notifications;
  final AgentActivityRepository activity;
  final TradeProposalRepository trades;
  final InvestInterestProposalRepository investInterest;

  /// Removes owned proposals, activity, and alerts for one chat.
  Future<void> deleteForChat(String chatId) async {
    final id = chatId.trim();
    if (id.isEmpty) return;
    await deleteForChats([id]);
  }

  /// Bulk chat-scoped cleanup (portfolio delete/reset, clear-all chats).
  Future<void> deleteForChats(Iterable<String> chatIds) async {
    final ids = {
      for (final raw in chatIds)
        if (raw.trim().isNotEmpty) raw.trim(),
    };
    if (ids.isEmpty) return;

    final tradeIds = await trades.deleteForChats(ids);
    final investIds = await investInterest.deleteForChats(ids);
    final proposalIds = {...tradeIds, ...investIds};

    final eventIds = <String>{
      for (final proposalId in proposalIds)
        for (final e in activity.forProposal(proposalId)) e.id,
      for (final e in activity.events)
        if (ids.contains(e.chatId?.trim() ?? '')) e.id,
    };

    await activity.deleteForChats(ids, proposalIds: proposalIds);
    await notifications.removeWhere((n) {
      final chat = n.chatId?.trim() ?? '';
      if (chat.isNotEmpty && ids.contains(chat)) return true;
      final proposal = n.proposalId?.trim() ?? '';
      if (proposal.isNotEmpty && proposalIds.contains(proposal)) return true;
      final eventId = n.activityEventId?.trim() ?? '';
      return eventId.isNotEmpty && eventIds.contains(eventId);
    });
  }

  /// After a proposal/operation is deleted: drop its events and linked alerts.
  Future<void> deleteForProposal(String proposalId) async {
    final id = proposalId.trim();
    if (id.isEmpty) return;
    final eventIds = [for (final e in activity.forProposal(id)) e.id];
    await activity.deleteForProposal(id);
    await notifications.deleteForProposal(
      id,
      activityEventIds: eventIds,
    );
  }

  /// When an activity event is removed, drop alerts that named it as creator.
  Future<void> deleteForActivityEvent(String activityEventId) async {
    final id = activityEventId.trim();
    if (id.isEmpty) return;
    await activity.delete(id);
    await notifications.deleteForActivityEvent(id);
  }
}
