import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../data/crypto/crypto_exchange_registry.dart';
import '../../data/market/equity_data_source.dart';
import '../../data/settings/data_source_settings.dart';
import '../../data/settings/env_secrets_repository.dart';
import '../../data/trading/broker_exchange_registry.dart';
import '../../data/venues/venue_catalog.dart';
import '../../data/venues/venue_credential_schema.dart';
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
              'More providers can be added later.',
        ),
        const SizedBox(height: 8),
        if (equityRegistry.all.isEmpty)
          Text('No market providers registered.', style: theme.textTheme.muted)
        else
          for (var i = 0; i < equityRegistry.all.length; i++) ...[
            if (i > 0) const SizedBox(height: settingsOptionGap),
            SettingsDataSourceToggleTile(
              title: equityRegistry.all[i].source.displayName,
              subtitle: equityRegistry.all[i].source.description.isEmpty
                  ? 'Equities market data'
                  : equityRegistry.all[i].source.description,
              enabled: settings.isMarketEnabled(
                equityRegistry.all[i].source.id,
              ),
              onChanged: (value) => settings.setMarketEnabled(
                equityRegistry.all[i].source.id,
                value,
              ),
            ),
          ],
        const SizedBox(height: settingsSectionGap),
        SettingsSubsectionLabel(
          'Crypto venues',
          key: subsectionKeys?['cryptoVenues'],
          description:
              'Choose which exchanges appear under Markets and supply live '
              'quotes. Credentials below unlock Live balances and trading.',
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
            SettingsDataSourceToggleTile(
              title: cryptoRegistry.exchanges[i].exchange.displayName,
              subtitle:
                  '${cryptoRegistry.exchanges[i].exchange.defaultSymbols.length} '
                  'default pairs',
              enabled: settings.isCryptoEnabled(
                cryptoRegistry.exchanges[i].exchange.id,
              ),
              onChanged: (value) => settings.setCryptoEnabled(
                cryptoRegistry.exchanges[i].exchange.id,
                value,
              ),
            ),
          ],
        const SizedBox(height: settingsSectionGap),
        SettingsSubsectionLabel(
          'Brokers',
          key: subsectionKeys?['brokers'],
          description:
              'Equity brokers for Live portfolio balances and agent Confirm / '
              'Autopilot. Quotes still come from market providers above.',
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
            SettingsDataSourceToggleTile(
              title: brokerRegistry.brokers[i].broker.displayName,
              subtitle: brokerRegistry.brokers[i].broker.description.isEmpty
                  ? 'Stocks and ETFs'
                  : brokerRegistry.brokers[i].broker.description,
              enabled: settings.isBrokerEnabled(
                brokerRegistry.brokers[i].broker.id,
              ),
              onChanged: (value) => settings.setBrokerEnabled(
                brokerRegistry.brokers[i].broker.id,
                value,
              ),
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
