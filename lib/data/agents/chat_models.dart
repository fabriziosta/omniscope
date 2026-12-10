import '../../core/formatting.dart';
import '../settings/mandate_settings.dart';
import 'chat_agent_settings.dart';
import 'chat_operation.dart';
import 'models.dart';
import 'genkit/agent_peer_delegation.dart';

/// Who wrote a chat turn.
enum AgentChatRole {
  user,
  assistant,
  system,
}

extension AgentChatRoleX on AgentChatRole {
  static AgentChatRole parse(String? raw) {
    return AgentChatRole.values.firstWhere(
      (r) => r.name == raw,
      orElse: () => AgentChatRole.user,
    );
  }
}

/// How the user turn was created (or an in-chat operation timeline row).
enum AgentChatMessageKind {
  freeform,
  run,

  /// Muted system row for proposal lifecycle (proposed / filled / dismissed).
  operation,
}

extension AgentChatMessageKindX on AgentChatMessageKind {
  static AgentChatMessageKind parse(String? raw) {
    if (raw == 'run') return AgentChatMessageKind.run;
    if (raw == 'operation') return AgentChatMessageKind.operation;
    return AgentChatMessageKind.freeform;
  }
}

class AgentChatMessage {
  AgentChatMessage({
    required this.id,
    required this.role,
    required this.content,
    required this.createdAt,
    this.kind = AgentChatMessageKind.freeform,
    String? proposalId,
    List<String>? proposalIds,
    this.modelId,
    this.generationMs,
    this.specialtyRoleIds = const [],
  }) : proposalIds = _normalizeProposalIds(proposalIds, proposalId);

  static List<String> _normalizeProposalIds(
    List<String>? ids,
    String? single,
  ) {
    final out = <String>[];
    final seen = <String>{};
    void add(String? raw) {
      final id = raw?.trim() ?? '';
      if (id.isEmpty || !seen.add(id)) return;
      out.add(id);
    }

    if (ids != null) {
      for (final id in ids) {
        add(id);
      }
    }
    add(single);
    return List.unmodifiable(out);
  }

  final String id;
  final AgentChatRole role;
  final String content;
  final DateTime createdAt;
  final AgentChatMessageKind kind;

  /// Linked trade / Invest interest proposal ids for this assistant turn.
  final List<String> proposalIds;

  /// First linked proposal id (legacy single-card callers).
  String? get proposalId => proposalIds.isEmpty ? null : proposalIds.first;

  /// Model id used to generate this assistant turn (e.g. `gemini-2.0-flash`).
  final String? modelId;

  /// Wall-clock time spent generating this assistant turn.
  final int? generationMs;

  /// Specialty role ids the orchestrator middleware selected for this turn.
  ///
  /// Empty for user messages, legacy threads, or when the orchestrator
  /// answered without delegating. When non-empty, order matches first
  /// delegation calls.
  final List<String> specialtyRoleIds;

  /// True when this row is a muted in-chat operation timeline entry.
  bool get isOperation =>
      kind == AgentChatMessageKind.operation || role == AgentChatRole.system;

  /// Muted footer for chat turns: always includes relative sent-at.
  ///
  /// Assistant example: `Market Research · model · 1.2s · 5m ago`.
  /// User / plain assistant: `5m ago`.
  String? get generationMetaLabel {
    if (isOperation) {
      return formatRelativeTime(createdAt);
    }
    final model = modelId?.trim();
    final ms = generationMs;
    final hasModel = model != null && model.isNotEmpty;
    final hasDuration = ms != null && ms >= 0;
    final specialty = specialtyRoleIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .map(AgentPeerDelegation.chatMetaLabel)
        .where((label) => label.trim().isNotEmpty)
        .join(' + ');
    final hasSpecialty = specialty.isNotEmpty;
    final parts = <String>[
      if (hasSpecialty) specialty,
      if (hasModel) model,
      if (hasDuration) formatGenerationDuration(ms),
      formatRelativeTime(createdAt),
    ];
    return parts.join(' · ');
  }

