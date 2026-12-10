import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../../data/agents/agent_activity_repository.dart';
import '../../data/agents/agent_app_settings.dart';
import '../../data/agents/agent_chat_repository.dart';
import '../../data/agents/agent_memory_repository.dart';
import '../../data/agents/agents_repository.dart';
import '../../data/agents/genkit/genkit_agent_runner.dart';
import '../../data/agents/invest_interest_proposal_repository.dart';
import '../../data/agents/llm_runtime_settings.dart';
import '../../data/agents/trade_proposal_repository.dart';
import '../../data/crypto/crypto_exchange_registry.dart';
import '../../data/market/market_data_client.dart';
import '../../data/portfolio/portfolio_repository.dart';
import '../../data/portfolio/portfolio_settings_repository.dart';
import '../../data/settings/data_source_settings.dart';
import '../../data/settings/env_secrets_repository.dart';
import '../../data/settings/favorites_repository.dart';
import '../../data/trading/broker_exchange_registry.dart';
import '../../data/trading/trade_executor.dart';
import 'agent_chat_controller.dart';
import 'agent_schedule_coordinator.dart';

/// Shared [AgentChatController] wiring for the chat screen and Schedule batches.
abstract final class AgentChatControllerFactory {
  static AgentChatController create({
    required String chatId,
    required AgentsRepository agents,
    required AgentChatRepository chats,
    required MarketDataClient marketData,
    required GenkitAgentRunner agentRunner,
    required TradeExecutor tradeExecutor,
    required TradeProposalRepository proposals,
    required AgentActivityRepository activity,
    required CryptoExchangeRegistry cryptoRegistry,
    required BrokerExchangeRegistry brokerRegistry,
    required DataSourceSettings dataSources,
    required PortfolioRepository portfolio,
    required PortfolioSettingsRepository portfolioSettings,
    required EnvSecretsRepository secrets,
    required LlmRuntimeSettings llmRuntime,
    required AgentAppSettings appSettings,
    FavoritesRepository? favorites,
    AgentMemoryRepository? agentMemory,
    InvestInterestProposalRepository? investInterestProposals,
    bool Function()? scheduleInFlight,
  }) {
    return AgentChatController(
      chatId: chatId,
      agents: agents,
      chats: chats,
      marketData: marketData,
      agentRunner: agentRunner,
      tradeExecutor: tradeExecutor,
      proposals: proposals,
      activity: activity,
      cryptoRegistry: cryptoRegistry,
      brokerRegistry: brokerRegistry,
      dataSources: dataSources,
      portfolio: portfolio,
      portfolioSettings: portfolioSettings,
      secrets: secrets,
      llmRuntime: llmRuntime,
      appSettings: appSettings,
      favorites: favorites,
      agentMemory: agentMemory,
      investInterestProposals: investInterestProposals,
      scheduleInFlight: scheduleInFlight,
    );
  }

  /// Chat screen: reads deps from [context] and wires Schedule in-flight.
  static AgentChatController fromContext(
    BuildContext context, {
    required String chatId,
  }) {
    final schedule = context.read<AgentScheduleCoordinator>();
    return create(
      chatId: chatId,
      agents: context.read<AgentsRepository>(),
      chats: context.read<AgentChatRepository>(),
      marketData: context.read<MarketDataClient>(),
      agentRunner: context.read<GenkitAgentRunner>(),
      tradeExecutor: context.read<TradeExecutor>(),
      proposals: context.read<TradeProposalRepository>(),
      activity: context.read<AgentActivityRepository>(),
      cryptoRegistry: context.read<CryptoExchangeRegistry>(),
      brokerRegistry: context.read<BrokerExchangeRegistry>(),
      dataSources: context.read<DataSourceSettings>(),
      portfolio: context.read<PortfolioRepository>(),
      portfolioSettings: context.read<PortfolioSettingsRepository>(),
      secrets: context.read<EnvSecretsRepository>(),
      llmRuntime: context.read<LlmRuntimeSettings>(),
      appSettings: context.read<AgentAppSettings>(),
      favorites: context.read<FavoritesRepository>(),
      agentMemory: context.read<AgentMemoryRepository>(),
      investInterestProposals:
          context.read<InvestInterestProposalRepository>(),
      scheduleInFlight: () => schedule.isInFlightFor(chatId),
    );
  }
}
