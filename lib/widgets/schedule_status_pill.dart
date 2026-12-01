import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../data/agents/agent_chat_repository.dart';
import '../data/agents/chat_schedule.dart';
import '../features/agents/agent_schedule_coordinator.dart';
import 'app_tooltip.dart';

/// Schedule status chip for a chat with Schedule on (header + list row).
///
/// Shows `every 1h · Next in 12m` (or Due now / Running…). Hidden when
/// Schedule is off for [chatId].
class ScheduleStatusPill extends StatefulWidget {
  const ScheduleStatusPill({
    super.key,
    required this.chatId,
  });

  final String chatId;

  @override
  State<ScheduleStatusPill> createState() => _ScheduleStatusPillState();
}

class _ScheduleStatusPillState extends State<ScheduleStatusPill> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final thread = context.select(
      (AgentChatRepository r) => r.threadFor(widget.chatId),
    );
    if (!thread.scheduleEnabled) {
      return const SizedBox.shrink();
    }

    final running = context.select<AgentScheduleCoordinator, bool>(
      (c) => c.isInFlightFor(widget.chatId),
    );
    final now = DateTime.now().toUtc();
    final label = ChatSchedule.pillLabel(thread, now, running: running);
    final tooltip = ChatSchedule.tradeCheckTooltip(
      thread,
      now,
      running: running,
    );

    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: AppTooltip(
        message: tooltip,
        child: ShadBadge.secondary(child: Text(label)),
      ),
    );
  }
}
