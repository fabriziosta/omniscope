import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

/// Portable share / copy helper.
///
/// Mobile (Android / iOS) opens the OS share sheet. Desktop and Web stay
/// clipboard-first. Falls back to clipboard when share is unavailable or fails.
abstract final class AppShare {
  static bool get _preferShareSheet {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  /// Share [text] on mobile, or copy to clipboard on desktop/Web.
  static Future<AppShareResult> shareText(
    String text, {
    String? subject,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return AppShareResult.empty;

    if (!_preferShareSheet) {
      await Clipboard.setData(ClipboardData(text: trimmed));
      return AppShareResult.copied;
    }

    try {
      final result = await SharePlus.instance.share(
        ShareParams(
          text: trimmed,
          subject: subject,
        ),
      );
      if (result.status == ShareResultStatus.unavailable) {
        await Clipboard.setData(ClipboardData(text: trimmed));
        return AppShareResult.copied;
      }
      if (result.status == ShareResultStatus.dismissed) {
        return AppShareResult.dismissed;
      }
      return AppShareResult.shared;
    } catch (e, st) {
      debugPrint('AppShare.shareText failed: $e\n$st');
      await Clipboard.setData(ClipboardData(text: trimmed));
      return AppShareResult.copied;
    }
  }

  /// Always copies [text] to the clipboard.
  static Future<void> copyText(String text) async {
    await Clipboard.setData(ClipboardData(text: text.trim()));
  }
}

enum AppShareResult {
  empty,
  shared,
  copied,
  dismissed,
}
