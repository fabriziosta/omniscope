import 'dart:io' show Platform;

/// Whether this isolate is running on Android.
bool get isAndroidOs => Platform.isAndroid;
