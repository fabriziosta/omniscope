import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../data/agents/chat_operation.dart';
import 'app_tooltip.dart';

/// Orchestrator-derived Operation chip for Agents sidebar rows (not chat title).
///
/// Shows **Operation: investing** / **opportunity search** / **tutoring** /
/// **none** / **other**. Schedule availability is explained in the tooltip.
class OperationStatusPill extends StatelessWidget {
  const OperationStatusPill({
    super.key,
    required this.operation,
  });

  final ChatOperation operation;

  @override
  Widget build(BuildContext context) {
    final badge = operation.isSchedulable
        ? ShadBadge(child: Text(operation.pillLabel))
        : ShadBadge.secondary(child: Text(operation.pillLabel));
    return AppTooltip(
      message: operation.tooltip,
      wrapDetector: true,
      child: badge,
    );
  }
}