  /// Assistant body for display when linked proposal cards carry the ops JSON.
  ///
  /// User Run turns that prepend a Market snapshot show only the prompt here;
  /// see [marketSnapshotPreamble] for the collapsed disclosure body.
  String get displayContent {
    if (role == AgentChatRole.user) {
      return stripMarketSnapshotPreamble(content);
    }
    if (role != AgentChatRole.assistant || proposalIds.isEmpty) {
      return content;
    }
    return stripLinkedProposalJson(content);
  }

  /// Market snapshot text prepended before `\n---\n\n` on Run turns, if any.
  String? get marketSnapshotPreamble => marketSnapshotPreambleOf(content);

  /// Removes fenced ```json``` blocks so cards / operation rows own the ops.
  static String stripLinkedProposalJson(String raw) {
    final stripped = raw.replaceAll(
      RegExp(r'```(?:json)?\s*\{[\s\S]*?\}\s*```', caseSensitive: false),
      '',
    );
    return stripped.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  /// Strip Market snapshot preamble (`…\n\n---\n\n` prompt) from a user turn.
  static String stripMarketSnapshotPreamble(String raw) {
    final marker = RegExp(r'\n---\n\n');
    final match = marker.firstMatch(raw);
    if (match != null) {
      return raw.substring(match.end).trim();
    }
    return raw.trim();
  }

  /// Returns the snapshot block before `\n---\n\n`, or null when absent.
  static String? marketSnapshotPreambleOf(String raw) {
    final marker = RegExp(r'\n---\n\n');
    final match = marker.firstMatch(raw);
    if (match == null) return null;
    final snapshot = raw.substring(0, match.start).trim();
    return snapshot.isEmpty ? null : snapshot;
  }

  static String formatGenerationDuration(int ms) {
    if (ms < 1000) return '${ms}ms';
    final seconds = ms / 1000;
    if (seconds < 60) {
      final rounded = seconds >= 10
          ? seconds.round().toString()
          : seconds.toStringAsFixed(1);
      return '${rounded}s';
    }
    final minutes = ms ~/ 60000;
    final remSeconds = ((ms % 60000) / 1000).round();
    if (remSeconds == 0) return '${minutes}m';
    return '${minutes}m ${remSeconds}s';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'role': role.name,
        'content': content,
        'createdAt': createdAt.toIso8601String(),
        'kind': kind.name,
        if (proposalIds.isNotEmpty) 'proposalIds': proposalIds,
        // Keep legacy single key for older readers / Activity deep-links.
        if (proposalId != null) 'proposalId': proposalId,
        if (modelId != null) 'modelId': modelId,
        if (generationMs != null) 'generationMs': generationMs,
        if (specialtyRoleIds.isNotEmpty) 'specialtyRoleIds': specialtyRoleIds,
      };

  factory AgentChatMessage.fromJson(Map<String, dynamic> json) {
    final rawRoles = json['specialtyRoleIds'] as List? ?? const [];
    final specialtyRoleIds = <String>[
      for (final item in rawRoles)
        if (item is String && item.trim().isNotEmpty) item.trim(),
    ];
    final rawProposalIds = json['proposalIds'] as List? ?? const [];
    final proposalIds = <String>[
      for (final item in rawProposalIds)
        if (item is String && item.trim().isNotEmpty) item.trim(),
    ];
    return AgentChatMessage(
      id: json['id'] as String? ?? '',
      role: AgentChatRoleX.parse(json['role'] as String?),
      content: json['content'] as String? ?? '',
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      kind: AgentChatMessageKindX.parse(json['kind'] as String?),
      proposalId: json['proposalId'] as String?,
      proposalIds: proposalIds,
      modelId: json['modelId'] as String?,
      generationMs: (json['generationMs'] as num?)?.toInt(),
      specialtyRoleIds: specialtyRoleIds,
    );
  }

  static String newId() => 'm_${DateTime.now().microsecondsSinceEpoch}';
}

/// One agent-agnostic conversation (orchestrator routes specialists).
class AgentChatThread {
  const AgentChatThread({
    required this.chatId,
    required this.title,
    required this.messages,
    required this.updatedAt,
    this.pinned = false,
    this.autopilotEnabled = false,
    this.memoryEnabled = true,
    this.focusSymbols = const [],
    this.mandate = ChatMandate.defaults,
    this.agentSettings = ChatAgentSettings.defaults,
    this.scheduleEnabled = false,
    this.scheduleInterval = AgentScheduleInterval.hour1,
    this.scheduleLastRunAt,
    this.scheduleResetOnOpen = false,
    this.operation = ChatOperation.unset,
    this.operationRoleId,
    this.contextSummary = '',
    this.contextSummaryFoldedIds = const [],
    this.legacyRoleId,
  });

