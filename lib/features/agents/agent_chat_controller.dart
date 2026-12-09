import 'package:flutter/foundation.dart';

import '../../data/agents/agent_activity.dart';
import '../../data/agents/agent_activity_repository.dart';
import '../../data/agents/agent_app_settings.dart';
import '../../data/agents/agent_chat_repository.dart';
import '../../data/agents/agent_fleet_status.dart';
import '../../data/agents/agent_memory.dart';
import '../../data/agents/agent_memory_repository.dart';
import '../../data/agents/agent_pnl_service.dart';
import '../../data/agents/agent_role_prompts.dart';
import '../../data/agents/agent_trade_guardrails.dart';
import '../../data/agents/agents_repository.dart';
import '../../data/agents/chat_models.dart';
import '../../data/agents/chat_operation.dart';
import '../../data/agents/genkit/agent_peer_delegation.dart';
import '../../data/agents/genkit/genkit_agent_runner.dart';
import '../../data/agents/genkit/genkit_runtime_factory.dart';
import '../../data/agents/genkit/omniscope_agent_tools.dart';
import '../../data/agents/invest_interest_proposal.dart';
import '../../data/agents/invest_interest_proposal_actions.dart';
import '../../data/agents/invest_interest_proposal_repository.dart';
import '../../data/agents/llm_connection_health.dart';
import '../../data/agents/llm_model_router.dart';
import '../../data/agents/llm_runtime_settings.dart';
import '../../data/agents/market_context_builder.dart';
import '../../data/agents/models.dart';
import '../../data/agents/trade_proposal.dart';
import '../../data/agents/trade_proposal_repository.dart';
import '../../data/crypto/crypto_exchange_registry.dart';
import '../../data/market/fresh_market_data_client.dart';
import '../../data/market/market_data_client.dart';
import '../../data/portfolio/portfolio_catalog.dart';
import '../../data/portfolio/portfolio_repository.dart';
import '../../data/portfolio/portfolio_settings_repository.dart';
import '../../data/settings/data_source_settings.dart';
import '../../data/settings/env_secrets_repository.dart';
import '../../data/settings/favorites_repository.dart';
import '../../data/settings/mandate_settings.dart';
import '../../data/trading/broker_exchange_registry.dart';
import '../../data/trading/trade_executor.dart';
import '../../data/trading/trade_proposal_actions.dart';
import '../../data/venues/data_source_operations.dart';
import '../../data/venues/live_venue_capabilities.dart';
import 'agent_chat_proposal_coordinator.dart';

/// UI feedback from a chat send attempt.
sealed class AgentChatSendResult {
  const AgentChatSendResult();
}

class AgentChatSendOk extends AgentChatSendResult {
  const AgentChatSendOk({
    this.proposal,
    this.proposals = const [],
    this.investInterestProposal,
  });

  /// First trade proposal (legacy callers).
  final TradeProposal? proposal;

  /// All trade proposals created this turn.
  final List<TradeProposal> proposals;

  final InvestInterestProposal? investInterestProposal;
}

class AgentChatSendFailed extends AgentChatSendResult {
  const AgentChatSendFailed(
    this.message, {
    this.connectionKind,
  });

  final String message;

  /// When set, UI can nudge Settings → Agents for auth failures.
  final LlmConnectionKind? connectionKind;

  bool get suggestConnections =>
      connectionKind == LlmConnectionKind.invalidKey;
}

class AgentChatSendBlockedNoExchange extends AgentChatSendResult {
  const AgentChatSendBlockedNoExchange();
}

class AgentChatSendBlockedNoLlm extends AgentChatSendResult {
  const AgentChatSendBlockedNoLlm();
}

/// User send blocked: chat has Autopilot + Schedule (hands-off).
class AgentChatSendBlockedHandsOff extends AgentChatSendResult {
  const AgentChatSendBlockedHandsOff();
}

/// Screen-scoped chat send / confirm for one agent-agnostic thread.
class AgentChatController extends ChangeNotifier {
  AgentChatController({
    required this.chatId,
    required this._agents,
    required this._chats,
    required this._marketData,
    required this._agentRunner,
    required this._tradeExecutor,
    required this._proposals,
    required this._activity,
    required this._cryptoRegistry,
    required this._dataSources,
    required this._portfolio,
    required this._portfolioSettings,
    required this._secrets,
    required this._llmRuntime,
    required this._appSettings,
    this._brokerRegistry = BrokerExchangeRegistry.empty,
    this._favorites,
    this._agentMemory,
    this._investInterestProposals,
    this._scheduleInFlight,
  });

