import '../venues/exchange_portfolio.dart';
import 'models.dart';
import 'portfolio_diversification_settings.dart';

/// One slice of a portfolio allocation pie / weight table.
class PortfolioAllocationSlice {
  const PortfolioAllocationSlice({
    required this.label,
    required this.value,
    required this.weight,
    this.symbol,
    this.isCash = false,
  });

  final String label;

  /// Absolute mark-to-market value in account currency.
  final double value;

  /// Fraction of total (0–1).
  final double weight;

  /// Tradable symbol when this slice is a holding (null for cash / Other).
  final String? symbol;

  final bool isCash;

  double get weightPct => weight * 100;
}

/// Built allocation view for charts and diversification checks.
class PortfolioAllocation {
  const PortfolioAllocation({
    required this.cashValue,
    required this.holdingsValue,
    required this.totalValue,
    required this.positions,
  });

  final double cashValue;
  final double holdingsValue;
  final double totalValue;

  /// Non-cash positions (symbol → value), unsorted.
  final Map<String, double> positions;

  double get cashWeight => totalValue > 0 ? cashValue / totalValue : 0;

  int get holdingsCount => positions.length;

  double? weightFor(String symbol) {
    if (totalValue <= 0) return null;
    final value = positions[_normalizeSymbol(symbol)];
    if (value == null) return null;
    return value / totalValue;
  }

  /// Display slices: Cash first, then holdings by value desc, optional Other.
  List<PortfolioAllocationSlice> displaySlices({int maxSlices = 8}) {
    if (totalValue <= 0) return const [];
    final slices = <PortfolioAllocationSlice>[];
    if (cashValue > 0 || positions.isEmpty) {
      slices.add(
        PortfolioAllocationSlice(
          label: 'Cash',
          value: cashValue,
          weight: cashWeight,
          isCash: true,
        ),
      );
    }
    final ranked = positions.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    // Reserve one slot for Cash when present; cap remaining for holdings+Other.
    final holdingSlots = (maxSlices - slices.length).clamp(0, maxSlices);
    if (holdingSlots <= 0) return slices;

    if (ranked.length <= holdingSlots) {
      for (final e in ranked) {
        slices.add(
          PortfolioAllocationSlice(
            label: e.key,
            symbol: e.key,
            value: e.value,
            weight: e.value / totalValue,
          ),
        );
      }
      return slices;
    }

    final keep = holdingSlots - 1;
    var otherValue = 0.0;
    for (var i = 0; i < ranked.length; i++) {
      final e = ranked[i];
      if (i < keep) {
        slices.add(
          PortfolioAllocationSlice(
            label: e.key,
            symbol: e.key,
            value: e.value,
            weight: e.value / totalValue,
          ),
        );
      } else {
        otherValue += e.value;
      }
    }
    if (otherValue > 0) {
      slices.add(
        PortfolioAllocationSlice(
          label: 'Other',
          value: otherValue,
          weight: otherValue / totalValue,
        ),
      );
    }
    return slices;
  }

  /// Soft captions when current book already breaches [settings].
  List<String> breachHints(PortfolioDiversificationSettings settings) {
    if (totalValue <= 0) return const [];
    final hints = <String>[];
    final maxPos = settings.maxSinglePositionWeightPct / 100;
    for (final e in positions.entries) {
      final w = e.value / totalValue;
      if (w > maxPos + 1e-9) {
        hints.add(
          '${e.key} is ${(w * 100).toStringAsFixed(0)}% '
          '(max ${settings.maxSinglePositionWeightPct.toStringAsFixed(0)}%)',
        );
        break;
      }
    }
    final minCash = settings.minCashWeightPct / 100;
    if (cashWeight < minCash - 1e-9) {
      hints.add(
        'Cash is ${(cashWeight * 100).toStringAsFixed(0)}% '
        '(min ${settings.minCashWeightPct.toStringAsFixed(0)}%)',
      );
    }
    if (holdingsCount > settings.maxHoldingsCount) {
      hints.add(
        '$holdingsCount holdings (max ${settings.maxHoldingsCount})',
      );
    }
    return hints;
  }

