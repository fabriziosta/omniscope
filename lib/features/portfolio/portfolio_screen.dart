import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/fade_page_route.dart';
import '../../core/formatting.dart';
import '../../core/shell_navigation.dart';
import '../../data/crypto/crypto_exchange_registry.dart';
import '../../data/market/market_data_client.dart';
import '../../data/portfolio/portfolio_catalog.dart';
import '../../data/portfolio/portfolio_repository.dart';
import '../../data/portfolio/portfolio_settings_repository.dart';
import '../../data/settings/data_source_settings.dart';
import '../../data/settings/display_settings.dart';
import '../../data/settings/env_secrets_repository.dart';
import '../../data/settings/settings_listen_keys.dart';
import '../../data/trading/broker_exchange_registry.dart';
import '../../widgets/master_detail_shell.dart';
import '../asset_detail/asset_detail_screen.dart';
import 'portfolio_holding_tiles.dart';
import 'portfolio_live_body.dart';
import 'portfolio_options_menu.dart';
import 'portfolio_practice_body.dart';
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
  ShellNavigationController? _shellNav;
  List<String> _holdingsSymbols = const [];
  var _wasHomeTab = true;

  bool get _isHomeTabVisible =>
      _shellNav?.tabIndex == ShellNavigationController.homeTabIndex;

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
    final nextShell = context.read<ShellNavigationController>();
    if (!identical(_shellNav, nextShell)) {
      _shellNav?.removeListener(_onShellNavChanged);
      _shellNav = nextShell..addListener(_onShellNavChanged);
      _wasHomeTab = _isHomeTabVisible;
    }
  }

  @override
  void dispose() {
    _dataSources?.removeListener(_onDataSourcesChanged);
    _portfolio?.removeListener(_onPortfolioChanged);
    _shellNav?.removeListener(_onShellNavChanged);
    super.dispose();
  }

  void _onShellNavChanged() {
    if (!mounted) return;
    final onHome = _isHomeTabVisible;
    if (onHome && !_wasHomeTab) {
      // Refresh when returning to Home — events while off-tab were skipped.
      final controller = context.read<PortfolioScreenController>();
      controller.refreshQuotes();
      if (controller.hasLive) {
        controller.refreshLivePortfolios();
      }
    }
    _wasHomeTab = onHome;
  }

  void _onDataSourcesChanged() {
    if (!mounted || !_isHomeTabVisible) return;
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
    if (!_isHomeTabVisible) return;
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
                    PortfolioNavTile(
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
                PracticePortfolioBody(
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
              LivePortfolioBody(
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
