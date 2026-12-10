import '../../data/agents/agent_activity.dart';
import '../../data/agents/agent_activity_repository.dart';
import '../../data/agents/agent_app_settings.dart';
import '../../data/agents/agent_chat_repository.dart';
import '../../data/agents/agent_trade_guardrails.dart';
import '../../data/agents/chat_models.dart';
import '../../data/agents/chat_operation.dart';
import '../../data/agents/genkit/genkit_agent_runner.dart';
import '../../data/agents/invest_interest_proposal_actions.dart';
import '../../data/agents/invest_interest_proposal_repository.dart';
import '../../data/agents/llm_model_router.dart';
import '../../data/agents/trade_proposal.dart';
import '../../data/agents/trade_proposal_repository.dart';
import '../../data/market/fresh_market_data_client.dart';
import '../../data/market/market_data_client.dart';
import '../../data/portfolio/portfolio_catalog.dart';
import '../../data/portfolio/portfolio_repository.dart';
import '../../data/settings/mandate_settings.dart';
import '../../data/trading/trade_proposal_actions.dart';
import 'agent_chat_controller.dart';
import 'agent_chat_tool_deps.dart';

/// Post-LLM side effects for one chat turn (proposals, operation, autopilot).
abstract final class AgentChatTurn {
  static Future<AgentChatSendOk> apply({
    required String chatId,
    required GenkitAgentTurnResult result,
    required LlmResolvedEndpoint endpoint,
    required Stopwatch stopwatch,
    required String? stampedId,
    required bool canTrade,
    required String? hint,
    required String? activityRoleId,
    required ChatOperation? freezeOperation,
    required AgentChatRepository chats,
    required TradeProposalRepository proposals,
    required AgentActivityRepository activity,
    required PortfolioRepository portfolio,
    required MarketDataClient marketData,
    required AgentAppSettings appSettings,
    required TradeProposalActions proposalActions,
    required InvestInterestProposalRepository? investInterestProposals,
    required AgentChatPendingInvestInterest pendingInvestInterest,
    required String Function() linkedPortfolioId,
    required Future<String?> Function(
      String proposalId, {
      bool autopilot,
      String? targetPortfolioId,
    }) confirmProposal,
    required Future<String?> Function(
      String proposalId, {
      bool autopilot,
    }) confirmInvestInterestProposal,
  }) async {
    final reply = result.reply;
    final assistantId = AgentChatMessage.newId();
    final createdProposals = <TradeProposal>[];
    final tradeMaps = result.delegatedTradeJsonList;
    if (tradeMaps.isNotEmpty && stampedId != null && canTrade) {
      final tradeRoleId = result.delegatedTradeRoleId ?? 'intradayTrading';
      final pinSymbols = <String>[];
      for (final tradeJson in tradeMaps) {
        var proposal = TradeProposal.fromLlmJson(
          tradeJson,
          roleId: tradeRoleId,
          exchangeId: stampedId,
          chatId: chatId,
          sourceMessageId: assistantId,
          fallbackSymbol: hint,
        );
        if (proposal.exchangeId != stampedId) {
          proposal = proposal.copyWith(exchangeId: stampedId);
        }
        proposal = await softValidateTradeProposal(
          proposal,
          chatId: chatId,
          chats: chats,
          portfolio: portfolio,
          marketData: marketData,
          linkedPortfolioId: linkedPortfolioId(),
          toolOutputs: result.toolOutputs,
          tradeJsonFromDelegation: result.tradeJsonKeysFromDelegation.contains(
            AgentTradeGuardrails.proposalKey(proposal),
          ),
        );
        await proposals.upsert(proposal);
        if (proposal.isDeferredPending) {
          final superseded = await proposals.supersedeDeferredPending(
            chatId: chatId,
            symbol: proposal.symbol,
            keepId: proposal.id,
          );
          for (final old in superseded) {
            await chats.appendOperation(
              chatId: chatId,
              content:
                  'Superseded deferred ${old.operationSummaryLabel} '
                  '· replaced by newer schedule intent',
              proposalIds: [old.id],
            );
          }
        }
        createdProposals.add(proposal);
        if (proposal.symbol.trim().isNotEmpty) {
          pinSymbols.add(proposal.symbol);
        }
        await activity.add(
          AgentActivityEvent(
            id: AgentActivityEvent.newId(),
            kind: AgentActivityKind.proposalParsed,
            roleId: tradeRoleId,
            createdAt: DateTime.now().toUtc(),
            exchangeId: stampedId,
            proposalId: proposal.id,
            messageId: assistantId,
            symbol: proposal.symbol,
            summary:
                '${proposal.side.label} ${proposal.quantity} ${proposal.symbol}'
                ' · risk ${proposal.riskApproved ? 'ok' : 'veto'}'
                '${proposal.needsScheduleRevalidation ? ' · defer schedule' : ''}',
          ),
        );
      }
      if (pinSymbols.isNotEmpty) {
        await chats.pinFocusSymbols(chatId, pinSymbols);
      }
    }

    var pending = pendingInvestInterest.value;
    if (pending != null &&
        investInterestProposals != null &&
        (pending.sourceMessageId == null || pending.chatId == null)) {
      pending = pending.copyWith(
        chatId: chatId,
        sourceMessageId: assistantId,
      );
      await investInterestProposals.upsert(pending);
      pendingInvestInterest.value = pending;
    }

    final selectedRoleIds = result.delegatedRoleIds.isNotEmpty
        ? result.delegatedRoleIds
        : const ['orchestrator'];

    final operationRoleHints = <String>[
      ...selectedRoleIds,
      if (activityRoleId != null && activityRoleId.trim().isNotEmpty)
        activityRoleId.trim(),
    ];
    final priorThread = chats.threadFor(chatId);
    final computed = ChatOperationX.fromDelegatedRoleIds(operationRoleHints);
    final computedRoleId = ChatOperationX.primaryRoleId(operationRoleHints);
    final operation = ChatOperationX.resolveNext(
      prior: priorThread.operation,
      computed: computed,
      freeze: freezeOperation,
    );
    final operationRoleId = ChatOperationX.resolveNextRoleId(
      prior: priorThread.operation,
      priorRoleId: priorThread.operationRoleId,
      next: operation,
      computedRoleId: computedRoleId,
      freeze: freezeOperation,
    );
    await chats.setOperation(
      chatId,
      operation,
      roleId: operationRoleId,
    );

    final linkedProposalIds = <String>[
      for (final p in createdProposals) p.id,
      if (pending != null) pending.id,
    ];

    await chats.append(
      chatId: chatId,
      message: AgentChatMessage(
        id: assistantId,
        role: AgentChatRole.assistant,
        content: reply,
        createdAt: DateTime.now().toUtc(),
        proposalIds: linkedProposalIds,
        modelId: endpoint.modelId,
        generationMs: stopwatch.elapsedMilliseconds,
        specialtyRoleIds: selectedRoleIds,
      ),
    );

    for (final proposal in createdProposals) {
      await chats.appendOperation(
        chatId: chatId,
        content: 'Proposed ${proposal.operationSummaryLabel}'
            '${proposal.isPendingHold ? ' · on hold' : ''}'
            '${!proposal.riskApproved && !proposal.isPendingHold ? ' · not risk-approved' : ''}'
            '${proposal.needsScheduleRevalidation ? ' · wait for Schedule recheck' : ''}',
        proposalIds: [proposal.id],
      );
    }
    if (pending != null) {
      await chats.appendOperation(
        chatId: chatId,
        content: 'Proposed invest interest · ${pending.summaryLabel}',
        proposalIds: [pending.id],
      );
    }

    final autopilotNow = chats.threadFor(chatId).autopilotEnabled;

    final refreshedProposals = <TradeProposal>[];
    var autopilotSubmittedThisTurn = 0;
    for (final proposal in createdProposals) {
      var current = proposal;
      if (autopilotNow &&
          current.isActionable &&
          !current.needsScheduleRevalidation) {
        await maybeAutopilot(
          current,
          chatId: chatId,
          chats: chats,
          proposals: proposals,
          activity: activity,
          appSettings: appSettings,
          proposalActions: proposalActions,
          linkedPortfolioId: linkedPortfolioId,
          confirmProposal: confirmProposal,
          submittedThisTurn: autopilotSubmittedThisTurn,
        );
        current = proposals.byId(current.id) ?? current;
        if (current.status == TradeProposalStatus.executed ||
            current.status == TradeProposalStatus.confirmed) {
          autopilotSubmittedThisTurn++;
        }
      }
      refreshedProposals.add(current);
    }

    if (pending != null &&
        autopilotNow &&
        InvestInterestProposalActions.isAutopilotAddOnlyEligible(pending)) {
      await confirmInvestInterestProposal(pending.id, autopilot: true);
      pending =
          investInterestProposals?.byId(pending.id) ?? pending;
      pendingInvestInterest.value = pending;
    }

    return AgentChatSendOk(
      proposal: refreshedProposals.isEmpty ? null : refreshedProposals.first,
      proposals: refreshedProposals,
      investInterestProposal: pending,
    );
  }

