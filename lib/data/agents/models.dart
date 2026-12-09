enum AgentFramework {
  genkit,
}

extension AgentFrameworkX on AgentFramework {
  String get label => switch (this) {
        AgentFramework.genkit => 'Genkit',
      };

  static AgentFramework parse(String raw) {
    // Legacy manifests / connections may still say crewAi / langGraph.
    if (raw == 'crewAi' || raw == 'langGraph') return AgentFramework.genkit;
    return AgentFramework.values.byName(raw);
  }
}

/// How heavy a model recommendation should be for this role.
enum AgentWorkload {
  /// Market investigation / research — prefer lighter models.
  investigation,

  /// Trading / risk / execution — prefer heavier models.
  trading,
}

extension AgentWorkloadX on AgentWorkload {
  String get label => switch (this) {
        AgentWorkload.investigation => 'Investigation',
        AgentWorkload.trading => 'Trading',
      };

  /// Preferred model weight for suggestions.
  ModelWeight get preferredModelWeight => switch (this) {
        AgentWorkload.investigation => ModelWeight.light,
        AgentWorkload.trading => ModelWeight.heavy,
      };
}

enum ModelWeight {
  light,
  heavy,
}

/// How agents phrase answers (per-chat Agent settings). Delivery only — not policy.
enum AgentAnswerMood {
  plain,
  concise,
  coaching,
  formal,
}

extension AgentAnswerMoodX on AgentAnswerMood {
  String get label => switch (this) {
        AgentAnswerMood.plain => 'Plain',
        AgentAnswerMood.concise => 'Concise',
        AgentAnswerMood.coaching => 'Coaching',
        AgentAnswerMood.formal => 'Formal',
      };

  String get description => switch (this) {
        AgentAnswerMood.plain => 'Clear and non-intimidating (default)',
        AgentAnswerMood.concise => 'Shorter, denser answers',
        AgentAnswerMood.coaching => 'Encouraging tutor voice',
        AgentAnswerMood.formal => 'More professional, still plain English',
      };

  /// Instruction fragment injected into Genkit system prompts.
  String get systemInstruction => switch (this) {
        AgentAnswerMood.plain =>
          'Answer mood: keep language plain, conversational, and '
              'non-intimidating — like a helpful person in chat, not a document.',
        AgentAnswerMood.concise =>
          'Answer mood: be concise and dense; prefer short paragraphs and '
              'fewer filler words while staying clear; still avoid document '
              'headings.',
        AgentAnswerMood.coaching =>
          'Answer mood: use an encouraging tutor voice in chat; reassure '
              'beginners and explain why steps matter without being '
              'patronizing or writing a lesson outline.',
        AgentAnswerMood.formal =>
          'Answer mood: use a more professional tone while staying in plain '
              'conversational English; avoid slang, casual asides, and '
              'document-style headings.',
      };

  static AgentAnswerMood parse(String? raw) {
    return AgentAnswerMood.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => AgentAnswerMood.plain,
    );
  }
}

/// How often a connected agent should Run while Omniscope is open.
enum AgentScheduleInterval {
  minutes15,
  hour1,
  hours4,
  daily,
}

extension AgentScheduleIntervalX on AgentScheduleInterval {
  Duration get duration => switch (this) {
        AgentScheduleInterval.minutes15 => const Duration(minutes: 15),
        AgentScheduleInterval.hour1 => const Duration(hours: 1),
        AgentScheduleInterval.hours4 => const Duration(hours: 4),
        AgentScheduleInterval.daily => const Duration(days: 1),
      };

  String get shortLabel => switch (this) {
        AgentScheduleInterval.minutes15 => '15m',
        AgentScheduleInterval.hour1 => '1h',
        AgentScheduleInterval.hours4 => '4h',
        AgentScheduleInterval.daily => 'Daily',
      };

  String get label => switch (this) {
        AgentScheduleInterval.minutes15 => '15 minutes',
        AgentScheduleInterval.hour1 => '1 hour',
        AgentScheduleInterval.hours4 => '4 hours',
        AgentScheduleInterval.daily => 'Daily',
      };

