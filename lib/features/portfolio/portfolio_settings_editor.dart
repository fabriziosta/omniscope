import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/formatting.dart';
import '../../data/portfolio/models.dart';
import '../../data/portfolio/portfolio_catalog.dart';
import '../../data/portfolio/portfolio_repository.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_toast.dart';
import 'portfolio_diversification_editor.dart';

/// Opens Portfolio settings for one practice or live portfolio.
Future<void> showPortfolioSettingsEditor(
  BuildContext context, {
  required PortfolioDescriptor descriptor,
}) {
  return showAppDialog<void>(
    context: context,
    autofocusPrimaryInput: false,
    builder: (context) => _PortfolioSettingsDialog(descriptor: descriptor),
  );
}

class _PortfolioSettingsDialog extends StatefulWidget {
  const _PortfolioSettingsDialog({required this.descriptor});

  final PortfolioDescriptor descriptor;

  @override
  State<_PortfolioSettingsDialog> createState() =>
      _PortfolioSettingsDialogState();
}

class _PortfolioSettingsDialogState extends State<_PortfolioSettingsDialog> {
  final _diversificationKey =
      GlobalKey<PortfolioDiversificationFieldsState>();
  TextEditingController? _cashController;
  var _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.descriptor.isPractice) {
      final book =
          context.read<PortfolioRepository>().bookFor(widget.descriptor.id);
      final starting =
          book?.startingCash ?? PortfolioState.defaultStartingCash;
      _cashController = TextEditingController(text: _formatCash(starting));
    }
  }

  @override
  void dispose() {
    _cashController?.dispose();
    super.dispose();
  }

  static String _formatCash(double starting) =>
      starting == starting.roundToDouble()
          ? starting.toInt().toString()
          : starting.toStringAsFixed(2);

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);

    if (widget.descriptor.isPractice) {
      final raw = _cashController!.text.trim().replaceAll(',', '');
      final amount = double.tryParse(raw);
      if (amount == null || amount <= 0) {
        setState(() => _saving = false);
        showAppToast(
          context,
          description: 'Enter a positive dollar amount.',
          destructive: true,
        );
        return;
      }
      await context.read<PortfolioRepository>().setStartingCash(
            widget.descriptor.id,
            amount,
          );
    }

    final fields = _diversificationKey.currentState;
    if (fields == null) {
      setState(() => _saving = false);
      return;
    }
    final ok = await fields.save();
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) {
      showAppToast(
        context,
        description:
            'Enter max position and min cash as 0–100, and holdings as a '
            'positive whole number.',
        destructive: true,
      );
      return;
    }
    Navigator.of(context).pop();
    showAppToast(
      context,
      title: 'Portfolio settings saved',
      description: widget.descriptor.isPractice
          ? 'Starting cash and diversification updated for '
              '"${widget.descriptor.displayName}".'
          : 'Diversification updated for "${widget.descriptor.displayName}".',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final name = widget.descriptor.displayName;

    return ShadDialog(
      title: const Text('Portfolio settings'),
      description: Text(
        widget.descriptor.isPractice
            ? 'Starting cash and diversification for "$name".'
            : 'Diversification caps for "$name".',
      ),
      actions: [
        ShadButton.outline(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ShadButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save'),
        ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.descriptor.isPractice) ...[
                Text(
                  'Starting cash',
                  style: theme.textTheme.small
                      .copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  'Used the next time you reset this book. '
                  'Saving here does not change current cash or holdings.',
                  style: theme.textTheme.muted,
                ),
                const SizedBox(height: 10),
                Text('Amount (USD)', style: theme.textTheme.small),
                const SizedBox(height: 6),
                ShadInput(
                  controller: _cashController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  placeholder: Text(
                    formatMoney(
                      context
                              .read<PortfolioRepository>()
                              .bookFor(widget.descriptor.id)
                              ?.startingCash ??
                          PortfolioState.defaultStartingCash,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              PortfolioDiversificationFields(
                key: _diversificationKey,
                portfolioId: widget.descriptor.id,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
