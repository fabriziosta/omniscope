import 'package:flutter/foundation.dart';

import '../settings/config_list_slice.dart';
import '../settings/user_config_keys.dart';
import '../settings/user_config_store.dart';
import 'app_notification.dart';
import 'notification_preferences.dart';
import 'os_notification_bridge.dart';

/// Persisted Activity → Alerts attention store (scheduled Runs, Autopilot halt).
///
/// Also surfaces a virtual sticky [AppNotificationKind.configureAgents]
/// reminder when no LLM API key is configured (not stored in the config slice).
/// Pending Confirm proposals live under Activity → Pending instead.
///
/// Category toggles live in the same `notifications` slice under `prefs`.
class AppNotificationRepository extends ChangeNotifier {
  AppNotificationRepository({this.store, this.osBridge});

  UserConfigStore? store;

  /// Optional Android system-tray mirror (null / no-op on other platforms).
  OsNotificationBridge? osBridge;

  List<AppNotification> _items = const [];
  NotificationPreferences _prefs = NotificationPreferences.defaults;
  bool _ready = false;
  bool _configureAgentsNeeded = false;

  /// Cap on active + dismissed retained rows.
  static const maxStored = 80;

  /// Soft cap on active items shown in the bell stack.
  static const maxActive = 50;

  bool get isReady => _ready;

  /// Whether the sticky configure-Agents reminder should appear.
  bool get configureAgentsNeeded => _configureAgentsNeeded;

  /// Which alert categories the user wants to receive.
  NotificationPreferences get prefs => _prefs;

  List<AppNotification> get items => List.unmodifiable(_items);

  List<AppNotification> get active => [
        if (_configureAgentsNeeded) AppNotification.configureAgentsReminder(),
        for (final n in _items)
          if (n.isActive && !n.isSticky) n,
      ];

  /// Active rows the user can dismiss (excludes sticky setup reminder).
  List<AppNotification> get dismissibleActive => [
        for (final n in active)
          if (!n.isSticky) n,
      ];

  int get unreadCount => active.where((n) => !n.read).length;

  /// Unread [AppNotificationKind.agentChatReply] alerts (Agents FAB badge).
  int get unreadAgentChatReplyCount => active
      .where(
        (n) => !n.read && n.kind == AppNotificationKind.agentChatReply,
      )
      .length;

  /// Unread reply alerts for one chat (Agents list row attention).
  int unreadAgentChatReplyCountForChat(String chatId) {
    final id = chatId.trim();
    if (id.isEmpty) return 0;
    return active
        .where(
          (n) =>
              !n.read &&
              n.kind == AppNotificationKind.agentChatReply &&
              (n.chatId?.trim() ?? '') == id,
        )
        .length;
  }

  AppNotification? byId(String id) {
    if (_configureAgentsNeeded && id == AppNotification.configureAgentsId) {
      return AppNotification.configureAgentsReminder();
    }
    for (final n in _items) {
      if (n.id == id) return n;
    }
    return null;
  }

  /// Show or hide the sticky setup reminder (call when LLM keys/runtime change).
  void setConfigureAgentsNeeded(bool needed) {
    if (_configureAgentsNeeded == needed) return;
    _configureAgentsNeeded = needed;
    notifyListeners();
  }

  Future<void> load({UserConfigStore? store}) async {
    if (store != null) this.store = store;
    final slice = this.store?.getSlice(UserConfigKeys.notifications);
    _items = ConfigListSlice.parseItems(
      slice,
      'items',
      (json) {
        final n = AppNotification.fromJson(json);
        // Sticky setup is virtual — drop any legacy persisted copies.
        if (n.id.isEmpty || n.isSticky) return null;
        return n;
      },
    );
    _prefs = _parsePrefs(slice);
    _ready = true;
    notifyListeners();
  }

  /// Persist updated category / Android master toggles.
  Future<void> updatePrefs(NotificationPreferences next) async {
    if (_prefs == next) return;
    _prefs = next;
    await _persist();
    notifyListeners();
  }

