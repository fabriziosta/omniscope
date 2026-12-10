import 'dart:io' show Platform;

import 'package:flutter/services.dart';

/// Whether this isolate is running on Android.
bool get isAndroidOs => Platform.isAndroid;

const _settingsChannel = MethodChannel('com.omniscope.omniscope/settings');

/// Opens the system notification settings screen for this app.
Future<bool> openAndroidNotificationSettings() async {
  if (!Platform.isAndroid) return false;
  try {
    await _settingsChannel.invokeMethod<void>('openNotificationSettings');
    return true;
  } catch (_) {
    return false;
  }
}
