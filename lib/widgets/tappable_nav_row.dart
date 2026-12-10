import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// Quiet borderless row that navigates somewhere.
///
/// Affordance is the card + [SystemMouseCursors.click] + semantics; the
/// trailing chevron is optional chrome (on by default for push-style lists).
class TappableNavRow extends StatelessWidget {
  const TappableNavRow({
    super.key,
    required this.onTap,
    required this.leading,
    this.trailing,
    this.compact = false,
    this.showChevron = true,
  });

  final VoidCallback onTap;
  final Widget leading;
  final Widget? trailing;

  /// Tighter padding and chevron for dense Markets / Crypto lists.
  final bool compact;

  /// When false, omit the trailing chevron (e.g. quote rows that put ⋯ there).
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final padding = compact
        ? const EdgeInsets.symmetric(horizontal: 10, vertical: 6)
        : const EdgeInsets.symmetric(horizontal: 12, vertical: 10);

    return ShadCard(
      padding: padding,
      border: ShadBorder.none,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              children: [
                Expanded(child: leading),
                if (trailing != null) ...[
                  const SizedBox(width: 8),
                  // Flexible so icon CTAs + price can shrink on narrow panes
                  // without overflowing the card row.
                  Flexible(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: trailing!,
                    ),
                  ),
                  if (showChevron) const SizedBox(width: 8),
                ],
                if (showChevron)
                  Icon(
                    LucideIcons.chevronRight,
                    color: theme.colorScheme.primary,
                    size: compact ? 16 : 20,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
