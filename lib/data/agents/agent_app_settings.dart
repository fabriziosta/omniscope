import 'package:flutter/foundation.dart';

import '../settings/user_config_keys.dart';
import '../settings/user_config_store.dart';
import 'models.dart';

/// Optional per-role model override for advanced users.
class AgentRoleOverride {
  const AgentRoleOverride({
    required this.roleId,
    this.provider,
    this.modelId,
  });

  final String roleId;
  final LlmProvider? provider;
  final String? modelId;

  bool get hasModelOverride =>
      provider != null && (modelId?.trim().isNotEmpty ?? false);

  Map<String, dynamic> toJson() => {
        'roleId': roleId,
        if (provider != null) 'provider': provider!.name,
        if (modelId != null && modelId!.trim().isNotEmpty) 'modelId': modelId,
      };

  factory AgentRoleOverride.fromJson(Map<String, dynamic> json) {
    final rawProvider = json['provider'] as String?;
    LlmProvider? provider;
    if (rawProvider != null) {
      provider = LlmProvider.values.firstWhere(
        (p) => p.name == rawProvider,
        orElse: () => LlmProvider.gemini,
      );
    }
    return AgentRoleOverride(
      roleId: json['roleId'] as String? ?? '',
      provider: provider,
      modelId: json['modelId'] as String?,
    );
  }
}

/// Silent Autopilot rails + legacy Schedule fields for migration.
///
/// Per-chat Schedule lives on [AgentChatThread]. Mood and Autopilot portfolio
/// also live per chat. [autopilotEnabled] / global schedule fields remain only
/// for one-shot migration from older configs, then
/// [clearLegacyScheduleFields] / [clearChatScopedFields].
class AgentAppSettings extends ChangeNotifier {
  AgentAppSettings({this.store});

  UserConfigStore? store;

  /// Max length for the optional free-text mood note.
  static const maxAnswerMoodNoteLength = 200;

  Set<String> _disabledRoleIds = {};
  final Map<String, AgentRoleOverride> _overrides = {};
  var _autopilotEnabled = false;
  String? _autopilotExchangeId;
  double? _autopilotMaxNotional;
  var _autopilotMaxOpenProposals = 3;
  var _scheduleEnabled = false;
  var _scheduleInterval = AgentScheduleInterval.hour1;
  List<String> _scheduleSymbols = const [];
  var _scheduleUseInvestInterest = true;
  DateTime? _scheduleLastRunAt;
  String? _scheduleChatId;
  var _answerMood = AgentAnswerMood.plain;
  String? _answerMoodNote;
  bool _ready = false;

  /// Legacy title used when migrating the old global schedule home chat.
  static const scheduleChatTitle = 'Scheduled run';

  bool get isReady => _ready;
  bool get autopilotEnabled => _autopilotEnabled;
  String? get autopilotExchangeId => _autopilotExchangeId;
  double? get autopilotMaxNotional => _autopilotMaxNotional;
  int get autopilotMaxOpenProposals => _autopilotMaxOpenProposals;
  bool get scheduleEnabled => _scheduleEnabled;
  AgentScheduleInterval get scheduleInterval => _scheduleInterval;
  List<String> get scheduleSymbols => _scheduleSymbols;
  bool get scheduleUseInvestInterest => _scheduleUseInvestInterest;
  DateTime? get scheduleLastRunAt => _scheduleLastRunAt;
  String? get scheduleChatId => _scheduleChatId;
  AgentAnswerMood get answerMood => _answerMood;
  String? get answerMoodNote => _answerMoodNote;
  Set<String> get disabledRoleIds => Set.unmodifiable(_disabledRoleIds);

  /// True when mood / roles / portfolio still live on this global slice.
  bool get hasLegacyChatScopedFields =>
      _disabledRoleIds.isNotEmpty ||
      _autopilotExchangeId != null ||
      _answerMood != AgentAnswerMood.plain ||
      (_answerMoodNote != null && _answerMoodNote!.isNotEmpty);

  /// Trim + length-cap a mood note; empty becomes null.
  static String? normalizeAnswerMoodNote(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    if (trimmed.length <= maxAnswerMoodNoteLength) return trimmed;
    return trimmed.substring(0, maxAnswerMoodNoteLength);
  }

