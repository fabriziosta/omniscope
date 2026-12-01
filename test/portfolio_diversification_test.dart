import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/agents/trade_proposal.dart';
import 'package:omniscope/data/portfolio/models.dart';
import 'package:omniscope/data/portfolio/portfolio_allocation.dart';
import 'package:omniscope/data/portfolio/portfolio_diversification_evaluator.dart';
import 'package:omniscope/data/portfolio/portfolio_diversification_settings.dart';
import 'package:omniscope/data/venues/exchange_portfolio.dart';

void main() {
  group('PortfolioDiversificationSettings', () {
    test('defaults and clamp', () {
      expect(
        PortfolioDiversificationSettings.defaults.maxSinglePositionWeightPct,
        25,
      );
      expect(PortfolioDiversificationSettings.defaults.minCashWeightPct, 5);
      expect(PortfolioDiversificationSettings.defaults.maxHoldingsCount, 15);

      final clamped = const PortfolioDiversificationSettings(
        maxSinglePositionWeightPct: 200,
        minCashWeightPct: -5,
        maxHoldingsCount: 0,
      ).clamped();
      expect(clamped.maxSinglePositionWeightPct, 100);
      expect(clamped.minCashWeightPct, 0);
      expect(clamped.maxHoldingsCount, 1);
    });

    test('fromJson fills missing with defaults', () {
      final parsed = PortfolioDiversificationSettings.fromJson({});
      expect(parsed, PortfolioDiversificationSettings.defaults);
    });
  });

  group('PortfolioAllocation', () {
    test('fromPractice builds cash + holding weights', () {
      final allocation = PortfolioAllocation.fromPractice(
        state: const PortfolioState(
          cash: 5000,
          holdings: [
            Holding(symbol: 'AAPL', shares: 10, avgCost: 100),
            Holding(symbol: 'MSFT', shares: 5, avgCost: 200),
          ],
        ),
        lastPrices: const {'AAPL': 100, 'MSFT': 200},
      );
      expect(allocation.totalValue, 7000);
      expect(allocation.cashWeight, closeTo(5000 / 7000, 1e-9));
      expect(allocation.weightFor('AAPL'), closeTo(1000 / 7000, 1e-9));
      expect(allocation.holdingsCount, 2);
    });

    test('displaySlices caps with Other', () {
      final positions = <String, double>{
        for (var i = 0; i < 10; i++) 'S$i': (10 - i) * 100.0,
      };
      final allocation = PortfolioAllocation(
        cashValue: 100,
        holdingsValue: positions.values.fold(0.0, (a, b) => a + b),
        totalValue: 100 + positions.values.fold(0.0, (a, b) => a + b),
        positions: positions,
      );
      final slices = allocation.displaySlices(maxSlices: 8);
      expect(slices.first.isCash, isTrue);
      expect(slices.last.label, 'Other');
      expect(slices.length, 8);
    });

    test('fromLive separates currency cash', () {
      final allocation = PortfolioAllocation.fromLive(
        const ExchangePortfolioSnapshot(
          exchangeId: 'crypto_com',
          exchangeName: 'Crypto.com',
          currency: 'USD',
          availableValue: 2000,
          totalValue: 5000,
          balances: [
            ExchangeBalance(asset: 'USD', quantity: 2000, marketValue: 2000),
            ExchangeBalance(asset: 'BTC', quantity: 0.05, marketValue: 3000),
          ],
        ),
      );
      expect(allocation.cashValue, 2000);
      expect(allocation.positions['BTC'], 3000);
      expect(allocation.weightFor('BTC'), closeTo(0.6, 1e-9));
    });
  });

  group('PortfolioDiversificationEvaluator', () {
    final settings = const PortfolioDiversificationSettings(
      maxSinglePositionWeightPct: 25,
      minCashWeightPct: 10,
      maxHoldingsCount: 2,
    );

    PortfolioAllocation book({
      double cash = 8000,
      Map<String, double> positions = const {'AAPL': 2000},
    }) {
      final holdings = positions.values.fold(0.0, (a, b) => a + b);
      return PortfolioAllocation(
        cashValue: cash,
        holdingsValue: holdings,
        totalValue: cash + holdings,
        positions: positions,
      );
    }

    test('blocks buy that exceeds max position weight', () {
      final err = PortfolioDiversificationEvaluator.evaluate(
        settings: settings,
        current: book(),
        symbol: 'AAPL',
        side: TradeProposalSide.buy,
        quantity: 40,
        price: 100,
      );
      expect(err, contains('Position AAPL'));
    });

    test('blocks buy that breaches min cash', () {
      final err = PortfolioDiversificationEvaluator.evaluate(
        settings: settings,
        current: book(cash: 1500, positions: const {'AAPL': 8500}),
        symbol: 'MSFT',
        side: TradeProposalSide.buy,
        quantity: 10,
        price: 100,
      );
      expect(err, contains('Cash would be'));
    });

    test('blocks new holding at max holdings', () {
      final err = PortfolioDiversificationEvaluator.evaluate(
        settings: settings,
        current: book(
          cash: 5000,
          positions: const {'AAPL': 2500, 'MSFT': 2500},
        ),
        symbol: 'GOOG',
        side: TradeProposalSide.buy,
        quantity: 1,
        price: 100,
      );
      expect(err, contains('max 2 positions'));
    });

    test('allows sell that reduces concentration', () {
      final err = PortfolioDiversificationEvaluator.evaluate(
        settings: settings,
        current: book(cash: 1000, positions: const {'AAPL': 9000}),
        symbol: 'AAPL',
        side: TradeProposalSide.sell,
        quantity: 50,
        price: 100,
      );
      expect(err, isNull);
    });

    test('skips hard fail when price missing', () {
      final err = PortfolioDiversificationEvaluator.evaluate(
        settings: settings,
        current: book(),
        symbol: 'AAPL',
        side: TradeProposalSide.buy,
        quantity: 100,
        price: null,
      );
      expect(err, isNull);
    });
  });
}
