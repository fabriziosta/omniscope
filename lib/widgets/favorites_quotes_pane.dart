import '../core/material_compat.dart'
    show ReorderableDragStartListener, ReorderableListView;
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../core/app_copy.dart';
import '../core/fade_page_route.dart';
import '../data/market/market_data_client.dart';
import '../data/market/models.dart';
import '../data/market/quote_sort.dart';
import '../data/settings/display_settings.dart';
import '../features/asset_detail/asset_detail_screen.dart';
import '../features/quotes/quotes_list_controller.dart';
import 'app_empty_view.dart';
import 'master_detail_shell.dart';
import 'quote_list_tile.dart';
import 'quote_sort_bar.dart';
import 'quotes_async_body.dart';

/// Shared Favorites content pane for Markets.
///
/// [onReorder] should persist the new order and return the updated symbol list
/// so the [QuotesListController] can stay in sync without remounting.
class FavoritesQuotesPane extends StatelessWidget {
  const FavoritesQuotesPane({
    super.key,
    required this.symbols,
    required this.subtitle,
    required this.emptyMessage,
    required this.onReorder,
    required this.onOpenMenu,
    this.blockedMessage,
    this.title = 'Favorites',
    this.errorTitle = 'Could not load Favorites',
    this.sourceLabelFor,
    this.sourceIsAgentFor,
    this.onClearAll,
    this.clearAllLabel = 'Clear all',
  });

  final List<String> symbols;
  final String subtitle;
  final String emptyMessage;
  final Future<List<String>> Function(int oldIndex, int newIndex) onReorder;
  final VoidCallback onOpenMenu;

  /// When non-null (e.g. no data sources enabled), shown instead of the list.
  final String? blockedMessage;

  final String title;
  final String errorTitle;

  /// Optional You/Agent label per symbol (Invest interest pane).
  final String? Function(String symbol)? sourceLabelFor;

  /// When [sourceLabelFor] is set, whether the chip uses Agent styling.
  final bool Function(String symbol)? sourceIsAgentFor;

  /// Clears the whole list (shown in the content pane trailing when non-empty).
  final VoidCallback? onClearAll;

  final String clearAllLabel;

  @override
  Widget build(BuildContext context) {
    final membershipKey = ([...symbols]..sort()).join('|');
    return ChangeNotifierProvider(
      key: ValueKey(membershipKey),
      create: (context) => QuotesListController(
        client: context.read<MarketDataClient>(),
        symbols: symbols,
        errorTitle: errorTitle,
      )..refresh(),
      child: _FavoritesQuotesPaneView(
        title: title,
        errorTitle: errorTitle,
        symbols: symbols,
        subtitle: subtitle,
        emptyMessage: emptyMessage,
        onReorder: onReorder,
        onOpenMenu: onOpenMenu,
        blockedMessage: blockedMessage,
        sourceLabelFor: sourceLabelFor,
        sourceIsAgentFor: sourceIsAgentFor,
        onClearAll: onClearAll,
        clearAllLabel: clearAllLabel,
      ),
    );
  }
}

class _FavoritesQuotesPaneView extends StatefulWidget {
  const _FavoritesQuotesPaneView({
    required this.title,
    required this.errorTitle,
    required this.symbols,
    required this.subtitle,
    required this.emptyMessage,
    required this.onReorder,
    required this.onOpenMenu,
    this.blockedMessage,
    this.sourceLabelFor,
    this.sourceIsAgentFor,
    this.onClearAll,
    this.clearAllLabel = 'Clear all',
  });

  final String title;
  final String errorTitle;
  final List<String> symbols;
  final String subtitle;
  final String emptyMessage;
  final Future<List<String>> Function(int oldIndex, int newIndex) onReorder;
  final VoidCallback onOpenMenu;
  final String? blockedMessage;
  final String? Function(String symbol)? sourceLabelFor;
  final bool Function(String symbol)? sourceIsAgentFor;
  final VoidCallback? onClearAll;
  final String clearAllLabel;

  @override
  State<_FavoritesQuotesPaneView> createState() =>
      _FavoritesQuotesPaneViewState();
}

class _FavoritesQuotesPaneViewState extends State<_FavoritesQuotesPaneView> {
  var _sortMode = QuoteSortMode.asListed;