  /// Soft cap on [focusSymbols] so chip rows and prompts stay small.
  static const maxFocusSymbols = 12;

  final String chatId;
  final String title;
  final List<AgentChatMessage> messages;
  final DateTime updatedAt;

  /// When true, the Agents sidebar keeps this chat above unpinned ones.
  final bool pinned;

  /// When true, risk-approved trades / add-only Invest interest auto-apply
  /// for this chat only (Confirm still gates other chats).
  final bool autopilotEnabled;

  /// When true, this chat may read/write the shared agent memory store.
  /// Default on; omit in JSON when true, write `false` when off.
  final bool memoryEnabled;

  /// Ordered symbols this chat is focusing on (investigated / traded).
  /// Distinct from Markets → Invest interest. Capped at [maxFocusSymbols].
  final List<String> focusSymbols;

  /// Per-chat investment policy (goal, universe, risk rails).
  final ChatMandate mandate;

  /// Per-chat mood and Autopilot portfolio (specialties are always on).
  final ChatAgentSettings agentSettings;

  /// When true, Schedule may Run this chat on [scheduleInterval]
  /// (Android may also run via WorkManager when the UI is closed).
  final bool scheduleEnabled;

  /// Cadence between scheduled research + trade-check batches.
  final AgentScheduleInterval scheduleInterval;

  /// UTC stamp of the last completed schedule batch (null = never / due now).
  final DateTime? scheduleLastRunAt;

  /// When true, reopening the app restarts the countdown for this chat.
  /// Default off so [scheduleLastRunAt] survives reload and overdue batches
  /// still fire; omit in JSON when false, write `true` when on.
  final bool scheduleResetOnOpen;

  /// Last orchestrator-derived work mode (Schedule gates on this).
  final ChatOperation operation;

  /// Primary specialty id for the current [operation] (e.g. tutoring role).
  final String? operationRoleId;

  /// Compacted earlier asks + operation lines (not shared agent memory).
  final String contextSummary;

  /// Message ids already folded into [contextSummary] (dedupe watermark).
  final List<String> contextSummaryFoldedIds;

  /// Present when migrated from a legacy per-role thread.
  final String? legacyRoleId;

  bool get isEmpty => messages.isEmpty;

  /// Sidebar sort key: newest message time, or [updatedAt] for empty drafts.
  DateTime get lastActivityAt =>
      messages.isEmpty ? updatedAt : messages.last.createdAt;

  /// Autopilot + Schedule: user prompts are locked (hands-off).
  bool get isHandsOff => autopilotEnabled && scheduleEnabled;

  /// User/assistant turns as plain text for clipboard export.
  String get plainTextExchange {
    final parts = <String>[];
    for (final message in messages) {
      if (message.role == AgentChatRole.system) continue;
      final content = message.content.trim();
      if (content.isEmpty) continue;
      final label = switch (message.role) {
        AgentChatRole.user => 'You',
        AgentChatRole.assistant => 'Agent',
        AgentChatRole.system => 'System',
      };
      final sentAt = message.createdAt.toUtc().toIso8601String();
      parts.add('$label [$sentAt]:\n$content');
    }
    return parts.join('\n\n');
  }