  static PortfolioAllocation fromPractice({
    required PortfolioState state,
    Map<String, double>? lastPrices,
  }) {
    final positions = <String, double>{};
    var holdingsValue = 0.0;
    for (final h in state.holdings) {
      if (h.shares <= 1e-12) continue;
      final px = lastPrices?[h.symbol] ?? h.avgCost;
      if (px <= 0) continue;
      final value = h.shares * px;
      positions[h.symbol.toUpperCase()] = value;
      holdingsValue += value;
    }
    final cash = state.cash < 0 ? 0.0 : state.cash;
    return PortfolioAllocation(
      cashValue: cash,
      holdingsValue: holdingsValue,
      totalValue: cash + holdingsValue,
      positions: positions,
    );
  }

  static PortfolioAllocation fromLive(ExchangePortfolioSnapshot snapshot) {
    final currency = snapshot.currency.trim().toUpperCase();
    final positions = <String, double>{};
    var cashFromBalances = 0.0;
    var holdingsValue = 0.0;
    for (final bal in snapshot.balances) {
      final asset = bal.asset.trim().toUpperCase();
      if (asset.isEmpty || bal.quantity.abs() <= 1e-12) continue;
      final value = bal.marketValue;
      if (value == null || value <= 0) continue;
      if (currency.isNotEmpty && asset == currency) {
        cashFromBalances += value;
        continue;
      }
      positions[asset] = (positions[asset] ?? 0) + value;
      holdingsValue += value;
    }
    final cash = snapshot.availableValue != null && snapshot.availableValue! > 0
        ? snapshot.availableValue!
        : cashFromBalances;
    var total = cash + holdingsValue;
    final reported = snapshot.totalValue;
    if (reported != null && reported > total) {
      // Prefer venue total when it is larger (includes cash not listed).
      final impliedCash = reported - holdingsValue;
      if (impliedCash > cash) {
        return PortfolioAllocation(
          cashValue: impliedCash,
          holdingsValue: holdingsValue,
          totalValue: reported,
          positions: positions,
        );
      }
      total = reported;
    }
    return PortfolioAllocation(
      cashValue: cash,
      holdingsValue: holdingsValue,
      totalValue: total,
      positions: positions,
    );
  }

  /// Apply a hypothetical fill and return the post-trade allocation.
  ///
  /// Returns null when [price] is missing/invalid so callers can skip rails.
  PortfolioAllocation? afterTrade({
    required String symbol,
    required bool isBuy,
    required double quantity,
    required double price,
  }) {
    if (price <= 0 || quantity <= 0) return null;
    final key = _normalizeSymbol(symbol);
    if (key.isEmpty) return null;
    final notional = quantity * price;
    final nextPositions = Map<String, double>.from(positions);
    var nextCash = cashValue;

    if (isBuy) {
      nextCash -= notional;
      nextPositions[key] = (nextPositions[key] ?? 0) + notional;
    } else {
      final existing = nextPositions[key] ?? 0;
      final sellValue = notional < existing ? notional : existing;
      nextCash += sellValue;
      final remaining = existing - sellValue;
      if (remaining <= 1e-9) {
        nextPositions.remove(key);
      } else {
        nextPositions[key] = remaining;
      }
    }

    if (nextCash < 0) nextCash = 0;
    var holdingsValue = 0.0;
    for (final v in nextPositions.values) {
      holdingsValue += v;
    }
    return PortfolioAllocation(
      cashValue: nextCash,
      holdingsValue: holdingsValue,
      totalValue: nextCash + holdingsValue,
      positions: nextPositions,
    );
  }

  static String _normalizeSymbol(String symbol) {
    final raw = symbol.trim().toUpperCase();
    if (raw.isEmpty) return '';
    if (raw.contains('_')) return raw.split('_').first;
    return raw;
  }
}
