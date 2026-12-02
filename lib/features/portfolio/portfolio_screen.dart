import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/brand_colors.dart';
import '../../core/fade_page_route.dart';
import '../../core/formatting.dart';
import '../../data/agents/agent_launch.dart';
import '../../data/crypto/crypto_exchange_registry.dart';
import '../../data/market/market_data_client.dart';
import '../../data/market/models.dart';
import '../../data/portfolio/models.dart';
import '../../data/portfolio/portfolio_allocation.dart';
import '../../data/portfolio/portfolio_catalog.dart';
import '../../data/portfolio/portfolio_repository.dart';
import '../../data/portfolio/portfolio_settings_repository.dart';
import '../../data/settings/data_source_settings.dart';
import '../../data/settings/display_settings.dart';
import '../../data/settings/env_secrets_repository.dart';
import '../../data/settings/settings_listen_keys.dart';
import '../../data/trading/broker_exchange_registry.dart';
import '../../data/venues/exchange_portfolio.dart';
import '../../widgets/agent_launch_button.dart';
import '../../widgets/allocation_pie_chart.dart';
import '../../widgets/app_progress.dart';
import '../../widgets/app_text.dart';
import '../../widgets/app_tooltip.dart';
import '../../widgets/master_detail_shell.dart';
import '../../widgets/metric_stat.dart';
import '../../widgets/overflow_actions_menu.dart';
import '../../widgets/summary_well.dart';
import '../../widgets/tappable_nav_row.dart';
import '../agents/agent_launch_actions.dart';
import '../asset_detail/asset_detail_screen.dart';
import 'portfolio_options_menu.dart';
import 'portfolio_screen_controller.dart';

class PortfolioScreen extends StatelessWidget {
  const PortfolioScreen({super.key});

  static const wideBreakpoint = MasterDetailShell.wideBreakpointDefault;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (context) => PortfolioScreenController(
        marketData: context.read<MarketDataClient>(),
        portfolio: context.read<PortfolioRepository>(),
        cryptoRegistry: context.read<CryptoExchangeRegistry>(),
        brokerRegistry: context.read<BrokerExchangeRegistry>(),
        dataSources: context.read<DataSourceSettings>(),
      )..refreshQuotes(),
      child: const _PortfolioView(),
    );
  }
}

class _PortfolioView extends StatefulWidget {
  const _PortfolioView();

  @override
  State<_PortfolioView> createState() => _PortfolioViewState();
}

