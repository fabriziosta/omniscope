import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/brokers/alpaca/alpaca_exchange_client.dart';
import 'package:omniscope/data/crypto/crypto_com/crypto_com_exchange_client.dart';
import 'package:omniscope/data/crypto/crypto_exchange_registry.dart';
import 'package:omniscope/data/market/equity_data_source.dart';
import 'package:omniscope/data/market/exchange_credentials.dart';
import 'package:omniscope/data/market/yahoo_market_data_client.dart';
import 'package:omniscope/data/portfolio/portfolio_repository.dart';
import 'package:omniscope/data/settings/data_source_settings.dart';
import 'package:omniscope/data/trading/broker_exchange_registry.dart';
import 'package:omniscope/data/trading/trade_executor.dart';
import 'package:omniscope/data/venues/data_source_operations.dart';
import 'package:omniscope/data/venues/venue_kind.dart';

import 'support/fake_market_data_client.dart';
import 'support/memory_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DataSourceOperationsCatalog', () {
    test('Yahoo market provider exposes quotes/history when enabled', () {
      final enabled = DataSourceOperationsCatalog.forMarketProvider(
        source: YahooMarketDataClient.meta,
        enabled: true,
      );
      expect(enabled.enabled, isTrue);
      expect(
        enabled.availableOperations.map((o) => o.id),
        [
          DataSourceOperationId.quotes,
          DataSourceOperationId.history,
        ],
      );

      final locked = DataSourceOperationsCatalog.forMarketProvider(
        source: YahooMarketDataClient.meta,
        enabled: false,
      );
      expect(locked.availableOperations, isEmpty);
      expect(
        locked.operations.every((o) => !o.isAvailable),
        isTrue,
      );
    });

    test('Crypto.com locks buy/sell until credentials; Practice always trades',
        () async {
      final store = await memoryConfig();
      final dataSources = DataSourceSettings(store: store);
      await dataSources.load();
      final portfolio = PortfolioRepository(store: store);
      await portfolio.load();

      final lockedClient = CryptoComExchangeClient();
      final locked = DataSourceOperationsCatalog.forLiveVenue(
        client: lockedClient,
        venueKind: VenueKind.crypto,
        enabled: true,
      );
      expect(
        locked.operations
            .where((o) => o.id == DataSourceOperationId.marketBuy)
            .single
            .isAvailable,
        isFalse,
      );
      expect(
        locked.operations
            .where((o) => o.id == DataSourceOperationId.readLiveBalances)
            .single
            .isAvailable,
        isFalse,
      );

      final readyClient = CryptoComExchangeClient(
        credentials: const ExchangeCredentials(
          apiKey: 'k',
          apiSecret: 's',
        ),
      );
      final ready = DataSourceOperationsCatalog.forLiveVenue(
        client: readyClient,
        venueKind: VenueKind.crypto,
        enabled: true,
        scheduleRevalidateAvailable: true,
      );
      expect(
        ready.availableOperations.map((o) => o.id),
        containsAll([
          DataSourceOperationId.readLiveBalances,
          DataSourceOperationId.marketBuy,
          DataSourceOperationId.marketSell,
          DataSourceOperationId.scheduleBuySellRevalidate,
        ]),
      );

      final practice = DataSourceOperationsCatalog.forPracticeBook(
        portfolioId: 'practice',
        displayName: 'Practice',
        scheduleRevalidateAvailable: false,
      );
      expect(
        practice.operations
            .where((o) => o.id == DataSourceOperationId.marketBuy)
            .single
            .isAvailable,
        isTrue,
      );
      expect(
        practice.operations
            .where(
              (o) => o.id == DataSourceOperationId.scheduleBuySellRevalidate,
            )
            .single
            .isAvailable,
        isFalse,
      );

      final equity = EquityDataSourceRegistry([
        EquityDataSourceEntry(
          source: YahooMarketDataClient.meta,
          client: FakeMarketDataClient(),
        ),
      ]);
      final settingsSnaps = DataSourceOperationsCatalog.buildForSettings(
        equityRegistry: equity,
        dataSources: dataSources,
        cryptoClients: [readyClient],
        brokerClients: [AlpacaExchangeClient()],
      );
      expect(settingsSnaps.map((s) => s.sourceId), contains('yahoo'));
      expect(settingsSnaps.map((s) => s.sourceId), contains('crypto_com'));
      expect(settingsSnaps.map((s) => s.sourceId), contains('alpaca'));

      final agentSnaps = DataSourceOperationsCatalog.buildForAgents(
        portfolio: portfolio,
        tradeExecutor: RoutingTradeExecutor(
          cryptoRegistry: CryptoExchangeRegistry([readyClient]),
          brokerRegistry: BrokerExchangeRegistry.empty,
          dataSources: dataSources,
          portfolio: portfolio,
          marketData: FakeMarketDataClient(),
        ),
        dataSources: dataSources,
        cryptoClients: [readyClient],
        brokerClients: const [],
        preferredPortfolioId: 'practice',
        scheduleRevalidateAvailable: true,
      );
      expect(
        agentSnaps.any(
          (s) => s.sourceId == 'practice' && s.isPreferredAutopilotTarget,
        ),
        isTrue,
      );
      final summary = DataSourceOperationsCatalog.toAgentSummary(agentSnaps);
      expect(summary, contains('practice'));
      expect(summary, contains('defer_to_schedule'));
      expect(summary, contains('without live venue credentials'));
    });

    test('Practice-only (no live credentials) still exposes buy/sell/schedule',
        () async {
      final store = await memoryConfig();
      final dataSources = DataSourceSettings(store: store);
      await dataSources.load();
      final portfolio = PortfolioRepository(store: store);
      await portfolio.load();
      final lockedCrypto = CryptoComExchangeClient();
      final executor = RoutingTradeExecutor(
        cryptoRegistry: CryptoExchangeRegistry([lockedCrypto]),
        brokerRegistry: BrokerExchangeRegistry.empty,
        dataSources: dataSources,
        portfolio: portfolio,
        marketData: FakeMarketDataClient(),
      );

      expect(executor.canTrade, isTrue);
      expect(executor.liveVenues, isEmpty);
      expect(executor.tradableVenues.every((v) => v.isPractice), isTrue);

      final snaps = DataSourceOperationsCatalog.buildForAgents(
        portfolio: portfolio,
        tradeExecutor: executor,
        dataSources: dataSources,
        cryptoClients: [lockedCrypto],
        brokerClients: const [],
        preferredPortfolioId: portfolio.primaryId,
        scheduleRevalidateAvailable: true,
      );
      final practice = snaps.firstWhere(
        (s) => s.kind == DataSourceOperationsKind.practice,
      );
      expect(
        practice.availableOperations.map((o) => o.id),
        containsAll([
          DataSourceOperationId.marketBuy,
          DataSourceOperationId.marketSell,
          DataSourceOperationId.scheduleBuySellRevalidate,
        ]),
      );
      final lockedLive = snaps.firstWhere((s) => s.sourceId == 'crypto_com');
      expect(
        lockedLive.operations
            .where((o) => o.id == DataSourceOperationId.marketBuy)
            .single
            .isAvailable,
        isFalse,
      );
      final summary = DataSourceOperationsCatalog.toAgentSummary(snaps);
      expect(summary, contains('Practice books always support'));
      expect(summary, contains('Do not block buy/sell/schedule intents'));
      expect(summary, contains('linked Autopilot portfolio'));
      expect(summary, contains('marketBuy(locked)'));
    });
  });
}
