import '../../data/agents/agent_activity.dart';
import '../../data/agents/agent_chat_repository.dart';
import '../../data/agents/agent_role_prompts.dart';
import '../../data/agents/chat_models.dart';
import '../../data/agents/chat_operation.dart';
import '../../data/agents/invest_interest_proposal.dart';
import '../../data/agents/trade_proposal.dart';
import '../../data/agents/trade_proposal_repository.dart';
import '../../data/market/fresh_market_data_client.dart';
import '../../data/market/market_data_client.dart';
import '../../data/notifications/app_notification.dart';
import 'agent_chat_controller.dart';

/// Scheduled per-chat LLM batch runs (investing, opportunity, tutoring).
class AgentScheduleBatches {
  AgentScheduleBatches({
    required this._chats,
    required this._proposals,
    required this._marketData,
    this._scheduleConcurrency = 2,
  });

  final AgentChatRepository _chats;
  final TradeProposalRepository _proposals;
  final MarketDataClient _marketData;
  final int _scheduleConcurrency;

  Future<void> runInvestingBatch({
    required bool Function() shouldContinue,
    required AgentChatController controller,
    required AgentChatThread thread,
    required List<String> symbols,
    required String intervalLabel,
    required String mandateSummary,
    required List<AgentActivityEvent> activityEvents,
    required List<AppNotification> notifications,
  }) async {
    final total = symbols.length;
    await prewarmScheduleQuotes(symbols);

    for (var i = 0; i < symbols.length; i++) {
      if (!shouldContinue()) break;
      if (!_chats.threadFor(thread.chatId).scheduleEnabled) break;

      final symbol = symbols[i];
      final runEvent = scheduledEvent(
        chatId: thread.chatId,
        summary: 'Scheduled investing · $symbol',
        symbol: symbol,
      );
      activityEvents.add(runEvent);

      var outcome = ScheduleOutcome();
      var failMessage = '';

      void absorb(AgentChatSendResult result, {required String label}) {
        absorbScheduleResult(
          result,
          label: label,
          symbol: symbol,
          chatId: thread.chatId,
          activityEvents: activityEvents,
          onOk: (ok) {
            outcome = outcome.merge(ScheduleOutcome.fromSendOk(ok));
          },
          onFailMessage: (msg) => failMessage = msg,
        );
      }

      // Phase A: re-validate deferred buy/sell for this chat+symbol.
      final deferred = _proposals.deferredPendingForChatSymbol(
        thread.chatId,
        symbol,
      );
      if (deferred != null) {
        if (!shouldContinue()) break;
        if (!_chats.threadFor(thread.chatId).scheduleEnabled) break;

        final revalidateWake =
            AgentRolePrompts.scheduledTradeRevalidationUserPrompt(
          symbol: symbol,
          intervalLabel: intervalLabel,
          sideLabel: deferred.side.label,
          quantity: deferred.quantity,
          rationale: deferred.rationale,
          proposalId: deferred.id,
          mandateSummary: mandateSummary,
          index: i + 1,
          total: total,
        );
        final revalidateResult = await controller.sendRun(
          symbol: symbol,
          roleId: 'intradayTrading',
          content: revalidateWake,
          freezeOperation: ChatOperation.investing,
        );
        absorb(revalidateResult, label: 'revalidation');
        await applyDeferredRevalidationOutcome(
          chatId: thread.chatId,
          deferred: deferred,
          result: revalidateResult,
          activityEvents: activityEvents,
        );
      }

      if (!shouldContinue()) break;
      if (!_chats.threadFor(thread.chatId).scheduleEnabled) break;

      final wake = AgentRolePrompts.scheduledRunUserPrompt(
        symbol: symbol,
        intervalLabel: intervalLabel,
        mandateSummary: mandateSummary,
        index: i + 1,
        total: total,
      );
      final researchResult = await controller.sendRun(
        symbol: symbol,
        roleId: 'marketResearch',
        content: wake,
        freezeOperation: ChatOperation.investing,
      );

      absorb(researchResult, label: 'research');

      if (!shouldContinue()) break;
      if (!_chats.threadFor(thread.chatId).scheduleEnabled) break;

      final stillDeferred = _proposals.deferredPendingForChatSymbol(
        thread.chatId,
        symbol,
      );
      final deferredSummary = stillDeferred == null
          ? null
          : '${stillDeferred.side.label} ${stillDeferred.quantity} '
              '${stillDeferred.symbol} (${stillDeferred.id})';

      final tradeWake = AgentRolePrompts.scheduledTradeRunUserPrompt(
        symbol: symbol,
        intervalLabel: intervalLabel,
        mandateSummary: mandateSummary,
        index: i + 1,
        total: total,
        deferredIntentSummary: deferredSummary,
      );
      final tradeResult = await controller.sendRun(
        symbol: symbol,
        roleId: 'intradayTrading',
        content: tradeWake,
        freezeOperation: ChatOperation.investing,
      );
      absorb(tradeResult, label: 'trade check');
      if (stillDeferred != null) {
        await applyDeferredRevalidationOutcome(
          chatId: thread.chatId,
          deferred: stillDeferred,
          result: tradeResult,
          activityEvents: activityEvents,
        );
      }

      notifications.add(
        scheduleOutcomeNotification(
          chatId: thread.chatId,
          activityEventId: runEvent.id,
          symbol: symbol,
          outcome: outcome,
          failMessage: failMessage,
          completedBody: 'Finished $symbol (research + trade check) — '
              'open the chat to review.',
          pendingBody: 'Needs Confirm for $symbol — open Agents to review.',
          autopilotBody: 'Autopilot finished $symbol — open the chat to review.',
        ),
      );
    }
  }

