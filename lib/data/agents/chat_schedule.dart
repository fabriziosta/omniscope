import '../runtime/platform_android_stub.dart'
    if (dart.library.io) '../runtime/platform_android_io.dart';
import 'agent_app_settings.dart';
import 'chat_models.dart';
import 'chat_operation.dart';
import 'models.dart';

/// Due / ETA helpers for a chat's own Schedule cadence.
abstract final class ChatSchedule {
  /// Extra clause for status copy when Android can run Schedule closed.
  static String get androidBackgroundHint {
    if (isAndroidOs) {
      return ' (Android can also run in the background)';
    }
    return '';
  }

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

  /// True when a due tick would skip LLM work (bad op or no symbols).
  static bool wouldIdle(
    AgentChatThread thread,
    List<String> investInterest,
  ) {
    if (!thread.operation.isSchedulable) return true;
    if (thread.operation == ChatOperation.tutoring) return false;
    return symbolsForRun(thread, investInterest).isEmpty;
  }

  /// Plain chat status line for the next scheduled batch.
  static String? tradeCheckStatusLine(
    AgentChatThread thread,
    DateTime now, {
    required bool running,
    List<String> investInterest = const [],
  }) {
    if (!thread.scheduleEnabled) return null;
    final noun = thread.operation.scheduleNoun;
    final autopilotSuffix = thread.autopilotEnabled
        ? ' Autopilot may submit risk-approved fills without Confirm.'
        : ' Confirm still required for fills.';

    if (!thread.operation.isSchedulable) {
      return 'Schedule is on but idle — nothing to run for this operation. '
          'Chat so the agent sets Investing, Opportunity search, or Tutoring.';
    }
    if (wouldIdle(thread, investInterest)) {
      return 'Schedule is on but idle — nothing to run. '
          'Pin focus symbols or add Markets → Invest interest.';
    }

    if (running) {
      return '${_capitalize(noun)} running now'
          '${_runningDetail(thread.operation)}.'
          '$autopilotSuffix';
    }
    final until = timeUntilNext(thread, now);
    if (until == null) return null;
    if (until <= Duration.zero) {
      return '${_capitalize(noun)} due now — will run while Omniscope is open'
          '${ChatSchedule.androidBackgroundHint}.'
          '$autopilotSuffix';
    }
    final relative = _relativeShort(until);
    final local = nextRunLocalLabel(thread, now);
    final when = local == null ? relative : '$relative · $local';
    return 'Next $noun $when${_idleDetail(thread.operation)}.'
        '$autopilotSuffix';
  }

  /// Tooltip for the schedule pill.
  static String tradeCheckTooltip(
    AgentChatThread thread,
    DateTime now, {
    required bool running,
    List<String> investInterest = const [],
  }) {
    final resetNote = thread.scheduleResetOnOpen
        ? ' · Restarts countdown when the app reopens'
        : '';
    final noun = thread.operation.scheduleNoun;

    if (!thread.operation.isSchedulable) {
      return 'Idle — nothing to run for this operation$resetNote';
    }
    if (wouldIdle(thread, investInterest)) {
      return 'Idle — no focus symbols or Invest interest$resetNote';
    }

    if (running) {
      return '${_capitalize(noun)} running now'
          '${_runningDetail(thread.operation)}'
          '$resetNote';
    }
    final until = timeUntilNext(thread, now);
    if (until == null) {
      return 'Next $noun$resetNote';
    }
    if (until <= Duration.zero) {
      return '${_capitalize(noun)} due now — will run while Omniscope is open'
          '$androidBackgroundHint$resetNote';
    }
    final eta = etaLabel(thread, now) ?? 'Next in ${_relativeShort(until)}';
    final local = nextRunLocalLabel(thread, now);
    if (local == null) return 'Next $noun · $eta$resetNote';
    return 'Next $noun · $eta · $local$resetNote';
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

  static String _runningDetail(ChatOperation operation) => switch (operation) {
        ChatOperation.investing => ' (research then buy/sell suggestions)',
        ChatOperation.opportunitySearch => ' (market research)',
        ChatOperation.tutoring => ' (tutor refresher)',
        ChatOperation.unset || ChatOperation.other => '',
      };

  static String _idleDetail(ChatOperation operation) => switch (operation) {
        ChatOperation.investing => ' (research then buy/sell)',
        ChatOperation.opportunitySearch => ' (market research)',
        ChatOperation.tutoring => ' (tutor)',
        ChatOperation.unset || ChatOperation.other => '',
      };

  static String _capitalize(String s) {
    if (s.isEmpty) return s;
    return '${s[0].toUpperCase()}${s.substring(1)}';
  }

  static String _relativeShort(Duration until) {
    if (until.inMinutes < 60) return 'in ${until.inMinutes}m';
    if (until.inHours < 48) return 'in ${until.inHours}h';
    return 'in ${until.inDays}d';
  }
}
