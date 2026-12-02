import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/portfolio/models.dart';
import 'package:omniscope/data/portfolio/portfolio_catalog.dart';
import 'package:omniscope/data/portfolio/portfolio_repository.dart';
import 'package:omniscope/data/settings/user_config_keys.dart';

import 'support/memory_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('defaults starting cash to 10000 and reset restores it', () async {
    final store = await memoryConfig();
    final repo = PortfolioRepository(store: store);
    await repo.load();
    expect(repo.startingCash, PortfolioState.defaultStartingCash);
    expect(repo.state.cash, PortfolioState.defaultStartingCash);
    expect(repo.primaryId, PortfolioDescriptor.practiceId);

    final buy = await repo.buy(
      portfolioId: repo.primaryId,
      symbol: 'AAPL',
      shares: 1,
      price: 100,
    );
    expect(buy.success, isTrue);
    expect(repo.state.cash, lessThan(PortfolioState.defaultStartingCash));
    expect(repo.state.holdings, isNotEmpty);

    await repo.reset(repo.primaryId);
    expect(repo.state.cash, PortfolioState.defaultStartingCash);
    expect(repo.state.holdings, isEmpty);
  });

  test('setStartingCash persists and applies on reset only', () async {
    final store = await memoryConfig();
    final repo = PortfolioRepository(store: store);
    await repo.load();

    await repo.buy(
      portfolioId: repo.primaryId,
      symbol: 'AAPL',
      shares: 1,
      price: 50,
    );
    final cashBefore = repo.state.cash;
    await repo.setStartingCash(repo.primaryId, 25000);
    expect(repo.startingCash, 25000);
    expect(repo.state.cash, cashBefore);
    expect(repo.state.holdings, isNotEmpty);

    await repo.reset(repo.primaryId);
    expect(repo.state.cash, 25000);
    expect(repo.state.holdings, isEmpty);

    final again = PortfolioRepository(store: store);
    await again.load();
    expect(again.startingCash, 25000);
  });

  test('Practice allows fractional BTC when cash cannot cover a whole coin',
      () async {
    final store = await memoryConfig();
    final repo = PortfolioRepository(store: store);
    await repo.load();
    expect(repo.state.cash, PortfolioState.defaultStartingCash);

    const btcPrice = 90000.0;
    final whole = await repo.buy(
      portfolioId: repo.primaryId,
      symbol: 'BTC_USD',
      shares: 1,
      price: btcPrice,
    );
    expect(whole.success, isFalse);
    expect(whole.error, contains('Not enough cash'));
    expect(repo.state.holdings, isEmpty);
    expect(repo.state.cash, PortfolioState.defaultStartingCash);

    final fractional = await repo.buy(
      portfolioId: repo.primaryId,
      symbol: 'BTC_USD',
      shares: 0.01,
      price: btcPrice,
    );
    expect(fractional.success, isTrue);
    expect(repo.state.holdings, hasLength(1));
    expect(repo.state.holdings.single.symbol, 'BTC_USD');
    expect(repo.state.holdings.single.shares, closeTo(0.01, 1e-9));
    expect(
      repo.state.cash,
      closeTo(PortfolioState.defaultStartingCash - 900, 1e-6),
    );
  });

  test('migrates legacy flat paperPortfolio into byId.practice', () async {
    final store = await memoryConfig();
    await store.setSlice(UserConfigKeys.paperPortfolio, {
      'cash': 8000.0,
      'holdings': [
        {'symbol': 'AAPL', 'shares': 2.0, 'avgCost': 100.0},
      ],
      'startingCash': 12000.0,
    });
    final repo = PortfolioRepository(store: store);
    await repo.load();
    expect(repo.books, hasLength(1));
    expect(repo.primaryId, PortfolioDescriptor.practiceId);
    expect(repo.state.cash, 8000);
    expect(repo.state.holdings, hasLength(1));
    expect(repo.startingCash, 12000);

    final persisted = store.getSlice(UserConfigKeys.paperPortfolio) as Map;
    expect(persisted['byId'], isA<Map>());
    expect(persisted['order'], ['practice']);
  });

  test('create rename delete respect cap and keep at least one', () async {
    final store = await memoryConfig();
    final repo = PortfolioRepository(store: store);
    await repo.load();

    final second = await repo.create(displayName: 'Aggressive');
    expect(second, isNotNull);
    expect(repo.books, hasLength(2));
    expect(second!.displayName, 'Aggressive');

    await repo.rename(second.id, 'Growth');
    expect(repo.bookFor(second.id)!.displayName, 'Growth');

    for (var i = repo.books.length;
        i < PracticePortfolioStore.maxPracticePortfolios;
        i++) {
      expect(await repo.create(), isNotNull);
    }
    expect(repo.canCreate, isFalse);
    expect(await repo.create(), isNull);

    expect(await repo.delete(repo.primaryId), isNotNull);
    while (repo.canDelete) {
      expect(await repo.delete(repo.order.last), isNotNull);
    }
    expect(repo.books, hasLength(1));
    expect(await repo.delete(repo.primaryId), isNull);
  });
}
