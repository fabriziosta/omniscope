import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../data/agents/agent_launch.dart';
import '../data/settings/favorites_repository.dart';
import '../features/agents/agent_launch_actions.dart';
import 'overflow_actions_menu.dart';

/// Shared ⋯ menu for a market symbol (quote rows + asset detail).
///
/// Favorites, Ask agents, and invest interest — extend here for more
/// per-asset options.
class AssetActionsMenu extends StatelessWidget {
  const AssetActionsMenu({
    super.key,
    required this.symbol,
    this.exchangeId,
    this.showFavorite = true,
    this.showInvestInterest = true,
    this.showAskAgents = true,
  });

  final String symbol;

  /// Optional crypto venue id (Spot primer routing / future).
  final String? exchangeId;

  final bool showFavorite;
  final bool showInvestInterest;
  final bool showAskAgents;

  /// Venue-style spot pairs use an underscore (e.g. `BTC_USD`).
  static bool isCryptoSpotSymbol(String symbol) => symbol.contains('_');

  @override
  Widget build(BuildContext context) {
    final favorited =
        showFavorite &&
        context.select<FavoritesRepository, bool>((f) => f.isFavorite(symbol));
    final investMarked =
        showInvestInterest &&
        context.select<FavoritesRepository, bool>(
          (f) => f.isInvestInterest(symbol),
        );
    final isCrypto = exchangeId != null || isCryptoSpotSymbol(symbol);

    final agentActions = <OverflowAction>[
      if (isCrypto)
        OverflowAction(
          label: AgentLaunchIntent.explainCryptoSpot.ctaLabel,
          icon: LucideIcons.bitcoin,
          onTap: () {
            AgentLaunchActions.launch(
              context,
              intent: AgentLaunchIntent.explainCryptoSpot,
              symbol: symbol,
              exchangeId: exchangeId,
            );
          },
        ),
      OverflowAction(
        label: AgentLaunchIntent.investigate.ctaLabel,
        icon: LucideIcons.sparkles,
        onTap: () {
          AgentLaunchActions.launch(
            context,
            intent: AgentLaunchIntent.investigate,
            symbol: symbol,
          );
        },
      ),
      OverflowAction(
        label: AgentLaunchIntent.tradeCheck.ctaLabel,
        icon: LucideIcons.candlestickChart,
        onTap: () {
          AgentLaunchActions.launch(
            context,
            intent: AgentLaunchIntent.tradeCheck,
            symbol: symbol,
          );
        },
      ),
    ];

    final actions = <OverflowAction>[
      if (showFavorite)
        OverflowAction(
          label: favorited ? 'Remove from favorites' : 'Add to favorites',
          icon: favorited ? LucideIcons.star : LucideIcons.starOff,
          active: favorited,
          onTap: () {
            context.read<FavoritesRepository>().toggleFavorite(symbol);
          },
        ),
      if (showAskAgents)
        OverflowAction(
          label: 'Ask agents',
          icon: LucideIcons.sparkles,
          children: agentActions,
        ),
      if (showInvestInterest)
        OverflowAction(
          label: investMarked
              ? 'Remove from invest interest'
              : 'Add to invest interest',
          icon: LucideIcons.crosshair,
          active: investMarked,
          onTap: () {
            context.read<FavoritesRepository>().toggleInvestInterest(symbol);
          },
        ),
    ];

    if (actions.isEmpty) return const SizedBox.shrink();

    return OverflowActionsMenu(
      actions: actions,
      tooltip: 'Actions for $symbol',
    );
  }
}
