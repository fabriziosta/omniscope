import 'package:flutter/widgets.dart';

import 'labeled_toggle_status_pill.dart';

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
    return LabeledToggleStatusPill(
      onLabel: 'Auto-approve: on',
      offLabel: 'Auto-approve: off',
      enabled: enabled,
    );
  }
}