  void _openAsset(String symbol) {
    pushFadePage(context, AssetDetailScreen(symbol: symbol));
  }

  List<Quote> _orderedQuotes(List<Quote> quotes) {
    final bySymbol = {for (final q in quotes) q.symbol: q};
    final listed = [
      for (final s in widget.symbols)
        if (bySymbol.containsKey(s)) bySymbol[s]!,
    ];
    return sortQuotes(listed, _sortMode);
  }

  @override
  Widget build(BuildContext context) {
    final density = context.watch<DisplaySettings>().listDensity;
    final gap = density == ListDensity.compact ? 4.0 : 8.0;
    final blocked = widget.blockedMessage;
    final showClear = widget.onClearAll != null &&
        blocked == null &&
        widget.symbols.isNotEmpty;
    final allowReorder = _sortMode == QuoteSortMode.asListed;

    return MasterDetailContentPane(
      title: widget.title,
      subtitle: widget.subtitle,
      onOpenMenu: widget.onOpenMenu,
      trailing: showClear
          ? ShadButton.outline(
              size: ShadButtonSize.sm,
              height: 44,
              onPressed: widget.onClearAll,
              child: Text(widget.clearAllLabel),
            )
          : null,
      body: blocked != null
          ? AppEmptyView(blocked)
          : widget.symbols.isEmpty
              ? AppEmptyView(widget.emptyMessage)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    QuoteSortBar(
                      value: _sortMode,
                      onChanged: (mode) {
                        if (mode == _sortMode) return;
                        setState(() => _sortMode = mode);
                      },
                    ),
                    Expanded(
                      child: KeyedSubtree(
                        key: ValueKey(_sortMode),
                        child: QuotesAsyncBody(
                          errorTitle: widget.errorTitle,
                          builder: (context, quotes) {
                            if (quotes.isEmpty) {
                              return const AppEmptyView(AppCopy.noQuotes);
                            }
                            final ordered = _orderedQuotes(quotes);
                            if (!allowReorder) {
                              return ListView.builder(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 8, 16, 24),
                                itemCount: ordered.length,
                                itemBuilder: (context, index) {
                                  final quote = ordered[index];
                                  return Padding(
                                    key: ValueKey(
                                      '${_sortMode.id}-${quote.symbol}',
                                    ),
                                    padding: EdgeInsets.only(
                                      bottom: index < ordered.length - 1
                                          ? gap
                                          : 0,
                                    ),
                                    child: QuoteListTile(
                                      quote: quote,
                                      density: density,
                                      onTap: () => _openAsset(quote.symbol),
                                      sourceLabel: widget.sourceLabelFor
                                          ?.call(quote.symbol),
                                      sourceIsAgent: widget.sourceIsAgentFor
                                              ?.call(quote.symbol) ??
                                          false,
                                    ),
                                  );
                                },
                              );
                            }
                            return ReorderableListView.builder(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 8, 16, 24),
                              itemCount: ordered.length,
                            onReorderItem: (oldIndex, newIndex) async {
                              final next =
                                  await widget.onReorder(oldIndex, newIndex);
                              if (!context.mounted) return;
                              context
                                  .read<QuotesListController>()
                                  .updateSymbols(next);
                            },
                            itemBuilder: (context, index) {
                              final quote = ordered[index];
                              return Padding(
                                key: ValueKey(quote.symbol),
                                padding: EdgeInsets.only(
                                  bottom: index < ordered.length - 1
                                      ? gap
                                      : 0,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: QuoteListTile(
                                        quote: quote,
                                        density: density,
                                        onTap: () =>
                                            _openAsset(quote.symbol),
                                        sourceLabel: widget.sourceLabelFor
                                            ?.call(quote.symbol),
                                        sourceIsAgent: widget
                                                .sourceIsAgentFor
                                                ?.call(quote.symbol) ??
                                            false,
                                      ),
                                    ),
                                    ReorderableDragStartListener(
                                      index: index,
                                      child: SizedBox(
                                        width: 44,
                                        height: 44,
                                        child: Icon(
                                          LucideIcons.gripVertical,
                                          size: 18,
                                          color: ShadTheme.of(context)
                                              .colorScheme
                                              .mutedForeground,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }
}