  static AgentScheduleInterval parse(String? raw) {
    return AgentScheduleInterval.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => AgentScheduleInterval.hour1,
    );
  }
}

/// Uppercase, trim, and dedupe schedule symbols from free text or lists.
List<String> normalizeScheduleSymbols(Iterable<String> raw) {
  final out = <String>[];
  final seen = <String>{};
  for (final piece in raw) {
    for (final part in piece.split(RegExp(r'[,;\s]+'))) {
      final s = part.trim().toUpperCase();
      if (s.isEmpty || !seen.add(s)) continue;
      out.add(s);
    }
  }
  return out;
}

extension ModelWeightX on ModelWeight {
  static ModelWeight parse(String? raw) {
    if (raw == 'heavy') return ModelWeight.heavy;
    return ModelWeight.light;
  }
}

enum LlmProvider {
  gemini,
  openAi,
  anthropic,
  deepSeek,
  grok,
  custom,
}

extension LlmProviderX on LlmProvider {
  String get label => switch (this) {
        LlmProvider.gemini => 'Gemini',
        LlmProvider.openAi => 'ChatGPT',
        LlmProvider.anthropic => 'Claude',
        LlmProvider.deepSeek => 'DeepSeek',
        LlmProvider.grok => 'Grok',
        LlmProvider.custom => 'Custom',
      };

  /// Key used in [assets/agents/llm_models.json].
  String get catalogKey => name;
}

/// A role discovered from [assets/agents/manifest.json].
class AgentRoleDefinition {
  const AgentRoleDefinition({
    required this.id,
    required this.title,
    required this.description,
    required this.framework,
    required this.workload,
    required this.suggestedModels,
    this.suggestionNote,
  });

  final String id;
  final String title;
  final String description;
  final AgentFramework framework;
  final AgentWorkload workload;
  final Map<LlmProvider, String> suggestedModels;
  final String? suggestionNote;

  String get frameworkLabel => framework.label;

  String? suggestedModelId(LlmProvider provider) => suggestedModels[provider];

  factory AgentRoleDefinition.fromJson(Map<String, dynamic> json) {
    final suggestedRaw =
        json['suggestedModels'] as Map<String, dynamic>? ?? const {};
    final suggested = <LlmProvider, String>{};
    for (final provider in LlmProvider.values) {
      if (provider == LlmProvider.custom) continue;
      final id = suggestedRaw[provider.catalogKey] as String?;
      if (id != null && id.isNotEmpty) {
        suggested[provider] = id;
      }
    }

    return AgentRoleDefinition(
      id: json['id'] as String,
      title: json['title'] as String,
      description: json['description'] as String? ?? '',
      framework: AgentFrameworkX.parse(
        json['framework'] as String? ?? 'genkit',
      ),
      workload: AgentWorkload.values.byName(json['workload'] as String),
      suggestedModels: suggested,
      suggestionNote: json['suggestionNote'] as String?,
    );
  }
}

class AgentConnection {
  const AgentConnection({
    required this.roleId,
    required this.llmProvider,
    required this.apiKey,
    required this.modelId,
    this.baseUrl,
    required this.connected,
    this.autopilotEnabled = false,
    this.autopilotExchangeId,
    this.autopilotMaxNotional,
    this.autopilotMaxOpenProposals = 3,
    this.scheduleEnabled = false,
    this.scheduleInterval = AgentScheduleInterval.hour1,
    this.scheduleSymbols = const [],
    this.scheduleUseInvestInterest = false,
    this.scheduleLastRunAt,
  });

  final String roleId;
  final LlmProvider llmProvider;
  final String apiKey;
  final String modelId;
  final String? baseUrl;
  final bool connected;

  /// When true, risk-approved proposals auto-submit on the target exchange.
  /// Default is off — human Confirm in chat.
  final bool autopilotEnabled;

  /// Preferred venue for Autopilot / suggestions; null = first tradable.
  final String? autopilotExchangeId;

  /// Optional max notional (quote currency) per Autopilot order.
  final double? autopilotMaxNotional;

  /// Cap concurrent pending proposals before Autopilot skips.
  final int autopilotMaxOpenProposals;