  AgentRoleOverride? overrideFor(String roleId) => _overrides[roleId];

  bool isScheduleDue(DateTime now) {
    if (!_scheduleEnabled) return false;
    if (!_scheduleUseInvestInterest && _scheduleSymbols.isEmpty) {
      return false;
    }
    final last = _scheduleLastRunAt;
    if (last == null) return true;
    final elapsed = now.toUtc().difference(last.toUtc());
    return !elapsed.isNegative && elapsed >= _scheduleInterval.duration;
  }

  /// Next scheduled fire time, or null when Schedule is off / first run pending.
  DateTime? scheduleNextRunAt(DateTime now) {
    if (!_scheduleEnabled) return null;
    final last = _scheduleLastRunAt;
    if (last == null) return null;
    return last.toUtc().add(_scheduleInterval.duration);
  }

  /// Time until next fire. Null when Schedule is off. Zero when due (first run
  /// or overdue).
  Duration? scheduleTimeUntilNext(DateTime now) {
    if (!_scheduleEnabled) return null;
    final next = scheduleNextRunAt(now);
    if (next == null) return Duration.zero;
    final remaining = next.difference(now.toUtc());
    if (remaining.isNegative) return Duration.zero;
    return remaining;
  }

  /// Compact ETA for the schedule chat pill (`Due now` / `Next in 12m`).
  String? scheduleEtaLabel(DateTime now) {
    final until = scheduleTimeUntilNext(now);
    if (until == null) return null;
    if (until <= Duration.zero) return 'Due now';
    if (until.inMinutes < 60) return 'Next in ${until.inMinutes}m';
    if (until.inHours < 48) return 'Next in ${until.inHours}h';
    return 'Next in ${until.inDays}d';
  }

  /// Local wall-clock for the next Schedule fire, or null when due / off.
  ///
  /// Examples: `Today 14:48`, `Tomorrow 09:05`, `Tue 14:48`, `2026-12-05 14:48`.
  String? scheduleNextRunLocalLabel(DateTime now) {
    if (!_scheduleEnabled) return null;
    final until = scheduleTimeUntilNext(now);
    if (until == null || until <= Duration.zero) return null;
    final next = scheduleNextRunAt(now);
    if (next == null) return null;
    return formatScheduleNextRunLocal(next, now: now);
  }

  /// Plain chat status line: exact next trade check (buy/sell suggestions).
  ///
  /// Returns null when Schedule is off.
  String? scheduleTradeCheckStatusLine(
    DateTime now, {
    required bool running,
    required bool autopilotOn,
  }) {
    if (!_scheduleEnabled) return null;
    final autopilotSuffix = autopilotOn
        ? ' Autopilot may submit risk-approved fills without Confirm.'
        : ' Confirm still required for fills.';
    if (running) {
      return 'Trade check running now (research then buy/sell suggestions).'
          '$autopilotSuffix';
    }
    final until = scheduleTimeUntilNext(now);
    if (until == null) return null;
    if (until <= Duration.zero) {
      return 'Trade check due now — will run while Omniscope stays open.'
          '$autopilotSuffix';
    }
    final relative = _scheduleRelativeShort(until);
    final local = scheduleNextRunLocalLabel(now);
    final when = local == null ? relative : '$relative · $local';
    return 'Next trade check $when (research then buy/sell).$autopilotSuffix';
  }

  /// Tooltip for the schedule pill (exact next trade check).
  String scheduleTradeCheckTooltip(
    DateTime now, {
    required bool running,
  }) {
    if (running) {
      return 'Trade check running now (research then buy/sell suggestions)';
    }
    final until = scheduleTimeUntilNext(now);
    if (until == null) {
      return 'Next trade check';
    }
    if (until <= Duration.zero) {
      return 'Trade check due now — will run while Omniscope stays open';
    }
    final eta = scheduleEtaLabel(now) ?? 'Next in ${_scheduleRelativeShort(until)}';
    final local = scheduleNextRunLocalLabel(now);
    if (local == null) return 'Next trade check · $eta';
    return 'Next trade check · $eta · $local';
  }