  /// After a revalidation / trade-check turn: dismiss deferred on hold/withdraw,
  /// or when a same-side immediate (non-deferred) reaffirm was created.
  Future<void> applyDeferredRevalidationOutcome({
    required String chatId,
    required TradeProposal deferred,
    required AgentChatSendResult result,
    required List<AgentActivityEvent> activityEvents,
  }) async {
    final live = _proposals.byId(deferred.id);
    if (live == null || !live.isDeferredPending) return;

    if (result is! AgentChatSendOk) return;

    final proposals = result.proposals.isNotEmpty
        ? result.proposals
        : (result.proposal != null ? [result.proposal!] : const <TradeProposal>[]);

    var reaffirmed = false;
    var withdrew = false;
    for (final p in proposals) {
      if (p.id == deferred.id) continue;
      if (p.symbol != deferred.symbol) continue;
      if (p.side == TradeProposalSide.hold ||
          (p.side != TradeProposalSide.hold && !p.riskApproved && p.quantity <= 0)) {
        withdrew = true;
      }
      if (p.side == deferred.side &&
          p.isActionable &&
          !p.needsScheduleRevalidation) {
        reaffirmed = true;
      }
      if (p.side == TradeProposalSide.hold) {
        withdrew = true;
      }
    }

    if (!reaffirmed && !withdrew) {
      // No clear signal — leave deferred pending for a later tick.
      return;
    }

    final dismissed = live.copyWith(status: TradeProposalStatus.dismissed);
    await _proposals.upsert(dismissed);
    activityEvents.add(
      AgentActivityEvent(
        id: AgentActivityEvent.newId(),
        kind: AgentActivityKind.proposalDismissed,
        roleId: live.roleId,
        createdAt: DateTime.now().toUtc(),
        exchangeId: live.exchangeId,
        proposalId: live.id,
        symbol: live.symbol,
        summary: reaffirmed
            ? 'Deferred ${live.operationSummaryLabel} superseded after revalidation'
            : 'Deferred ${live.operationSummaryLabel} withdrawn after revalidation',
      ),
    );
    await _chats.appendOperation(
      chatId: chatId,
      content: reaffirmed
          ? 'Schedule recheck affirmed ${live.operationSummaryLabel} '
              '· prior deferred intent closed'
          : 'Schedule recheck withdrew ${live.operationSummaryLabel}',
      proposalIds: [live.id],
    );
  }