  /// Enqueue [notification], replacing an active duplicate of the same
  /// role + symbol + kind (+ proposalId when set).
  ///
  /// Returns null when the user's prefs disable this kind (nothing stored).
  Future<AppNotification?> enqueue(AppNotification notification) async {
    // Sticky setup reminder is virtual — never persist it.
    if (notification.isSticky) {
      setConfigureAgentsNeeded(true);
      return AppNotification.configureAgentsReminder();
    }
    if (!_prefs.allows(notification.kind)) {
      return null;
    }
    final incoming = notification.copyWith(
      status: AppNotificationStatus.active,
    );
    _items = ConfigListSlice.prependCapped(
      _items,
      incoming,
      maxStored: maxStored,
      exclude: (existing) =>
          existing.isActive && _isDuplicate(existing, incoming),
    );
    _trimExcessActive();
    await _persist();
    notifyListeners();
    await _mirrorOs([incoming]);
    return incoming;
  }

  /// Enqueues many alerts and persists once (schedule batch coalescing).
  ///
  /// Skips kinds disabled in [prefs]; sticky setup still toggles the reminder.
  Future<List<AppNotification>> enqueueAll(
    List<AppNotification> notifications,
  ) async {
    if (notifications.isEmpty) return const [];
    final accepted = <AppNotification>[];
    var next = _items;
    for (final notification in notifications.reversed) {
      if (notification.isSticky) {
        setConfigureAgentsNeeded(true);
        accepted.add(AppNotification.configureAgentsReminder());
        continue;
      }
      if (!_prefs.allows(notification.kind)) {
        continue;
      }
      final incoming = notification.copyWith(
        status: AppNotificationStatus.active,
      );
      next = ConfigListSlice.prependCapped(
        next,
        incoming,
        maxStored: maxStored,
        exclude: (existing) =>
            existing.isActive && _isDuplicate(existing, incoming),
      );
      accepted.add(incoming);
    }
    if (accepted.isEmpty &&
        !notifications.any((n) => n.isSticky)) {
      return const [];
    }
    _items = next;
    _trimExcessActive();
    await _persist();
    notifyListeners();
    final mirrored = accepted.reversed
        .where((n) => !n.isSticky)
        .toList(growable: false);
    await _mirrorOs(mirrored);
    return accepted.reversed.toList(growable: false);
  }

  Future<void> _mirrorOs(List<AppNotification> notifications) async {
    final bridge = osBridge;
    if (bridge == null || notifications.isEmpty) return;
    if (!_prefs.androidSystemEnabled) return;
    await bridge.mirrorAll(notifications);
  }

  Future<void> _cancelOs(Iterable<String> notificationIds) async {
    final bridge = osBridge;
    if (bridge == null) return;
    for (final id in notificationIds) {
      final key = id.trim();
      if (key.isEmpty) continue;
      await bridge.cancelForNotificationId(key);
    }
  }

  Future<void> markRead(String id) async {
    if (id == AppNotification.configureAgentsId) return;
    final index = _items.indexWhere((n) => n.id == id);
    if (index < 0) return;
    final current = _items[index];
    if (current.isSticky || current.read) return;
    _items = List<AppNotification>.from(_items)
      ..[index] = current.copyWith(read: true);
    await _persist();
    notifyListeners();
  }

  /// Marks active reply alerts for [chatId] as read (opening that chat).
  Future<void> markAgentChatRepliesRead(String chatId) async {
    final id = chatId.trim();
    if (id.isEmpty) return;
    var changed = false;
    final next = <AppNotification>[];
    for (final n in _items) {
      if (n.isActive &&
          !n.read &&
          n.kind == AppNotificationKind.agentChatReply &&
          (n.chatId?.trim() ?? '') == id) {
        next.add(n.copyWith(read: true));
        changed = true;
      } else {
        next.add(n);
      }
    }
    if (!changed) return;
    _items = next;
    await _persist();
    notifyListeners();
  }

  Future<void> dismiss(String id) async {
    if (id == AppNotification.configureAgentsId) return;
    final index = _items.indexWhere((n) => n.id == id);
    if (index < 0) return;
    final current = _items[index];
    if (current.isSticky) return;
    if (current.status == AppNotificationStatus.dismissed) return;
    _items = List<AppNotification>.from(_items)
      ..[index] = current.copyWith(
        status: AppNotificationStatus.dismissed,
        read: true,
      );
    await _persist();
    notifyListeners();
    await _cancelOs([id]);
  }

  Future<void> dismissAll() async {
    if (dismissibleActive.isEmpty) return;
    final cancelIds = [
      for (final n in dismissibleActive) n.id,
    ];
    _items = [
      for (final n in _items)
        if (n.isActive && !n.isSticky)
          n.copyWith(
            status: AppNotificationStatus.dismissed,
            read: true,
          )
        else
          n,
    ];
    await _persist();
    notifyListeners();
    await _cancelOs(cancelIds);
  }

