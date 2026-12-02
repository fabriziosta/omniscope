import 'models.dart';

/// How Markets quote lists order rows.
enum QuoteSortMode {
  /// Watchlist / user / fetch order (no re-rank).
  asListed,

  /// Day % change high → low (biggest gains first).
  biggestGain,

  /// Day % change low → high (biggest losses first).
  biggestLoss,

  /// Last price high → low.
  priceHigh,

  /// Last price low → high.
  priceLow,

  /// Symbol A–Z.
  symbolAz,
}

extension QuoteSortModeLabel on QuoteSortMode {
  String get label => switch (this) {
        QuoteSortMode.asListed => 'Default',
        QuoteSortMode.biggestGain => 'Biggest gain',
        QuoteSortMode.biggestLoss => 'Biggest loss',
        QuoteSortMode.priceHigh => 'Price: high → low',
        QuoteSortMode.priceLow => 'Price: low → high',
        QuoteSortMode.symbolAz => 'Symbol A–Z',
      };

  /// Stable id for [ShadSelect] option values.
  String get id => name;

  static QuoteSortMode? tryParse(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final mode in QuoteSortMode.values) {
      if (mode.name == id) return mode;
    }
    return null;
  }
}

/// Returns a new list sorted by [mode]. Does not mutate [quotes].
///
/// Missing [Quote.changePercent] values sort last for gain/loss modes.
List<Quote> sortQuotes(List<Quote> quotes, QuoteSortMode mode) {
  if (mode == QuoteSortMode.asListed || quotes.length < 2) {
    return List<Quote>.of(quotes);
  }

  final sorted = List<Quote>.of(quotes);
  sorted.sort((a, b) {
    switch (mode) {
      case QuoteSortMode.asListed:
        return 0;
      case QuoteSortMode.biggestGain:
        return _compareNullableDesc(a.changePercent, b.changePercent);
      case QuoteSortMode.biggestLoss:
        return _compareNullableAsc(a.changePercent, b.changePercent);
      case QuoteSortMode.priceHigh:
        return b.price.compareTo(a.price);
      case QuoteSortMode.priceLow:
        return a.price.compareTo(b.price);
      case QuoteSortMode.symbolAz:
        return a.symbol.toUpperCase().compareTo(b.symbol.toUpperCase());
    }
  });
  return sorted;
}

/// Applies [mode] to a kind group.
///
/// [QuoteSortMode.asListed] keeps exchange subgroups. Any other mode flattens
/// all quotes into one list so movers rank globally (not only within an
/// exchange of 1–2 symbols).
MarketKindGroup sortMarketKindGroup(MarketKindGroup group, QuoteSortMode mode) {
  if (mode == QuoteSortMode.asListed) return group;

  final flat = <Quote>[
    for (final exchange in group.exchanges) ...exchange.quotes,
  ];
  if (flat.isEmpty) return group;

  return MarketKindGroup(
    kind: group.kind,
    exchanges: [
      MarketExchangeGroup(
        exchange: '',
        quotes: List<Quote>.unmodifiable(sortQuotes(flat, mode)),
      ),
    ],
  );
}

int _compareNullableDesc(double? a, double? b) {
  if (a == null && b == null) return 0;
  if (a == null) return 1;
  if (b == null) return -1;
  return b.compareTo(a);
}

int _compareNullableAsc(double? a, double? b) {
  if (a == null && b == null) return 0;
  if (a == null) return 1;
  if (b == null) return -1;
  return a.compareTo(b);
}
