import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/crypto/crypto_com/crypto_com_exchange_client.dart';
import 'package:omniscope/data/crypto/crypto_exchange.dart';
import 'package:omniscope/data/crypto/crypto_exchange_client.dart';
import 'package:omniscope/data/crypto/crypto_exchange_registry.dart';
import 'package:omniscope/data/crypto/exchange_portfolio.dart';
import 'package:omniscope/data/market/models.dart';
import 'package:omniscope/data/portfolio/portfolio_catalog.dart';
import 'package:omniscope/data/portfolio/portfolio_settings_repository.dart';
import 'package:omniscope/data/portfolio/practice_book.dart';
import 'package:omniscope/data/settings/data_source_settings.dart';
import 'package:omniscope/data/trading/order_models.dart';

import 'support/fake_live_venue.dart';
import 'support/memory_config.dart';

class _ReadyLiveClient with FakeCryptoLiveVenue implements CryptoExchangeClient {
  @override
  final CryptoExchange exchange = CryptoComExchangeClient.meta;

  @override
  bool get supportsLivePortfolio => true;

  @override
  bool get canFetchPortfolio => true;

  @override
  bool handlesSymbol(String symbol) => false;

  @override
  Future<List<Candle>> getHistory(
    String symbol, {
    required String range,
    required String interval,
  }) async =>
      const [];

  @override
  Future<List<Quote>> getQuotes(List<String> symbols) async => const [];

  @override
  Future<List<String>> browseSymbols() async => exchange.defaultSymbols;

  @override
  Future<ExchangePortfolioSnapshot> fetchPortfolio() async =>
      const ExchangePortfolioSnapshot(
        exchangeId: 'crypto_com',
        exchangeName: 'Crypto.com',
        balances: [],
        totalValue: 0,
      );

  @override
  bool get supportsLiveTrading => false;

  @override
  bool get canPlaceOrders => false;

  @override
  Future<OrderResult> placeOrder(OrderRequest request) async =>
      const OrderResult.fail('not supported');

  @override
  Future<OrderResult> cancelOrder(String orderId) async =>
      const OrderResult.fail('not supported');

  @override
  Future<OrderResult> getOrder(String orderId) async =>
      const OrderResult.fail('not supported');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('nicknames overlay live catalog display names', () async {
    final store = await memoryConfig();
    final dataSources = DataSourceSettings(store: store);
    await dataSources.load();
    final settings = PortfolioSettingsRepository(store: store);
    await settings.load();

    final venueId = CryptoComExchangeClient.meta.id;
    await settings.setNickname(venueId, 'Main crypto');
    expect(settings.nicknameFor(venueId), 'Main crypto');
    expect(settings.displayNameFor(venueId, 'Crypto.com'), 'Main crypto');

    final listed = PortfolioCatalog.list(
      registry: CryptoExchangeRegistry([_ReadyLiveClient()]),
      dataSources: dataSources,
      practiceBooks: [
        PracticeBook.legacyDefault(),
      ],
      nicknames: settings.nicknames,
    );

    expect(listed, hasLength(2));
    expect(listed[0].displayName, 'Practice');
    expect(listed[1].id, venueId);
    expect(listed[1].displayName, 'Main crypto');

    await settings.setNickname(venueId, null);
    expect(settings.nicknameFor(venueId), isNull);
  });
}
