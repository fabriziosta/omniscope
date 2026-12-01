import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../data/agents/agent_chat_repository.dart';
import '../../data/agents/chat_models.dart';
import '../../data/agents/models.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_toast.dart';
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

  @override
  void initState() {
    super.initState();
    _enabled = widget.thread.scheduleEnabled;
    _interval = widget.thread.scheduleInterval;
    _resetOnOpen = widget.thread.scheduleResetOnOpen;
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final chats = context.read<AgentChatRepository>();
      final id = widget.thread.chatId;
      if (_enabled && !widget.thread.scheduleEnabled) {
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
      await chats.setScheduleEnabled(id, enabled: _enabled);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return ShadDialog(
      title: const Text('Schedule'),
      description: Text(
        'While Omniscope is open, periodically Run research then a trade '
        'check for this chat’s focus symbols (or Markets → Invest interest '
        'when focus is empty). Cap '
        '${AgentChatRepository.maxScheduleEnabledChats} chats. '
        'Autopilot + Schedule locks the composer (hands-off).',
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
              Row(
                children: [
                  Expanded(
                    child: Text('Enable schedule', style: theme.textTheme.large),
                  ),
                  ShadSwitch(
                    value: _enabled,
                    onChanged: (v) => setState(() => _enabled = v),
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
                'When on, reopening Omniscope restarts this chat’s countdown '
                '(full interval before the next run). When off, overdue time '
                'while closed still counts.',
                style: theme.textTheme.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
