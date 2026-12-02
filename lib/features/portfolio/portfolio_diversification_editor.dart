import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../data/portfolio/portfolio_diversification_settings.dart';
import '../../data/portfolio/portfolio_settings_repository.dart';

/// Numeric diversification caps fields for one portfolio id.
///
/// Call [readSettings] / validate from a parent Save button (dialog), or use
/// [save] to persist immediately.
class PortfolioDiversificationFields extends StatefulWidget {
  const PortfolioDiversificationFields({
    super.key,
    required this.portfolioId,
    this.showDescription = true,
  });

  final String portfolioId;
  final bool showDescription;

  @override
  State<PortfolioDiversificationFields> createState() =>
      PortfolioDiversificationFieldsState();
}

class PortfolioDiversificationFieldsState
    extends State<PortfolioDiversificationFields> {
  late final TextEditingController _maxPos;
  late final TextEditingController _minCash;
  late final TextEditingController _maxHoldings;

  @override
  void initState() {
    super.initState();
    final settings = context
        .read<PortfolioSettingsRepository>()
        .settingsFor(widget.portfolioId);
    _maxPos =
        TextEditingController(text: _numText(settings.maxSinglePositionWeightPct));
    _minCash =
        TextEditingController(text: _numText(settings.minCashWeightPct));
    _maxHoldings =
        TextEditingController(text: settings.maxHoldingsCount.toString());
  }

  @override
  void dispose() {
    _maxPos.dispose();
    _minCash.dispose();
    _maxHoldings.dispose();
    super.dispose();
  }

  static String _numText(double value) {
    if (value == value.roundToDouble()) return value.toInt().toString();
    return value.toStringAsFixed(1);
  }

  /// Parses fields. Returns null when invalid (and optionally toasts via caller).
  PortfolioDiversificationSettings? tryParse() {
    final maxPos = double.tryParse(_maxPos.text.trim().replaceAll(',', ''));
    final minCash = double.tryParse(_minCash.text.trim().replaceAll(',', ''));
    final maxHoldings = int.tryParse(_maxHoldings.text.trim());
    if (maxPos == null ||
        minCash == null ||
        maxHoldings == null ||
        maxPos < 0 ||
        maxPos > 100 ||
        minCash < 0 ||
        minCash > 100 ||
        maxHoldings < 1) {
      return null;
    }
    return PortfolioDiversificationSettings(
      maxSinglePositionWeightPct: maxPos,
      minCashWeightPct: minCash,
      maxHoldingsCount: maxHoldings,
    );
  }

  Future<bool> save() async {
    final parsed = tryParse();
    if (parsed == null) return false;
    await context.read<PortfolioSettingsRepository>().update(
          widget.portfolioId,
          parsed,
        );
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Diversification',
          style: theme.textTheme.small.copyWith(fontWeight: FontWeight.w600),
        ),
        if (widget.showDescription) ...[
          const SizedBox(height: 4),
          Text(
            'Agents and Autopilot use these caps when buying or selling. '
            'Manual Confirm warns if a trade would break them.',
            style: theme.textTheme.muted,
          ),
        ],
        const SizedBox(height: 10),
        Text('Max single position (%)', style: theme.textTheme.small),
        const SizedBox(height: 6),
        ShadInput(
          controller: _maxPos,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          placeholder: const Text('25'),
        ),
        const SizedBox(height: 10),
        Text('Min cash (%)', style: theme.textTheme.small),
        const SizedBox(height: 6),
        ShadInput(
          controller: _minCash,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          placeholder: const Text('5'),
        ),
        const SizedBox(height: 10),
        Text('Max holdings', style: theme.textTheme.small),
        const SizedBox(height: 6),
        ShadInput(
          controller: _maxHoldings,
          keyboardType: TextInputType.number,
          placeholder: const Text('15'),
        ),
      ],
    );
  }
}