  static String _scheduleRelativeShort(Duration until) {
    if (until.inMinutes < 60) return 'in ${until.inMinutes}m';
    if (until.inHours < 48) return 'in ${until.inHours}h';
    return 'in ${until.inDays}d';
  }

  /// Formats [next] in local time relative to [now] (also local-compared).
  static String formatScheduleNextRunLocal(
    DateTime next, {
    required DateTime now,
  }) {
    final local = next.toLocal();
    final localNow = now.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final time = '$hh:$mm';
    final today = DateTime(localNow.year, localNow.month, localNow.day);
    final day = DateTime(local.year, local.month, local.day);
    final deltaDays = day.difference(today).inDays;
    if (deltaDays == 0) return 'Today $time';
    if (deltaDays == 1) return 'Tomorrow $time';
    if (deltaDays > 1 && deltaDays < 7) {
      const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return '${weekdays[local.weekday - 1]} $time';
    }
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d $time';
  }

  /// Whether [chatId] is the persistent Schedule home chat.
  bool isScheduleChat(String? chatId) {
    final id = chatId?.trim();
    if (id == null || id.isEmpty) return false;
    return _scheduleEnabled && _scheduleChatId == id;
  }

  Future<void> load({UserConfigStore? store}) async {
    if (store != null) this.store = store;
    final slice = this.store?.getSlice(UserConfigKeys.agentApp);
    if (slice is! Map) {
      _resetDefaults();
    } else {
      try {
        _readJson(Map<String, dynamic>.from(slice));
      } catch (_) {
        _resetDefaults();
      }
    }
    _ready = true;
    notifyListeners();
  }

  void _resetDefaults() {
    _disabledRoleIds = {};
    _overrides.clear();
    _autopilotEnabled = false;
    _autopilotExchangeId = null;
    _autopilotMaxNotional = null;
    _autopilotMaxOpenProposals = 3;
    _scheduleEnabled = false;
    _scheduleInterval = AgentScheduleInterval.hour1;
    _scheduleSymbols = const [];
    _scheduleUseInvestInterest = true;
    _scheduleLastRunAt = null;
    _scheduleChatId = null;
    _answerMood = AgentAnswerMood.plain;
    _answerMoodNote = null;
  }

  /// Retired specialty ids dropped from the catalog (prefs may still mention them).
  static const _retiredRoleIds = {'paperPortfolioCoach'};

  /// Surviving specialty that absorbs a retired role's prefs.
  static const _retiredRoleMigrations = {
    'paperPortfolioCoach': 'portfolioGuide',
  };

  void _readJson(Map<String, dynamic> json) {
    final disabled = json['disabledRoleIds'] as List? ?? const [];
    _disabledRoleIds = {
      for (final id in disabled)
        if (id is String &&
            id.isNotEmpty &&
            !_retiredRoleIds.contains(id))
          id,
    };
    _overrides.clear();
    final rawOverrides = json['overrides'] as List? ?? const [];
    for (final item in rawOverrides) {
      if (item is! Map) continue;
      final o = AgentRoleOverride.fromJson(Map<String, dynamic>.from(item));
      if (o.roleId.isEmpty) continue;
      final migratedId = _retiredRoleMigrations[o.roleId] ?? o.roleId;
      if (_retiredRoleIds.contains(o.roleId) &&
          _overrides.containsKey(migratedId)) {
        continue;
      }
      _overrides[migratedId] = AgentRoleOverride(
        roleId: migratedId,
        provider: o.provider,
        modelId: o.modelId,
      );
    }
    _autopilotEnabled = json['autopilotEnabled'] is bool
        ? json['autopilotEnabled'] as bool
        : false;
    _autopilotExchangeId = json['autopilotExchangeId'] is String
        ? json['autopilotExchangeId'] as String
        : null;
    final maxNotional = json['autopilotMaxNotional'];
    _autopilotMaxNotional =
        maxNotional is num ? maxNotional.toDouble() : null;
    final maxOpen = json['autopilotMaxOpenProposals'];
    _autopilotMaxOpenProposals = maxOpen is num ? maxOpen.toInt() : 3;
    _scheduleEnabled = json['scheduleEnabled'] is bool
        ? json['scheduleEnabled'] as bool
        : false;
    final intervalRaw = json['scheduleInterval'];
    _scheduleInterval = AgentScheduleIntervalX.parse(
      intervalRaw is String ? intervalRaw : null,
    );
    _scheduleSymbols = normalizeScheduleSymbols(
      (json['scheduleSymbols'] as List? ?? const []).whereType<String>(),
    );
    _scheduleUseInvestInterest = json['scheduleUseInvestInterest'] is bool
        ? json['scheduleUseInvestInterest'] as bool
        : true;
    final last = json['scheduleLastRunAt'];
    _scheduleLastRunAt =
        last is String ? DateTime.tryParse(last) : null;
    final chatIdRaw = json['scheduleChatId'];
    _scheduleChatId = chatIdRaw is String && chatIdRaw.trim().isNotEmpty
        ? chatIdRaw.trim()
        : null;
    final moodRaw = json['answerMood'];
    _answerMood = AgentAnswerMoodX.parse(moodRaw is String ? moodRaw : null);
    final noteRaw = json['answerMoodNote'];
    _answerMoodNote =
        normalizeAnswerMoodNote(noteRaw is String ? noteRaw : null);
  }

