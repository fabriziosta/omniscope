import '../market/equity_data_source.dart';
import '../portfolio/portfolio_catalog.dart';
import '../portfolio/portfolio_repository.dart';
import '../settings/data_source_settings.dart';
import '../trading/trade_executor.dart';
import 'live_venue_capabilities.dart';
import 'venue_kind.dart';

/// Stable in-app operation ids (app-truth — not a raw exchange API dump).
enum DataSourceOperationId {
  quotes,
  history,
  readLiveBalances,
  marketBuy,
  marketSell,
  scheduleBuySellRevalidate,
}

extension DataSourceOperationIdX on DataSourceOperationId {
  String get id => name;

  /// Short Settings / agent label.
  String get label => switch (this) {
        DataSourceOperationId.quotes => 'Quotes',
        DataSourceOperationId.history => 'History',
        DataSourceOperationId.readLiveBalances => 'Live balances',
        DataSourceOperationId.marketBuy => 'Market buy',
        DataSourceOperationId.marketSell => 'Market sell',
        DataSourceOperationId.scheduleBuySellRevalidate =>
          'Schedule buy/sell recheck',
      };

  /// Slightly longer muted copy for Settings.
  String get description => switch (this) {
        DataSourceOperationId.quotes => 'Latest prices',
        DataSourceOperationId.history => 'Candle / close history',
        DataSourceOperationId.readLiveBalances =>
          'Read Live portfolio balances',
        DataSourceOperationId.marketBuy =>
          'Market buy via agent Confirm / Autopilot',
        DataSourceOperationId.marketSell =>
          'Market sell via agent Confirm / Autopilot',
        DataSourceOperationId.scheduleBuySellRevalidate =>
          'Defer buy/sell to next Investing Schedule tick, then re-check',
      };

  static DataSourceOperationId? tryParse(String? raw) {
    final v = raw?.trim();
    if (v == null || v.isEmpty) return null;
    for (final id in DataSourceOperationId.values) {
      if (id.name == v) return id;
    }
    return null;
  }
}

/// Whether Omniscope can perform the operation right now.
enum DataSourceOperationAvailability {
  /// Ready to use (source enabled + credentials when required).
  available,

  /// Declared for this source but blocked (disabled toggle / missing creds /
  /// chat Schedule not Investing).
  locked,
}

/// One operation row for Settings chips or agent summaries.
class DataSourceOperationEntry {
  const DataSourceOperationEntry({
    required this.id,
    required this.availability,
    this.lockReason = '',
  });

  final DataSourceOperationId id;
  final DataSourceOperationAvailability availability;
  final String lockReason;

  bool get isAvailable =>
      availability == DataSourceOperationAvailability.available;

  String get label => id.label;

  Map<String, dynamic> toAgentJson() => {
        'id': id.id,
        'label': id.label,
        'available': isAvailable,
        if (lockReason.trim().isNotEmpty) 'lockReason': lockReason.trim(),
      };
}

/// Kind of data source / portfolio target in the operations catalog.
enum DataSourceOperationsKind {
  marketProvider,
  cryptoVenue,
  broker,
  practice,
}

/// Resolved operations for one provider, venue, or Practice book.
class DataSourceOperationsSnapshot {
  const DataSourceOperationsSnapshot({
    required this.sourceId,
    required this.displayName,
    required this.kind,
    required this.enabled,
    required this.operations,
    this.isPreferredAutopilotTarget = false,
  });

  final String sourceId;
  final String displayName;
  final DataSourceOperationsKind kind;
  final bool enabled;
  final List<DataSourceOperationEntry> operations;
  final bool isPreferredAutopilotTarget;

  List<DataSourceOperationEntry> get availableOperations => [
        for (final o in operations)
          if (o.isAvailable) o,
      ];

  String toAgentSummaryLine() {
    final parts = <String>[];
    for (final o in operations) {
      if (o.isAvailable) {
        parts.add(o.id.id);
      } else {
        parts.add('${o.id.id}(locked)');
      }
    }
    final preferred =
        isPreferredAutopilotTarget ? ' · Autopilot preferred' : '';
    final on = enabled ? 'enabled' : 'disabled';
    return '$displayName ($sourceId, $on): ${parts.join(', ')}$preferred';
  }

  Map<String, dynamic> toAgentJson() => {
        'id': sourceId,
        'displayName': displayName,
        'kind': kind.name,
        'enabled': enabled,
        if (isPreferredAutopilotTarget) 'preferredAutopilotTarget': true,
        'operations': [for (final o in operations) o.toAgentJson()],
      };
}

/// Builds app-truth operation lists for Settings and agent tools.
abstract final class DataSourceOperationsCatalog {
  /// Potential ops every equities market provider can declare.
  static const List<DataSourceOperationId> marketProviderPotential = [
    DataSourceOperationId.quotes,
    DataSourceOperationId.history,
  ];

  /// Potential ops for crypto / broker live venues.
  static const List<DataSourceOperationId> liveVenuePotential = [
    DataSourceOperationId.readLiveBalances,
    DataSourceOperationId.marketBuy,
    DataSourceOperationId.marketSell,
    DataSourceOperationId.scheduleBuySellRevalidate,
  ];

