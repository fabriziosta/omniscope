import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../../core/app_copy.dart';
import '../../core/fade_page_route.dart';
import '../../data/agents/agent_launch.dart';
import '../../data/market/equity_data_source.dart';
import '../../data/market/market_data_client.dart';
import '../../data/market/models.dart';
import '../../data/market/quote_sort.dart';
import '../../data/settings/data_source_settings.dart';
import '../../data/settings/display_settings.dart';
import '../../widgets/agent_launch_button.dart';
import '../../widgets/app_empty_view.dart';
import '../../widgets/master_detail_shell.dart';
import '../../widgets/quote_list_tile.dart';
import '../../widgets/quote_sort_bar.dart';
import '../../widgets/quotes_async_body.dart';
import '../../widgets/quotes_load_more_bar.dart';
import '../../widgets/quotes_paging_error_listener.dart';
import '../../widgets/symbol_search.dart';
import '../asset_detail/asset_detail_screen.dart';
import '../quotes/quotes_list_controller.dart';

/// Markets subgroup content pane: header chrome + quote list for [kind].
///
/// Remount with a [ValueKey] on [kind] when the sidebar selection changes.
class MarketKindPane extends StatelessWidget {
  const MarketKindPane({
    super.key,
    required this.kind,
    required this.onOpenMenu,
  });

  final MarketAssetKind kind;
  final VoidCallback onOpenMenu;

  @override
  Widget build(BuildContext context) {
    final symbols = watchlistSymbolsForKind(kind);
    return ChangeNotifierProvider(
      create: (context) => QuotesListController(
        client: context.read<MarketDataClient>(),
        symbols: symbols,
        errorTitle: 'Could not load ${kind.label}',
      )..refresh(),
      child: _MarketKindPaneView(
        kind: kind,
        onOpenMenu: onOpenMenu,
      ),
    );
  }
}

class _MarketKindPaneView extends StatefulWidget {
  const _MarketKindPaneView({
    required this.kind,
    required this.onOpenMenu,
  });

  final MarketAssetKind kind;
  final VoidCallback onOpenMenu;

  @override
  State<_MarketKindPaneView> createState() => _MarketKindPaneViewState();
}

class _MarketKindPaneViewState extends State<_MarketKindPaneView> {
  DataSourceSettings? _dataSources;
  var _sortMode = QuoteSortMode.asListed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context.read<DataSourceSettings>();
    if (!identical(_dataSources, next)) {
      _dataSources?.removeListener(_onDataSourcesChanged);
      _dataSources = next..addListener(_onDataSourcesChanged);
    }
  }

  @override
  void dispose() {
    _dataSources?.removeListener(_onDataSourcesChanged);
    super.dispose();
  }

  void _onDataSourcesChanged() {
    if (!mounted) return;
    final equities = context.read<EquityDataSourceRegistry>();
    final enabled = equities.enabledWhere(_dataSources!.isMarketEnabled);
    if (enabled.isNotEmpty) {
      context.read<QuotesListController>().refresh();
    } else {
      setState(() {});
    }
  }

  void _openAsset(String symbol) {
    pushFadePage(context, AssetDetailScreen(symbol: symbol));
  }

  @override
  Widget build(BuildContext context) {
    final dataSources = context.watch<DataSourceSettings>();
    final equities = context.watch<EquityDataSourceRegistry>();
    final enabledEquities =
        equities.enabledWhere(dataSources.isMarketEnabled);
    final title = widget.kind.label;
    final density = context.watch<DisplaySettings>().listDensity;
    final gap = density == ListDensity.compact ? 4.0 : 8.0;

    return MasterDetailContentPane(
      title: title,
      subtitle: 'Curated symbols. Load more for the next page.',
      onOpenMenu: widget.onOpenMenu,
      trailing: const AgentLaunchButton(
        intent: AgentLaunchIntent.explainMarketsLiteracy,
        outline: true,
      ),
      body: enabledEquities.isEmpty
          ? const AppEmptyView(AppCopy.noMarketSourcesEnabled)
          : QuotesPagingErrorListener(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SymbolSearchBar(onSymbolSelected: _openAsset),
                  QuoteSortBar(
                    value: _sortMode,
                    onChanged: (mode) {
                      if (mode == _sortMode) return;
                      setState(() => _sortMode = mode);
                    },
                  ),
                  Expanded(
                    // Key forces the quote body to remount when sort changes so
                    // the list cannot keep a stale child order.
                    child: KeyedSubtree(
                      key: ValueKey(_sortMode),
                      child: QuotesAsyncBody(
                        errorTitle: 'Could not load $title',
                        builder: (context, quotes) {
                          if (quotes.isEmpty) {
                            return const AppEmptyView(AppCopy.noQuotes);
                          }
                          final ordered = sortQuotes(quotes, _sortMode);
                          return ListView.builder(
                            key: PageStorageKey<String>(
                              'markets-quotes-${_sortMode.id}',
                            ),
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                            itemCount: ordered.length + 1,
                            itemBuilder: (context, index) {
                              if (index == ordered.length) {
                                return const QuotesLoadMoreBar();
                              }
                              final quote = ordered[index];
                              return Padding(
                                key: ValueKey(
                                  '${_sortMode.id}-${quote.symbol}',
                                ),
                                padding: EdgeInsets.only(
                                  bottom: index < ordered.length - 1 ? gap : 0,
                                ),
                                child: QuoteListTile(
                                  quote: quote,
                                  density: density,
                                  onTap: () => _openAsset(quote.symbol),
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
            ),
    );
  }
}
