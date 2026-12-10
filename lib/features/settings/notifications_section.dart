import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../data/notifications/app_notification_repository.dart';
import '../../data/notifications/notification_preferences.dart';
import '../../data/notifications/os_notification_bridge.dart';
import '../../widgets/app_toast.dart';
import 'settings_option_tiles.dart';

/// Settings → Agents: which Activity / Android alerts to receive.
class NotificationsSectionBody extends StatelessWidget {
  const NotificationsSectionBody({super.key, this.subsectionKeys});

  /// Optional scroll anchors keyed by subsection id.
  final Map<String, GlobalKey>? subsectionKeys;

  Future<void> _onAndroidSystemChanged(
    BuildContext context,
    AppNotificationRepository repo,
    NotificationPreferences prefs,
    bool value,
  ) async {
    await repo.updatePrefs(prefs.copyWith(androidSystemEnabled: value));
    if (!value || !context.mounted) return;
    if (!OsNotificationBridge.instance.isAndroid) return;

    final granted =
        await OsNotificationBridge.instance.requestPermissionIfNeeded();
    if (!context.mounted) return;
    if (granted) {
      showAppToast(
        context,
        description: 'Android tray notifications are allowed.',
      );
      return;
    }
    final toaster = ShadToaster.maybeOf(context);
    toaster?.show(
      ShadToast(
        title: const Text('Notifications blocked'),
        description: const Text(
          'Allow notifications in system settings so the tray can mirror '
          'alerts.',
        ),
        action: ShadButton.outline(
          size: ShadButtonSize.sm,
          onPressed: () {
            unawaited(
              OsNotificationBridge.instance.openSystemNotificationSettings(),
            );
          },
          child: const Text('Open settings'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final repo = context.watch<AppNotificationRepository>();
    final prefs = repo.prefs;

    Future<void> setPrefs(NotificationPreferences next) =>
        repo.updatePrefs(next);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSubsectionLabel(
          'Alerts & notifications',
          key: subsectionKeys?['notifications'],
          description:
              'Choose which alerts appear under Activity → Alerts and on '
              'the Android system tray. Turning a category off skips new '
              'alerts of that kind (existing ones stay until you dismiss them). '
              'The setup reminder when no LLM key is configured always stays on.',
        ),
        const SizedBox(height: 8),
        SettingsDataSourceToggleTile(
          title: 'Android system notifications',
          subtitle:
              'Mirror allowed alerts to the Android tray. Has no effect on '
              'Linux, Windows, macOS, iOS, or Web (preference still saves). '
              'Turning on asks for notification permission on Android.',
          enabled: prefs.androidSystemEnabled,
          onChanged: (value) => _onAndroidSystemChanged(
            context,
            repo,
            prefs,
            value,
          ),
        ),
        const SizedBox(height: settingsOptionGap),
        SettingsDataSourceToggleTile(
          title: 'Agent replies',
          subtitle:
              'New assistant messages while you are in another chat or tab.',
          enabled: prefs.agentRepliesEnabled,
          onChanged: (value) => setPrefs(
            prefs.copyWith(agentRepliesEnabled: value),
          ),
        ),
        const SizedBox(height: settingsOptionGap),
        SettingsDataSourceToggleTile(
          title: 'Scheduled runs',
          subtitle:
              'Scheduled Investing / Opportunity / Tutoring finished or failed.',
          enabled: prefs.scheduledRunsEnabled,
          onChanged: (value) => setPrefs(
            prefs.copyWith(scheduledRunsEnabled: value),
          ),
        ),
        const SizedBox(height: settingsOptionGap),
        SettingsDataSourceToggleTile(
          title: 'Confirm & Autopilot',
          subtitle:
              'Scheduled runs that left Confirm work or finished Autopilot fills.',
          enabled: prefs.confirmAutopilotEnabled,
          onChanged: (value) => setPrefs(
            prefs.copyWith(confirmAutopilotEnabled: value),
          ),
        ),
        const SizedBox(height: settingsOptionGap),
        SettingsDataSourceToggleTile(
          title: 'Autopilot halted',
          subtitle:
              'Daily realized-loss stop turned Autopilot off for a chat.',
          enabled: prefs.autopilotHaltEnabled,
          onChanged: (value) => setPrefs(
            prefs.copyWith(autopilotHaltEnabled: value),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Pending trade and Invest interest proposals still appear under '
          'Activity → Pending even when Confirm & Autopilot alerts are off.',
          style: theme.textTheme.muted,
        ),
      ],
    );
  }
}
