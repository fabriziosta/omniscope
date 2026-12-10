import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'app_tooltip.dart';

/// Default width under which [RowActionCluster] collapses inline icons.
const double kRowActionsCollapseWidth = 480;

/// Fixed popover width — [ShadPopover] overlays pass unbounded width, so flex
/// children (and `width: double.infinity` on [ShadButton]) must not be used.
/// Wide enough for labels such as "Remove from invest interest" plus an icon.
const double kOverflowMenuWidth = 260;

/// One entry in an [OverflowActionsMenu] / collapsed [RowActionCluster].
///
/// A leaf action supplies [onTap]. A group supplies [children] and opens them
/// in the same popover (with a back row) so menus can grow without a second
/// trigger.
class OverflowAction {
  const OverflowAction({
    required this.label,
    required this.icon,
    this.onTap,
    this.children = const [],
    this.active = false,
  }) : assert(
         onTap != null || children.length > 0,
         'OverflowAction needs onTap or children',
       );

  final String label;
  final IconData icon;
  final VoidCallback? onTap;

  /// Nested actions shown after this row is chosen.
  final List<OverflowAction> children;

  /// When true, icon/label use primary (e.g. favorited / marked).
  final bool active;
}

/// 44×44 ⋯ trigger with a [ShadPopover] list of actions (brand tokens only).
class OverflowActionsMenu extends StatefulWidget {
  const OverflowActionsMenu({
    super.key,
    required this.actions,
    this.tooltip = 'More actions',
  });

  final List<OverflowAction> actions;
  final String tooltip;

  @override
  State<OverflowActionsMenu> createState() => _OverflowActionsMenuState();
}

class _OverflowActionsMenuState extends State<OverflowActionsMenu> {
  late final ShadPopoverController _controller = ShadPopoverController();

  /// Groups the user has opened, outermost first. Empty shows [OverflowActionsMenu.actions].
  final List<OverflowAction> _path = [];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<OverflowAction> get _visible =>
      _path.isEmpty ? widget.actions : _path.last.children;

  void _run(OverflowAction action) {
    if (action.children.isNotEmpty) {
      setState(() => _path.add(action));
      return;
    }
    final onTap = action.onTap;
    if (onTap == null) return;
    _controller.hide();
    onTap();
  }

  void _back() {
    if (_path.isEmpty) return;
    setState(() => _path.removeLast());
  }

  void _toggle() {
    if (!_controller.isOpen && _path.isNotEmpty) {
      _path.clear();
    }
    _controller.toggle();
  }

  Widget _menuButton({
    required ShadThemeData theme,
    required String label,
    required IconData icon,
    required VoidCallback onPressed,
    bool active = false,
    bool showChevron = false,
  }) {
    final accent = active
        ? theme.colorScheme.primary
        : theme.colorScheme.mutedForeground;
    return ShadButton.ghost(
      width: kOverflowMenuWidth,
      expands: true,
      mainAxisAlignment: MainAxisAlignment.start,
      onPressed: onPressed,
      leading: Icon(icon, size: 16, color: accent),
      trailing: showChevron
          ? Icon(
              LucideIcons.chevronRight,
              size: 16,
              color: theme.colorScheme.mutedForeground,
            )
          : null,
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.small.copyWith(
          color: active
              ? theme.colorScheme.primary
              : theme.colorScheme.foreground,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    if (widget.actions.isEmpty) {
      return const SizedBox.shrink();
    }

    return ShadPopover(
      controller: _controller,
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      popover: (_) => SizedBox(
        width: kOverflowMenuWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_path.isNotEmpty)
              _menuButton(
                theme: theme,
                label: _path.last.label,
                icon: LucideIcons.arrowLeft,
                onPressed: _back,
              ),
            for (final action in _visible)
              _menuButton(
                theme: theme,
                label: action.label,
                icon: action.icon,
                active: action.active,
                showChevron: action.children.isNotEmpty,
                onPressed: () => _run(action),
              ),
          ],
        ),
      ),
      // Child is already a [ShadButton] — no wrapDetector (avoids nested hover).
      child: AppTooltip(
        message: widget.tooltip,
        child: SizedBox(
          width: 44,
          height: 44,
          child: ShadButton.ghost(
            width: 44,
            height: 44,
            padding: EdgeInsets.zero,
            onPressed: _toggle,
            child: Icon(
              LucideIcons.ellipsisVertical,
              size: 18,
              color: theme.colorScheme.primary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows [inlineChildren] when the window is wide enough; otherwise a ⋯ menu.
///
/// Place beside a price/value column. Collapse uses [MediaQuery] width so it
/// tracks phone vs desktop, matching Settings connection-card stacking at 480.
class RowActionCluster extends StatelessWidget {
  const RowActionCluster({
    super.key,
    required this.actions,
    required this.inlineChildren,
    required this.child,
    this.breakpoint = kRowActionsCollapseWidth,
  });

  final List<OverflowAction> actions;
  final List<Widget> inlineChildren;

  /// Typically the price / P&L column (wrap in [Flexible] yourself if needed).
  final Widget child;

  final double breakpoint;

  @override
  Widget build(BuildContext context) {
    final collapse = MediaQuery.sizeOf(context).width < breakpoint;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (collapse && actions.isNotEmpty)
          OverflowActionsMenu(actions: actions)
        else ...[
          for (final w in inlineChildren) w,
        ],
        // Let the price column take remaining width inside the parent Flexible.
        Flexible(child: child),
      ],
    );
  }
}
