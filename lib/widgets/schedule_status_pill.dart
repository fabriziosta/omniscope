import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../data/agents/agent_chat_repository.dart';
import '../data/agents/chat_schedule.dart';
import '../data/settings/favorites_repository.dart';
import '../features/agents/agent_schedule_coordinator.dart';
import 'app_tooltip.dart';

/// Schedule on/off chip for Agents sidebar rows (not the chat title).
///
/// Shows **Schedule: on** / **Schedule: off**. When on, tooltip includes the
/// next-run / cadence detail (`every 1h · Next in 12m`).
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
    final enabled = thread.scheduleEnabled;
    if (!enabled) {
      return const ShadBadge.secondary(child: Text('Schedule: off'));
    }

    final running = context.select<AgentScheduleCoordinator, bool>(
      (c) => c.isInFlightFor(widget.chatId),
    );
    final investInterest = context.select<FavoritesRepository, List<String>>(
      (f) => f.investInterestSymbols,
    );
    final now = DateTime.now().toUtc();
    final detail = ChatSchedule.pillLabel(thread, now, running: running);
    final tooltip = ChatSchedule.tradeCheckTooltip(
      thread,
      now,
      running: running,
      investInterest: investInterest,
    );

    return AppTooltip(
      message: '$detail\n$tooltip',
      child: const ShadBadge(child: Text('Schedule: on')),
    );
  }
}
