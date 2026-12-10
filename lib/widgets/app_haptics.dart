import 'package:flutter/services.dart';

/// Light tactile feedback — no-ops where the platform ignores haptics.
abstract final class AppHaptics {
  static Future<void> light() => HapticFeedback.lightImpact();

  static Future<void> medium() => HapticFeedback.mediumImpact();

  static Future<void> selection() => HapticFeedback.selectionClick();
}