  Map<String, dynamic> toJson() => {
        // Legacy chat-scoped / global Schedule fields only while non-default so
        // migrate → clear leaves a clean prefs slice.
        if (_disabledRoleIds.isNotEmpty)
          'disabledRoleIds': _disabledRoleIds.toList()..sort(),
        'overrides': [for (final o in _overrides.values) o.toJson()],
        'autopilotEnabled': _autopilotEnabled,
        if (_autopilotExchangeId != null)
          'autopilotExchangeId': _autopilotExchangeId,
        if (_autopilotMaxNotional != null)
          'autopilotMaxNotional': _autopilotMaxNotional,
        'autopilotMaxOpenProposals': _autopilotMaxOpenProposals,
        // Global Schedule keys omitted once [clearLegacyScheduleFields] runs.
        if (_scheduleEnabled) 'scheduleEnabled': true,
        if (_scheduleInterval != AgentScheduleInterval.hour1)
          'scheduleInterval': _scheduleInterval.name,
        if (_scheduleSymbols.isNotEmpty) 'scheduleSymbols': _scheduleSymbols,
        if (!_scheduleUseInvestInterest) 'scheduleUseInvestInterest': false,
        if (_scheduleLastRunAt != null)
          'scheduleLastRunAt': _scheduleLastRunAt!.toUtc().toIso8601String(),
        if (_scheduleChatId != null) 'scheduleChatId': _scheduleChatId,
        if (_answerMood != AgentAnswerMood.plain)
          'answerMood': _answerMood.name,
        if (_answerMoodNote != null) 'answerMoodNote': _answerMoodNote,
      };

  Future<void> _persist() async {
    await store?.setSlice(UserConfigKeys.agentApp, toJson());
  }

  /// Reset Autopilot, Schedule, role enable, and overrides to defaults.
  Future<void> resetToDefaults() async {
    _resetDefaults();
    await _persist();
    notifyListeners();
  }

  Future<void> setOverride(AgentRoleOverride? override) async {
    if (override == null || override.roleId.isEmpty) return;
    if (!override.hasModelOverride) {
      _overrides.remove(override.roleId);
    } else {
      _overrides[override.roleId] = override;
    }
    await _persist();
    notifyListeners();
  }

  Future<void> setAutopilot({
    required bool enabled,
    String? exchangeId,
    bool clearExchangeId = false,
    double? maxNotional,
    bool clearMaxNotional = false,
    int? maxOpenProposals,
  }) async {
    _autopilotEnabled = enabled;
    if (clearExchangeId) {
      _autopilotExchangeId = null;
    } else if (exchangeId != null) {
      _autopilotExchangeId = exchangeId;
    }
    if (clearMaxNotional) {
      _autopilotMaxNotional = null;
    } else if (maxNotional != null) {
      _autopilotMaxNotional = maxNotional;
    }
    if (maxOpenProposals != null) {
      _autopilotMaxOpenProposals = maxOpenProposals;
    }
    await _persist();
    notifyListeners();
  }

