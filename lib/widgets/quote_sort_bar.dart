import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../data/market/quote_sort.dart';

/// Compact Markets list sort control (mobile-friendly touch target).
class QuoteSortBar extends StatelessWidget {
  const QuoteSortBar({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final QuoteSortMode value;
  final ValueChanged<QuoteSortMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);

    return ColoredBox(
      color: theme.colorScheme.background,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: Row(
          children: [
            Text(
              'Sort',
              style: theme.textTheme.small.copyWith(
                color: theme.colorScheme.mutedForeground,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              // String values — more reliable with ShadSelect than enum keys.
              child: ShadSelect<String>(
                key: ValueKey(value.id),
                minWidth: double.infinity,
                initialValue: value.id,
                placeholder: const Text('Sort'),
                options: [
                  for (final mode in QuoteSortMode.values)
                    ShadOption(
                      value: mode.id,
                      child: Text(mode.label),
                    ),
                ],
                selectedOptionBuilder: (context, id) {
                  final mode = QuoteSortModeLabel.tryParse(id);
                  return Text(mode?.label ?? id);
                },
                onChanged: (id) {
                  final mode = QuoteSortModeLabel.tryParse(id);
                  if (mode == null) return;
                  onChanged(mode);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
