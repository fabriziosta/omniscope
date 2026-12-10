import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../data/agents/trade_proposal.dart';
import '../../widgets/app_dialog.dart';

/// User acknowledgments collected from trade Confirm warning dialogs.
class TradeConfirmAcks {
  const TradeConfirmAcks({
    this.acknowledgeStrategy = false,
    this.acknowledgeDiversification = false,
  });

  final bool acknowledgeStrategy;
  final bool acknowledgeDiversification;
}

/// Strategy and diversification continue-anyway prompts before Confirm.
///
/// Returns [null] when the user cancels or [context] is unmounted.
Future<TradeConfirmAcks?> promptTradeConfirm({
  required BuildContext context,
  required TradeProposal proposal,
  required String portfolioLabel,
  required Future<String?> Function() evaluateDiversificationWarning,
}) async {
  var acknowledgeStrategy = false;
  final strategyBits = <String>[
    if (proposal.needsScheduleRevalidation)
      'This order is deferred to Schedule revalidation.',
    if (!proposal.riskApproved) 'The agent did not risk-approve this trade.',
  ];
  if (strategyBits.isNotEmpty) {
    final proceed = await showAppDialog<bool>(
      context: context,
      builder: (context) => ShadDialog.alert(
        title: const Text('Strategy warning'),
        description: Text(
          '${strategyBits.join('\n')}\n\nConfirm anyway for $portfolioLabel?',
        ),
        actions: [
          ShadButton.outline(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ShadButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (proceed != true || !context.mounted) return null;
    acknowledgeStrategy = true;
  }

  final warning = await evaluateDiversificationWarning();
  if (!context.mounted) return null;
  var acknowledgeDiversification = false;
  if (warning != null) {
    final proceed = await showAppDialog<bool>(
      context: context,
      builder: (context) => ShadDialog.alert(
        title: const Text('Diversification warning'),
        description: Text(
          'This trade would break diversification for $portfolioLabel:\n\n'
          '$warning\n\nContinue anyway?',
        ),
        actions: [
          ShadButton.outline(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ShadButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (proceed != true || !context.mounted) return null;
    acknowledgeDiversification = true;
  }

  return TradeConfirmAcks(
    acknowledgeStrategy: acknowledgeStrategy,
    acknowledgeDiversification: acknowledgeDiversification,
  );
}
