import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../data/portfolio/portfolio_diversification_settings.dart';
import '../../data/portfolio/portfolio_settings_repository.dart';
import '../../widgets/app_toast.dart';
import 'settings_option_tiles.dart';

/// Numeric diversification caps editor for one portfolio id.
class PortfolioDiversificationEditor extends StatefulWidget {
  const PortfolioDiversificationEditor({
    super.key,
    required this.portfolioId,
    this.subsectionKey,
  });

  final String portfolioId;
  final Key? subsectionKey;

  @override
  State<PortfolioDiversificationEditor> createState() =>
      _PortfolioDiversificationEditorState();
}

class _PortfolioDiversificationEditorState
    extends State<PortfolioDiversificationEditor> {
  late final TextEditingController _maxPos;
  late final TextEditingController _minCash;
  late final TextEditingController _maxHoldings;
  var _saving = false;

  @override
  void initState() {
    super.initState();
    final settings = context
        .read<PortfolioSettingsRepository>()
        .settingsFor(widget.portfolioId);
    _maxPos = TextEditingController(text: _numText(settings.maxSinglePositionWeightPct));
    _minCash = TextEditingController(text: _numText(settings.minCashWeightPct));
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

  Future<void> _save() async {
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
      showAppToast(
        context,
        description:
            'Enter max position and min cash as 0–100, and holdings as a '
            'positive whole number.',
        destructive: true,
      );
      return;
    }
    setState(() => _saving = true);
    await context.read<PortfolioSettingsRepository>().update(
          widget.portfolioId,
          PortfolioDiversificationSettings(
            maxSinglePositionWeightPct: maxPos,
            minCashWeightPct: minCash,
            maxHoldingsCount: maxHoldings,
          ),
        );
    if (!mounted) return;
    setState(() => _saving = false);
    showAppToast(
      context,
      title: 'Diversification saved',
      description: 'Agents and Autopilot will use these caps for this portfolio.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSubsectionLabel(
          'Diversification',
          key: widget.subsectionKey,
          description:
              'Agents and Autopilot use these caps when buying or selling. '
              'Manual Confirm warns if a trade would break them.',
        ),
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
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: ShadButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save diversification'),
          ),
        ),
      ],
    );
  }
}
