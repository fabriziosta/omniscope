import 'package:flutter/widgets.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'core/app_error_controller.dart';
import 'core/app_error_handling.dart';
import 'core/shell_navigation.dart';
import 'data/agents/agent_activity_repository.dart';
import 'data/agents/agent_app_settings.dart';
import 'data/agents/agent_chat_repository.dart';
import 'data/agents/agent_memory_repository.dart';
import 'data/agents/agents_repository.dart';
import 'data/agents/android_background_schedule.dart';
import 'data/agents/genkit/genkit_agent_runner.dart';
import 'data/agents/invest_interest_proposal_repository.dart';
import 'data/agents/llm_connection_status_store.dart';
import 'data/agents/llm_runtime_settings.dart';
import 'data/agents/trade_proposal_repository.dart';
import 'data/crypto/crypto_exchange_registry.dart';
import 'data/market/equity_data_source.dart';
import 'data/market/market_data_client.dart';
import 'data/notifications/app_notification_repository.dart';
import 'data/notifications/os_notification_bridge.dart';
import 'data/portfolio/portfolio_repository.dart';
import 'data/portfolio/portfolio_settings_repository.dart';
import 'data/runtime/omniscope_runtime.dart';
import 'data/settings/data_source_settings.dart';
import 'data/settings/display_settings.dart';
import 'data/settings/env_secrets_repository.dart';
import 'data/settings/favorites_repository.dart';
import 'data/settings/theme_settings.dart';
import 'data/settings/user_config_store.dart';
import 'data/trading/broker_exchange_registry.dart';
import 'data/trading/trade_executor.dart';
import 'data/venues/venue_catalog.dart';
import 'features/agents/agent_schedule_coordinator.dart';

Future<void> main() async {
  final widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
  FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);

  final navigatorKey = GlobalKey<NavigatorState>();
  final appErrors = AppErrorController(navigatorKey: navigatorKey);
  installAppErrorHandling(appErrors);

  await AndroidBackgroundSchedule.ensureInitialized();
  await OsNotificationBridge.instance.ensureInitialized();

  final runtime = await OmniscopeRuntime.bootstrap();
  runtime.appNotifications.osBridge = OsNotificationBridge.instance;

  final llmConnectionStatus = LlmConnectionStatusStore();

  if (AndroidBackgroundSchedule.isSupported) {
    await AndroidBackgroundSchedule.syncRegistration(
      anyScheduleEnabled: runtime.agentChats.scheduleEnabledCount > 0,
    );
  }

  FlutterNativeSplash.remove();
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<UserConfigStore>.value(value: runtime.config),
        Provider<MarketDataClient>.value(value: runtime.marketData),
        Provider<EquityDataSourceRegistry>.value(
          value: runtime.equitiesRegistry,
        ),
        Provider<VenueCatalog>.value(value: runtime.venues),
        Provider<CryptoExchangeRegistry>.value(value: runtime.cryptoRegistry),
        Provider<BrokerExchangeRegistry>.value(value: runtime.brokerRegistry),
        Provider<TradeExecutor>.value(value: runtime.tradeExecutor),
        ChangeNotifierProvider<EnvSecretsRepository>.value(
          value: runtime.envSecrets,
        ),
        ChangeNotifierProvider<FavoritesRepository>.value(
          value: runtime.favorites,
        ),
        ChangeNotifierProvider<PortfolioRepository>.value(
          value: runtime.portfolio,
        ),
        ChangeNotifierProvider<PortfolioSettingsRepository>.value(
          value: runtime.portfolioSettings,
        ),
        ChangeNotifierProvider<AgentsRepository>.value(value: runtime.agents),
        ChangeNotifierProvider<LlmRuntimeSettings>.value(
          value: runtime.llmRuntime,
        ),
        ChangeNotifierProvider<LlmConnectionStatusStore>.value(
          value: llmConnectionStatus,
        ),
        ChangeNotifierProvider<AgentAppSettings>.value(value: runtime.agentApp),
        ChangeNotifierProvider<AgentChatRepository>.value(
          value: runtime.agentChats,
        ),
        ChangeNotifierProvider<AgentMemoryRepository>.value(
          value: runtime.agentMemory,
        ),
        ChangeNotifierProvider<TradeProposalRepository>.value(
          value: runtime.tradeProposals,
        ),
        ChangeNotifierProvider<InvestInterestProposalRepository>.value(
          value: runtime.investInterestProposals,
        ),
        ChangeNotifierProvider<AgentActivityRepository>.value(
          value: runtime.agentActivity,
        ),
        ChangeNotifierProvider<AppNotificationRepository>.value(
          value: runtime.appNotifications,
        ),
        Provider<GenkitAgentRunner>.value(value: runtime.agentRunner),
        ChangeNotifierProvider<ThemeSettings>.value(
          value: runtime.themeSettings,
        ),
        ChangeNotifierProvider<DisplaySettings>.value(
          value: runtime.displaySettings,
        ),
        ChangeNotifierProvider<DataSourceSettings>.value(
          value: runtime.dataSourceSettings,
        ),
        ChangeNotifierProvider<AppErrorController>.value(value: appErrors),
        ChangeNotifierProvider<ShellNavigationController>(
          create: (_) => ShellNavigationController(),
        ),
        ChangeNotifierProvider<AgentScheduleCoordinator>.value(
          value: runtime.agentSchedule,
        ),
      ],
      child: OmniscopeApp(navigatorKey: navigatorKey),
    ),
  );
}
