import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// On/off [ShadBadge] used by Agents sidebar status chips (Autopilot, Memory).
class LabeledToggleStatusPill extends StatelessWidget {
  const LabeledToggleStatusPill({
    super.key,
    required this.onLabel,
    required this.offLabel,
    required this.enabled,
  });

  final String onLabel;
  final String offLabel;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return enabled
        ? ShadBadge(child: Text(onLabel))
        : ShadBadge.secondary(child: Text(offLabel));
  }
}