  Future<void> runOpportunityBatch({
    required bool Function() shouldContinue,
    required AgentChatController controller,
    required AgentChatThread thread,
    required List<String> symbols,
    required String intervalLabel,
    required String mandateSummary,
    required List<AgentActivityEvent> activityEvents,
    required List<AppNotification> notifications,
  }) async {
    final total = symbols.length;
    await prewarmScheduleQuotes(symbols);

    for (var i = 0; i < symbols.length; i++) {
      if (!shouldContinue()) break;
      if (!_chats.threadFor(thread.chatId).scheduleEnabled) break;

      final symbol = symbols[i];
      final runEvent = scheduledEvent(
        chatId: thread.chatId,
        summary: 'Scheduled opportunity search · $symbol',
        symbol: symbol,
      );
      activityEvents.add(runEvent);

      final wake = AgentRolePrompts.scheduledOpportunityRunUserPrompt(
        symbol: symbol,
        intervalLabel: intervalLabel,
        mandateSummary: mandateSummary,
        index: i + 1,
        total: total,
      );
      final result = await controller.sendRun(
        symbol: symbol,
        roleId: 'marketResearch',
        content: wake,
        freezeOperation: ChatOperation.opportunitySearch,
      );

      var outcome = ScheduleOutcome();
      var failMessage = '';
      absorbScheduleResult(
        result,
        label: 'opportunity search',
        symbol: symbol,
        chatId: thread.chatId,
        activityEvents: activityEvents,
        onOk: (ok) {
          outcome = outcome.merge(ScheduleOutcome.fromSendOk(ok));
        },
        onFailMessage: (msg) => failMessage = msg,
      );

      notifications.add(
        scheduleOutcomeNotification(
          chatId: thread.chatId,
          activityEventId: runEvent.id,
          symbol: symbol,
          outcome: outcome,
          failMessage: failMessage,
          completedBody: 'Finished $symbol (opportunity search) — '
              'open the chat to review.',
          pendingBody: 'Needs Confirm for $symbol — open Agents to review.',
          autopilotBody: 'Autopilot finished $symbol — open the chat to review.',
        ),
      );
    }
  }