  AgentChatThread copyWith({
    String? chatId,
    String? title,
    List<AgentChatMessage>? messages,
    DateTime? updatedAt,
    bool? pinned,
    bool? autopilotEnabled,
    bool? memoryEnabled,
    List<String>? focusSymbols,
    ChatMandate? mandate,
    ChatAgentSettings? agentSettings,
    bool? scheduleEnabled,
    AgentScheduleInterval? scheduleInterval,
    DateTime? scheduleLastRunAt,
    bool clearScheduleLastRunAt = false,
    bool? scheduleResetOnOpen,
    ChatOperation? operation,
    String? operationRoleId,
    bool clearOperationRoleId = false,
    String? contextSummary,
    List<String>? contextSummaryFoldedIds,
    String? legacyRoleId,
    bool clearLegacyRoleId = false,
  }) {
    return AgentChatThread(
      chatId: chatId ?? this.chatId,
      title: title ?? this.title,
      messages: messages ?? this.messages,
      updatedAt: updatedAt ?? this.updatedAt,
      pinned: pinned ?? this.pinned,
      autopilotEnabled: autopilotEnabled ?? this.autopilotEnabled,
      memoryEnabled: memoryEnabled ?? this.memoryEnabled,
      focusSymbols: focusSymbols ?? this.focusSymbols,
      mandate: mandate ?? this.mandate,
      agentSettings: agentSettings ?? this.agentSettings,
      scheduleEnabled: scheduleEnabled ?? this.scheduleEnabled,
      scheduleInterval: scheduleInterval ?? this.scheduleInterval,
      scheduleLastRunAt: clearScheduleLastRunAt
          ? null
          : (scheduleLastRunAt ?? this.scheduleLastRunAt),
      scheduleResetOnOpen: scheduleResetOnOpen ?? this.scheduleResetOnOpen,
      operation: operation ?? this.operation,
      operationRoleId: clearOperationRoleId
          ? null
          : (operationRoleId ?? this.operationRoleId),
      contextSummary: contextSummary ?? this.contextSummary,
      contextSummaryFoldedIds:
          contextSummaryFoldedIds ?? this.contextSummaryFoldedIds,
      legacyRoleId:
          clearLegacyRoleId ? null : (legacyRoleId ?? this.legacyRoleId),
    );
  }

  Map<String, dynamic> toJson({bool writeLegacyRoleIdKeys = true}) => {
        'chatId': chatId,
        'title': title,
        'messages': messages.map((m) => m.toJson()).toList(),
        'updatedAt': updatedAt.toIso8601String(),
        if (pinned) 'pinned': true,
        if (autopilotEnabled) 'autopilotEnabled': true,
        // Default on: only persist when explicitly off.
        if (!memoryEnabled) 'memoryEnabled': false,
        if (focusSymbols.isNotEmpty)
          'focusSymbols': normalizeFocusSymbols(focusSymbols),
        'mandate': mandate.toJson(),
        'agentSettings': agentSettings.toJson(),
        if (scheduleEnabled) 'scheduleEnabled': true,
        if (scheduleInterval != AgentScheduleInterval.hour1)
          'scheduleInterval': scheduleInterval.name,
        if (scheduleLastRunAt != null)
          'scheduleLastRunAt': scheduleLastRunAt!.toUtc().toIso8601String(),
        // Default off: only persist when explicitly on.
        if (scheduleResetOnOpen) 'scheduleResetOnOpen': true,
        if (operation != ChatOperation.unset) 'operation': operation.name,
        if (operationRoleId != null && operationRoleId!.trim().isNotEmpty)
          'operationRoleId': operationRoleId!.trim(),
        if (contextSummary.trim().isNotEmpty)
          'contextSummary': contextSummary.trim(),
        if (contextSummaryFoldedIds.isNotEmpty)
          'contextSummaryFoldedIds': contextSummaryFoldedIds,
        if (writeLegacyRoleIdKeys && legacyRoleId != null)
          'legacyRoleId': legacyRoleId,
        // Keep roleId for older readers during transition (v1 only).
        if (writeLegacyRoleIdKeys && legacyRoleId != null) 'roleId': legacyRoleId,
      };

