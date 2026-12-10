import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../data/agents/agent_chat_repository.dart';
import '../../data/agents/android_background_schedule.dart';
import '../../data/agents/chat_models.dart';
import '../../data/agents/chat_operation.dart';
import '../../data/agents/models.dart';
import '../../data/notifications/os_notification_bridge.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/operation_status_pill.dart';
import '../settings/settings_option_tiles.dart';

/// Opens a dialog to edit this chat's Schedule cadence.
Future<void> showChatScheduleEditor(
  BuildContext context,
  AgentChatThread thread,
) async {
  final saved = await showAppDialog<bool>(
    context: context,
    autofocusPrimaryInput: false,
    builder: (dialogContext) => _ChatScheduleDialog(thread: thread),
  );
  if (saved == true && context.mounted) {
    showAppToast(
      context,
      title: 'Schedule saved',
      description: 'Cadence updated for this chat.',
    );
  }
}

class _ChatScheduleDialog extends StatefulWidget {
  const _ChatScheduleDialog({required this.thread});

  final AgentChatThread thread;

  @override
  State<_ChatScheduleDialog> createState() => _ChatScheduleDialogState();
}

class _ChatScheduleDialogState extends State<_ChatScheduleDialog> {
  late bool _enabled;
  late AgentScheduleInterval _interval;
  late bool _resetOnOpen;
  var _saving = false;

  static final _intervalOptions = [
    for (final interval in AgentScheduleInterval.values)
      (interval, interval.shortLabel),
  ];

  bool get _schedulable => widget.thread.operation.isSchedulable;

  @override
  void initState() {
    super.initState();
    _enabled = widget.thread.scheduleEnabled && _schedulable;
    _interval = widget.thread.scheduleInterval;
    _resetOnOpen = widget.thread.scheduleResetOnOpen;
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final chats = context.read<AgentChatRepository>();
      final id = widget.thread.chatId;
      final wantEnabled = _enabled && _schedulable;
      if (wantEnabled && !widget.thread.scheduleEnabled) {
        final block = chats.scheduleEnableBlockReason(id);
        if (block != null) {
          if (mounted) {
            showAppToast(context, description: block);
          }
          return;
        }
      }
      await chats.setScheduleInterval(id, _interval);
      await chats.setScheduleResetOnOpen(id, enabled: _resetOnOpen);
      await chats.setScheduleEnabled(id, enabled: wantEnabled);
      if (wantEnabled) {
        await OsNotificationBridge.instance.requestPermissionIfNeeded();
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final op = widget.thread.operation;
    final androidBg = AndroidBackgroundSchedule.isSupported
        ? ' On Android, due Runs can continue in the background (system tray '
            'alerts for agent activity). OEM battery savers may delay WorkManager '
            '— allow unrestricted battery for Omniscope if ticks stall.'
        : ' Runs while Omniscope stays open on this device.';
    final description = _schedulable
        ? 'Periodically replay this chat’s ${op.shortLabel} operation'
            '${op == ChatOperation.investing ? ' (research then trade check)' : ''}'
            '${op == ChatOperation.opportunitySearch ? ' (market research)' : ''}'
            '${op == ChatOperation.tutoring ? ' (tutor refresher)' : ''}'
            ' on focus symbols (or Markets → Invest interest when focus is '
            'empty, except tutoring which can refresh Markets with no focus). '
            'Cap ${AgentChatRepository.maxScheduleEnabledChats} chats. '
            'Autopilot + Schedule locks the composer (hands-off).'
            '$androidBg'
        : 'Schedule needs an Investing, Opportunity search, or Tutoring '
            'operation first. Chat so the orchestrator picks a specialty — '
            'Operation is set from that handoff (not manually).';
    return ShadDialog(
      title: const Text('Schedule'),
      description: Text(
        description,
        style: theme.textTheme.muted,
      ),
      actions: [
        ShadButton.outline(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        ShadButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save'),
        ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 420),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('This schedule will run', style: theme.textTheme.small),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: OperationStatusPill(operation: op),
              ),
              const SizedBox(height: 6),
              Text(
                op.tooltip,
                style: theme.textTheme.muted,
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text('Enable schedule', style: theme.textTheme.large),
                  ),
                  ShadSwitch(
                    value: _enabled,
                    onChanged: _schedulable
                        ? (v) => setState(() => _enabled = v)
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text('Interval', style: theme.textTheme.small),
              const SizedBox(height: 6),
              SettingsExclusiveChips<AgentScheduleInterval>(
                options: _intervalOptions,
                value: _interval,
                onChanged: (interval) => setState(() => _interval = interval),
                hintFor: (interval) =>
                    'About every ${interval.label.toLowerCase()}',
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Restart when app reopens',
                      style: theme.textTheme.large,
                    ),
                  ),
                  ShadSwitch(
                    value: _resetOnOpen,
                    onChanged: (v) => setState(() => _resetOnOpen = v),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Last run time is saved in your config. By default, reopening '
                'Omniscope keeps that stamp — if the interval already passed '
                'while closed, a run starts right away. Turn this on only if '
                'you want a full fresh countdown after each reopen.',
                style: theme.textTheme.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
