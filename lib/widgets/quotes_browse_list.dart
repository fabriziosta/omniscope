import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../core/app_copy.dart';
import '../data/market/quote_sort.dart';
import '../data/settings/display_settings.dart';
import 'app_empty_view.dart';
import 'quote_list_tile.dart';
import 'quote_sort_bar.dart';
import 'quotes_async_body.dart';
import 'quotes_load_more_bar.dart';
import 'symbol_search.dart';

/// Search, sort, async quotes list, and load-more footer shared by Markets
/// kind panes and crypto exchange spot panes.
class QuotesBrowseList extends StatefulWidget {
  const QuotesBrowseList({
    super.key,
    required this.errorTitle,
    required this.onSymbolSelected,
    this.listPageStorageKeyPrefix,
    this.cryptoExchangeId,
  });

  final String errorTitle;
  final ValueChanged<String> onSymbolSelected;

  /// When set, [ListView] gets a [PageStorageKey] for scroll restore per sort.
  final String? listPageStorageKeyPrefix;

  /// Passed through to [QuoteListTile] for crypto spot rows.
  final String? cryptoExchangeId;

  @override
  State<QuotesBrowseList> createState() => _QuotesBrowseListState();
}

class _QuotesBrowseListState extends State<QuotesBrowseList> {
  var _sortMode = QuoteSortMode.asListed;

  @override
  Widget build(BuildContext context) {
    final density = context.watch<DisplaySettings>().listDensity;
    final gap = density == ListDensity.compact ? 4.0 : 8.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SymbolSearchBar(onSymbolSelected: widget.onSymbolSelected),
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
                final ordered = sortQuotes(quotes, _sortMode);
                final prefix = widget.listPageStorageKeyPrefix;
                return ListView.builder(
                  key: prefix == null
                      ? null
                      : PageStorageKey<String>('$prefix-${_sortMode.id}'),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  itemCount: ordered.length + 1,
                  itemBuilder: (context, index) {
                    if (index == ordered.length) {
                      return const QuotesLoadMoreBar();
                    }
                    final quote = ordered[index];
                    return Padding(
                      key: ValueKey('${_sortMode.id}-${quote.symbol}'),
                      padding: EdgeInsets.only(
                        bottom: index < ordered.length - 1 ? gap : 0,
                      ),
                      child: QuoteListTile(
                        quote: quote,
                        density: density,
                        cryptoExchangeId: widget.cryptoExchangeId,
                        onTap: () => widget.onSymbolSelected(quote.symbol),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
