import 'package:flutter/widgets.dart';

import 'labeled_toggle_status_pill.dart';

/// Shared-memory status chip (mirrors [AutopilotStatusPill]).
///
/// Shows **Memory: on** / **Memory: off** on Agents list rows. Toggle via
/// list overflow or chat ⋯ settings — not the pill.
class MemoryStatusPill extends StatelessWidget {
  const MemoryStatusPill({
    super.key,
    required this.enabled,
  });

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return LabeledToggleStatusPill(
      onLabel: 'Memory: on',
      offLabel: 'Memory: off',
      enabled: enabled,
    );
  }
}