  /// Potential ops for Practice books.
  static const List<DataSourceOperationId> practicePotential = [
    DataSourceOperationId.marketBuy,
    DataSourceOperationId.marketSell,
    DataSourceOperationId.scheduleBuySellRevalidate,
  ];

  /// Snapshot for one equities market provider (Yahoo, …).
  static DataSourceOperationsSnapshot forMarketProvider({
    required EquityDataSource source,
    required bool enabled,
  }) {
    final ops = <DataSourceOperationEntry>[
      for (final id in marketProviderPotential)
        DataSourceOperationEntry(
          id: id,
          availability: enabled
              ? DataSourceOperationAvailability.available
              : DataSourceOperationAvailability.locked,
          lockReason: enabled ? '' : 'Enable this provider in Settings',
        ),
    ];
    return DataSourceOperationsSnapshot(
      sourceId: source.id,
      displayName: source.displayName,
      kind: DataSourceOperationsKind.marketProvider,
      enabled: enabled,
      operations: ops,
    );
  }

  /// Snapshot for a live crypto or broker venue.
  static DataSourceOperationsSnapshot forLiveVenue({
    required LiveVenueCapabilities client,
    required VenueKind venueKind,
    required bool enabled,
    bool scheduleRevalidateAvailable = true,
    String? preferredPortfolioId,
  }) {
    final canBalances = enabled && client.canFetchPortfolio;
    final canTrade = enabled && client.canPlaceOrders;
    final ops = <DataSourceOperationEntry>[
      DataSourceOperationEntry(
        id: DataSourceOperationId.readLiveBalances,
        availability: canBalances
            ? DataSourceOperationAvailability.available
            : DataSourceOperationAvailability.locked,
        lockReason: !enabled
            ? 'Enable this venue in Settings'
            : (!client.supportsLivePortfolio
                ? 'Live balances not supported'
                : 'Configure an API key and secret for this source'),
      ),
      DataSourceOperationEntry(
        id: DataSourceOperationId.marketBuy,
        availability: canTrade
            ? DataSourceOperationAvailability.available
            : DataSourceOperationAvailability.locked,
        lockReason: !enabled
            ? 'Enable this venue in Settings'
            : 'Configure an API key and secret for this source',
      ),
      DataSourceOperationEntry(
        id: DataSourceOperationId.marketSell,
        availability: canTrade
            ? DataSourceOperationAvailability.available
            : DataSourceOperationAvailability.locked,
        lockReason: !enabled
            ? 'Enable this venue in Settings'
            : 'Configure an API key and secret for this source',
      ),
      DataSourceOperationEntry(
        id: DataSourceOperationId.scheduleBuySellRevalidate,
        availability: canTrade && scheduleRevalidateAvailable
            ? DataSourceOperationAvailability.available
            : DataSourceOperationAvailability.locked,
        lockReason: !canTrade
            ? (!enabled
                ? 'Enable this venue in Settings'
                : 'Configure an API key and secret for this source')
            : 'Turn on Schedule for an Investing chat',
      ),
    ];
    final preferred = preferredPortfolioId?.trim() ?? '';
    return DataSourceOperationsSnapshot(
      sourceId: client.venueId,
      displayName: client.displayName,
      kind: venueKind == VenueKind.broker
          ? DataSourceOperationsKind.broker
          : DataSourceOperationsKind.cryptoVenue,
      enabled: enabled,
      operations: ops,
      isPreferredAutopilotTarget:
          preferred.isNotEmpty && preferred == client.venueId,
    );
  }

  /// Snapshot for one Practice book.
  static DataSourceOperationsSnapshot forPracticeBook({
    required String portfolioId,
    required String displayName,
    bool scheduleRevalidateAvailable = true,
    String? preferredPortfolioId,
  }) {
    final id = portfolioId.trim().isEmpty
        ? PortfolioDescriptor.practiceId
        : portfolioId.trim();
    final ops = <DataSourceOperationEntry>[
      const DataSourceOperationEntry(
        id: DataSourceOperationId.marketBuy,
        availability: DataSourceOperationAvailability.available,
      ),
      const DataSourceOperationEntry(
        id: DataSourceOperationId.marketSell,
        availability: DataSourceOperationAvailability.available,
      ),
      DataSourceOperationEntry(
        id: DataSourceOperationId.scheduleBuySellRevalidate,
        availability: scheduleRevalidateAvailable
            ? DataSourceOperationAvailability.available
            : DataSourceOperationAvailability.locked,
        lockReason: scheduleRevalidateAvailable
            ? ''
            : 'Turn on Schedule for an Investing chat',
      ),
    ];
    final preferred = preferredPortfolioId?.trim() ?? '';
    return DataSourceOperationsSnapshot(
      sourceId: id,
      displayName: displayName,
      kind: DataSourceOperationsKind.practice,
      enabled: true,
      operations: ops,
      isPreferredAutopilotTarget: preferred.isNotEmpty && preferred == id,
    );
  }

