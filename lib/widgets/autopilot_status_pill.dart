import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// Auto-approve (Autopilot) status chip (Paper/Live-style [ShadBadge]).
///
/// Shows **Auto-approve: on** / **Auto-approve: off** on Agents list rows.
/// Toggle via list overflow or chat ⋯ settings — not the pill.
class AutopilotStatusPill extends StatelessWidget {
  const AutopilotStatusPill({
    super.key,
    required this.enabled,
  });

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return enabled
        ? const ShadBadge(child: Text('Auto-approve: on'))
        : const ShadBadge.secondary(child: Text('Auto-approve: off'));
  }
}
