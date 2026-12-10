import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../trading/trade_executor.dart';
import 'portfolio_catalog.dart';
import 'portfolio_repository.dart';

/// Shared portfolio / venue display names for Agents UI and Confirm paths.
abstract final class PortfolioLabels {
  static String displayName({
    required String id,
    TradeExecutor? executor,
    String Function(String id)? practiceDisplayNameFor,
  }) {
    final venue = executor?.venueForId(id);
    if (venue != null) return venue.displayName;
    if (PortfolioDescriptor.isPracticeId(id)) {
      return practiceDisplayNameFor?.call(id) ?? 'Practice';
    }
    return id;
  }

  /// Resolves via [TradeExecutor] / [PortfolioRepository] when Providers exist.
  static String of(BuildContext context, String id) {
    TradeExecutor? executor;
    try {
      executor = context.read<TradeExecutor>();
    } catch (_) {
      // Isolated widget tests may omit TradeExecutor.
    }
    String Function(String id)? practiceName;
    try {
      practiceName = context.read<PortfolioRepository>().displayNameFor;
    } catch (_) {
      // Practice books optional in proposal-card tests.
    }
    return displayName(
      id: id,
      executor: executor,
      practiceDisplayNameFor: practiceName,
    );
  }
}
