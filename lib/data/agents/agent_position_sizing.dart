import '../portfolio/models.dart';
import '../settings/mandate_settings.dart';

/// Deterministic position-size suggestion for agent tools (not an order).
class AgentPositionSizeSuggestion {
  const AgentPositionSizeSuggestion({
    required this.symbol,
    required this.side,
    required this.quantity,
    required this.price,
    required this.notional,
    required this.rationale,
    this.cappedBy,
  });

  final String symbol;
  final String side;
  final double quantity;
  final double price;
  final double notional;
  final String rationale;
  final String? cappedBy;

  String toPlainLine() {
    final cap = cappedBy == null ? '' : ' (capped by $cappedBy)';
    return 'sizePosition $side $symbol → qty=${_q(quantity)} @ ${_n(price)} '
        'notional≈${_n(notional)}$cap. $rationale';
  }

  static String _n(double v) {
    if (v.abs() >= 100) return v.toStringAsFixed(2);
    if (v.abs() >= 1) return v.toStringAsFixed(4);
    return v.toStringAsFixed(6);
  }

  static String _q(double v) {
    if (v == v.roundToDouble() && v.abs() >= 1) {
      return v.toStringAsFixed(0);
    }
    if (v.abs() >= 1) return v.toStringAsFixed(4);
    return v.toStringAsFixed(6);
  }
}

/// Pure helpers for [sizePosition] tool.
abstract final class AgentPositionSizing {
  /// Suggest a quantity from cash / holdings / risk inputs / Mandate cap.
  static AgentPositionSizeSuggestion? suggest({
    required String symbol,
    required String side,
    required double price,
    PortfolioState? practice,
    ChatMandate? mandate,
    double? riskPct,
    double? stopDistance,
    double? maxNotionalOverride,
  }) {
    final sym = symbol.trim().toUpperCase();
    if (sym.isEmpty || price <= 0) return null;
    final action = side.trim().toLowerCase();
    if (action != 'buy' && action != 'sell') return null;

    if (action == 'sell') {
      final held = practice?.holdingFor(sym)?.shares ?? 0.0;
      if (held <= 0) {
        return AgentPositionSizeSuggestion(
          symbol: sym,
          side: 'sell',
          quantity: 0,
          price: price,
          notional: 0,
          rationale: 'No holdings of $sym to sell in the Practice book.',
          cappedBy: 'holdings',
        );
      }
      return AgentPositionSizeSuggestion(
        symbol: sym,
        side: 'sell',
        quantity: held,
        price: price,
        notional: held * price,
        rationale:
            'Sell all held shares/units ($held) unless Mandate or thesis '
            'says otherwise.',
      );
    }

    final cash = practice?.cash ?? 0.0;
    if (cash <= 0) {
      return AgentPositionSizeSuggestion(
        symbol: sym,
        side: 'buy',
        quantity: 0,
        price: price,
        notional: 0,
        rationale: 'No cash available to buy.',
        cappedBy: 'cash',
      );
    }

    var budget = cash;
    String? cappedBy = 'cash';

    final mandateCap = mandate?.maxNotionalPerProposal;
    if (mandateCap != null && mandateCap > 0 && mandateCap < budget) {
      budget = mandateCap;
      cappedBy = 'mandate max notional';
    }
    if (maxNotionalOverride != null &&
        maxNotionalOverride > 0 &&
        maxNotionalOverride < budget) {
      budget = maxNotionalOverride;
      cappedBy = 'max_notional input';
    }

    final risk = riskPct;
    final stop = stopDistance;
    if (risk != null && risk > 0 && stop != null && stop > 0) {
      final portfolioEquity =
          practice == null ? cash : _equityHint(practice, cash);
      final riskBudget = portfolioEquity * (risk / 100.0);
      final riskNotional = riskBudget * (price / stop);
      if (riskNotional < budget) {
        budget = riskNotional;
        cappedBy = 'risk_pct × stop_distance';
      }
    }

    var qty = budget / price;
    // Prefer whole shares for equities (no underscore); keep fractional crypto.
    if (!sym.contains('_') && qty >= 1) {
      qty = qty.floorToDouble();
    }
    if (qty <= 0) {
      return AgentPositionSizeSuggestion(
        symbol: sym,
        side: 'buy',
        quantity: 0,
        price: price,
        notional: 0,
        rationale: 'Budget too small for a positive quantity at this price.',
        cappedBy: cappedBy,
      );
    }
    final notional = qty * price;
    return AgentPositionSizeSuggestion(
      symbol: sym,
      side: 'buy',
      quantity: qty,
      price: price,
      notional: notional,
      rationale:
          'Sized from available cash/Mandate'
          '${risk != null && stop != null ? ' and risk inputs' : ''}. '
          'Still respect diversification caps before risk_approved=true.',
      cappedBy: cappedBy,
    );
  }

  static double _equityHint(PortfolioState state, double cash) {
    var equity = cash;
    for (final h in state.holdings) {
      equity += h.shares * h.avgCost;
    }
    return equity;
  }
}
