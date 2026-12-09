import '../agents/agent_activity_repository.dart';
import '../agents/agent_app_settings.dart';
import '../agents/agent_chat_repository.dart';
import '../agents/agent_memory_repository.dart';
import '../agents/agent_role_catalog.dart';
import '../agents/agents_repository.dart';
import '../agents/genkit/genkit_agent_runner.dart';
import '../agents/invest_interest_proposal_repository.dart';
import '../agents/llm_model_catalog.dart';
import '../agents/llm_model_router.dart';
import '../agents/llm_runtime_settings.dart';
import '../agents/trade_proposal_repository.dart';
import '../crypto/crypto_exchange_registry.dart';
import '../market/caching_market_data_client.dart';
import '../market/equity_data_source.dart';
import '../market/exchange_credentials.dart';
import '../market/market_data_client.dart';
import '../market/routing_market_data_client.dart';
import '../market/yahoo_market_data_client.dart';
import '../notifications/app_notification_repository.dart';
import '../portfolio/portfolio_repository.dart';
import '../portfolio/portfolio_settings_repository.dart';
import '../settings/data_source_settings.dart';
import '../settings/display_settings.dart';
import '../settings/env_secrets_repository.dart';
import '../settings/favorites_repository.dart';
import '../settings/theme_settings.dart';
import '../settings/user_config_bootstrap.dart';
import '../settings/user_config_store.dart';
import '../trading/broker_exchange_registry.dart';
import '../trading/trade_executor.dart';
import '../venues/venue_catalog.dart';
import '../../features/agents/agent_schedule_coordinator.dart';

/// Shared service graph for UI [main] and Android headless Schedule ticks.
class OmniscopeRuntime {
  OmniscopeRuntime._({
    required this.config,
    required this.agentRoles,
    required this.llmModels,
    required this.portfolio,
    required this.portfolioSettings,
    required this.themeSettings,
    required this.displaySettings,
    required this.dataSourceSettings,
    required this.favorites,
    required this.agents,
    required this.llmRuntime,
    required this.agentApp,
    required this.agentMemory,
    required this.tradeProposals,
    required this.investInterestProposals,
    required this.agentActivity,
    required this.appNotifications,
    required this.agentChats,
    required this.agentRunner,
    required this.envSecrets,
    required this.venues,
    required this.equitiesRegistry,
    required this.cryptoRegistry,
    required this.brokerRegistry,
    required this.marketData,
    required this.tradeExecutor,
    required this.agentSchedule,
  });

  final UserConfigStore config;
  final AgentRoleCatalog agentRoles;
  final LlmModelCatalog llmModels;
  final PortfolioRepository portfolio;
  final PortfolioSettingsRepository portfolioSettings;
  final ThemeSettings themeSettings;
  final DisplaySettings displaySettings;
  final DataSourceSettings dataSourceSettings;
  final FavoritesRepository favorites;
  final AgentsRepository agents;
  final LlmRuntimeSettings llmRuntime;
  final AgentAppSettings agentApp;
  final AgentMemoryRepository agentMemory;
  final TradeProposalRepository tradeProposals;
  final InvestInterestProposalRepository investInterestProposals;
  final AgentActivityRepository agentActivity;
  final AppNotificationRepository appNotifications;
  final AgentChatRepository agentChats;
  final GenkitAgentRunner agentRunner;
  final EnvSecretsRepository envSecrets;
  final VenueCatalog venues;
  final EquityDataSourceRegistry equitiesRegistry;
  final CryptoExchangeRegistry cryptoRegistry;
  final BrokerExchangeRegistry brokerRegistry;
  final MarketDataClient marketData;
  final TradeExecutor tradeExecutor;
  final AgentScheduleCoordinator agentSchedule;