  final String chatId;
  final AgentsRepository _agents;
  final AgentChatRepository _chats;
  final MarketDataClient _marketData;
  final GenkitAgentRunner _agentRunner;
  final TradeExecutor _tradeExecutor;
  final TradeProposalRepository _proposals;
  final AgentActivityRepository _activity;
  final CryptoExchangeRegistry _cryptoRegistry;
  final BrokerExchangeRegistry _brokerRegistry;
  final DataSourceSettings _dataSources;
  final PortfolioRepository _portfolio;
  final PortfolioSettingsRepository _portfolioSettings;
  final EnvSecretsRepository _secrets;
  final LlmRuntimeSettings _llmRuntime;
  final AgentAppSettings _appSettings;
  final FavoritesRepository? _favorites;
  final AgentMemoryRepository? _agentMemory;
  final InvestInterestProposalRepository? _investInterestProposals;

  /// Optional Schedule batch in-flight probe (UI / coordinator).
  final bool Function()? _scheduleInFlight;

  late final TradeProposalActions _proposalActions = TradeProposalActions(
    appSettings: _appSettings,
    proposals: _proposals,
    activity: _activity,
    tradeExecutor: _tradeExecutor,
    marketData: _marketData,
    portfolio: _portfolio,
    portfolioSettings: _portfolioSettings,
    cryptoRegistry: _cryptoRegistry,
    brokerRegistry: _brokerRegistry,
    chats: _chats,
  );

  late final AgentChatProposalCoordinator _proposalCoordinator =
      AgentChatProposalCoordinator(
    proposalActions: _proposalActions,
    chatId: chatId,
    activity: _activity,
    chats: _chats,
    investInterestProposals: _investInterestProposals,
    favorites: _favorites,
  );

  var _sendingCount = 0;
  var _actingOnProposal = false;
  var _disposed = false;

  bool get sending => _sendingCount > 0;
  bool get actingOnProposal => _actingOnProposal;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Avoids "used after being disposed" when a send finishes after remount.
  void _notifyIfMounted() {
    if (_disposed) return;
    notifyListeners();
  }

  bool get hasTradableExchange => _tradeExecutor.canTrade;

  bool get hasLlmEndpoint => LlmModelRouter.hasAnyEndpoint(
        runtime: _llmRuntime,
        keys: _secrets.llmKeys,
      );

  List<TradableVenue> get tradableVenues => _proposalActions.tradableVenues;

  AgentChatThread get thread => _chats.threadFor(chatId);

  /// All catalog specialties — always available to the orchestrator.
  List<AgentRoleDefinition> get enabledRoles => _agents.availableRoles;

  /// Portfolio this chat may Confirm / Autopilot against.
  String linkedPortfolioId() =>
      _proposalActions.linkedPortfolioId(chatId: chatId);

  String portfolioDisplayName(String exchangeId) =>
      _proposalActions.portfolioDisplayName(exchangeId);

  String? preferredPortfolioId() =>
      _proposalActions.preferredPortfolioId(chatId: chatId);

  bool get needsPortfolioPicker =>
      _proposalActions.needsPortfolioPicker(chatId: chatId);

  String? resolveConfirmPortfolioId({String? targetPortfolioId}) =>
      _proposalActions.resolveConfirmPortfolioId(
        targetPortfolioId: targetPortfolioId,
        chatId: chatId,
      );

  String resolveTargetExchangeId() =>
      _proposalActions.resolveTargetExchangeId(chatId: chatId);

  LiveVenueCapabilities? _clientForExchange(String exchangeId) {
    if (PortfolioDescriptor.isPracticeId(exchangeId)) return null;
    final crypto = _cryptoRegistry.clientForId(exchangeId);
    if (crypto != null) {
      if (!_dataSources.isCryptoEnabled(exchangeId)) return null;
      return crypto;
    }
    final broker = _brokerRegistry.clientForId(exchangeId);
    if (broker != null) {
      if (!_dataSources.isBrokerEnabled(exchangeId)) return null;
      return broker;
    }
    return null;
  }