  Future<void> setSchedule({
    required bool enabled,
    AgentScheduleInterval? interval,
    List<String>? symbols,
    bool? useInvestInterest,
    String? scheduleChatId,
    bool clearScheduleChatId = false,
  }) async {
    _scheduleEnabled = enabled;
    if (interval != null) _scheduleInterval = interval;
    if (symbols != null) {
      _scheduleSymbols = normalizeScheduleSymbols(symbols);
    }
    if (useInvestInterest != null) {
      _scheduleUseInvestInterest = useInvestInterest;
    }
    if (clearScheduleChatId) {
      _scheduleChatId = null;
    } else if (scheduleChatId != null && scheduleChatId.trim().isNotEmpty) {
      _scheduleChatId = scheduleChatId.trim();
    }
    await _persist();
    notifyListeners();
  }

  /// Clears the linked schedule chat id without changing enable/interval.
  Future<void> clearScheduleChatId() async {
    if (_scheduleChatId == null) return;
    _scheduleChatId = null;
    await _persist();
    notifyListeners();
  }

  /// Disables Schedule and drops the linked chat id (legacy migration / tests).
  Future<void> stopScheduleForDeletedChat() async {
    _scheduleEnabled = false;
    _scheduleChatId = null;
    await _persist();
    notifyListeners();
  }

  Future<void> updateScheduleLastRunAt(DateTime at) async {
    _scheduleLastRunAt = at.toUtc();
    await _persist();
    notifyListeners();
  }

  /// Clears global Schedule fields after seeding per-chat Schedule.
  Future<void> clearLegacyScheduleFields() async {
    _scheduleEnabled = false;
    _scheduleInterval = AgentScheduleInterval.hour1;
    _scheduleSymbols = const [];
    _scheduleUseInvestInterest = true;
    _scheduleLastRunAt = null;
    _scheduleChatId = null;
    await _persist();
    notifyListeners();
  }

  Future<void> setAnswerMood(AgentAnswerMood mood) async {
    _answerMood = mood;
    await _persist();
    notifyListeners();
  }

  Future<void> setAnswerMoodNote(String? note) async {
    _answerMoodNote = normalizeAnswerMoodNote(note);
    await _persist();
    notifyListeners();
  }

  /// Clears mood / roles / portfolio after seeding per-chat settings.
  Future<void> clearChatScopedFields() async {
    if (!hasLegacyChatScopedFields) return;
    _disabledRoleIds = {};
    _autopilotExchangeId = null;
    _answerMood = AgentAnswerMood.plain;
    _answerMoodNote = null;
    await _persist();
    notifyListeners();
  }

  /// Promote Autopilot/Schedule from legacy per-role connections (once).
  Future<void> migrateFromConnections(
    Iterable<AgentConnection> connections,
  ) async {
    final slice = store?.getSlice(UserConfigKeys.agentApp);
    if (slice is Map && slice.isNotEmpty) return;

    AgentConnection? trading;
    AgentConnection? scheduled;
    for (final c in connections) {
      if (c.connected && c.autopilotEnabled) trading ??= c;
      if (c.connected && c.scheduleEnabled) scheduled ??= c;
    }
    if (trading == null && scheduled == null) return;

    if (trading != null) {
      _autopilotEnabled = true;
      _autopilotExchangeId = trading.autopilotExchangeId;
      _autopilotMaxNotional = trading.autopilotMaxNotional;
      _autopilotMaxOpenProposals = trading.autopilotMaxOpenProposals;
    }
    if (scheduled != null) {
      _scheduleEnabled = true;
      _scheduleInterval = scheduled.scheduleInterval;
      _scheduleSymbols = List<String>.from(scheduled.scheduleSymbols);
      _scheduleUseInvestInterest = scheduled.scheduleUseInvestInterest;
      _scheduleLastRunAt = scheduled.scheduleLastRunAt;
    }
    await _persist();
    notifyListeners();
  }
}
