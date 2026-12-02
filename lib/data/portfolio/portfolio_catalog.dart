import '../crypto/crypto_exchange_registry.dart';
import '../settings/data_source_settings.dart';
import '../trading/broker_exchange_registry.dart';
import 'practice_book.dart';

/// Origin of a portfolio shown on the Portfolio tab.
enum PortfolioKind { practice, live }

/// Stable identity for one portfolio subgroup (practice book or live exchange).
class PortfolioDescriptor {
  const PortfolioDescriptor({
    required this.id,
    required this.displayName,
    required this.kind,
  });

  factory PortfolioDescriptor.practice({
    String id = practiceId,
    String displayName = 'Practice',
  }) =>
      PortfolioDescriptor(
        id: id,
        displayName: displayName,
        kind: PortfolioKind.practice,
      );

  factory PortfolioDescriptor.live({
    required String id,
    required String displayName,
  }) =>
      PortfolioDescriptor(
        id: id,
        displayName: displayName,
        kind: PortfolioKind.live,
      );

  /// Legacy / default config id for the first local paper book.
  static const practiceId = 'practice';

  /// True when [id] refers to a practice (paper) book.
  static bool isPracticeId(String id) {
    final key = id.trim();
    if (key.isEmpty) return false;
    return key == practiceId || key.startsWith('practice_');
  }

  final String id;
  final String displayName;
  final PortfolioKind kind;

  bool get isPractice => kind == PortfolioKind.practice;
  bool get isLive => kind == PortfolioKind.live;
}

/// Builds the unified Practice + Live portfolio list for UI.
class PortfolioCatalog {
  const PortfolioCatalog._();

  /// Practice books first (from [practiceBooks]), then each enabled live venue.
  ///
  /// When [includePendingLive] is true, also include enabled venues that
  /// support live portfolio but still need credentials.
  ///
  /// [nicknames] overlays live venue display names (practice names come from
  /// each [PracticeBook.displayName]).
  static List<PortfolioDescriptor> list({
    required CryptoExchangeRegistry registry,
    required DataSourceSettings dataSources,
    BrokerExchangeRegistry brokerRegistry = BrokerExchangeRegistry.empty,
    bool includePendingLive = false,
    List<PracticeBook> practiceBooks = const [],
    Map<String, String> nicknames = const {},
  }) {
    final out = <PortfolioDescriptor>[];
    final seen = <String>{};

    if (practiceBooks.isEmpty) {
      final id = PortfolioDescriptor.practiceId;
      out.add(
        PortfolioDescriptor.practice(
          id: id,
          displayName: _nicknameOr(id, 'Practice', nicknames),
        ),
      );
      seen.add(id);
    } else {
      for (final book in practiceBooks) {
        if (!seen.add(book.id)) continue;
        out.add(
          PortfolioDescriptor.practice(
            id: book.id,
            displayName: book.displayName,
          ),
        );
      }
    }

    void addLive(String id, String venueName) {
      if (!seen.add(id)) return;
      out.add(
        PortfolioDescriptor.live(
          id: id,
          displayName: _nicknameOr(id, venueName, nicknames),
        ),
      );
    }

    for (final client in registry.portfolioClientsWhere(
      dataSources.isCryptoEnabled,
    )) {
      addLive(client.exchange.id, client.exchange.displayName);
    }

    for (final client in brokerRegistry.portfolioClientsWhere(
      dataSources.isBrokerEnabled,
    )) {
      addLive(client.broker.id, client.broker.displayName);
    }

    if (includePendingLive) {
      for (final client in registry.enabledWhere(dataSources.isCryptoEnabled)) {
        if (!client.supportsLivePortfolio) continue;
        addLive(client.exchange.id, client.exchange.displayName);
      }
      for (final client
          in brokerRegistry.enabledWhere(dataSources.isBrokerEnabled)) {
        if (!client.supportsLivePortfolio) continue;
        addLive(client.broker.id, client.broker.displayName);
      }
    }

    return out;
  }

  static String _nicknameOr(
    String id,
    String fallback,
    Map<String, String> nicknames,
  ) {
    final nick = nicknames[id]?.trim();
    if (nick != null && nick.isNotEmpty) return nick;
    return fallback;
  }
}
