import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/formatting.dart';
import '../../data/agents/agent_launch.dart';
import '../../data/portfolio/portfolio_allocation.dart';
import '../../data/portfolio/portfolio_settings_repository.dart';
import '../../data/settings/display_settings.dart';
import '../../data/venues/exchange_portfolio.dart';
import '../../widgets/agent_launch_button.dart';
import '../../widgets/allocation_pie_chart.dart';
import '../../widgets/app_progress.dart';
import '../../widgets/metric_stat.dart';
import '../../widgets/summary_well.dart';
import 'portfolio_holding_tiles.dart';

class LivePortfolioBody extends StatelessWidget {
  const LivePortfolioBody({
    super.key,
    required this.exchangeId,
    required this.exchangeName,
    required this.snapshot,
    required this.error,
    required this.loading,
    required this.onRetry,
  });

  final String exchangeId;
  final String exchangeName;
  final ExchangePortfolioSnapshot? snapshot;
  final String? error;
  final bool loading;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final priceFormat = context.select<DisplaySettings, PriceFormat>(
      (d) => d.priceFormat,
    );

    if (loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: AppProgress()),
      );
    }

    if (error != null && snapshot == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            error!,
            style: theme.textTheme.small.copyWith(
              color: theme.colorScheme.destructive,
            ),
          ),
          const SizedBox(height: 8),
          ShadButton.outline(
            size: ShadButtonSize.sm,
            onPressed: onRetry,
            child: const Text('Retry'),
          ),
        ],
      );
    }

    final data = snapshot;
    if (data == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(
          'No live data yet.',
          style: theme.textTheme.muted,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SummaryWell(
          tone: SummaryWellTone.live,
          eyebrow: 'Live · $exchangeName',
          blurb:
              'Real exchange balances from your API credentials. '
              'Read-only in Omniscope.',
          trailing: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AgentLaunchButton(
                exchangeId: exchangeId,
                intent: AgentLaunchIntent.explainLive,
                outline: true,
                label: 'Balances',
              ),
              AgentLaunchButton(
                exchangeId: exchangeId,
                intent: AgentLaunchIntent.explainPortfolio,
                outline: true,
                label: 'Allocation',
              ),
            ],
          ),
          totalLabel: 'Total cash balance',
          totalValue: formatDisplayMoney(data.totalValue, priceFormat),
          stats: [
            MetricStat(
              label: 'Available',
              value: formatDisplayMoney(data.availableValue, priceFormat),
            ),
            MetricStat(
              label: 'Assets',
              value: '${data.balances.length}',
            ),
            MetricStat(
              label: 'Currency',
              value: data.currency,
            ),
          ],
          footer: error == null
              ? null
              : Text(
                  error!,
                  style: theme.textTheme.small.copyWith(
                    color: theme.colorScheme.destructive,
                  ),
                ),
        ),
        const SizedBox(height: 16),
        Builder(
          builder: (context) {
            final settings = context
                .watch<PortfolioSettingsRepository>()
                .settingsFor(exchangeId);
            final allocation = PortfolioAllocation.fromLive(data);
            return AllocationPieChart(
              slices: allocation.displaySlices(),
              breachHints: allocation.breachHints(settings),
            );
          },
        ),
        const SizedBox(height: 16),
        Text('Balances', style: theme.textTheme.large),
        const SizedBox(height: 8),
        if (data.balances.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'No non-zero balances on this exchange.',
              textAlign: TextAlign.center,
              style: theme.textTheme.muted,
            ),
          )
        else
          for (var i = 0; i < data.balances.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            PortfolioBalanceTile(
              exchangeId: exchangeId,
              balance: data.balances[i],
            ),
          ],
      ],
    );
  }
}