  Future<void> clearDismissed() async {
    final next = [
      for (final n in _items)
        if (n.isActive) n,
    ];
    if (next.length == _items.length) return;
    _items = next;
    await _persist();
    notifyListeners();
  }

  Future<void> clearAll() async {
    final cancelIds = [for (final n in _items) n.id];
    _items = const [];
    await _persist();
    notifyListeners();
    await _cancelOs(cancelIds);
  }

  /// Hard-removes rows matching [test]. Returns how many were removed.
  Future<int> removeWhere(bool Function(AppNotification n) test) async {
    final before = _items.length;
    final removedIds = [
      for (final n in _items)
        if (test(n)) n.id,
    ];
    final next = [for (final n in _items) if (!test(n)) n];
    if (next.length == before) return 0;
    _items = next;
    await _persist();
    notifyListeners();
    await _cancelOs(removedIds);
    return before - next.length;
  }

  /// Hard-removes alerts owned by [chatId] (active or dismissed).
  Future<int> deleteForChat(String chatId) async {
    final id = chatId.trim();
    if (id.isEmpty) return 0;
    return removeWhere((n) => (n.chatId?.trim() ?? '') == id);
  }

  /// Hard-removes alerts for any of [chatIds].
  Future<int> deleteForChats(Iterable<String> chatIds) async {
    final ids = {
      for (final raw in chatIds)
        if (raw.trim().isNotEmpty) raw.trim(),
    };
    if (ids.isEmpty) return 0;
    return removeWhere((n) => ids.contains(n.chatId?.trim() ?? ''));
  }

  /// Hard-removes alerts linked to [activityEventId].
  Future<int> deleteForActivityEvent(String activityEventId) async {
    final id = activityEventId.trim();
    if (id.isEmpty) return 0;
    return removeWhere((n) => (n.activityEventId?.trim() ?? '') == id);
  }

  /// Hard-removes alerts linked to [proposalId] or any [activityEventIds].
  Future<int> deleteForProposal(
    String proposalId, {
    Iterable<String> activityEventIds = const [],
  }) async {
    final id = proposalId.trim();
    final eventIds = {
      for (final raw in activityEventIds)
        if (raw.trim().isNotEmpty) raw.trim(),
    };
    if (id.isEmpty && eventIds.isEmpty) return 0;
    return removeWhere((n) {
      if (id.isNotEmpty && (n.proposalId?.trim() ?? '') == id) return true;
      final eventId = n.activityEventId?.trim() ?? '';
      return eventId.isNotEmpty && eventIds.contains(eventId);
    });
  }

  bool _isDuplicate(AppNotification a, AppNotification b) {
    if (a.kind != b.kind) return false;
    // One active "new reply" alert per chat (refresh body on each append).
    if (a.kind == AppNotificationKind.agentChatReply) {
      final ac = a.chatId?.trim() ?? '';
      final bc = b.chatId?.trim() ?? '';
      return ac.isNotEmpty && ac == bc;
    }
    if (a.roleId != b.roleId) return false;
    if ((a.symbol ?? '') != (b.symbol ?? '')) return false;
    final pa = a.proposalId;
    final pb = b.proposalId;
    if (pa != null || pb != null) return pa == pb;
    return true;
  }

  void _trimExcessActive() {
    final activeIds = [
      for (final n in _items)
        if (n.isActive && !n.isSticky) n.id,
    ];
    if (activeIds.length <= maxActive) return;
    final drop = activeIds.sublist(maxActive).toSet();
    _items = [
      for (final n in _items)
        if (drop.contains(n.id))
          n.copyWith(status: AppNotificationStatus.dismissed, read: true)
        else
          n,
    ];
  }

  static NotificationPreferences _parsePrefs(Object? slice) {
    if (slice is! Map) return NotificationPreferences.defaults;
    final raw = Map<String, dynamic>.from(slice)['prefs'];
    if (raw is! Map) return NotificationPreferences.defaults;
    return NotificationPreferences.fromJson(
      Map<String, dynamic>.from(raw),
    );
  }

  Future<void> _persist() async {
    final store = this.store;
    if (store == null) return;
    await store.setSlice(UserConfigKeys.notifications, {
      'items': [for (final n in _items) n.toJson()],
      'prefs': _prefs.toJson(),
    });
  }
}