  String? resolveLiveBalanceExchangeId([String? preferredId]) {
    final preferred = preferredId?.trim();
    if (preferred != null && preferred.isNotEmpty) {
      final client = _clientForExchange(preferred);
      if (client != null && client.canFetchPortfolio) return preferred;
    }
    final cryptoReady = _cryptoRegistry.portfolioClientsWhere(
      _dataSources.isCryptoEnabled,
    );
    if (cryptoReady.isNotEmpty) return cryptoReady.first.exchange.id;
    final brokerReady = _brokerRegistry.portfolioClientsWhere(
      _dataSources.isBrokerEnabled,
    );
    if (brokerReady.isEmpty) return null;
    return brokerReady.first.broker.id;
  }

  bool get isHandsOff => _chats.threadFor(chatId).isHandsOff;

  Future<AgentChatSendResult> sendFreeform(
    String text, {
    String? exchangeId,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || sending) {
      return const AgentChatSendOk();
    }
    if (isHandsOff) {
      return const AgentChatSendBlockedHandsOff();
    }
    return sendUserMessage(
      content: trimmed,
      kind: AgentChatMessageKind.freeform,
      symbolHint: MarketContextBuilder.extractSymbolHint(trimmed),
      exchangeId: exchangeId,
    );
  }

  Future<AgentChatSendResult> sendStarter({
    required String roleId,
    String symbol = '',
    String? exchangeId,
    String? side,
    double? quantity,
    String? content,
    bool allowHandsOff = false,
    ChatOperation? freezeOperation,
  }) async {
    if (!allowHandsOff && isHandsOff) {
      return const AgentChatSendBlockedHandsOff();
    }
    if (roleId == 'intradayTrading' && !_tradeExecutor.canTrade) {
      return _blockNoExchange();
    }
    final override = content?.trim() ?? '';
    final placeholderError = override.isEmpty
        ? null
        : AgentRolePrompts.unresolvedDraftPlaceholderMessage(
            roleId: roleId,
            text: override,
          );
    if (placeholderError != null) {
      return AgentChatSendFailed(placeholderError);
    }
    final sym = symbol.trim();
    final prompt = override.isNotEmpty
        ? override
        : AgentRolePrompts.runUserPrompt(
            roleId: roleId,
            symbol: sym,
            side: side,
            quantity: quantity,
          );
    // Prefer a ticker from the (possibly edited) message; fall back to [symbol].
    final hint = MarketContextBuilder.extractSymbolHint(prompt) ??
        (sym.isNotEmpty ? sym.toUpperCase() : null);
    if ((hint == null || hint.isEmpty) &&
        !AgentRolePrompts.allowsRunWithoutSymbol(roleId)) {
      return const AgentChatSendFailed('Enter a symbol to Run.');
    }
    if (roleId == 'liveBalanceExplainer' &&
        resolveLiveBalanceExchangeId(exchangeId) == null) {
      return const AgentChatSendFailed(
        'Connect a live exchange under Settings → Data sources to explain '
        'balances.',
      );
    }

    var messageContent = prompt;
    MarketDataClient? turnMarket;
    if (hint != null && hint.isNotEmpty) {
      turnMarket = FreshMarketDataClient.forAgentTurn(_marketData);
      final builder = MarketContextBuilder(turnMarket);
      final String? snapshot;
      if (roleId == 'intradayTrading') {
        final linked = linkedPortfolioId();
        if (PortfolioDescriptor.isPracticeId(linked) &&
            _portfolio.containsId(linked)) {
          snapshot = await builder.buildForTradingSymbol(
            symbol: hint,
            practiceState: _portfolio.stateFor(linked),
          );
        } else {
          final live = _clientForExchange(linked);
          snapshot = await builder.buildForTradingSymbol(
            symbol: hint,
            exchangeClient: live?.canFetchPortfolio == true ? live : null,
          );
        }
      } else {
        snapshot = await builder.buildForSymbol(hint);
      }
      if (snapshot != null && snapshot.isNotEmpty) {
        messageContent = '$snapshot\n\n---\n\n$prompt';
      }
    }

    return sendUserMessage(
      content: messageContent,
      kind: AgentChatMessageKind.run,
      symbolHint: hint,
      exchangeId: exchangeId,
      activityRoleId: roleId,
      agentMarketData: turnMarket,
      freezeOperation: freezeOperation,
    );
  }

