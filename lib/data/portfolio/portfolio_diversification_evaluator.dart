import '../agents/trade_proposal.dart';
import '../venues/exchange_portfolio.dart';
import 'models.dart';
import 'portfolio_allocation.dart';
import 'portfolio_diversification_settings.dart';

/// Evaluates whether a trade would break per-portfolio diversification caps.
abstract final class PortfolioDiversificationEvaluator {
  /// Returns a human-readable violation, or null when OK / not evaluable.
  static String? evaluate({
    required PortfolioDiversificationSettings settings,
    required PortfolioAllocation current,
    required String symbol,
    required TradeProposalSide side,
    required double quantity,
    required double? price,
  }) {
    if (side == TradeProposalSide.hold) return null;
    if (price == null || price <= 0 || quantity <= 0) return null;
    if (current.totalValue <= 0 && side == TradeProposalSide.sell) return null;

    final isBuy = side == TradeProposalSide.buy;
    final post = current.afterTrade(
      symbol: symbol,
      isBuy: isBuy,
      quantity: quantity,
      price: price,
    );
    if (post == null || post.totalValue <= 0) return null;

    final normalized = _normalizeSymbol(symbol);

    if (isBuy) {
      final maxPos = settings.maxSinglePositionWeightPct / 100;
      final posWeight = post.weightFor(normalized);
      if (posWeight != null && posWeight > maxPos + 1e-9) {
        return 'Position $normalized would be '
            '${(posWeight * 100).toStringAsFixed(1)}% of the portfolio '
            '(max ${settings.maxSinglePositionWeightPct.toStringAsFixed(0)}%).';
      }

      final minCash = settings.minCashWeightPct / 100;
      if (post.cashWeight < minCash - 1e-9) {
        return 'Cash would be ${(post.cashWeight * 100).toStringAsFixed(1)}% '
            '(min ${settings.minCashWeightPct.toStringAsFixed(0)}%).';
      }

      final alreadyHeld = current.positions.containsKey(normalized);
      if (!alreadyHeld && post.holdingsCount > settings.maxHoldingsCount) {
        return 'Would open a new holding at max '
            '${settings.maxHoldingsCount} positions.';
      }
    }

    return null;
  }

  static PortfolioAllocation allocationForPractice({
    required PortfolioState state,
    Map<String, double>? lastPrices,
  }) =>
      PortfolioAllocation.fromPractice(state: state, lastPrices: lastPrices);

  static PortfolioAllocation allocationForLive(
    ExchangePortfolioSnapshot snapshot,
  ) =>
      PortfolioAllocation.fromLive(snapshot);

  static String _normalizeSymbol(String symbol) {
    final raw = symbol.trim().toUpperCase();
    if (raw.isEmpty) return '';
    if (raw.contains('_')) return raw.split('_').first;
    return raw;
  }
}
