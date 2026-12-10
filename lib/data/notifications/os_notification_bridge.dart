import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../runtime/platform_android_stub.dart'
    if (dart.library.io) '../runtime/platform_android_io.dart';
import 'app_notification.dart';

/// Payload encoded into Android local notification taps.
class OsNotificationPayload {
  const OsNotificationPayload({
    this.notificationId,
    this.chatId,
    this.kind,
  });

  final String? notificationId;
  final String? chatId;
  final String? kind;

  Map<String, dynamic> toJson() => {
        if (notificationId != null) 'notificationId': notificationId,
        if (chatId != null) 'chatId': chatId,
        if (kind != null) 'kind': kind,
      };

  factory OsNotificationPayload.fromJson(Map<String, dynamic> json) {
    return OsNotificationPayload(
      notificationId: json['notificationId'] as String?,
      chatId: json['chatId'] as String?,
      kind: json['kind'] as String?,
    );
  }

  static OsNotificationPayload? tryParse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return OsNotificationPayload.fromJson(
        Map<String, dynamic>.from(decoded),
      );
    } catch (_) {
      return null;
    }
  }

  String encode() => jsonEncode(toJson());
}

/// Android-only mirror of in-app [AppNotification] rows to the system tray.
///
/// Other platforms stay no-op (in-app Activity → Alerts only).
class OsNotificationBridge {
  OsNotificationBridge._();

  /// Injectable double for unit tests (does not replace [instance]).
  @visibleForTesting
  OsNotificationBridge.forTests() : this._();

  static final OsNotificationBridge instance = OsNotificationBridge._();

  static const channelId = 'omniscope_agent_alerts';
  static const channelName = 'Agent activity';
  static const channelDescription =
      'Scheduled Runs, Autopilot, and agent replies';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  var _ready = false;
  void Function(OsNotificationPayload payload)? onNotificationTap;

  /// When non-null and equal to an alert's chatId, skip the OS mirror.
  String? Function()? suppressForChatId;

  /// Real Android OS only — see [isAndroidOs].
  bool get isAndroid => isAndroidOs;

  bool get isReady => _ready;

  Future<void> ensureInitialized() async {
    if (!isAndroid || _ready) return;
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const initSettings = InitializationSettings(android: androidInit);
    await _plugin.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: _onResponse,
    );
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        channelId,
        channelName,
        description: channelDescription,
        importance: Importance.high,
      ),
    );
    _ready = true;
  }

  void _onResponse(NotificationResponse response) {
    final payload = OsNotificationPayload.tryParse(response.payload);
    if (payload == null) return;
    onNotificationTap?.call(payload);
  }

  /// Launch-from-terminated tap (call once after UI is ready).
  Future<OsNotificationPayload?> takeLaunchPayload() async {
    if (!isAndroid) return null;
    await ensureInitialized();
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp != true) return null;
    return OsNotificationPayload.tryParse(
      details?.notificationResponse?.payload,
    );
  }

  Future<bool> requestPermissionIfNeeded() async {
    if (!isAndroid) return false;
    await ensureInitialized();
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    final granted = await android?.requestNotificationsPermission();
    return granted ?? false;
  }

  /// Opens the OS app notification settings screen (Android only).
  Future<bool> openSystemNotificationSettings() =>
      openAndroidNotificationSettings();

  Future<void> mirror(AppNotification notification) async {
    if (!isAndroid || notification.isSticky) return;
    final suppress = suppressForChatId?.call()?.trim();
    final chatId = notification.chatId?.trim();
    if (suppress != null &&
        suppress.isNotEmpty &&
        chatId != null &&
        chatId == suppress) {
      return;
    }
    await ensureInitialized();
    final id = _stableId(notification.id);
    final payload = OsNotificationPayload(
      notificationId: notification.id,
      chatId: notification.chatId,
      kind: notification.kind.name,
    );
    await _plugin.show(
      id: id,
      title: notification.title,
      body: notification.body,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          channelName,
          channelDescription: channelDescription,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
        ),
      ),
      payload: payload.encode(),
    );
  }

  Future<void> mirrorAll(Iterable<AppNotification> notifications) async {
    for (final n in notifications) {
      await mirror(n);
    }
  }

  Future<void> cancelForNotificationId(String notificationId) async {
    if (!isAndroid) return;
    await ensureInitialized();
    await _plugin.cancel(id: _stableId(notificationId));
  }

  /// Stable positive 31-bit id from the persisted alert id.
  @visibleForTesting
  static int stableNotificationId(String id) {
    var hash = 0;
    for (final unit in id.codeUnits) {
      hash = 0x7fffffff & (hash * 31 + unit);
    }
    return hash == 0 ? 1 : hash;
  }

  static int _stableId(String id) => stableNotificationId(id);
}