  Future<void> runTutoringBatch({
    required bool Function() shouldContinue,
    required AgentChatController controller,
    required AgentChatThread thread,
    required List<String> symbols,
    required String intervalLabel,
    required String mandateSummary,
    required List<AgentActivityEvent> activityEvents,
    required List<AppNotification> notifications,
  }) async {
    final tutorRole = thread.operationRoleId == 'cryptoSpotGuide'
        ? 'cryptoSpotGuide'
        : 'marketsLiteracy';

    if (symbols.isEmpty) {
      final runEvent = scheduledEvent(
        chatId: thread.chatId,
        summary: 'Scheduled tutoring · Markets refresher',
      );
      activityEvents.add(runEvent);
      final wake = AgentRolePrompts.scheduledMarketsTutorRefreshPrompt(
        intervalLabel: intervalLabel,
        mandateSummary: mandateSummary,
      );
      final result = await controller.sendRun(
        symbol: '',
        roleId: 'marketsLiteracy',
        content: wake,
        freezeOperation: ChatOperation.tutoring,
      );
      var anyOk = false;
      var failMessage = '';
      absorbScheduleResult(
        result,
        label: 'tutoring',
        symbol: null,
        chatId: thread.chatId,
        activityEvents: activityEvents,
        onOk: (_) => anyOk = true,
        onFailMessage: (msg) => failMessage = msg,
      );
      notifications.add(
        scheduleOutcomeNotification(
          chatId: thread.chatId,
          activityEventId: runEvent.id,
          symbol: null,
          outcome: ScheduleOutcome(anyOk: anyOk),
          failMessage: failMessage,
          completedBody: 'Finished Markets tutoring refresher — '
              'open the chat to review.',
          pendingBody: 'Needs Confirm — open Agents to review.',
          autopilotBody: 'Autopilot finished tutoring — open the chat to review.',
        ),
      );
      return;
    }

    final total = symbols.length;
    await prewarmScheduleQuotes(symbols);

    for (var i = 0; i < symbols.length; i++) {
      if (!shouldContinue()) break;
      if (!_chats.threadFor(thread.chatId).scheduleEnabled) break;

      final symbol = symbols[i];
      final runEvent = scheduledEvent(
        chatId: thread.chatId,
        summary: 'Scheduled tutoring · $symbol',
        symbol: symbol,
      );
      activityEvents.add(runEvent);

      final wake = AgentRolePrompts.scheduledTutorRunUserPrompt(
        symbol: symbol,
        intervalLabel: intervalLabel,
        roleId: tutorRole,
        mandateSummary: mandateSummary,
        index: i + 1,
        total: total,
      );
      final result = await controller.sendRun(
        symbol: symbol,
        roleId: tutorRole,
        content: wake,
        freezeOperation: ChatOperation.tutoring,
      );

      var anyOk = false;
      var failMessage = '';
      absorbScheduleResult(
        result,
        label: 'tutoring',
        symbol: symbol,
        chatId: thread.chatId,
        activityEvents: activityEvents,
        onOk: (_) => anyOk = true,
        onFailMessage: (msg) => failMessage = msg,
      );

      notifications.add(
        scheduleOutcomeNotification(
          chatId: thread.chatId,
          activityEventId: runEvent.id,
          symbol: symbol,
          outcome: ScheduleOutcome(anyOk: anyOk),
          failMessage: failMessage,
          completedBody: 'Finished $symbol (tutoring) — open the chat to review.',
          pendingBody: 'Needs Confirm for $symbol — open Agents to review.',
          autopilotBody: 'Autopilot finished $symbol — open the chat to review.',
        ),
      );
    }
  }

  AgentActivityEvent scheduledEvent({
    required String chatId,
    required String summary,
    String? symbol,
  }) {
    return AgentActivityEvent(
      id: AgentActivityEvent.newId(),
      kind: AgentActivityKind.scheduledRun,
      roleId: 'orchestrator',
      createdAt: DateTime.now().toUtc(),
      chatId: chatId,
      symbol: symbol,
      summary: summary,
    );
  }

  AppNotification scheduleOutcomeNotification({
    required String chatId,
    required String activityEventId,
    required String? symbol,
    required ScheduleOutcome outcome,
    required String failMessage,
    required String completedBody,
    required String pendingBody,
    required String autopilotBody,
  }) {
    if (outcome.hasPendingConfirm) {
      return AppNotification(
        id: AppNotification.newId(),
        kind: AppNotificationKind.scheduledProposalPending,
        roleId: 'orchestrator',
        createdAt: DateTime.now().toUtc(),
        title: 'Needs confirm',
        body: pendingBody,
        symbol: symbol,
        chatId: chatId,
        activityEventId: activityEventId,
      );
    }
    if (outcome.hasAutopilotDone) {
      return AppNotification(
        id: AppNotification.newId(),
        kind: AppNotificationKind.scheduledAutopilotDone,
        roleId: 'orchestrator',
        createdAt: DateTime.now().toUtc(),
        title: 'Autopilot',
        body: autopilotBody,
        symbol: symbol,
        chatId: chatId,
        activityEventId: activityEventId,
      );
    }
    return AppNotification(
      id: AppNotification.newId(),
      kind: outcome.anyOk
          ? AppNotificationKind.scheduledRunCompleted
          : AppNotificationKind.scheduledRunFailed,
      roleId: 'orchestrator',
      createdAt: DateTime.now().toUtc(),
      title: 'Scheduled agent run',
      body: outcome.anyOk
          ? completedBody
          : 'Run${symbol == null ? '' : ' for $symbol'} needs attention'
              '${failMessage.isEmpty ? '.' : ' · $failMessage'}',
      symbol: symbol,
      chatId: chatId,
      activityEventId: activityEventId,
    );
  }

