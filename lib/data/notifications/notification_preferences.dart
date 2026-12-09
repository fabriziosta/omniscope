import 'app_notification.dart';

/// User toggles for which Activity / Android alerts to receive.
///
/// Stored under `notifications.prefs` next to alert `items`.
class NotificationPreferences {
  const NotificationPreferences({
    this.androidSystemEnabled = true,
    this.agentRepliesEnabled = true,
    this.scheduledRunsEnabled = true,
    this.confirmAutopilotEnabled = true,
    this.autopilotHaltEnabled = true,
  });

  static const defaults = NotificationPreferences();

  /// Master switch for Android system-tray mirroring (stored on all platforms).
  final bool androidSystemEnabled;

  /// [AppNotificationKind.agentChatReply].
  final bool agentRepliesEnabled;

  /// [AppNotificationKind.scheduledRunCompleted] / [scheduledRunFailed].
  final bool scheduledRunsEnabled;

  /// [AppNotificationKind.scheduledProposalPending] / [scheduledAutopilotDone].
  final bool confirmAutopilotEnabled;

  /// [AppNotificationKind.autopilotRiskHalt].
  final bool autopilotHaltEnabled;

  /// Whether new alerts of [kind] may be enqueued (sticky setup always allowed).
  bool allows(AppNotificationKind kind) {
    if (kind.isSticky) return true;
    return switch (kind) {
      AppNotificationKind.agentChatReply => agentRepliesEnabled,
      AppNotificationKind.scheduledRunCompleted ||
      AppNotificationKind.scheduledRunFailed =>
        scheduledRunsEnabled,
      AppNotificationKind.scheduledProposalPending ||
      AppNotificationKind.scheduledAutopilotDone =>
        confirmAutopilotEnabled,
      AppNotificationKind.autopilotRiskHalt => autopilotHaltEnabled,
      AppNotificationKind.configureAgents => true,
    };
  }

  NotificationPreferences copyWith({
    bool? androidSystemEnabled,
    bool? agentRepliesEnabled,
    bool? scheduledRunsEnabled,
    bool? confirmAutopilotEnabled,
    bool? autopilotHaltEnabled,
  }) {
    return NotificationPreferences(
      androidSystemEnabled: androidSystemEnabled ?? this.androidSystemEnabled,
      agentRepliesEnabled: agentRepliesEnabled ?? this.agentRepliesEnabled,
      scheduledRunsEnabled: scheduledRunsEnabled ?? this.scheduledRunsEnabled,
      confirmAutopilotEnabled:
          confirmAutopilotEnabled ?? this.confirmAutopilotEnabled,
      autopilotHaltEnabled: autopilotHaltEnabled ?? this.autopilotHaltEnabled,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is NotificationPreferences &&
        other.androidSystemEnabled == androidSystemEnabled &&
        other.agentRepliesEnabled == agentRepliesEnabled &&
        other.scheduledRunsEnabled == scheduledRunsEnabled &&
        other.confirmAutopilotEnabled == confirmAutopilotEnabled &&
        other.autopilotHaltEnabled == autopilotHaltEnabled;
  }

  @override
  int get hashCode => Object.hash(
        androidSystemEnabled,
        agentRepliesEnabled,
        scheduledRunsEnabled,
        confirmAutopilotEnabled,
        autopilotHaltEnabled,
      );

  Map<String, dynamic> toJson() => {
        'androidSystemEnabled': androidSystemEnabled,
        'agentRepliesEnabled': agentRepliesEnabled,
        'scheduledRunsEnabled': scheduledRunsEnabled,
        'confirmAutopilotEnabled': confirmAutopilotEnabled,
        'autopilotHaltEnabled': autopilotHaltEnabled,
      };

  factory NotificationPreferences.fromJson(Map<String, dynamic>? json) {
    if (json == null) return defaults;
    bool read(String key, bool fallback) {
      final v = json[key];
      if (v is bool) return v;
      return fallback;
    }

    return NotificationPreferences(
      androidSystemEnabled: read('androidSystemEnabled', true),
      agentRepliesEnabled: read('agentRepliesEnabled', true),
      scheduledRunsEnabled: read('scheduledRunsEnabled', true),
      confirmAutopilotEnabled: read('confirmAutopilotEnabled', true),
      autopilotHaltEnabled: read('autopilotHaltEnabled', true),
    );
  }
}
