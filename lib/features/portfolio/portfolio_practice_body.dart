import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/brand_colors.dart';
import '../../core/formatting.dart';
import '../../data/market/models.dart';
import '../../data/portfolio/models.dart';
import '../../data/portfolio/portfolio_allocation.dart';
import '../../data/portfolio/portfolio_settings_repository.dart';
import '../../data/settings/display_settings.dart';
import '../../widgets/allocation_pie_chart.dart';
import '../../widgets/metric_stat.dart';
import '../../widgets/summary_well.dart';
import 'portfolio_holding_tiles.dart';

class PracticePortfolioBody extends StatelessWidget {
  const PracticePortfolioBody({
    super.key,
    required this.portfolioId,
    required this.cash,
    required this.holdingsValue,
    required this.paperTotal,
    required this.unrealized,
    required this.holdings,
    required this.quotes,
    required this.quoteError,
    required this.onOpenHolding,
  });

  final String portfolioId;
  final double cash;
  final double holdingsValue;
  final double paperTotal;
  final double unrealized;
  final List<Holding> holdings;
  final Map<String, Quote> quotes;
  final String? quoteError;
  final ValueChanged<String> onOpenHolding;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final priceFormat = context.select<DisplaySettings, PriceFormat>(
      (d) => d.priceFormat,
    );
    final settings = context
        .watch<PortfolioSettingsRepository>()
        .settingsFor(portfolioId);
    final lastPrices = <String, double>{
      for (final e in quotes.entries) e.key: e.value.price,
    };
    final allocation = PortfolioAllocation.fromPractice(
      state: PortfolioState(cash: cash, holdings: holdings),
      lastPrices: lastPrices.isEmpty ? null : lastPrices,
    );
    final slices = allocation.displaySlices();
    final hints = allocation.breachHints(settings);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SummaryWell(
          tone: SummaryWellTone.paper,
          eyebrow: 'Practice portfolio',
          blurb: 'Fake money for learning — not real funds.',
          totalLabel: 'Total value',
          totalValue: formatDisplayMoney(
            cash + holdingsValue,
            priceFormat,
          ),
          stats: [
            MetricStat(
              label: 'Cash',
              value: formatDisplayMoney(cash, priceFormat),
            ),
            MetricStat(
              label: 'Holdings',
              value: formatDisplayMoney(holdingsValue, priceFormat),
            ),
            MetricStat(
              label: 'Unrealized P&L',
              value: formatSignedMoney(unrealized),
              valueColor: unrealized >= 0
                  ? BrandColors.gainOf(context)
                  : BrandColors.lossOf(context),
            ),
          ],
        ),
        if (quoteError != null) ...[
          const SizedBox(height: 10),
          Text(
            quoteError!,
            style: theme.textTheme.small.copyWith(
              color: theme.colorScheme.destructive,
            ),
          ),
        ],
        const SizedBox(height: 16),
        AllocationPieChart(
          slices: slices,
          breachHints: hints,
          onSliceTap: (slice) {
            final symbol = slice.symbol;
            if (symbol != null) onOpenHolding(symbol);
          },
        ),
        const SizedBox(height: 16),
        Text('Holdings', style: theme.textTheme.large),
        const SizedBox(height: 8),
        if (holdings.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'No holdings yet.\nAsk an agent for a Trade check, then Confirm.',
              textAlign: TextAlign.center,
              style: theme.textTheme.muted,
            ),
          )
        else
          for (var i = 0; i < holdings.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            PortfolioHoldingTile(
              holding: holdings[i],
              quote: quotes[holdings[i].symbol],
              paperTotal: paperTotal,
              onTap: () => onOpenHolding(holdings[i].symbol),
            ),
          ],
      ],
    );
  }
}