  static Future<TradeProposal> softValidateTradeProposal(
    TradeProposal proposal, {
    required String chatId,
    required AgentChatRepository chats,
    required PortfolioRepository portfolio,
    required MarketDataClient marketData,
    required String linkedPortfolioId,
    List<({String toolName, Object? output})> toolOutputs = const [],
    bool tradeJsonFromDelegation = true,
  }) async {
    if (!proposal.riskApproved ||
        proposal.side == TradeProposalSide.hold ||
        proposal.quantity <= 0) {
      return proposal;
    }
    final thread = chats.threadFor(chatId);
    double? practiceHeld;
    double? practiceCash;
    double? quotePrice;
    if (PortfolioDescriptor.isPracticeId(linkedPortfolioId) &&
        portfolio.containsId(linkedPortfolioId)) {
      final state = portfolio.stateFor(linkedPortfolioId);
      practiceHeld = state.holdingFor(proposal.symbol)?.shares ?? 0.0;
      practiceCash = state.cash;
      if (proposal.side == TradeProposalSide.buy) {
        try {
          final quotes = await FreshMarketDataClient.forAgentTurn(marketData)
              .getQuotes([proposal.symbol]);
          if (quotes.isNotEmpty) quotePrice = quotes.first.price;
        } catch (_) {}
      }
    }

    final warnings = AgentTradeGuardrails.softRiskWarnings(
      proposal: proposal,
      mandateAllowsSymbol:
          thread.mandate.universe.allowsSymbol(proposal.symbol),
      mandateUniverseLabel: thread.mandate.universe.label,
      toolOutputs: toolOutputs,
      tradeJsonFromDelegation: tradeJsonFromDelegation,
      practiceHeldShares: practiceHeld,
      practiceCash: practiceCash,
      quotePrice: quotePrice,
      mandateMaxNotional: thread.mandate.maxNotionalPerProposal,
    );
    return AgentTradeGuardrails.applySoftWarnings(proposal, warnings);
  }

