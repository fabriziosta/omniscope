import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/brand_colors.dart';
import '../../core/formatting.dart';
import '../../data/agents/agent_launch.dart';
import '../../data/market/models.dart';
import '../../data/portfolio/models.dart';
import '../../data/portfolio/portfolio_catalog.dart';
import '../../data/settings/display_settings.dart';
import '../../data/venues/exchange_portfolio.dart';
import '../../widgets/agent_launch_button.dart';
import '../../widgets/app_text.dart';
import '../../widgets/app_tooltip.dart';
import '../../widgets/overflow_actions_menu.dart';
import '../../widgets/tappable_nav_row.dart';
import '../agents/agent_launch_actions.dart';
import 'portfolio_options_menu.dart';

class PortfolioNavTile extends StatelessWidget {
  const PortfolioNavTile({
    super.key,
    required this.descriptor,
    required this.meta,
    required this.selected,
    required this.onOpen,
    required this.canDeletePractice,
    this.onDeleted,
    this.onDisconnected,
  });

  final PortfolioDescriptor descriptor;
  final String meta;
  final bool selected;
  final VoidCallback onOpen;
  final bool canDeletePractice;
  final VoidCallback? onDeleted;
  final VoidCallback? onDisconnected;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final foreground = selected
        ? theme.colorScheme.secondaryForeground
        : theme.colorScheme.foreground;
    final muted = selected
        ? theme.colorScheme.secondaryForeground.withValues(alpha: 0.8)
        : theme.colorScheme.mutedForeground;
    final icon =
        descriptor.isPractice ? LucideIcons.wallet : LucideIcons.landmark;
    final tooltipMessage =
        meta.isEmpty ? descriptor.displayName : '${descriptor.displayName} · $meta';

    return AppTooltip(
      message: tooltipMessage,
      wrapDetector: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onOpen,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: selected ? theme.colorScheme.secondary : null,
              border: Border.all(
                color: selected
                    ? theme.colorScheme.secondary
                    : theme.colorScheme.border,
              ),
              borderRadius: theme.radius,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              child: Row(
                children: [
                  Icon(icon, size: 16, color: foreground),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: AppEllipsisText(
                                descriptor.displayName,
                                style: theme.textTheme.large
                                    .copyWith(color: foreground),
                                maxLines: 2,
                              ),
                            ),
                            const SizedBox(width: 6),
                            if (descriptor.isPractice)
                              const ShadBadge.secondary(
                                child: Text('Paper'),
                              )
                            else
                              const ShadBadge(
                                child: Text('Live'),
                              ),
                          ],
                        ),
                        if (meta.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          AppEllipsisText(
                            meta,
                            style: theme.textTheme.muted.copyWith(
                              color: muted,
                              fontSize: 11,
                            ),
                            maxLines: 1,
                          ),
                        ],
                      ],
                    ),
                  ),
                  PortfolioOptionsMenu(
                    descriptor: descriptor,
                    canDeletePractice: canDeletePractice,
                    onDeleted: onDeleted,
                    onDisconnected: onDisconnected,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PortfolioHoldingTile extends StatelessWidget {
  const PortfolioHoldingTile({
    super.key,
    required this.holding,
    required this.quote,
    required this.paperTotal,
    required this.onTap,
  });

  final Holding holding;
  final Quote? quote;
  final double paperTotal;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final priceFormat = context.select<DisplaySettings, PriceFormat>(
      (d) => d.priceFormat,
    );
    final price = quote?.price ?? holding.avgCost;
    final value = holding.shares * price;
    final pnl = value - holding.costBasis;
    final pnlColor = pnl >= 0
        ? BrandColors.gainOf(context)
        : BrandColors.lossOf(context);
    final weight = paperTotal > 0 ? value / paperTotal : null;

    final identity = quote?.listSubtitle;
    final holdingMeta =
        '${formatShares(holding.shares)} shares · '
        'avg ${formatDisplayMoney(holding.avgCost, priceFormat)}'
        '${weight == null ? '' : ' · ${formatPercent(weight)}'}';

    return TappableNavRow(
      onTap: onTap,
      leading: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppEllipsisText(
            holding.symbol,
            maxLines: 2,
            style: theme.textTheme.large,
          ),
          if (identity != null) ...[
            const SizedBox(height: 2),
            AppEllipsisText(
              identity,
              maxLines: 2,
              style: theme.textTheme.muted,
            ),
          ],
          const SizedBox(height: 2),
          AppEllipsisText(
            holdingMeta,
            maxLines: 2,
            style: theme.textTheme.small.copyWith(
              color: theme.colorScheme.mutedForeground,
            ),
          ),
        ],
      ),
      trailing: RowActionCluster(
        actions: [
          OverflowAction(
            label: AgentLaunchIntent.tradeCheck.ctaLabel,
            icon: LucideIcons.sparkles,
            onTap: () {
              AgentLaunchActions.launch(
                context,
                intent: AgentLaunchIntent.tradeCheck,
                symbol: holding.symbol,
                quantity: holding.shares,
              );
            },
          ),
        ],
        inlineChildren: [
          AgentLaunchButton(
            symbol: holding.symbol,
            intent: AgentLaunchIntent.tradeCheck,
            iconOnly: true,
            quantity: holding.shares,
          ),
          const SizedBox(width: 4),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            AppMoneyText(
              formatDisplayMoney(value, priceFormat),
              style: theme.textTheme.large,
            ),
            const SizedBox(height: 2),
            AppMoneyText(
              formatSignedMoney(pnl),
              style: theme.textTheme.small.copyWith(color: pnlColor),
            ),
          ],
        ),
      ),
    );
  }
}

class PortfolioBalanceTile extends StatelessWidget {
  const PortfolioBalanceTile({
    super.key,
    required this.exchangeId,
    required this.balance,
  });

  final String exchangeId;
  final ExchangeBalance balance;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final priceFormat = context.select<DisplaySettings, PriceFormat>(
      (d) => d.priceFormat,
    );
    return ShadCard(
      padding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppEllipsisText(
                    balance.asset,
                    maxLines: 2,
                    style: theme.textTheme.large,
                  ),
                  const SizedBox(height: 2),
                  AppEllipsisText(
                    '${formatShares(balance.quantity)} units',
                    maxLines: 2,
                    style: theme.textTheme.muted,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: RowActionCluster(
                actions: [
                  OverflowAction(
                    label: AgentLaunchIntent.explainLive.ctaLabel,
                    icon: LucideIcons.sparkles,
                    onTap: () {
                      AgentLaunchActions.launch(
                        context,
                        intent: AgentLaunchIntent.explainLive,
                        exchangeId: exchangeId,
                        symbol: balance.asset,
                      );
                    },
                  ),
                ],
                inlineChildren: [
                  AgentLaunchButton(
                    exchangeId: exchangeId,
                    symbol: balance.asset,
                    intent: AgentLaunchIntent.explainLive,
                    iconOnly: true,
                  ),
                  const SizedBox(width: 4),
                ],
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    AppMoneyText(
                      formatDisplayMoney(balance.marketValue, priceFormat),
                      style: theme.textTheme.large,
                    ),
                    if (balance.available != null) ...[
                      const SizedBox(height: 2),
                      AppEllipsisText(
                        'avail ${formatShares(balance.available!)}',
                        maxLines: 2,
                        textAlign: TextAlign.end,
                        style: theme.textTheme.muted,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
