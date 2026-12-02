import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../data/market/exchange_credentials.dart';
import '../../data/settings/env_secrets_repository.dart';
import '../../data/venues/venue_credential_schema.dart';
import '../../data/venues/venue_trading_mode.dart';
import '../../widgets/app_confirm_dialog.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_toast.dart';

/// Opens the venue credentials dialog and persists Save / Clear.
///
/// Returns true when credentials were saved or cleared.
Future<bool> showVenueCredentialsEditor(
  BuildContext context, {
  required VenueCredentialSchema schema,
}) async {
  final secrets = context.read<EnvSecretsRepository>();
  final initial = secrets.exchangeCredentialsFor(schema.venueId);
  final result = await showAppDialog<_VenueCredsResult>(
    context: context,
    builder: (context) => _VenueCredentialsDialog(
      schema: schema,
      initial: initial,
    ),
  );
  if (result == null || !context.mounted) return false;

  if (result.clear) {
    await secrets.clearExchangeCredentials(schema.venueId);
    if (!context.mounted) return true;
    showAppToast(
      context,
      description: '${schema.displayName} credentials cleared',
    );
    return true;
  }

  await secrets.setExchangeCredentials(
    schema.venueId,
    ExchangeCredentials(
      apiKey: result.apiKey,
      apiSecret: result.apiSecret,
      apiToken: result.apiToken,
      tradingMode: result.tradingMode,
    ),
  );
  if (!context.mounted) return true;
  showAppToast(
    context,
    description: '${schema.displayName} credentials saved',
  );
  return true;
}

/// Clears credentials after confirm. Returns true when cleared.
Future<bool> confirmAndClearVenueCredentials(
  BuildContext context, {
  required VenueCredentialSchema schema,
}) async {
  final ok = await confirmDestructiveAction(
    context,
    title: 'Disconnect ${schema.displayName}?',
    description:
        'Clears API credentials for ${schema.displayName} on this device. '
        'Live balances and agent fills for this venue stop until you '
        'connect again.',
    confirmLabel: 'Disconnect',
  );
  if (!ok || !context.mounted) return false;
  await context
      .read<EnvSecretsRepository>()
      .clearExchangeCredentials(schema.venueId);
  if (!context.mounted) return true;
  showAppToast(
    context,
    description: '${schema.displayName} disconnected',
  );
  return true;
}

class _VenueCredsResult {
  const _VenueCredsResult({
    required this.apiKey,
    required this.apiSecret,
    required this.apiToken,
    required this.tradingMode,
    required this.clear,
  });

  const _VenueCredsResult.save({
    required this.apiKey,
    required this.apiSecret,
    required this.apiToken,
    this.tradingMode,
  }) : clear = false;

  const _VenueCredsResult.clear()
      : apiKey = '',
        apiSecret = '',
        apiToken = '',
        tradingMode = null,
        clear = true;

  final String apiKey;
  final String apiSecret;
  final String apiToken;
  final VenueTradingMode? tradingMode;
  final bool clear;
}

class _VenueCredentialsDialog extends StatefulWidget {
  const _VenueCredentialsDialog({
    required this.schema,
    required this.initial,
  });

  final VenueCredentialSchema schema;
  final ExchangeCredentials initial;

  @override
  State<_VenueCredentialsDialog> createState() =>
      _VenueCredentialsDialogState();
}

class _VenueCredentialsDialogState extends State<_VenueCredentialsDialog> {
  late final TextEditingController _apiKeyController;
  late final TextEditingController _apiSecretController;
  late final TextEditingController _apiTokenController;
  late VenueTradingMode _tradingMode;

  @override
  void initState() {
    super.initState();
    _apiKeyController =
        TextEditingController(text: widget.initial.apiKey ?? '');
    _apiSecretController =
        TextEditingController(text: widget.initial.apiSecret ?? '');
    _apiTokenController =
        TextEditingController(text: widget.initial.apiToken ?? '');
    _tradingMode = widget.initial.tradingMode ??
        widget.schema.defaultTradingMode;
  }

  @override
  void dispose() {
    _apiKeyController.dispose();
    _apiSecretController.dispose();
    _apiTokenController.dispose();
    super.dispose();
  }

  void _save() {
    Navigator.of(context).pop(
      _VenueCredsResult.save(
        apiKey: _apiKeyController.text.trim(),
        apiSecret: _apiSecretController.text.trim(),
        apiToken: _apiTokenController.text.trim(),
        tradingMode:
            widget.schema.supportsTradingMode ? _tradingMode : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final schema = widget.schema;
    final suggested = widget.initial.isConfigured ||
        widget.initial.hasApiSecret ||
        widget.initial.tradingMode != null;

    return ShadDialog(
      title: Text('${schema.displayName} credentials'),
      description: const Text(
        'Key and secret unlock Live balances and agent trade suggestions. '
        'Saving keeps keys on this device in your omniscope.json config.',
      ),
      actions: [
        if (suggested)
          ShadButton.outline(
            onPressed: () =>
                Navigator.of(context).pop(const _VenueCredsResult.clear()),
            child: const Text('Clear'),
          ),
        ShadButton.outline(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ShadButton(
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (schema.supportsTradingMode) ...[
                Text('Trading mode', style: theme.textTheme.small),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: _tradingMode == VenueTradingMode.paper
                          ? ShadButton(
                              onPressed: () {},
                              child: const Text('Paper'),
                            )
                          : ShadButton.outline(
                              onPressed: () => setState(
                                () => _tradingMode = VenueTradingMode.paper,
                              ),
                              child: const Text('Paper'),
                            ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _tradingMode == VenueTradingMode.live
                          ? ShadButton(
                              onPressed: () {},
                              child: const Text('Live'),
                            )
                          : ShadButton.outline(
                              onPressed: () => setState(
                                () => _tradingMode = VenueTradingMode.live,
                              ),
                              child: const Text('Live'),
                            ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Paper and live use different API keys from the broker. '
                  'Mode only selects the API host.',
                  style: theme.textTheme.muted,
                ),
                const SizedBox(height: 14),
              ],
              if (schema.requiresApiKey) ...[
                Text('API key', style: theme.textTheme.small),
                const SizedBox(height: 6),
                ShadInput(
                  controller: _apiKeyController,
                  autofocus: true,
                  obscureText: true,
                  placeholder: Text(schema.apiKeyEnvName),
                ),
                const SizedBox(height: 14),
              ],
              if (schema.requiresApiSecret) ...[
                Text('API secret', style: theme.textTheme.small),
                const SizedBox(height: 6),
                ShadInput(
                  controller: _apiSecretController,
                  autofocus: !schema.requiresApiKey,
                  obscureText: true,
                  placeholder: Text(schema.apiSecretEnvName),
                ),
                const SizedBox(height: 14),
              ],
              if (schema.requiresApiToken) ...[
                Text(
                  schema.apiTokenOptional
                      ? 'API token (optional)'
                      : 'API token',
                  style: theme.textTheme.small,
                ),
                const SizedBox(height: 6),
                ShadInput(
                  controller: _apiTokenController,
                  autofocus:
                      !schema.requiresApiKey && !schema.requiresApiSecret,
                  obscureText: true,
                  placeholder: Text(schema.apiTokenEnvName),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
