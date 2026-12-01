import 'package:flutter/widgets.dart';

/// Fade transition used for tab roots and detail pushes.
///
/// Do not wrap pages in [SelectionArea]: on desktop, its arrow-key Actions
/// collide with focused text fields (chat composer, search) and throw type
/// casts / recursive-action asserts. Prefer copy affordances on bubbles.
class FadePageRoute<T> extends PageRouteBuilder<T> {
  FadePageRoute({
    required WidgetBuilder builder,
    super.settings,
  }) : super(
          pageBuilder: (context, animation, secondaryAnimation) =>
              builder(context),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        );
}

/// Pushes [page] with a fade transition.
Future<T?> pushFadePage<T extends Object?>(
  BuildContext context,
  Widget page,
) {
  return Navigator.of(context).push<T>(
    FadePageRoute<T>(builder: (_) => page),
  );
}
