import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../core/brand_colors.dart';
import '../core/formatting.dart';
import '../data/market/models.dart';
import '../data/settings/display_settings.dart';
import '../data/settings/favorites_repository.dart';
import 'app_text.dart';
import 'asset_actions_menu.dart';
import 'tappable_nav_row.dart';

/// Shared Markets / Crypto quote row — respects [ListDensity] and [PriceFormat].
///
/// Both densities keep a two-line identity (symbol + name/venue) so the row is
/// readable before opening asset detail; compact only tightens padding/gaps.
/// Membership icons sit beside the symbol; favorite, ask-agents, and
/// invest-interest actions live in a trailing [AssetActionsMenu] so later
/// per-asset options can be added there.
class QuoteListTile extends StatelessWidget {
  const QuoteListTile({
    super.key,
    required this.quote,
    required this.onTap,
    this.density = ListDensity.compact,
    this.cryptoExchangeId,
    this.showFavorite = true,
    this.showInvestInterest = true,
    this.showInvestigate = true,
    this.sourceLabel,
    this.sourceIsAgent = false,
  });

  final Quote quote;
  final VoidCallback onTap;
  final ListDensity density;

  /// Optional venue id for crypto rows. Favorites match on symbol only.
  /// When set, **Ask agents** also offers Spot primer for this venue.
  final String? cryptoExchangeId;

  /// Include add/remove favorites in the ⋯ menu. Defaults to on.
  final bool showFavorite;

  /// Include add/remove invest interest in the ⋯ menu. Defaults to on.
  final bool showInvestInterest;

  /// Include **Ask agents** (Investigate, Trade check, and Spot primer on
  /// crypto rows) in the ⋯ menu.
  final bool showInvestigate;

  /// Optional You/Agent chip (Invest interest pane).
  final String? sourceLabel;

  /// When [sourceLabel] is set, styles Agent with primary and You muted.
  final bool sourceIsAgent;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final priceFormat = context.select<DisplaySettings, PriceFormat>(
      (d) => d.priceFormat,
    );
    final priceText = formatDisplayMoney(quote.price, priceFormat);
    final changeColor = quote.isUp
        ? BrandColors.gainOf(context)
        : BrandColors.lossOf(context);
    final compact = density == ListDensity.compact;
    final changeText =
        '${formatSignedMoney(quote.change)}  ${formatPercent(quote.changePercent)}';
    final subtitle = quote.listSubtitle;
    final badgeSize = compact ? 14.0 : 16.0;

    final favorited =
        showFavorite &&
        context.select<FavoritesRepository, bool>(
          (f) => f.isFavorite(quote.symbol),
        );
    final investMarked =
        showInvestInterest &&
        context.select<FavoritesRepository, bool>(
          (f) => f.isInvestInterest(quote.symbol),
        );

    final membershipBits = <String>[
      if (favorited) 'favorited',
      if (investMarked) 'in invest interest',
    ];
    final semanticsLabel =
        '${quote.symbol}${subtitle == null ? '' : ', $subtitle'}'
        '${membershipBits.isEmpty ? '' : ', ${membershipBits.join(', ')}'}, '
        'price $priceText, change $changeText';

    final showActions = showFavorite || showInvestInterest || showInvestigate;

    final sourceChip = sourceLabel == null
        ? null
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: sourceIsAgent
                  ? theme.colorScheme.primary.withValues(alpha: 0.12)
                  : theme.colorScheme.secondary.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: sourceIsAgent
                    ? theme.colorScheme.primary.withValues(alpha: 0.35)
                    : theme.colorScheme.border,
              ),
            ),
            child: Text(
              sourceLabel!,
              style: theme.textTheme.small.copyWith(
                color: sourceIsAgent
                    ? theme.colorScheme.primary
                    : theme.colorScheme.mutedForeground,
                fontWeight: FontWeight.w600,
              ),
            ),
          );

    final leading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Flexible(
              child: AppEllipsisText(
                quote.symbol,
                maxLines: 2,
                style: theme.textTheme.large,
              ),
            ),
            if (favorited) ...[
              const SizedBox(width: 4),
              Icon(
                LucideIcons.star,
                size: badgeSize,
                color: theme.colorScheme.primary,
              ),
            ],
            if (investMarked) ...[
              const SizedBox(width: 4),
              Icon(
                LucideIcons.crosshair,
                size: badgeSize,
                color: theme.colorScheme.primary,
              ),
            ],
            if (sourceChip != null) ...[const SizedBox(width: 6), sourceChip],
          ],
        ),
        if (subtitle != null) ...[
          SizedBox(height: compact ? 1 : 2),
          AppEllipsisText(subtitle, maxLines: 2, style: theme.textTheme.muted),
        ],
      ],
    );

    final priceColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppMoneyText(priceText, style: theme.textTheme.large),
        SizedBox(height: compact ? 1 : 2),
        AppMoneyText(
          changeText,
          style: theme.textTheme.small.copyWith(color: changeColor),
        ),
      ],
    );

    final row = TappableNavRow(
      onTap: onTap,
      compact: compact,
      showChevron: false,
      leading: leading,
      trailing: !showActions
          ? priceColumn
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: priceColumn),
                AssetActionsMenu(
                  symbol: quote.symbol,
                  exchangeId: cryptoExchangeId,
                  showFavorite: showFavorite,
                  showInvestInterest: showInvestInterest,
                  showAskAgents: showInvestigate,
                ),
              ],
            ),
    );

    return Semantics(button: true, label: semanticsLabel, child: row);
  }
}