  static Future<void> maybeAutopilot(
    TradeProposal proposal, {
    required String chatId,
    required AgentChatRepository chats,
    required TradeProposalRepository proposals,
    required AgentActivityRepository activity,
    required AgentAppSettings appSettings,
    required TradeProposalActions proposalActions,
    required String Function() linkedPortfolioId,
    required Future<String?> Function(
      String proposalId, {
      bool autopilot,
      String? targetPortfolioId,
    }) confirmProposal,
    int submittedThisTurn = 0,
  }) async {
    final targetId = linkedPortfolioId();
    final stamped = proposal.exchangeId.trim();
    if (stamped.isNotEmpty && stamped != targetId) {
      await proposals.upsert(
        proposal.copyWith(status: TradeProposalStatus.skipped),
      );
      await chats.appendOperation(
        chatId: chatId,
        content:
            'Skipped ${proposal.operationSummaryLabel} · proposal targets '
            '${proposalActions.portfolioDisplayName(stamped)}; this chat '
            'is linked to ${proposalActions.portfolioDisplayName(targetId)}',
        proposalIds: [proposal.id],
      );
      return;
    }
    final mandateCap = chats.threadFor(chatId).mandate.maxOpenProposals;
    final maxOpen = appSettings.autopilotMaxOpenProposals < mandateCap
        ? appSettings.autopilotMaxOpenProposals
        : mandateCap;
    final sourceMessageId = proposal.sourceMessageId?.trim();
    final priorOpen = [
      for (final p in proposals.pendingActionable)
        if (p.roleId == proposal.roleId &&
            p.id != proposal.id &&
            (sourceMessageId == null ||
                sourceMessageId.isEmpty ||
                p.sourceMessageId != sourceMessageId))
          p,
    ].length;
    if (priorOpen + submittedThisTurn >= maxOpen) {
      await proposals.upsert(
        proposal.copyWith(status: TradeProposalStatus.skipped),
      );
      await chats.appendOperation(
        chatId: chatId,
        content:
            'Skipped ${proposal.operationSummaryLabel} · open proposal cap '
            '($maxOpen)',
        proposalIds: [proposal.id],
      );
      return;
    }
    final railError = await proposalActions.evaluateRiskRails(
      proposal,
      autopilot: true,
    );
    if (railError != null) {
      await proposals.upsert(
        proposal.copyWith(status: TradeProposalStatus.skipped),
      );
      await activity.add(
        AgentActivityEvent(
          id: AgentActivityEvent.newId(),
          kind: AgentActivityKind.autopilotSubmitted,
          roleId: proposal.roleId,
          createdAt: DateTime.now().toUtc(),
          exchangeId: targetId,
          proposalId: proposal.id,
          symbol: proposal.symbol,
          summary: railError,
        ),
      );
      await chats.appendOperation(
        chatId: chatId,
        content: 'Skipped ${proposal.operationSummaryLabel} · $railError',
        proposalIds: [proposal.id],
      );
      if (railError.contains('daily realized loss')) {
        await chats.setAutopilotEnabled(chatId, enabled: false);
      }
      return;
    }
    await activity.add(
      AgentActivityEvent(
        id: AgentActivityEvent.newId(),
        kind: AgentActivityKind.autopilotSubmitted,
        roleId: proposal.roleId,
        createdAt: DateTime.now().toUtc(),
        exchangeId: targetId,
        proposalId: proposal.id,
        symbol: proposal.symbol,
        summary: 'Autopilot submitting ${proposal.side.label} '
            '${proposal.quantity} ${proposal.symbol}',
      ),
    );
    await confirmProposal(
      proposal.id,
      autopilot: true,
      targetPortfolioId: targetId,
    );
  }
}
