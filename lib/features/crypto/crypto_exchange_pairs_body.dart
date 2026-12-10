import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../../core/fade_page_route.dart';
import '../../data/agents/agent_launch.dart';
import '../../data/crypto/crypto_exchange_client.dart';
import '../../data/market/market_data_client.dart';
import '../../widgets/agent_launch_button.dart';
import '../../widgets/master_detail_shell.dart';
import '../../widgets/quotes_browse_list.dart';
import '../../widgets/quotes_paging_error_listener.dart';
import '../asset_detail/asset_detail_screen.dart';
import '../quotes/quotes_list_controller.dart';

/// Spot pairs content pane for one [CryptoExchangeClient].
class CryptoExchangePairsPane extends StatelessWidget {
  const CryptoExchangePairsPane({
    super.key,
    required this.client,
    required this.onOpenMenu,
  });

  final CryptoExchangeClient client;
  final VoidCallback onOpenMenu;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (context) {
        final controller = QuotesListController(
          client: context.read<MarketDataClient>(),
          symbols: client.exchange.defaultSymbols,
          errorTitle: 'Could not load crypto',
        );
        () async {
          final curatedCount = client.exchange.defaultSymbols.length;
          unawaited(controller.refresh());
          try {
            final discovered = await client.browseSymbols();
            if (discovered.isEmpty) return;
            controller.updateSymbols(discovered);
            if (discovered.length > curatedCount) {
              await controller.refresh();
            }
          } catch (_) {
            // Keep curated defaults.
          }
          SchedulerBinding.instance.addPostFrameCallback((_) {
            if (controller.hasMore && !controller.loadingMore) {
              unawaited(controller.loadMore());
            }
          });
        }();
        return controller;
      },
      child: _CryptoExchangePairsPaneView(
        displayName: client.exchange.displayName,
        exchangeId: client.exchange.id,
        onOpenMenu: onOpenMenu,
      ),
    );
  }
}

class _CryptoExchangePairsPaneView extends StatefulWidget {
  const _CryptoExchangePairsPaneView({
    required this.displayName,
    required this.exchangeId,
    required this.onOpenMenu,
  });

  final String displayName;
  final String exchangeId;
  final VoidCallback onOpenMenu;

  @override
  State<_CryptoExchangePairsPaneView> createState() =>
      _CryptoExchangePairsPaneViewState();
}

class _CryptoExchangePairsPaneViewState
    extends State<_CryptoExchangePairsPaneView> {
  void _openAsset(String symbol) {
    pushFadePage(context, AssetDetailScreen(symbol: symbol));
  }

  @override
  Widget build(BuildContext context) {
    return MasterDetailContentPane(
      title: 'Spot pairs',
      subtitle:
          '${widget.displayName} spot USD pairs (public market data). '
          'Load more to browse additional instruments.',
      onOpenMenu: widget.onOpenMenu,
      trailing: AgentLaunchButton(
        intent: AgentLaunchIntent.explainCryptoSpot,
        exchangeId: widget.exchangeId,
        outline: true,
        showTradeOption: false,
      ),
      body: QuotesPagingErrorListener(
        child: QuotesBrowseList(
          errorTitle: 'Could not load crypto',
          onSymbolSelected: _openAsset,
          cryptoExchangeId: widget.exchangeId,
        ),
      ),
    );
  }
}
