/// Web / non-IO stub — never Android.
bool get isAndroidOs => false;

/// No-op outside Android.
Future<bool> openAndroidNotificationSettings() async => false;