  factory AgentChatThread.fromJson(Map<String, dynamic> json) {
    final raw = json['messages'] as List? ?? const [];
    final messages = <AgentChatMessage>[];
    for (final item in raw) {
      try {
        messages.add(
          AgentChatMessage.fromJson(item as Map<String, dynamic>),
        );
      } catch (_) {
        // Skip corrupt entries.
      }
    }
    final legacyRoleId = json['legacyRoleId'] as String? ??
        (json['chatId'] == null ? json['roleId'] as String? : null);
    final chatId = (json['chatId'] as String?)?.trim();
    final resolvedId = (chatId != null && chatId.isNotEmpty)
        ? chatId
        : (legacyRoleId != null && legacyRoleId.isNotEmpty
            ? 'legacy_$legacyRoleId'
            : '');
    final title = (json['title'] as String?)?.trim();
    return AgentChatThread(
      chatId: resolvedId,
      title: (title != null && title.isNotEmpty)
          ? title
          : (legacyRoleId != null && legacyRoleId.isNotEmpty
              ? legacyRoleId
              : 'Chat'),
      messages: messages,
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      pinned: json['pinned'] == true,
      autopilotEnabled: json['autopilotEnabled'] == true,
      memoryEnabled: json['memoryEnabled'] != false,
      focusSymbols: normalizeFocusSymbols(json['focusSymbols']),
      mandate: ChatMandate.fromJson(json['mandate']),
      agentSettings: ChatAgentSettings.fromJson(json['agentSettings']),
      scheduleEnabled: json['scheduleEnabled'] == true,
      scheduleInterval: AgentScheduleIntervalX.parse(
        json['scheduleInterval'] as String?,
      ),
      scheduleLastRunAt: DateTime.tryParse(
        json['scheduleLastRunAt'] as String? ?? '',
      )?.toUtc(),
      scheduleResetOnOpen: json['scheduleResetOnOpen'] == true,
      operation: ChatOperationX.parse(json['operation'] as String?),
      operationRoleId: (json['operationRoleId'] as String?)?.trim().isNotEmpty ==
              true
          ? (json['operationRoleId'] as String).trim()
          : null,
      contextSummary: (json['contextSummary'] as String?)?.trim() ?? '',
      contextSummaryFoldedIds: _parseFoldedIds(json['contextSummaryFoldedIds']),
      legacyRoleId: legacyRoleId,
    );
  }

  static List<String> _parseFoldedIds(Object? raw) {
    if (raw is! List) return const [];
    final out = <String>[];
    final seen = <String>{};
    for (final item in raw) {
      final id = item?.toString().trim() ?? '';
      if (id.isEmpty || !seen.add(id)) continue;
      out.add(id);
      if (out.length >= 200) break;
    }
    return out;
  }

  factory AgentChatThread.empty({
    required String chatId,
    String title = 'New chat',
    bool autopilotEnabled = false,
    bool memoryEnabled = true,
    List<String> focusSymbols = const [],
    ChatMandate mandate = ChatMandate.defaults,
    ChatAgentSettings agentSettings = ChatAgentSettings.defaults,
    bool scheduleEnabled = false,
    AgentScheduleInterval scheduleInterval = AgentScheduleInterval.hour1,
    DateTime? scheduleLastRunAt,
    bool scheduleResetOnOpen = false,
    ChatOperation operation = ChatOperation.unset,
    String? operationRoleId,
    String contextSummary = '',
    List<String> contextSummaryFoldedIds = const [],
  }) {
    return AgentChatThread(
      chatId: chatId,
      title: title,
      messages: const [],
      updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
      autopilotEnabled: autopilotEnabled,
      memoryEnabled: memoryEnabled,
      focusSymbols: normalizeFocusSymbols(focusSymbols),
      mandate: mandate,
      agentSettings: agentSettings,
      scheduleEnabled: scheduleEnabled,
      scheduleInterval: scheduleInterval,
      scheduleLastRunAt: scheduleLastRunAt,
      scheduleResetOnOpen: scheduleResetOnOpen,
      operation: operation,
      operationRoleId: operationRoleId,
      contextSummary: contextSummary,
      contextSummaryFoldedIds: contextSummaryFoldedIds,
    );
  }

  static String newChatId() => 'c_${DateTime.now().microsecondsSinceEpoch}';

  /// Uppercase, dedupe, and cap focus symbols (oldest dropped when over cap).
  static List<String> normalizeFocusSymbols(Object? raw) {
    final out = <String>[];
    final seen = <String>{};
    final items = raw is List ? raw : const [];
    for (final item in items) {
      final s = item?.toString().trim().toUpperCase() ?? '';
      if (s.isEmpty || !seen.add(s)) continue;
      out.add(s);
    }
    if (out.length <= maxFocusSymbols) return List.unmodifiable(out);
    return List.unmodifiable(
      out.sublist(out.length - maxFocusSymbols),
    );
  }

