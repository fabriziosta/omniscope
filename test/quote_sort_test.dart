import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/market/models.dart';
import 'package:omniscope/data/market/quote_sort.dart';

void main() {
  group('sortQuotes', () {
    const a = Quote(
      symbol: 'AAA',
      price: 10,
      changePercent: 0.01,
    );
    const b = Quote(
      symbol: 'BBB',
      price: 30,
      changePercent: -0.05,
    );
    const c = Quote(
      symbol: 'CCC',
      price: 20,
      changePercent: 0.08,
    );
    const missing = Quote(symbol: 'ZZZ', price: 5);

    test('asListed preserves order', () {
      final sorted = sortQuotes(const [b, a, c], QuoteSortMode.asListed);
      expect(sorted.map((q) => q.symbol), ['BBB', 'AAA', 'CCC']);
    });

    test('biggestGain ranks % change high to low; nulls last', () {
      final sorted = sortQuotes(
        const [a, b, missing, c],
        QuoteSortMode.biggestGain,
      );
      expect(sorted.map((q) => q.symbol), ['CCC', 'AAA', 'BBB', 'ZZZ']);
    });

    test('biggestLoss ranks % change low to high; nulls last', () {
      final sorted = sortQuotes(
        const [a, b, missing, c],
        QuoteSortMode.biggestLoss,
      );
      expect(sorted.map((q) => q.symbol), ['BBB', 'AAA', 'CCC', 'ZZZ']);
    });

    test('priceHigh and priceLow', () {
      expect(
        sortQuotes(const [a, b, c], QuoteSortMode.priceHigh)
            .map((q) => q.symbol),
        ['BBB', 'CCC', 'AAA'],
      );
      expect(
        sortQuotes(const [a, b, c], QuoteSortMode.priceLow)
            .map((q) => q.symbol),
        ['AAA', 'CCC', 'BBB'],
      );
    });

    test('symbolAz is case-insensitive', () {
      const lower = Quote(symbol: 'bbb', price: 1);
      final sorted = sortQuotes(const [c, lower, a], QuoteSortMode.symbolAz);
      expect(sorted.map((q) => q.symbol), ['AAA', 'bbb', 'CCC']);
    });
  });

  group('sortMarketKindGroup', () {
    test('asListed keeps exchange subgroups', () {
      const group = MarketKindGroup(
        kind: MarketAssetKind.stocks,
        exchanges: [
          MarketExchangeGroup(
            exchange: 'Nasdaq',
            quotes: [
              Quote(symbol: 'AAPL', price: 1, changePercent: 0.01),
              Quote(symbol: 'MSFT', price: 1, changePercent: 0.05),
            ],
          ),
        ],
      );
      expect(
        identical(sortMarketKindGroup(group, QuoteSortMode.asListed), group),
        isTrue,
      );
    });

    test('biggestGain flattens across exchanges', () {
      const group = MarketKindGroup(
        kind: MarketAssetKind.stocks,
        exchanges: [
          MarketExchangeGroup(
            exchange: 'Nasdaq',
            quotes: [
              Quote(symbol: 'AAPL', price: 1, changePercent: 0.01),
              Quote(symbol: 'MSFT', price: 1, changePercent: 0.05),
            ],
          ),
          MarketExchangeGroup(
            exchange: 'NYSE',
            quotes: [
              Quote(symbol: 'IBM', price: 1, changePercent: -0.02),
              Quote(symbol: 'BA', price: 1, changePercent: 0.03),
            ],
          ),
        ],
      );

      final sorted = sortMarketKindGroup(group, QuoteSortMode.biggestGain);
      expect(sorted.exchanges, hasLength(1));
      expect(
        sorted.exchanges.single.quotes.map((q) => q.symbol),
        ['MSFT', 'BA', 'AAPL', 'IBM'],
      );
    });
  });
}
