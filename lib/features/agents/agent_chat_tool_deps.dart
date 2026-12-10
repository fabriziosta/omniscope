import '../../data/agents/agent_activity.dart';
import '../../data/agents/agent_activity_repository.dart';
import '../../data/agents/agent_app_settings.dart';
import '../../data/agents/agent_chat_repository.dart';
import '../../data/agents/agent_fleet_status.dart';
import '../../data/agents/agent_memory.dart';
import '../../data/agents/agent_memory_repository.dart';
import '../../data/agents/agent_pnl_service.dart';
import '../../data/agents/chat_operation.dart';
import '../../data/agents/genkit/omniscope_agent_tools.dart';
import '../../data/agents/invest_interest_proposal.dart';
import '../../data/agents/invest_interest_proposal_actions.dart';
import '../../data/agents/invest_interest_proposal_repository.dart';
import '../../data/agents/trade_proposal_repository.dart';
import '../../data/crypto/crypto_exchange_registry.dart';
import '../../data/market/market_data_client.dart';
import '../../data/portfolio/portfolio_repository.dart';
import '../../data/portfolio/portfolio_settings_repository.dart';
import '../../data/settings/data_source_settings.dart';
import '../../data/settings/favorites_repository.dart';
import '../../data/trading/broker_exchange_registry.dart';
import '../../data/trading/trade_executor.dart';
import '../../data/venues/data_source_operations.dart';
import '../../data/venues/live_venue_capabilities.dart';

/// Mutable holder so [proposeInvestInterest] can stamp the proposal mid-turn.
class AgentChatPendingInvestInterest {
  InvestInterestProposal? value;
}

/// Builds [OmniscopeAgentToolDeps] for one Genkit chat turn.
abstract final class AgentChatToolDepsBuilder {
  static OmniscopeAgentToolDeps build({
    required String chatId,
    required MarketDataClient turnMarket,
    required AgentChatRepository chats,
    required PortfolioRepository portfolio,
    required PortfolioSettingsRepository portfolioSettings,
    required TradeProposalRepository proposals,
    required AgentActivityRepository activity,
    required TradeExecutor tradeExecutor,
    required CryptoExchangeRegistry cryptoRegistry,
    required BrokerExchangeRegistry brokerRegistry,
    required DataSourceSettings dataSources,
    required AgentAppSettings appSettings,
    required String? preferredPortfolioId,
    required String Function(String id) portfolioDisplayName,
    required LiveVenueCapabilities? liveVenue,
    required String? symbolHint,
    required String? activityRoleId,
    required FavoritesRepository? favorites,
    required AgentMemoryRepository? agentMemory,
    required InvestInterestProposalRepository? investInterestProposals,
    required AgentChatPendingInvestInterest pendingInvestInterest,
    required Future<void> Function(InvestInterestProposal proposal)
        pinFocusFromInvestInterest,
    required bool Function()? scheduleInFlight,
  }) {
    final thread = chats.threadFor(chatId);
    final chatAutopilot = thread.autopilotEnabled;
    final chatMemory = thread.memoryEnabled;
    final memoryRepo = chatMemory ? agentMemory : null;
    final hint = symbolHint?.trim();

    final preferredPracticeId = () {
      final pref = preferredPortfolioId?.trim();
      if (pref != null && pref.isNotEmpty && portfolio.containsId(pref)) {
        return pref;
      }
      return portfolio.primaryId;
    }();

    return OmniscopeAgentToolDeps(
      marketData: turnMarket,
      practice: portfolio.stateFor(preferredPracticeId),
      practiceFor: (id) =>
          portfolio.containsId(id) ? portfolio.stateFor(id) : null,
      practiceDisplayNameFor: portfolio.displayNameFor,
      liveVenue: liveVenue,
      symbolHint: hint,
      investInterestSymbols: favorites?.investInterestSymbols ?? const [],
      focusSymbols: thread.focusSymbols,
      mandate: thread.mandate,
      diversificationForPortfolio: portfolioSettings.settingsFor,
      preferredPortfolioId: preferredPortfolioId,
      preferredPortfolioDisplayName: () {
        final id = preferredPortfolioId?.trim();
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
            threads: chats.threads,
            app: appSettings,
            tradeProposals: proposals.proposals,
            investInterestProposals:
                investInterestProposals?.proposals ?? const [],
            mandate: thread.mandate,
            now: DateTime.now().toUtc(),
            scheduleRunning: scheduleInFlight?.call() ?? false,
            currentChatId: chatId,
          ).toAgentSummary(),
      pinChatSymbols: (symbols) => chats.pinFocusSymbols(chatId, symbols),
      unpinChatSymbols: (symbols) async {
        final next = await chats.unpinFocusSymbols(chatId, symbols);
        return next.focusSymbols;
      },
      tradeProposals: proposals.proposals,
      chatId: chatId,
      contextSummary: thread.contextSummary.trim().isEmpty
          ? null
          : thread.contextSummary.trim(),
      pendingOrdersSummary: AgentPnlService.formatPendingOrders(
        proposals: proposals.proposals,
        chatId: chatId,
      ),
      getDataSourceOperations: () {
        final live = chats.threadFor(chatId);
        final scheduleRevalidate = live.scheduleEnabled &&
            live.operation == ChatOperation.investing;
        return DataSourceOperationsCatalog.buildForAgents(
          portfolio: portfolio,
          tradeExecutor: tradeExecutor,
          dataSources: dataSources,
          cryptoClients: cryptoRegistry.exchanges,
          brokerClients: brokerRegistry.brokers,
          preferredPortfolioId: preferredPortfolioId,
          scheduleRevalidateAvailable: scheduleRevalidate,
        );
      },
      proposeInvestInterest: investInterestProposals != null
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
              await investInterestProposals.upsert(proposal);
              pendingInvestInterest.value = proposal;
              await pinFocusFromInvestInterest(proposal);
              await activity.add(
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
                  chats.threadFor(chatId).autopilotEnabled &&
                      InvestInterestProposalActions.isAutopilotAddOnlyEligible(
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
  }
}