  /// When true, the in-app scheduler Runs symbols on [scheduleInterval]
  /// while Omniscope is open (Android may also run via WorkManager).
  final bool scheduleEnabled;

  final AgentScheduleInterval scheduleInterval;

  final List<String> scheduleSymbols;

  /// When true, scheduled batches use Markets → Invest interest instead of
  /// [scheduleSymbols]. Legacy connection field; product Schedule lives under
  /// Settings → Agents (defaults true for invest-interest).
  final bool scheduleUseInvestInterest;

  /// UTC timestamp of the last scheduled batch start (persisted across relaunch).
  final DateTime? scheduleLastRunAt;

  /// True when both a model and an API key are assigned.
  bool get isConfigured =>
      apiKey.trim().isNotEmpty && modelId.trim().isNotEmpty;

  /// Whether a scheduled batch should start at [now] (UTC-aware).
  ///
  /// When [scheduleUseInvestInterest] is true, symbol emptiness is checked by
  /// the scheduler against the live invest-interest list.
  bool isScheduleDue(DateTime now) {
    if (!scheduleEnabled || !connected) return false;
    if (!scheduleUseInvestInterest && scheduleSymbols.isEmpty) {
      return false;
    }
    final last = scheduleLastRunAt;
    if (last == null) return true;
    final elapsed = now.toUtc().difference(last.toUtc());
    return !elapsed.isNegative && elapsed >= scheduleInterval.duration;
  }

  AgentConnection copyWith({
    String? roleId,
    LlmProvider? llmProvider,
    String? apiKey,
    String? modelId,
    String? baseUrl,
    bool clearBaseUrl = false,
    bool? connected,
    bool? autopilotEnabled,
    String? autopilotExchangeId,
    bool clearAutopilotExchangeId = false,
    double? autopilotMaxNotional,
    bool clearAutopilotMaxNotional = false,
    int? autopilotMaxOpenProposals,
    bool? scheduleEnabled,
    AgentScheduleInterval? scheduleInterval,
    List<String>? scheduleSymbols,
    bool? scheduleUseInvestInterest,
    DateTime? scheduleLastRunAt,
    bool clearScheduleLastRunAt = false,
  }) {
    return AgentConnection(
      roleId: roleId ?? this.roleId,
      llmProvider: llmProvider ?? this.llmProvider,
      apiKey: apiKey ?? this.apiKey,
      modelId: modelId ?? this.modelId,
      baseUrl: clearBaseUrl ? null : (baseUrl ?? this.baseUrl),
      connected: connected ?? this.connected,
      autopilotEnabled: autopilotEnabled ?? this.autopilotEnabled,
      autopilotExchangeId: clearAutopilotExchangeId
          ? null
          : (autopilotExchangeId ?? this.autopilotExchangeId),
      autopilotMaxNotional: clearAutopilotMaxNotional
          ? null
          : (autopilotMaxNotional ?? this.autopilotMaxNotional),
      autopilotMaxOpenProposals:
          autopilotMaxOpenProposals ?? this.autopilotMaxOpenProposals,
      scheduleEnabled: scheduleEnabled ?? this.scheduleEnabled,
      scheduleInterval: scheduleInterval ?? this.scheduleInterval,
      scheduleSymbols: scheduleSymbols ?? this.scheduleSymbols,
      scheduleUseInvestInterest:
          scheduleUseInvestInterest ?? this.scheduleUseInvestInterest,
      scheduleLastRunAt: clearScheduleLastRunAt
          ? null
          : (scheduleLastRunAt ?? this.scheduleLastRunAt),
    );
  }

