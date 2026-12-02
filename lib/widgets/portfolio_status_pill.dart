import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../data/trading/trade_executor.dart';

/// Shows which Autopilot / Confirm portfolio a chat targets (read-only).
///
/// Primary badge when set; secondary when unset. Change the portfolio via
/// Agent settings (⋯), not by tapping this pill.
class PortfolioStatusPill extends StatelessWidget {
  const PortfolioStatusPill({
    super.key,
    required this.portfolioId,
  });

  /// Chat `autopilotExchangeId`, or null / empty when unset.
  final String? portfolioId;

  @override
  Widget build(BuildContext context) {
    final id = portfolioId?.trim();
    final hasId = id != null && id.isNotEmpty;
    final name = hasId ? _labelFor(context, id) : 'pick on Confirm';
    final label = 'Portfolio: $name';
    return hasId
        ? ShadBadge(child: Text(label))
        : ShadBadge.secondary(child: Text(label));
  }

  static String _labelFor(BuildContext context, String id) {
    try {
      final venue = context.read<TradeExecutor>().venueForId(id);
      if (venue != null) return venue.displayName;
    } catch (_) {
      // Provider may be absent in isolated tests.
    }
    return id;
  }
}
