import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../data/crypto/crypto_exchange_registry.dart';
import '../../data/market/equity_data_source.dart';
import '../../data/settings/data_source_settings.dart';
import '../../data/settings/env_secrets_repository.dart';
import '../../data/trading/broker_exchange_registry.dart';
import '../../data/venues/data_source_operations.dart';
import '../../data/venues/venue_catalog.dart';
import '../../data/venues/venue_credential_schema.dart';
import '../../data/venues/venue_kind.dart';
import 'settings_option_tiles.dart';
import 'venue_credentials_editor.dart';

class DataSourcesSectionBody extends StatelessWidget {
  const DataSourcesSectionBody({super.key, this.subsectionKeys});

  /// Optional scroll anchors keyed by subsection id.
  final Map<String, GlobalKey>? subsectionKeys;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final settings = context.watch<DataSourceSettings>();
    final equityRegistry = context.watch<EquityDataSourceRegistry>();
    final cryptoRegistry = context.watch<CryptoExchangeRegistry>();
    final brokerRegistry = context.watch<BrokerExchangeRegistry>();
    final venueCatalog = context.watch<VenueCatalog>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSubsectionLabel(
          'Market providers',
          key: subsectionKeys?['marketProviders'],
          description:
              'Choose which sources fetch indices, ETFs, and stocks. '
              'Operations chips show what each source can do in-app.',
        ),
        const SizedBox(height: 8),
        if (equityRegistry.all.isEmpty)
          Text('No market providers registered.', style: theme.textTheme.muted)
        else
          for (var i = 0; i < equityRegistry.all.length; i++) ...[
            if (i > 0) const SizedBox(height: settingsOptionGap),
            Builder(
              builder: (context) {
                final source = equityRegistry.all[i].source;
                final enabled = settings.isMarketEnabled(source.id);
                final ops = DataSourceOperationsCatalog.forMarketProvider(
                  source: source,
                  enabled: enabled,
                ).operations;
                return SettingsDataSourceToggleTile(
                  title: source.displayName,
                  subtitle: source.description.isEmpty
                      ? 'Equities market data'
                      : source.description,
                  enabled: enabled,
                  operations: ops,
                  onChanged: (value) =>
                      settings.setMarketEnabled(source.id, value),
                );
              },
            ),
          ],
        const SizedBox(height: settingsSectionGap),
        SettingsSubsectionLabel(
          'Crypto venues',
          key: subsectionKeys?['cryptoVenues'],
          description:
              'Choose which exchanges appear under Markets and supply live '
              'quotes. Credentials below unlock Live balances and trading. '
              'Practice books always support market buy/sell for agents.',
        ),
        const SizedBox(height: 8),
        if (cryptoRegistry.exchanges.isEmpty)
          Text(
            'No crypto exchanges registered.',
            style: theme.textTheme.muted,
          )
        else
          for (var i = 0; i < cryptoRegistry.exchanges.length; i++) ...[
            if (i > 0) const SizedBox(height: settingsOptionGap),
            Builder(
              builder: (context) {
                final client = cryptoRegistry.exchanges[i];
                final enabled = settings.isCryptoEnabled(client.venueId);
                final ops = DataSourceOperationsCatalog.forLiveVenue(
                  client: client,
                  venueKind: VenueKind.crypto,
                  enabled: enabled,
                ).operations;
                return SettingsDataSourceToggleTile(
                  title: client.displayName,
                  subtitle:
                      '${client.exchange.defaultSymbols.length} default pairs',
                  enabled: enabled,
                  operations: ops,
                  onChanged: (value) =>
                      settings.setCryptoEnabled(client.venueId, value),
                );
              },
            ),
          ],
        const SizedBox(height: settingsSectionGap),
        SettingsSubsectionLabel(
          'Brokers',
          key: subsectionKeys?['brokers'],
          description:
              'Equity brokers for Live portfolio balances and agent Confirm / '
              'Autopilot. Quotes still come from market providers above. '
              'Practice books always support market buy/sell for agents.',
        ),
        const SizedBox(height: 8),
        if (brokerRegistry.brokers.isEmpty)
          Text(
            'No brokers registered.',
            style: theme.textTheme.muted,
          )
        else
          for (var i = 0; i < brokerRegistry.brokers.length; i++) ...[
            if (i > 0) const SizedBox(height: settingsOptionGap),
            Builder(
              builder: (context) {
                final client = brokerRegistry.brokers[i];
                final enabled = settings.isBrokerEnabled(client.venueId);
                final ops = DataSourceOperationsCatalog.forLiveVenue(
                  client: client,
                  venueKind: VenueKind.broker,
                  enabled: enabled,
                ).operations;
                return SettingsDataSourceToggleTile(
                  title: client.displayName,
                  subtitle: client.broker.description.isEmpty
                      ? 'Stocks and ETFs'
                      : client.broker.description,
                  enabled: enabled,
                  operations: ops,
                  onChanged: (value) =>
                      settings.setBrokerEnabled(client.venueId, value),
                );
              },
            ),
          ],
        const SizedBox(height: settingsSectionGap),
        SettingsSubsectionLabel(
          'Credentials',
          key: subsectionKeys?['credentials'],
          description:
              'Optional. Key + secret unlock Live balances on Portfolio and '
              'live order placement for agent Confirm / Autopilot. '
              'Saved in your omniscope.json config on this device.',
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < venueCatalog.credentialSchemas.length; i++) ...[
          if (i > 0) const SizedBox(height: settingsOptionGap),
          _VenueCredentialsCard(schema: venueCatalog.credentialSchemas[i]),
        ],
      ],
    );
  }
}

class _VenueCredentialsCard extends StatelessWidget {
  const _VenueCredentialsCard({required this.schema});

  final VenueCredentialSchema schema;

  @override
  Widget build(BuildContext context) {
    final secrets = context.watch<EnvSecretsRepository>();
    final creds = secrets.exchangeCredentialsFor(schema.venueId);

    return SettingsConnectionCard(
      title: schema.displayName,
      subtitle: schema.subtitleFor(creds),
      icon: LucideIcons.keyRound,
      trailing: ShadButton.outline(
        size: ShadButtonSize.sm,
        onPressed: () => showVenueCredentialsEditor(context, schema: schema),
        child: Text(
          creds.isConfigured ||
                  creds.hasApiSecret ||
                  creds.tradingMode != null
              ? 'Edit'
              : 'Configure',
        ),
      ),
    );
  }
}