  /// Loads config + agent/market graph.
  ///
  /// [persistDebounce] — headless WorkManager should pass [Duration.zero] so
  /// mutations flush before the isolate exits.
  static Future<OmniscopeRuntime> bootstrap({
    Duration? persistDebounce,
    bool syncConfigureAgentsReminder = true,
  }) async {
    final config = UserConfigStore(
      persistDebounce: persistDebounce,
    );

    late final AgentRoleCatalog agentRoles;
    late final LlmModelCatalog llmModels;
    await Future.wait([
      config.load(),
      AgentRoleCatalog.load().then((v) => agentRoles = v),
      LlmModelCatalog.load().then((v) => llmModels = v),
    ]);

    final portfolio = PortfolioRepository(store: config);
    final portfolioSettings = PortfolioSettingsRepository(store: config);
    final themeSettings = ThemeSettings(store: config);
    final displaySettings = DisplaySettings(store: config);
    final dataSourceSettings = DataSourceSettings(store: config);
    final favorites = FavoritesRepository(store: config);
    final agents = AgentsRepository(store: config, roleCatalog: agentRoles);
    final llmRuntime = LlmRuntimeSettings(store: config);
    final agentApp = AgentAppSettings(store: config);
    final agentMemory = AgentMemoryRepository(store: config);
    final tradeProposals = TradeProposalRepository(store: config);
    final investInterestProposals =
        InvestInterestProposalRepository(store: config);
    final agentActivity = AgentActivityRepository(store: config);
    final appNotifications = AppNotificationRepository(store: config);

    await Future.wait([
      portfolio.load(),
      portfolioSettings.load(),
      themeSettings.load(),
      displaySettings.load(),
      dataSourceSettings.load(),
      favorites.load(),
      agents.load(roleCatalog: agentRoles),
      llmRuntime.load(),
      agentApp.load(),
      agentMemory.load(),
      tradeProposals.load(),
      investInterestProposals.load(),
      agentActivity.load(),
      appNotifications.load(),
    ]);

    final agentChats = AgentChatRepository(
      store: config,
      appSettings: agentApp,
    );
    await agentChats.load();
    await UserConfigBootstrap.runChatAndLlmMigrations(
      config: config,
      agents: agents,
      llmRuntime: llmRuntime,
      agentApp: agentApp,
      chats: agentChats,
      llmModels: llmModels,
    );

    final agentRunner = GenkitAgentRunner();

    ExchangeCredentialsConfig.defaultExchangeIds =
        VenueCatalog.knownCredentialVenueIds;

    late final VenueCatalog venues;
    final envSecrets = EnvSecretsRepository(
      store: config,
      onExchangeCredentialsChanged: (exchangeId, credentials) {
        venues.applyCredentials(exchangeId, credentials);
      },
    );
    await envSecrets.load();

    if (syncConfigureAgentsReminder) {
      void sync() {
        appNotifications.setConfigureAgentsNeeded(
          !LlmModelRouter.hasAnyEndpoint(
            runtime: llmRuntime,
            keys: envSecrets.llmKeys,
          ),
        );
      }

      envSecrets.addListener(sync);
      llmRuntime.addListener(sync);
      sync();
    }

    final equitiesRegistry = EquityDataSourceRegistry([
      EquityDataSourceEntry(
        source: YahooMarketDataClient.meta,
        client: YahooMarketDataClient(),
      ),
    ]);

    venues = VenueCatalog.build(
      credentialsFor: envSecrets.exchangeCredentialsFor,
    );
    final cryptoRegistry = venues.cryptoRegistry;
    final brokerRegistry = venues.brokerRegistry;

    final MarketDataClient marketData = CachingMarketDataClient(
      RoutingMarketDataClient(
        equitiesRegistry: equitiesRegistry,
        cryptoRegistry: cryptoRegistry,
        dataSources: dataSourceSettings,
      ),
    );

    final TradeExecutor tradeExecutor = RoutingTradeExecutor(
      cryptoRegistry: cryptoRegistry,
      brokerRegistry: brokerRegistry,
      dataSources: dataSourceSettings,
      portfolio: portfolio,
      marketData: marketData,
      portfolioSettings: portfolioSettings,
    );

    final agentSchedule = AgentScheduleCoordinator(
      agents: agents,
      chats: agentChats,
      marketData: marketData,
      agentRunner: agentRunner,
      tradeExecutor: tradeExecutor,
      proposals: tradeProposals,
      activity: agentActivity,
      notifications: appNotifications,
      cryptoRegistry: cryptoRegistry,
      brokerRegistry: brokerRegistry,
      dataSources: dataSourceSettings,
      portfolio: portfolio,
      portfolioSettings: portfolioSettings,
      favorites: favorites,
      secrets: envSecrets,
      llmRuntime: llmRuntime,
      appSettings: agentApp,
      agentMemory: agentMemory,
      investInterestProposals: investInterestProposals,
    );

    return OmniscopeRuntime._(
      config: config,
      agentRoles: agentRoles,
      llmModels: llmModels,
      portfolio: portfolio,
      portfolioSettings: portfolioSettings,
      themeSettings: themeSettings,
      displaySettings: displaySettings,
      dataSourceSettings: dataSourceSettings,
      favorites: favorites,
      agents: agents,
      llmRuntime: llmRuntime,
      agentApp: agentApp,
      agentMemory: agentMemory,
      tradeProposals: tradeProposals,
      investInterestProposals: investInterestProposals,
      agentActivity: agentActivity,
      appNotifications: appNotifications,
      agentChats: agentChats,
      agentRunner: agentRunner,
      envSecrets: envSecrets,
      venues: venues,
      equitiesRegistry: equitiesRegistry,
      cryptoRegistry: cryptoRegistry,
      brokerRegistry: brokerRegistry,
      marketData: marketData,
      tradeExecutor: tradeExecutor,
      agentSchedule: agentSchedule,
    );
  }

  Future<void> flushAndDisposeSchedule() async {
    agentSchedule.dispose();
    await config.flushPersist();
  }
}
