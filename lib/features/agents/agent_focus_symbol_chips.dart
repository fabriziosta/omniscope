import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/fade_page_route.dart';
import '../asset_detail/asset_detail_screen.dart';

/// Focus symbols for this chat — shown just above the composer.
///
/// Read-only for the user: tap opens asset detail. Only the agent may
/// pin / unpin via `pinChatSymbols` / `unpinChatSymbols`.
class FocusSymbolChips extends StatelessWidget {
  const FocusSymbolChips({
    super.key,
    required this.symbols,
    this.dense = false,
    this.showLabel = true,
    this.padding = const EdgeInsets.fromLTRB(16, 0, 16, 8),
  });

  final List<String> symbols;

  /// Compact chips for sidebar rows (smaller padding / height).
  final bool dense;

  /// When false, omits the "In this chat" label (sidebar).
  final bool showLabel;

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    if (symbols.isEmpty) return const SizedBox.shrink();
    final theme = ShadTheme.of(context);
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showLabel) ...[
            Text(
              'In this chat',
              style: theme.textTheme.muted.copyWith(fontSize: 10),
            ),
            const SizedBox(height: 4),
          ],
          Wrap(
            spacing: dense ? 4 : 6,
            runSpacing: dense ? 4 : 6,
            children: [
              for (final symbol in symbols)
                FocusSymbolChip(symbol: symbol, dense: dense),
            ],
          ),
        ],
      ),
    );
  }
}

class FocusSymbolChip extends StatelessWidget {
  const FocusSymbolChip({
    super.key,
    required this.symbol,
    this.dense = false,
  });

  final String symbol;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final height = dense ? 22.0 : 28.0;
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: theme.colorScheme.secondary.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(height / 2),
        border: Border.all(color: theme.colorScheme.border),
      ),
      child: ShadButton.ghost(
        size: ShadButtonSize.sm,
        height: height,
        padding: EdgeInsets.symmetric(horizontal: dense ? 8 : 10),
        onPressed: () {
          pushFadePage(context, AssetDetailScreen(symbol: symbol));
        },
        child: Text(
          symbol,
          style: theme.textTheme.small.copyWith(
            fontSize: dense ? 11 : 12,
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