  Map<String, dynamic> toJson() => {
        // Persist as both keys for forward/back compatibility.
        'roleId': roleId,
        'role': roleId,
        'llmProvider': llmProvider.name,
        'apiKey': apiKey,
        'modelId': modelId,
        if (baseUrl != null && baseUrl!.isNotEmpty) 'baseUrl': baseUrl,
        'connected': connected,
        'autopilotEnabled': autopilotEnabled,
        if (autopilotExchangeId != null && autopilotExchangeId!.isNotEmpty)
          'autopilotExchangeId': autopilotExchangeId,
        if (autopilotMaxNotional != null)
          'autopilotMaxNotional': autopilotMaxNotional,
        'autopilotMaxOpenProposals': autopilotMaxOpenProposals,
        'scheduleEnabled': scheduleEnabled,
        'scheduleInterval': scheduleInterval.name,
        'scheduleSymbols': scheduleSymbols,
        'scheduleUseInvestInterest': scheduleUseInvestInterest,
        if (scheduleLastRunAt != null)
          'scheduleLastRunAt': scheduleLastRunAt!.toUtc().toIso8601String(),
      };

  factory AgentConnection.fromJson(Map<String, dynamic> json) {
    final roleId =
        (json['roleId'] as String?) ?? (json['role'] as String?) ?? '';
    final symbolsRaw = json['scheduleSymbols'];
    final symbols = symbolsRaw is List
        ? normalizeScheduleSymbols(symbolsRaw.map((e) => '$e'))
        : const <String>[];
    final lastRaw = json['scheduleLastRunAt'] as String?;
    return AgentConnection(
      roleId: roleId,
      llmProvider: LlmProvider.values.byName(json['llmProvider'] as String),
      apiKey: json['apiKey'] as String? ?? '',
      modelId: json['modelId'] as String? ?? '',
      baseUrl: json['baseUrl'] as String?,
      connected: json['connected'] as bool? ?? false,
      autopilotEnabled: json['autopilotEnabled'] as bool? ?? false,
      autopilotExchangeId: json['autopilotExchangeId'] as String?,
      autopilotMaxNotional: (json['autopilotMaxNotional'] as num?)?.toDouble(),
      autopilotMaxOpenProposals:
          (json['autopilotMaxOpenProposals'] as num?)?.toInt() ?? 3,
      scheduleEnabled: json['scheduleEnabled'] as bool? ?? false,
      scheduleInterval:
          AgentScheduleIntervalX.parse(json['scheduleInterval'] as String?),
      scheduleSymbols: symbols,
      scheduleUseInvestInterest:
          json['scheduleUseInvestInterest'] as bool? ?? false,
      scheduleLastRunAt:
          lastRaw == null ? null : DateTime.tryParse(lastRaw)?.toUtc(),
    );
  }

  static AgentConnection disconnected(String roleId) {
    return AgentConnection(
      roleId: roleId,
      llmProvider: LlmProvider.openAi,
      apiKey: '',
      modelId: '',
      connected: false,
    );
  }
}

class AgentsState {
  const AgentsState({required this.connections});

  final List<AgentConnection> connections;

  AgentConnection forRoleId(String roleId) {
    for (final c in connections) {
      if (c.roleId == roleId) return c;
    }
    return AgentConnection.disconnected(roleId);
  }

  AgentsState withConnection(AgentConnection connection) {
    final next = <AgentConnection>[
      for (final c in connections)
        if (c.roleId == connection.roleId) connection else c,
    ];
    if (!next.any((c) => c.roleId == connection.roleId)) {
      next.add(connection);
    }
    return AgentsState(connections: next);
  }

  Map<String, dynamic> toJson() => {
        'connections': connections.map((c) => c.toJson()).toList(),
      };

  factory AgentsState.fromJson(
    Map<String, dynamic> json, {
    required List<String> availableRoleIds,
  }) {
    final raw = json['connections'] as List? ?? const [];
    final byRole = <String, AgentConnection>{};
    for (final item in raw) {
      try {
        final c = AgentConnection.fromJson(item as Map<String, dynamic>);
        if (c.roleId.isNotEmpty) byRole[c.roleId] = c;
      } catch (_) {
        // Skip corrupt entries.
      }
    }
    return AgentsState(
      connections: [
        for (final id in availableRoleIds)
          byRole[id] ?? AgentConnection.disconnected(id),
      ],
    );
  }

  factory AgentsState.forRoles(List<String> roleIds) {
    return AgentsState(
      connections: [
        for (final id in roleIds) AgentConnection.disconnected(id),
      ],
    );
  }
}