  Future<AgentChatSendResult> sendRun({
    String symbol = '',
    String? exchangeId,
    String? side,
    double? quantity,
    String roleId = 'marketResearch',
    String? content,
    ChatOperation? freezeOperation,
  }) =>
      sendStarter(
        roleId: roleId,
        symbol: symbol,
        exchangeId: exchangeId,
        side: side,
        quantity: quantity,
        content: content,
        allowHandsOff: true,
        freezeOperation: freezeOperation,
      );

  Future<AgentChatSendResult> _blockNoExchange() async {
    await _activity.add(
      AgentActivityEvent(
        id: AgentActivityEvent.newId(),
        kind: AgentActivityKind.runBlockedNoExchange,
        roleId: 'intradayTrading',
        createdAt: DateTime.now().toUtc(),
        summary:
            'No trade target available. Practice should always be listed; '
            'try reopening the app.',
      ),
    );
    return const AgentChatSendBlockedNoExchange();
  }

  Future<AgentChatSendResult> sendUserMessage({
    required String content,
    required AgentChatMessageKind kind,
    String? symbolHint,
    String? exchangeId,
    String? activityRoleId,
    MarketDataClient? agentMarketData,
    ChatOperation? freezeOperation,
  }) async {
    if (!hasLlmEndpoint) {
      return const AgentChatSendBlockedNoLlm();
    }

    final endpoint = LlmModelRouter.resolve(
      weight: ModelWeight.light,
      runtime: _llmRuntime,
      keys: _secrets.llmKeys,
    );
    if (endpoint == null) {
      return const AgentChatSendBlockedNoLlm();
    }

    final liveExplainId = resolveLiveBalanceExchangeId(exchangeId);
    final stampedId =
        _tradeExecutor.canTrade ? linkedPortfolioId() : null;

    final userMessage = AgentChatMessage(
      id: AgentChatMessage.newId(),
      role: AgentChatRole.user,
      content: content,
      createdAt: DateTime.now().toUtc(),
      kind: kind,
    );
    await _chats.append(chatId: chatId, message: userMessage);

    _sendingCount++;
    _notifyIfMounted();

    try {
      final hint = symbolHint?.trim();
      LiveVenueCapabilities? liveVenue;
      if (liveExplainId != null) {
        liveVenue = _clientForExchange(liveExplainId);
      } else if (stampedId != null &&
          !PortfolioDescriptor.isPracticeId(stampedId)) {
        liveVenue = _clientForExchange(stampedId);
      }

      InvestInterestProposal? pendingInvestInterest;
      final investInterestRepo = _investInterestProposals;
      final thread = _chats.threadFor(chatId);
      final chatAutopilot = thread.autopilotEnabled;
      final chatMemory = thread.memoryEnabled;
      final memoryRepo = chatMemory ? _agentMemory : null;
      final turnMarket =
          agentMarketData ?? FreshMarketDataClient.forAgentTurn(_marketData);
      final preferredPracticeId = () {
        final pref = preferredPortfolioId()?.trim();
        if (pref != null &&
            pref.isNotEmpty &&
            _portfolio.containsId(pref)) {
          return pref;
        }
        return _portfolio.primaryId;
      }();
      final toolDeps = OmniscopeAgentToolDeps(
        marketData: turnMarket,
        practice: _portfolio.stateFor(preferredPracticeId),
        practiceFor: (id) =>
            _portfolio.containsId(id) ? _portfolio.stateFor(id) : null,
        practiceDisplayNameFor: _portfolio.displayNameFor,
        liveVenue: liveVenue,
        symbolHint: hint,
        investInterestSymbols:
            _favorites?.investInterestSymbols ?? const [],
        focusSymbols: thread.focusSymbols,
        mandate: thread.mandate,
        diversificationForPortfolio: _portfolioSettings.settingsFor,
        preferredPortfolioId: preferredPortfolioId(),
        preferredPortfolioDisplayName: () {
          final id = preferredPortfolioId()?.trim();
          if (id == null || id.isEmpty) return null;
          return portfolioDisplayName(id);
        }(),
        chatOperation: thread.operation,
        activityRoleId: activityRoleId,
        answerMood: thread.agentSettings.answerMood,
        answerMoodNote: thread.agentSettings.answerMoodNote,
        autopilotEnabled: chatAutopilot,
        memoryEnabled: chatMemory,
        memorySummary: memoryRepo?.toAgentSummary(
          focusSymbols: thread.focusSymbols,
          symbolHint: hint,
        ),
        queryAgentMemory: memoryRepo != null
            ? ({query, symbol, limit}) => memoryRepo.toAgentSummary(
                  focusSymbols: thread.focusSymbols,
                  symbolHint: symbol ?? hint,
                  query: query,
                  limit: limit ?? AgentMemoryRepository.maxFacts,
                )
            : null,
        rememberFact: memoryRepo != null
            ? (text, {tags = const []}) => memoryRepo.addFact(
                  text,
                  source: AgentMemorySource.agent,
                  tags: tags,
                )
            : null,
        forgetFact: memoryRepo != null
            ? (idOrText) => memoryRepo.removeFact(idOrText)
            : null,
        getFleetStatus: () => AgentFleetStatus.build(
              threads: _chats.threads,
              app: _appSettings,
              tradeProposals: _proposals.proposals,
              investInterestProposals:
                  investInterestRepo?.proposals ?? const [],
              mandate: thread.mandate,
              now: DateTime.now().toUtc(),
              scheduleRunning: _scheduleInFlight?.call() ?? false,
              currentChatId: chatId,
            ).toAgentSummary(),
        pinChatSymbols: (symbols) => _chats.pinFocusSymbols(chatId, symbols),
        unpinChatSymbols: (symbols) async {
          final next = await _chats.unpinFocusSymbols(chatId, symbols);
          return next.focusSymbols;
        },
        tradeProposals: _proposals.proposals,
        chatId: chatId,
        contextSummary: thread.contextSummary.trim().isEmpty
            ? null
            : thread.contextSummary.trim(),
        pendingOrdersSummary: AgentPnlService.formatPendingOrders(
          proposals: _proposals.proposals,
          chatId: chatId,
        ),
        getDataSourceOperations: () {
          final live = _chats.threadFor(chatId);
          final scheduleRevalidate = live.scheduleEnabled &&
              live.operation == ChatOperation.investing;
          return DataSourceOperationsCatalog.buildForAgents(
            portfolio: _portfolio,
            tradeExecutor: _tradeExecutor,
            dataSources: _dataSources,
            cryptoClients: _cryptoRegistry.exchanges,
            brokerClients: _brokerRegistry.brokers,
            preferredPortfolioId: preferredPortfolioId(),
            scheduleRevalidateAvailable: scheduleRevalidate,
          );
        },
        proposeInvestInterest: investInterestRepo != null
            ? ({
                required List<String> add,
                required List<String> remove,
                List<String>? setSymbols,
                required String rationale,
              }) async {
                final proposal = InvestInterestProposal.fromToolInput(
                  {
                    'add': add,
                    'remove': remove,
                    'set': ?setSymbols,
                    'rationale': rationale,
                  },
                  roleId: activityRoleId ?? 'orchestrator',
                  chatId: chatId,
                );
                await investInterestRepo.upsert(proposal);
                pendingInvestInterest = proposal;
                await _pinFocusFromInvestInterest(proposal);
                await _activity.add(
                  AgentActivityEvent(
                    id: AgentActivityEvent.newId(),
                    kind: AgentActivityKind.investInterestProposed,
                    roleId: proposal.roleId,
                    createdAt: DateTime.now().toUtc(),
                    proposalId: proposal.id,
                    summary: proposal.summaryLabel,
                  ),
                );
                final mayAutopilot =
                    _chats.threadFor(chatId).autopilotEnabled &&
                        InvestInterestProposalActions
                            .isAutopilotAddOnlyEligible(
                          proposal,
                        );
                return mayAutopilot
                    ? 'Proposed Invest interest add '
                        '(Autopilot may apply without Confirm): '
                        '${proposal.summaryLabel}.'
                    : 'Proposed Invest interest change '
                        '(pending Confirm — user must tap Confirm under '
                        'the proposal card in this chat, not reply in text '
                        'or use Activity): ${proposal.summaryLabel}. '
                        'Do not claim the list already changed.';
              }
            : null,
      );

      final specialties = [
        for (final role in enabledRoles)
          GenkitSpecialtySpec(
            roleId: role.id,
            description: AgentPeerDelegation.peerDescription(
              roleId: role.id,
              catalogDescription: role.description,
            ),
            workload: role.workload,
            modelIdOverride: _appSettings.overrideFor(role.id)?.modelId,
          ),
      ];

      final stopwatch = Stopwatch()..start();
      final result = await _agentRunner.complete(
        endpoint: endpoint,
        messages: _chats.threadFor(chatId).messages,
        toolDeps: toolDeps,
        specialties: specialties,
        runtime: _llmRuntime,
      );
      stopwatch.stop();
      final reply = result.reply;

      final assistantId = AgentChatMessage.newId();
      final createdProposals = <TradeProposal>[];
      final tradeMaps = result.delegatedTradeJsonList;
      if (tradeMaps.isNotEmpty &&
          stampedId != null &&
          _tradeExecutor.canTrade) {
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
          proposal = await _softValidateTradeProposal(
            proposal,
            toolOutputs: result.toolOutputs,
            tradeJsonFromDelegation:
                result.tradeJsonKeysFromDelegation.contains(
              AgentTradeGuardrails.proposalKey(proposal),
            ),
          );
          await _proposals.upsert(proposal);
          if (proposal.isDeferredPending) {
            final superseded = await _proposals.supersedeDeferredPending(
              chatId: chatId,
              symbol: proposal.symbol,
              keepId: proposal.id,
            );
            for (final old in superseded) {
              await _chats.appendOperation(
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
          await _activity.add(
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
          await _chats.pinFocusSymbols(chatId, pinSymbols);
        }
      }

      // Invest interest proposals only from proposeInvestInterestDiff tool —
      // freeform fenced JSON in the orchestrator reply is ignored.

      if (pendingInvestInterest != null &&
          investInterestRepo != null &&
          (pendingInvestInterest!.sourceMessageId == null ||
              pendingInvestInterest!.chatId == null)) {
        pendingInvestInterest = pendingInvestInterest!.copyWith(
          chatId: chatId,
          sourceMessageId: assistantId,
        );
        await investInterestRepo.upsert(pendingInvestInterest!);
      }

      final selectedRoleIds = result.delegatedRoleIds.isNotEmpty
          ? result.delegatedRoleIds
          : const ['orchestrator'];

      // Prefer observed handoffs; for Run/starter turns also fold in the
      // requested specialty so Schedule keeps Investing / Opportunity /
      // Tutoring even when the orchestrator answered without a delegate tool
      // (or in tests with a stub runner).
      final operationRoleHints = <String>[
        ...selectedRoleIds,
        if (activityRoleId != null && activityRoleId.trim().isNotEmpty)
          activityRoleId.trim(),
      ];
      final priorThread = _chats.threadFor(chatId);
      final computed =
          ChatOperationX.fromDelegatedRoleIds(operationRoleHints);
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
      await _chats.setOperation(
        chatId,
        operation,
        roleId: operationRoleId,
      );

      final linkedProposalIds = <String>[
        for (final p in createdProposals) p.id,
        if (pendingInvestInterest != null) pendingInvestInterest!.id,
      ];

      await _chats.append(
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
        await _chats.appendOperation(
          chatId: chatId,
          content: 'Proposed ${proposal.operationSummaryLabel}'
              '${proposal.isPendingHold ? ' · on hold' : ''}'
              '${!proposal.riskApproved && !proposal.isPendingHold ? ' · not risk-approved' : ''}'
              '${proposal.needsScheduleRevalidation ? ' · wait for Schedule recheck' : ''}',
          proposalIds: [proposal.id],
        );
      }
      if (pendingInvestInterest != null) {
        await _chats.appendOperation(
          chatId: chatId,
          content:
              'Proposed invest interest · ${pendingInvestInterest!.summaryLabel}',
          proposalIds: [pendingInvestInterest!.id],
        );
      }

      // Re-read: user may have toggled Autopilot in the UI during the turn.
      final autopilotNow = _chats.threadFor(chatId).autopilotEnabled;

      final refreshedProposals = <TradeProposal>[];
      var autopilotSubmittedThisTurn = 0;
      for (final proposal in createdProposals) {
        var current = proposal;
        // Deferred intents wait for Investing Schedule revalidation.
        if (autopilotNow &&
            current.isActionable &&
            !current.needsScheduleRevalidation) {
          await _maybeAutopilot(
            current,
            submittedThisTurn: autopilotSubmittedThisTurn,
          );
          current = _proposals.byId(current.id) ?? current;
          if (current.status == TradeProposalStatus.executed ||
              current.status == TradeProposalStatus.confirmed) {
            autopilotSubmittedThisTurn++;
          }
        }
        refreshedProposals.add(current);
      }

      if (pendingInvestInterest != null &&
          autopilotNow &&
          InvestInterestProposalActions.isAutopilotAddOnlyEligible(
            pendingInvestInterest!,
          )) {
        await _maybeAutopilotInvestInterest(pendingInvestInterest!);
        pendingInvestInterest =
            _investInterestProposals?.byId(pendingInvestInterest!.id) ??
                pendingInvestInterest;
      }

      return AgentChatSendOk(
        proposal:
            refreshedProposals.isEmpty ? null : refreshedProposals.first,
        proposals: refreshedProposals,
        investInterestProposal: pendingInvestInterest,
      );
    } on GenkitAgentException catch (e) {
      return AgentChatSendFailed(
        e.message,
        connectionKind: e.connectionKind ??
            LlmConnectionHealth.classify(
              statusCode: e.statusCode,
              message: e.message,
            ),
      );
    } catch (e, st) {
      debugPrint('Agent chat send failed: $e\n$st');
      final classified = LlmConnectionHealth.fromError(e);
      return AgentChatSendFailed(
        classified.message,
        connectionKind: classified.kind,
      );
    } finally {
      _sendingCount = (_sendingCount - 1).clamp(0, 1 << 30);
      _notifyIfMounted();
    }
  }

  Future<void> _maybeAutopilot(
    TradeProposal proposal, {
    int submittedThisTurn = 0,
  }) async {
    final targetId = linkedPortfolioId();
    final stamped = proposal.exchangeId.trim();
    if (stamped.isNotEmpty && stamped != targetId) {
      await _proposals.upsert(
        proposal.copyWith(status: TradeProposalStatus.skipped),
      );
      await _chats.appendOperation(
        chatId: chatId,
        content:
            'Skipped ${proposal.operationSummaryLabel} · proposal targets '
            '${_proposalActions.portfolioDisplayName(stamped)}; this chat '
            'is linked to ${_proposalActions.portfolioDisplayName(targetId)}',
        proposalIds: [proposal.id],
      );
      return;
    }
    final mandateCap = _chats.threadFor(chatId).mandate.maxOpenProposals;
    final maxOpen = _appSettings.autopilotMaxOpenProposals < mandateCap
        ? _appSettings.autopilotMaxOpenProposals
        : mandateCap;
    // Holds are not Confirm work and must not consume the open-proposal cap.
    // Same-turn siblings share sourceMessageId — count prior opens + fills
    // already submitted this turn so a batch of risk-approved buys can fill
    // up to maxOpen instead of all being skipped.
    final sourceMessageId = proposal.sourceMessageId?.trim();
    final priorOpen = [
      for (final p in _proposals.pendingActionable)
        if (p.roleId == proposal.roleId &&
            p.id != proposal.id &&
            (sourceMessageId == null ||
                sourceMessageId.isEmpty ||
                p.sourceMessageId != sourceMessageId))
          p,
    ].length;
    if (priorOpen + submittedThisTurn >= maxOpen) {
      await _proposals.upsert(
        proposal.copyWith(status: TradeProposalStatus.skipped),
      );
      await _chats.appendOperation(
        chatId: chatId,
        content:
            'Skipped ${proposal.operationSummaryLabel} · open proposal cap '
            '($maxOpen)',
        proposalIds: [proposal.id],
      );
      return;
    }
    final railError = await _proposalActions.evaluateRiskRails(
      proposal,
      autopilot: true,
    );
    if (railError != null) {
      await _proposals.upsert(
        proposal.copyWith(status: TradeProposalStatus.skipped),
      );
      await _activity.add(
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
      await _chats.appendOperation(
        chatId: chatId,
        content: 'Skipped ${proposal.operationSummaryLabel} · $railError',
        proposalIds: [proposal.id],
      );
      if (railError.contains('daily realized loss')) {
        await _chats.setAutopilotEnabled(chatId, enabled: false);
      }
      return;
    }
    await _activity.add(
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

  Future<void> _maybeAutopilotInvestInterest(
    InvestInterestProposal proposal,
  ) async {
    await _proposalCoordinator.confirmInvestInterestProposal(
      proposal.id,
      autopilot: true,
    );
  }

  Future<void> _pinFocusFromInvestInterest(
    InvestInterestProposal proposal,
  ) async {
    final symbols = <String>[
      ...proposal.add,
      if (proposal.setSymbols != null) ...proposal.setSymbols!,
    ];
    if (symbols.isEmpty) return;
    await _chats.pinFocusSymbols(chatId, symbols);
  }

  Future<String?> evaluateDiversificationRails(
    TradeProposal proposal, {
    required String portfolioId,
  }) =>
      _proposalActions.evaluateDiversificationRails(
        proposal,
        portfolioId: portfolioId,
      );

  Future<String?> confirmProposal(
    String proposalId, {
    bool autopilot = false,
    String? targetPortfolioId,
    bool acknowledgeDiversificationWarning = false,
    bool acknowledgeStrategyWarning = false,
  }) async {
    _actingOnProposal = true;
    _notifyIfMounted();
    try {
      return await _proposalCoordinator.confirmProposal(
        proposalId,
        autopilot: autopilot,
        targetPortfolioId: targetPortfolioId,
        acknowledgeDiversificationWarning: acknowledgeDiversificationWarning,
        acknowledgeStrategyWarning: acknowledgeStrategyWarning,
      );
    } finally {
      _actingOnProposal = false;
      _notifyIfMounted();
    }
  }

  Future<String?> dismissProposal(String proposalId) async {
    _actingOnProposal = true;
    _notifyIfMounted();
    try {
      return await _proposalCoordinator.dismissProposal(proposalId);
    } finally {
      _actingOnProposal = false;
      _notifyIfMounted();
    }
  }

  Future<String?> confirmInvestInterestProposal(
    String proposalId, {
    bool autopilot = false,
  }) async {
    _actingOnProposal = true;
    _notifyIfMounted();
    try {
      return await _proposalCoordinator.confirmInvestInterestProposal(
        proposalId,
        autopilot: autopilot,
      );
    } finally {
      _actingOnProposal = false;
      _notifyIfMounted();
    }
  }

  Future<String?> dismissInvestInterestProposal(String proposalId) async {
    _actingOnProposal = true;
    _notifyIfMounted();
    try {
      return await _proposalCoordinator.dismissInvestInterestProposal(
        proposalId,
      );
    } finally {
      _actingOnProposal = false;
      _notifyIfMounted();
    }
  }

  /// When Autopilot turns on for this chat, apply pending add-only Invest
  /// interest proposals (same rules as apply-at-send).
  Future<int> applyPendingAutopilotInvestInterest() async {
    _actingOnProposal = true;
    _notifyIfMounted();
    try {
      return await _proposalCoordinator.applyPendingAutopilotInvestInterest();
    } finally {
      _actingOnProposal = false;
      _notifyIfMounted();
    }
  }

  /// Soft strategy / cash / Mandate checks before persisting a proposal.
  ///
  /// Clears [riskApproved] and tags rationale — does not invent Confirm UX.
  Future<TradeProposal> _softValidateTradeProposal(
    TradeProposal proposal, {
    List<({String toolName, Object? output})> toolOutputs = const [],
    bool tradeJsonFromDelegation = true,
  }) async {
    if (!proposal.riskApproved ||
        proposal.side == TradeProposalSide.hold ||
        proposal.quantity <= 0) {
      return proposal;
    }
    final thread = _chats.threadFor(chatId);
    final linked = linkedPortfolioId();
    double? practiceHeld;
    double? practiceCash;
    double? quotePrice;
    if (PortfolioDescriptor.isPracticeId(linked) &&
        _portfolio.containsId(linked)) {
      final state = _portfolio.stateFor(linked);
      practiceHeld = state.holdingFor(proposal.symbol)?.shares ?? 0.0;
      practiceCash = state.cash;
      if (proposal.side == TradeProposalSide.buy) {
        try {
          final quotes = await FreshMarketDataClient.forAgentTurn(_marketData)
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

}