  /// Settings view: market providers + registered live venues (no Practice).
  static List<DataSourceOperationsSnapshot> buildForSettings({
    required EquityDataSourceRegistry equityRegistry,
    required DataSourceSettings dataSources,
    required List<LiveVenueCapabilities> cryptoClients,
    required List<LiveVenueCapabilities> brokerClients,
  }) {
    return [
      for (final entry in equityRegistry.all)
        forMarketProvider(
          source: entry.source,
          enabled: dataSources.isMarketEnabled(entry.source.id),
        ),
      for (final client in cryptoClients)
        forLiveVenue(
          client: client,
          venueKind: VenueKind.crypto,
          enabled: dataSources.isCryptoEnabled(client.venueId),
          // Product supports schedule recheck whenever trading can unlock.
          scheduleRevalidateAvailable: true,
        ),
      for (final client in brokerClients)
        forLiveVenue(
          client: client,
          venueKind: VenueKind.broker,
          enabled: dataSources.isBrokerEnabled(client.venueId),
          scheduleRevalidateAvailable: true,
        ),
    ];
  }

  /// Agent tool view: Practice books + live venues (+ optional market lines).
  static List<DataSourceOperationsSnapshot> buildForAgents({
    required PracticePortfolioStore portfolio,
    required TradeExecutor tradeExecutor,
    required DataSourceSettings dataSources,
    required List<LiveVenueCapabilities> cryptoClients,
    required List<LiveVenueCapabilities> brokerClients,
    EquityDataSourceRegistry? equityRegistry,
    String? preferredPortfolioId,
    bool scheduleRevalidateAvailable = false,
  }) {
    final out = <DataSourceOperationsSnapshot>[];

    if (equityRegistry != null) {
      for (final entry in equityRegistry.all) {
        out.add(
          forMarketProvider(
            source: entry.source,
            enabled: dataSources.isMarketEnabled(entry.source.id),
          ),
        );
      }
    }

    final books = portfolio.books;
    if (books.isEmpty) {
      out.add(
        forPracticeBook(
          portfolioId: PortfolioDescriptor.practiceId,
          displayName: 'Practice',
          scheduleRevalidateAvailable: scheduleRevalidateAvailable,
          preferredPortfolioId: preferredPortfolioId,
        ),
      );
    } else {
      for (final book in books) {
        out.add(
          forPracticeBook(
            portfolioId: book.id,
            displayName: book.displayName,
            scheduleRevalidateAvailable: scheduleRevalidateAvailable,
            preferredPortfolioId: preferredPortfolioId,
          ),
        );
      }
    }

    for (final client in cryptoClients) {
      out.add(
        forLiveVenue(
          client: client,
          venueKind: VenueKind.crypto,
          enabled: dataSources.isCryptoEnabled(client.venueId),
          scheduleRevalidateAvailable: scheduleRevalidateAvailable,
          preferredPortfolioId: preferredPortfolioId,
        ),
      );
    }
    for (final client in brokerClients) {
      out.add(
        forLiveVenue(
          client: client,
          venueKind: VenueKind.broker,
          enabled: dataSources.isBrokerEnabled(client.venueId),
          scheduleRevalidateAvailable: scheduleRevalidateAvailable,
          preferredPortfolioId: preferredPortfolioId,
        ),
      );
    }

    // Ensure tradable venue display names stay aligned with TradeExecutor.
    final byId = {for (final s in out) s.sourceId: s};
    for (final venue in tradeExecutor.tradableVenues) {
      final existing = byId[venue.id];
      if (existing == null) continue;
      if (existing.displayName != venue.displayName) {
        final idx = out.indexWhere((s) => s.sourceId == venue.id);
        if (idx >= 0) {
          out[idx] = DataSourceOperationsSnapshot(
            sourceId: existing.sourceId,
            displayName: venue.displayName,
            kind: existing.kind,
            enabled: existing.enabled,
            operations: existing.operations,
            isPreferredAutopilotTarget: existing.isPreferredAutopilotTarget,
          );
        }
      }
    }

    return out;
  }

  /// Compact multi-line summary for agent tools / prompts.
  static String toAgentSummary(List<DataSourceOperationsSnapshot> snapshots) {
    if (snapshots.isEmpty) {
      return 'No data sources registered.';
    }
    final buf = StringBuffer(
      'In-app data source operations (do not invent ops not listed):\n',
    );
    for (final s in snapshots) {
      buf.writeln('- ${s.toAgentSummaryLine()}');
    }
    buf.write(
      'Practice books always support market buy/sell without live venue '
      'credentials — treat them as real trade targets for Confirm / Autopilot. '
      'Do not block buy/sell/schedule intents only because crypto/broker rows '
      'are locked. Fills only target this chat\'s linked Autopilot portfolio '
      '(Practice by default when unset) — do not assume other books. '
      'scheduleBuySellRevalidate means emit defer_to_schedule=true '
      'on trade JSON so the next Investing Schedule tick re-checks before fill.',
    );
    return buf.toString();
  }
}