  void absorbScheduleResult(
    AgentChatSendResult result, {
    required String label,
    required String? symbol,
    required String chatId,
    required List<AgentActivityEvent> activityEvents,
    required void Function(AgentChatSendOk ok) onOk,
    required void Function(String message) onFailMessage,
  }) {
    final symPart = symbol == null ? '' : ' · $symbol';
    if (result is AgentChatSendOk) {
      onOk(result);
      return;
    }
    if (result is AgentChatSendFailed) {
      onFailMessage(result.message);
      activityEvents.add(
        scheduledEvent(
          chatId: chatId,
          summary: 'Scheduled $label failed$symPart · ${result.message}',
          symbol: symbol,
        ),
      );
      return;
    }
    if (result is AgentChatSendBlockedNoExchange ||
        result is AgentChatSendBlockedNoLlm ||
        result is AgentChatSendBlockedHandsOff) {
      final failMessage = label == 'trade check'
          ? 'Trade target unavailable'
          : result is AgentChatSendBlockedHandsOff
              ? 'Chat is hands-off'
              : 'LLM unavailable';
      onFailMessage(failMessage);
      activityEvents.add(
        scheduledEvent(
          chatId: chatId,
          summary: 'Scheduled $label blocked$symPart · $failMessage',
          symbol: symbol,
        ),
      );
    }
  }

  Future<void> prewarmScheduleQuotes(List<String> symbols) async {
    final turnMarket = FreshMarketDataClient.forAgentTurn(_marketData);
    var next = 0;
    Future<void> worker() async {
      while (true) {
        final i = next++;
        if (i >= symbols.length) return;
        final sym = symbols[i].trim().toUpperCase();
        if (sym.isEmpty) continue;
        try {
          await turnMarket.getQuotes([sym]);
        } catch (_) {
          // Best-effort — sendRun still fetches on miss.
        }
      }
    }

    await Future.wait(
      List.generate(_scheduleConcurrency, (_) => worker()),
    );
  }
}

class ScheduleOutcome {
  const ScheduleOutcome({
    this.anyOk = false,
    this.hasPendingConfirm = false,
    this.hasAutopilotDone = false,
  });

  final bool anyOk;
  final bool hasPendingConfirm;
  final bool hasAutopilotDone;

  factory ScheduleOutcome.fromSendOk(AgentChatSendOk ok) {
    var pending = false;
    var autopilot = false;
    for (final p in ok.proposals) {
      if (p.status == TradeProposalStatus.executed ||
          p.status == TradeProposalStatus.confirmed) {
        autopilot = true;
      } else if (p.isActionable || p.status == TradeProposalStatus.pending) {
        pending = true;
      }
    }
    final ii = ok.investInterestProposal;
    if (ii != null) {
      if (ii.isActionable ||
          ii.status == InvestInterestProposalStatus.pending) {
        pending = true;
      } else if (ii.status == InvestInterestProposalStatus.confirmed) {
        autopilot = true;
      }
    }
    return ScheduleOutcome(
      anyOk: true,
      hasPendingConfirm: pending,
      hasAutopilotDone: autopilot && !pending,
    );
  }

  ScheduleOutcome merge(ScheduleOutcome other) {
    final pending = hasPendingConfirm || other.hasPendingConfirm;
    final autopilot = hasAutopilotDone || other.hasAutopilotDone;
    return ScheduleOutcome(
      anyOk: anyOk || other.anyOk,
      hasPendingConfirm: pending,
      // Prefer pending Confirm over Autopilot-done when both appear in a batch.
      hasAutopilotDone: autopilot && !pending,
    );
  }
}
