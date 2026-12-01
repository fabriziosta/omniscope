import 'agent_app_settings.dart';
import 'chat_models.dart';
import 'models.dart';

/// Due / ETA helpers for a chat's own Schedule cadence.
abstract final class ChatSchedule {
  static bool isDue(AgentChatThread thread, DateTime now) {
    if (!thread.scheduleEnabled) return false;
    final last = thread.scheduleLastRunAt;
    if (last == null) return true;
    final elapsed = now.toUtc().difference(last.toUtc());
    return !elapsed.isNegative && elapsed >= thread.scheduleInterval.duration;
  }

  /// Next fire time, or null when Schedule is off / first run pending.
  static DateTime? nextRunAt(AgentChatThread thread, DateTime now) {
    if (!thread.scheduleEnabled) return null;
    final last = thread.scheduleLastRunAt;
    if (last == null) return null;
    return last.toUtc().add(thread.scheduleInterval.duration);
  }

  /// Time until next fire. Null when Schedule is off. Zero when due.
  static Duration? timeUntilNext(AgentChatThread thread, DateTime now) {
    if (!thread.scheduleEnabled) return null;
    final next = nextRunAt(thread, now);
    if (next == null) return Duration.zero;
    final remaining = next.difference(now.toUtc());
    if (remaining.isNegative) return Duration.zero;
    return remaining;
  }

  /// Compact ETA for the schedule pill (`Due now` / `Next in 12m`).
  static String? etaLabel(AgentChatThread thread, DateTime now) {
    final until = timeUntilNext(thread, now);
    if (until == null) return null;
    if (until <= Duration.zero) return 'Due now';
    if (until.inMinutes < 60) return 'Next in ${until.inMinutes}m';
    if (until.inHours < 48) return 'Next in ${until.inHours}h';
    return 'Next in ${until.inDays}d';
  }

  /// Pill label: `every 1h · Next in 12m` (or Due now / Running…).
  static String pillLabel(
    AgentChatThread thread,
    DateTime now, {
    required bool running,
  }) {
    final every = 'every ${thread.scheduleInterval.shortLabel}';
    if (running) return '$every · Running…';
    final eta = etaLabel(thread, now) ?? 'Due now';
    return '$every · $eta';
  }

  /// Local wall-clock for the next fire, or null when due / off.
  static String? nextRunLocalLabel(AgentChatThread thread, DateTime now) {
    if (!thread.scheduleEnabled) return null;
    final until = timeUntilNext(thread, now);
    if (until == null || until <= Duration.zero) return null;
    final next = nextRunAt(thread, now);
    if (next == null) return null;
    return AgentAppSettings.formatScheduleNextRunLocal(next, now: now);
  }

  /// Plain chat status line: exact next trade check.
  static String? tradeCheckStatusLine(
    AgentChatThread thread,
    DateTime now, {
    required bool running,
  }) {
    if (!thread.scheduleEnabled) return null;
    final autopilotSuffix = thread.autopilotEnabled
        ? ' Autopilot may submit risk-approved fills without Confirm.'
        : ' Confirm still required for fills.';
    if (running) {
      return 'Trade check running now (research then buy/sell suggestions).'
          '$autopilotSuffix';
    }
    final until = timeUntilNext(thread, now);
    if (until == null) return null;
    if (until <= Duration.zero) {
      return 'Trade check due now — will run while Omniscope stays open.'
          '$autopilotSuffix';
    }
    final relative = _relativeShort(until);
    final local = nextRunLocalLabel(thread, now);
    final when = local == null ? relative : '$relative · $local';
    return 'Next trade check $when (research then buy/sell).$autopilotSuffix';
  }

  /// Tooltip for the schedule pill.
  static String tradeCheckTooltip(
    AgentChatThread thread,
    DateTime now, {
    required bool running,
  }) {
    final resetNote = thread.scheduleResetOnOpen
        ? ' · Restarts countdown when the app reopens'
        : '';
    if (running) {
      return 'Trade check running now (research then buy/sell suggestions)'
          '$resetNote';
    }
    final until = timeUntilNext(thread, now);
    if (until == null) {
      return 'Next trade check$resetNote';
    }
    if (until <= Duration.zero) {
      return 'Trade check due now — will run while Omniscope stays open'
          '$resetNote';
    }
    final eta = etaLabel(thread, now) ?? 'Next in ${_relativeShort(until)}';
    final local = nextRunLocalLabel(thread, now);
    if (local == null) return 'Next trade check · $eta$resetNote';
    return 'Next trade check · $eta · $local$resetNote';
  }

  /// Symbols for a scheduled batch: focus chips, else Markets Invest interest.
  static List<String> symbolsForRun(
    AgentChatThread thread,
    List<String> investInterest,
  ) {
    final focus = thread.focusSymbols;
    if (focus.isNotEmpty) return List<String>.from(focus);
    return List<String>.from(investInterest);
  }

  static String _relativeShort(Duration until) {
    if (until.inMinutes < 60) return 'in ${until.inMinutes}m';
    if (until.inHours < 48) return 'in ${until.inHours}h';
    return 'in ${until.inDays}d';
  }
}