  /// Append [toAdd] onto [current], deduped, capped at [maxFocusSymbols].
  static List<String> mergeFocusSymbols(
    List<String> current,
    Iterable<String> toAdd,
  ) {
    final out = <String>[];
    final seen = <String>{};
    for (final raw in [...current, ...toAdd]) {
      final s = raw.trim().toUpperCase();
      if (s.isEmpty || !seen.add(s)) continue;
      out.add(s);
    }
    if (out.length <= maxFocusSymbols) return List.unmodifiable(out);
    return List.unmodifiable(
      out.sublist(out.length - maxFocusSymbols),
    );
  }

  /// Remove [toRemove] from [current].
  static List<String> withoutFocusSymbols(
    List<String> current,
    Iterable<String> toRemove,
  ) {
    final drop = <String>{
      for (final raw in toRemove)
        if (raw.trim().isNotEmpty) raw.trim().toUpperCase(),
    };
    if (drop.isEmpty) return normalizeFocusSymbols(current);
    return List.unmodifiable([
      for (final s in normalizeFocusSymbols(current))
        if (!drop.contains(s)) s,
    ]);
  }
}

/// Another chat already claims this focus symbol for the same portfolio.
class FocusSymbolOwnership {
  const FocusSymbolOwnership({
    required this.symbol,
    required this.ownerChatId,
    required this.ownerTitle,
    this.portfolioId = '',
  });

  final String symbol;
  final String ownerChatId;
  final String ownerTitle;

  /// Effective Autopilot portfolio key (empty when unset).
  final String portfolioId;

  String get ownerLabel {
    final t = ownerTitle.trim();
    return t.isEmpty ? ownerChatId : t;
  }
}

/// Result of [AgentChatRepository.pinFocusSymbols] / [setFocusSymbols].
///
/// Free symbols are applied; [conflicts] lists symbols owned by another chat
/// (not stolen). Same-chat re-pins are success with empty [conflicts].
class FocusSymbolPinResult {
  const FocusSymbolPinResult({
    required this.thread,
    this.conflicts = const [],
  });

  final AgentChatThread thread;
  final List<FocusSymbolOwnership> conflicts;

  bool get hasConflicts => conflicts.isNotEmpty;

  List<String> get focusSymbols => thread.focusSymbols;
}

class AgentChatsState {
  const AgentChatsState({required this.threads});

  final List<AgentChatThread> threads;

  AgentChatThread? byId(String chatId) {
    for (final t in threads) {
      if (t.chatId == chatId) return t;
    }
    return null;
  }

  /// Prefer exact [chatId]; fall back to legacy role-keyed thread.
  AgentChatThread threadFor(String chatId) {
    return byId(chatId) ??
        AgentChatThread.empty(chatId: chatId, title: 'New chat');
  }

  /// Pinned chats first, then most recent message ([AgentChatThread.lastActivityAt]).
  List<AgentChatThread> get sortedByUpdated {
    final list = List<AgentChatThread>.from(threads);
    list.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return b.lastActivityAt.compareTo(a.lastActivityAt);
    });
    return list;
  }

  AgentChatsState withThread(AgentChatThread thread) {
    final next = <AgentChatThread>[
      for (final t in threads)
        if (t.chatId == thread.chatId) thread else t,
    ];
    if (!next.any((t) => t.chatId == thread.chatId)) {
      next.add(thread);
    }
    return AgentChatsState(threads: next);
  }

  AgentChatsState withoutThread(String chatId) {
    return AgentChatsState(
      threads: [for (final t in threads) if (t.chatId != chatId) t],
    );
  }

  Map<String, dynamic> toJson({bool writeLegacyRoleIdKeys = true}) => {
        'version': 2,
        'threads': threads
            .map((t) => t.toJson(writeLegacyRoleIdKeys: writeLegacyRoleIdKeys))
            .toList(),
      };

  factory AgentChatsState.fromJson(Map<String, dynamic> json) {
    final raw = json['threads'] as List? ?? const [];
    final threads = <AgentChatThread>[];
    for (final item in raw) {
      try {
        final t = AgentChatThread.fromJson(item as Map<String, dynamic>);
        if (t.chatId.isNotEmpty) threads.add(t);
      } catch (_) {
        // Skip corrupt entries.
      }
    }
    return AgentChatsState(threads: threads);
  }

  static const empty = AgentChatsState(threads: []);
}
