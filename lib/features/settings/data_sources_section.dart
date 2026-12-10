import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../data/crypto/crypto_exchange_client.dart';
import '../../data/crypto/crypto_exchange_registry.dart';
import '../../data/market/equity_data_source.dart';
import '../../data/settings/data_source_settings.dart';
import '../../data/settings/env_secrets_repository.dart';
import '../../data/trading/broker_exchange_client.dart';
import '../../data/trading/broker_exchange_registry.dart';
import '../../data/venues/data_source_operations.dart';
import '../../data/venues/live_venue_capabilities.dart';
import '../../data/venues/venue_catalog.dart';
import '../../data/venues/venue_credential_schema.dart';
import '../../data/venues/venue_kind.dart';
import 'settings_option_tiles.dart';
import 'venue_credentials_editor.dart';

class DataSourcesSectionBody extends StatelessWidget {
  const DataSourcesSectionBody({super.key, this.subsectionKeys});

  /// Optional scroll anchors keyed by subsection id (unused when Data sources
  /// has no sidebar subsections).
  final Map<String, GlobalKey>? subsectionKeys;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final settings = context.watch<DataSourceSettings>();
    final equityRegistry = context.watch<EquityDataSourceRegistry>();
    final cryptoRegistry = context.watch<CryptoExchangeRegistry>();
    final brokerRegistry = context.watch<BrokerExchangeRegistry>();
    final venueCatalog = context.watch<VenueCatalog>();
    final secrets = context.watch<EnvSecretsRepository>();

    final children = <Widget>[
      Text(
        'Turn a source on for Markets and Portfolio, then Configure API '
        'keys when a venue supports Live balances or trading. '
        'Practice books always support market buy/sell for agents.',
        style: theme.textTheme.muted,
      ),
      const SizedBox(height: 12),
    ];

    var wroteAny = false;

    void addGap() {
      if (wroteAny) {
        children.add(const SizedBox(height: settingsOptionGap));
      }
      wroteAny = true;
    }

    for (final entry in equityRegistry.all) {
      addGap();
      final source = entry.source;
      final enabled = settings.isMarketEnabled(source.id);
      final ops = DataSourceOperationsCatalog.forMarketProvider(
        source: source,
        enabled: enabled,
      ).operations;
      children.add(
        SettingsDataSourceToggleTile(
          title: source.displayName,
          subtitle: source.description.isEmpty
              ? 'Equities market data'
              : source.description,
          enabled: enabled,
          operations: ops,
          onChanged: (value) => settings.setMarketEnabled(source.id, value),
        ),
      );
    }

    for (final client in cryptoRegistry.exchanges) {
      addGap();
      children.add(
        _LiveVenueDataSourceRow(
          displayName: client.displayName,
          kind: VenueKind.crypto,
          client: client,
          enabled: settings.isCryptoEnabled(client.venueId),
          roleSubtitle: _cryptoRoleSubtitle(client),
          schema: venueCatalog.schemaFor(client.venueId),
          secrets: secrets,
          onEnabledChanged: (value) =>
              settings.setCryptoEnabled(client.venueId, value),
        ),
      );
    }

    for (final client in brokerRegistry.brokers) {
      addGap();
      children.add(
        _LiveVenueDataSourceRow(
          displayName: client.displayName,
          kind: VenueKind.broker,
          client: client,
          enabled: settings.isBrokerEnabled(client.venueId),
          roleSubtitle: _brokerRoleSubtitle(client),
          schema: venueCatalog.schemaFor(client.venueId),
          secrets: secrets,
          onEnabledChanged: (value) =>
              settings.setBrokerEnabled(client.venueId, value),
        ),
      );
    }

    if (!wroteAny) {
      return Text(
        'No data sources registered.',
        style: theme.textTheme.muted,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

String _cryptoRoleSubtitle(CryptoExchangeClient client) {
  final pairs = client.exchange.defaultSymbols.length;
  return pairs > 0 ? 'Crypto · $pairs default pairs' : 'Crypto venue';
}

String _brokerRoleSubtitle(BrokerExchangeClient client) {
  final description = client.broker.description.trim();
  return description.isEmpty
      ? 'Broker · stocks and ETFs'
      : 'Broker · $description';
}

class _LiveVenueDataSourceRow extends StatelessWidget {
  const _LiveVenueDataSourceRow({
    required this.displayName,
    required this.kind,
    required this.client,
    required this.enabled,
    required this.roleSubtitle,
    required this.schema,
    required this.secrets,
    required this.onEnabledChanged,
  });

  final String displayName;
  final VenueKind kind;
  final LiveVenueCapabilities client;
  final bool enabled;
  final String roleSubtitle;
  final VenueCredentialSchema? schema;
  final EnvSecretsRepository secrets;
  final ValueChanged<bool> onEnabledChanged;

  @override
  Widget build(BuildContext context) {
    final ops = DataSourceOperationsCatalog.forLiveVenue(
      client: client,
      venueKind: kind,
      enabled: enabled,
    ).operations;

    final schema = this.schema;
    String subtitle = roleSubtitle;
    String? configureLabel;
    VoidCallback? onConfigure;
    if (schema != null) {
      final creds = secrets.exchangeCredentialsFor(schema.venueId);
      subtitle = '$roleSubtitle · ${schema.subtitleFor(creds)}';
      configureLabel = creds.isConfigured ||
              creds.hasApiSecret ||
              creds.tradingMode != null
          ? 'Edit'
          : 'Configure';
      onConfigure = () => showVenueCredentialsEditor(context, schema: schema);
    }

    return SettingsDataSourceToggleTile(
      title: displayName,
      subtitle: subtitle,
      enabled: enabled,
      operations: ops,
      configureLabel: configureLabel,
      onConfigure: onConfigure,
      onChanged: onEnabledChanged,
    );
  }
}