class _PortfolioViewState extends State<_PortfolioView> {
  String _selectedId = PortfolioDescriptor.practiceId;
  DataSourceSettings? _dataSources;
  PortfolioRepository? _portfolio;
  List<String> _holdingsSymbols = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextSources = context.read<DataSourceSettings>();
    if (!identical(_dataSources, nextSources)) {
      _dataSources?.removeListener(_onDataSourcesChanged);
      _dataSources = nextSources..addListener(_onDataSourcesChanged);
    }
    final nextPortfolio = context.read<PortfolioRepository>();
    if (!identical(_portfolio, nextPortfolio)) {
      _portfolio?.removeListener(_onPortfolioChanged);
      _portfolio = nextPortfolio..addListener(_onPortfolioChanged);
      _holdingsSymbols = [
        for (final book in nextPortfolio.books)
          for (final h in book.state.holdings) h.symbol,
      ];
    }
  }

  @override
  void dispose() {
    _dataSources?.removeListener(_onDataSourcesChanged);
    _portfolio?.removeListener(_onPortfolioChanged);
    super.dispose();
  }

  void _onDataSourcesChanged() {
    if (!mounted) return;
    // Quotes always; live balances only when Live venues are ready.
    final controller = context.read<PortfolioScreenController>();
    controller.refreshQuotes();
    if (controller.hasLive) {
      controller.refreshLivePortfolios();
    }
  }

  void _onPortfolioChanged() {
    if (!mounted || _portfolio == null) return;
    final next = context.read<PortfolioScreenController>().allPracticeSymbols;
    if (_listEquals(next, _holdingsSymbols)) return;
    _holdingsSymbols = next;
    context.read<PortfolioScreenController>().refreshQuotes();
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _select(String id) {
    setState(() => _selectedId = id);
    if (!PortfolioDescriptor.isPracticeId(id) && mounted) {
      context.read<PortfolioScreenController>().refreshLivePortfolios();
    }
  }

  PortfolioDescriptor? _byId(List<PortfolioDescriptor> list, String? id) {
    if (id == null) return null;
    for (final d in list) {
      if (d.id == id) return d;
    }
    return null;
  }

  void _onPortfolioDeleted(String deletedId) {
    if (!mounted) return;
    if (_selectedId != deletedId) return;
    final portfolio = context.read<PortfolioRepository>();
    final nicknames = context.read<PortfolioSettingsRepository>().nicknames;
    final descriptors = PortfolioCatalog.list(
      registry: context.read<CryptoExchangeRegistry>(),
      brokerRegistry: context.read<BrokerExchangeRegistry>(),
      dataSources: context.read<DataSourceSettings>(),
      practiceBooks: portfolio.books,
      nicknames: nicknames,
    );
    final next = descriptors.isEmpty ? null : descriptors.first.id;
    setState(() {
      _selectedId = next ?? PortfolioDescriptor.practiceId;
    });
  }

  void _onLiveDisconnected(String venueId) {
    if (!mounted) return;
    final portfolio = context.read<PortfolioRepository>();
    final nicknames = context.read<PortfolioSettingsRepository>().nicknames;
    final descriptors = PortfolioCatalog.list(
      registry: context.read<CryptoExchangeRegistry>(),
      brokerRegistry: context.read<BrokerExchangeRegistry>(),
      dataSources: context.read<DataSourceSettings>(),
      practiceBooks: portfolio.books,
      nicknames: nicknames,
    );
    if (_byId(descriptors, venueId) != null) return;
    final next = descriptors.isEmpty
        ? PortfolioDescriptor.practiceId
        : descriptors.first.id;
    setState(() => _selectedId = next);
    context.read<PortfolioScreenController>().refreshLivePortfolios();
  }

  Future<void> _newPractice({VoidCallback? closeNav}) async {
    final created = await PortfolioOptions.createPractice(context);
    if (created == null || !mounted) return;
    _select(created.id);
    closeNav?.call();
  }

  Future<void> _connectLive({VoidCallback? closeNav}) async {
    final pending =
        context.read<PortfolioScreenController>().pendingLiveClients;
    final connected = await PortfolioOptions.connectLive(
      context,
      pending: pending,
    );
    if (!connected || !mounted) return;
    // Credentials apply asynchronously via EnvSecrets listeners; refresh
    // and select the venue if it is now ready.
    final controller = context.read<PortfolioScreenController>();
    controller.syncLiveClientsIfNeeded();
    await controller.refreshLivePortfolios();
    if (!mounted) return;
    final portfolio = context.read<PortfolioRepository>();
    final nicknames = context.read<PortfolioSettingsRepository>().nicknames;
    final descriptors = PortfolioCatalog.list(
      registry: context.read<CryptoExchangeRegistry>(),
      brokerRegistry: context.read<BrokerExchangeRegistry>(),
      dataSources: context.read<DataSourceSettings>(),
      practiceBooks: portfolio.books,
      nicknames: nicknames,
    );
    // Prefer a newly ready live venue that was among pending.
    for (final p in pending) {
      final match = _byId(descriptors, p.venueId);
      if (match != null) {
        _select(match.id);
        closeNav?.call();
        return;
      }
    }
    closeNav?.call();
  }

  Widget _optionsMenu(PortfolioDescriptor desc) {
    final canDelete = context.read<PortfolioRepository>().canDelete;
    return PortfolioOptionsMenu(
      descriptor: desc,
      canDeletePractice: canDelete,
      onDeleted: () => _onPortfolioDeleted(desc.id),
      onDisconnected: () => _onLiveDisconnected(desc.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final priceFormat = context.select<DisplaySettings, PriceFormat>(
      (d) => d.priceFormat,
    );
    final portfolio = context.watch<PortfolioRepository>();
    final nicknames =
        context.watch<PortfolioSettingsRepository>().nicknames;
    // Rebuild when exchange credential readiness or source toggles change
    // so Live subgroups appear without listening to unrelated secret edits.
    context.select<EnvSecretsRepository, String>(exchangeCredsFingerprint);
    context.select<DataSourceSettings, String>(dataSourceFingerprint);
    final controller = context.watch<PortfolioScreenController>();
    controller.syncLiveClientsIfNeeded();

    final descriptors = PortfolioCatalog.list(
      registry: context.read<CryptoExchangeRegistry>(),
      brokerRegistry: context.read<BrokerExchangeRegistry>(),
      dataSources: context.read<DataSourceSettings>(),
      practiceBooks: portfolio.books,
      nicknames: nicknames,
    );
    final pendingLive = controller.pendingLiveClients;

    // Heal selection if the current id was deleted / disconnected.
    if (_byId(descriptors, _selectedId) == null && descriptors.isNotEmpty) {
      final fallback = descriptors.first.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_byId(descriptors, _selectedId) == null) {
          setState(() => _selectedId = fallback);
        }
      });
    }

    final selected = _byId(descriptors, _selectedId) ??
        (descriptors.isEmpty ? null : descriptors.first);

    if (selected == null) {
      return const SizedBox.shrink();
    }

    final practiceState = selected.isPractice
        ? portfolio.stateFor(selected.id)
        : null;

    return MasterDetailShell<PortfolioDescriptor>(
      selected: selected,
      sidebarBuilder: (context, highlighted, {required closeNav}) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ShadButton(
                    size: ShadButtonSize.sm,
                    onPressed: portfolio.canCreate
                        ? () => _newPractice(closeNav: closeNav)
                        : null,
                    child: const Text('New practice'),
                  ),
                  if (pendingLive.isNotEmpty)
                    ShadButton.outline(
                      size: ShadButtonSize.sm,
                      onPressed: () => _connectLive(closeNav: closeNav),
                      child: const Text('Connect live'),
                    ),
                ],
              ),
            ),
            Expanded(
              child: MasterDetailNavList(
                tiles: [
                  for (final desc in descriptors)
                    _PortfolioNavTile(
                      key: ValueKey(desc.id),
                      descriptor: desc,
                      meta: desc.isPractice
                          ? formatDisplayMoney(
                              controller.paperTotalFor(
                                portfolio.stateFor(desc.id),
                              ),
                              priceFormat,
                            )
                          : formatDisplayMoney(
                              controller.liveByExchange[desc.id]?.totalValue,
                              priceFormat,
                            ),
                      selected: highlighted.id == desc.id,
                      canDeletePractice: portfolio.canDelete,
                      onOpen: () {
                        _select(desc.id);
                        closeNav();
                      },
                      onDeleted: () => _onPortfolioDeleted(desc.id),
                      onDisconnected: () => _onLiveDisconnected(desc.id),
                    ),
                ],
              ),
            ),
          ],
        );
      },
      contentBuilder: (context, desc, {required onOpenMenu}) {
        if (desc.isPractice) {
          final state = practiceState ?? portfolio.stateFor(desc.id);
          final holdingsValue = controller.holdingsValueFor(state);
          final paperTotal = controller.paperTotalFor(state);
          final unrealized = controller.unrealizedFor(state);
          return MasterDetailContentPane(
            key: ValueKey('portfolio-practice-${desc.id}'),
            title: desc.displayName,
            subtitle: 'Fake money for learning — not real funds.',
            onOpenMenu: onOpenMenu,
            trailing: _optionsMenu(desc),
            body: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                _PracticeBody(
                  portfolioId: desc.id,
                  cash: state.cash,
                  holdingsValue: holdingsValue,
                  paperTotal: paperTotal,
                  unrealized: unrealized,
                  holdings: state.holdings,
                  quotes: controller.quotes,
                  quoteError: controller.quoteError,
                  onOpenHolding: (symbol) {
                    pushFadePage(
                      context,
                      AssetDetailScreen(symbol: symbol),
                    ).then((_) {
                      if (context.mounted) {
                        controller.refreshQuotes();
                      }
                    });
                  },
                ),
              ],
            ),
          );
        }

        return MasterDetailContentPane(
          key: ValueKey('portfolio-live-${desc.id}'),
          title: desc.displayName,
          subtitle: 'Read-only balances from your API credentials.',
          onOpenMenu: onOpenMenu,
          trailing: _optionsMenu(desc),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              _LiveBody(
                exchangeId: desc.id,
                exchangeName: desc.displayName,
                snapshot: controller.liveByExchange[desc.id],
                error: controller.liveErrors[desc.id],
                loading: controller.loadingLive &&
                    !controller.liveByExchange.containsKey(desc.id) &&
                    !controller.liveErrors.containsKey(desc.id),
                onRetry: controller.refreshLivePortfolios,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PortfolioNavTile extends StatelessWidget {
  const _PortfolioNavTile({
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

class _PracticeBody extends StatelessWidget {
  const _PracticeBody({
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
            _HoldingTile(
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

class _LiveBody extends StatelessWidget {
  const _LiveBody({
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
            _BalanceTile(
              exchangeId: exchangeId,
              balance: data.balances[i],
            ),
          ],
      ],
    );
  }
}

class _HoldingTile extends StatelessWidget {
  const _HoldingTile({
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

class _BalanceTile extends StatelessWidget {
  const _BalanceTile({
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
