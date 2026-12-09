import 'package:flutter/foundation.dart';

import '../settings/mandate_settings.dart';
import '../settings/user_config_keys.dart';
import '../settings/user_config_migrations.dart';
import '../settings/user_config_store.dart';
import 'agent_app_settings.dart';
import 'chat_agent_settings.dart';
import 'chat_context_summary.dart';
import 'chat_models.dart';
import 'chat_operation.dart';
import 'models.dart';

/// Persists agent-agnostic chat threads on device.
class AgentChatRepository extends ChangeNotifier {
  AgentChatRepository({this.store, this.appSettings});

  /// Soft cap so the config file stays small on all platforms.
  static const maxMessagesPerThread = 100;

  /// Hard product cap on how many chats may have Autopilot on at once.
  static const maxAutopilotEnabledChats = 5;

  /// Hard product cap on how many chats may have Schedule on at once.
  static const maxScheduleEnabledChats = 5;

  UserConfigStore? store;

  /// Optional for one-shot migration from legacy global Schedule prefs.
  AgentAppSettings? appSettings;
  AgentChatsState _state = AgentChatsState.empty;
  bool _ready = false;
  bool _writeLegacyRoleIdKeys = true;

  /// Chat ids whose persisted JSON lacked a `mandate` key (need one-shot seed).
  final Set<String> _threadsMissingMandate = {};

  /// Chat ids whose persisted JSON lacked `agentSettings` (need one-shot seed).
  final Set<String> _threadsMissingAgentSettings = {};

  AgentChatsState get state => _state;
  bool get isReady => _ready;

  /// Pinned first, then newest [AgentChatThread.lastActivityAt].
  List<AgentChatThread> get threads => _state.sortedByUpdated;

  AgentChatThread threadFor(String chatId) => _state.threadFor(chatId);

  /// How many threads currently have Autopilot enabled.
  int get autopilotEnabledCount =>
      _state.threads.where((t) => t.autopilotEnabled).length;

  /// How many threads currently have Schedule enabled.
  int get scheduleEnabledCount =>
      _state.threads.where((t) => t.scheduleEnabled).length;

  /// True when another chat may turn Autopilot on (under [maxAutopilotEnabledChats]).
  bool get canEnableAutopilot =>
      autopilotEnabledCount < maxAutopilotEnabledChats;

  /// True when another chat may turn Schedule on (under [maxScheduleEnabledChats]).
  bool get canEnableSchedule =>
      scheduleEnabledCount < maxScheduleEnabledChats;

  /// Null when [chatId] may enable Autopilot; otherwise a short UI message.
  String? autopilotEnableBlockReason(String chatId) {
    final existing = _state.byId(chatId);
    if (existing == null) return null;
    if (existing.autopilotEnabled) return null;
    if (canEnableAutopilot) return null;
    return 'Autopilot limit: at most $maxAutopilotEnabledChats chats. '
        'Turn one off first.';
  }

  /// Null when [chatId] may enable Schedule; otherwise a short UI message.
  String? scheduleEnableBlockReason(String chatId) {
    final existing = _state.byId(chatId);
    if (existing == null) return null;
    if (existing.scheduleEnabled) return null;
    if (!existing.operation.isSchedulable) {
      return 'Schedule needs an Investing, Opportunity search, or Tutoring '
          'operation first — chat so the agent picks one.';
    }
    if (canEnableSchedule) return null;
    return 'Schedule limit: at most $maxScheduleEnabledChats chats. '
        'Turn one off first.';
  }

  /// Prefer [chatId], else the thread that contains [sourceMessageId].
  AgentChatThread? findThread({
    String? chatId,
    String? sourceMessageId,
  }) {
    final id = chatId?.trim();
    if (id != null && id.isNotEmpty) {
      final exact = _state.byId(id);
      if (exact != null) return exact;
    }
    final messageId = sourceMessageId?.trim();
    if (messageId == null || messageId.isEmpty) return null;
    for (final thread in _state.threads) {
      for (final message in thread.messages) {
        if (message.id == messageId) return thread;
      }
    }
    return null;
  }

  /// Whether [chatId] has a message whose proposal id is pending actionable.
  bool threadHasPendingProposal(
    String chatId, {
    required bool Function(String proposalId) isPending,
  }) {
    final thread = _state.byId(chatId);
    if (thread == null) return false;
    for (final message in thread.messages) {
      for (final raw in message.proposalIds) {
        final pid = raw.trim();
        if (pid.isEmpty) continue;
        if (isPending(pid)) return true;
      }
    }
    return false;
  }

  Future<void> load({UserConfigStore? store}) async {
    if (store != null) this.store = store;
    _threadsMissingMandate.clear();
    _threadsMissingAgentSettings.clear();
    final slice = this.store?.getSlice(UserConfigKeys.agentChats);
    if (slice is! Map) {
      _state = AgentChatsState.empty;
    } else {
      try {
        final map = Map<String, dynamic>.from(slice);
        final rawThreads = map['threads'] as List? ?? const [];
        for (final item in rawThreads) {
          if (item is! Map) continue;
          final threadMap = Map<String, dynamic>.from(item);
          final id = _threadIdFromRaw(threadMap);
          if (id == null) continue;
          if (!threadMap.containsKey('mandate')) {
            _threadsMissingMandate.add(id);
          }
          if (!threadMap.containsKey('agentSettings')) {
            _threadsMissingAgentSettings.add(id);
          }
        }
        _state = AgentChatsState.fromJson(map);
      } catch (_) {
        _state = AgentChatsState.empty;
        _threadsMissingMandate.clear();
        _threadsMissingAgentSettings.clear();
      }
    }
    await _healFocusSymbolExclusivity();
    final cfg = store;
    _writeLegacyRoleIdKeys = cfg != null &&
        UserConfigMigrations.readVersion(cfg) < UserConfigKeys.currentVersion;
    _ready = true;
    notifyListeners();
  }

  /// Effective portfolio key for focus exclusivity (empty when unset).
  static String focusPortfolioKey(AgentChatThread thread) {
    return thread.agentSettings.autopilotExchangeId?.trim() ?? '';
  }

  /// Thread that owns [symbol] for the same portfolio scope, if any.
  ///
  /// - With [portfolioId]: match that Autopilot portfolio key (use `''` for unset).
  /// - With [chatId] only: match that chat's effective portfolio.
  /// - With neither: first thread that pins [symbol] on any portfolio.
  AgentChatThread? chatOwningFocusSymbol(
    String symbol, {
    String? portfolioId,
    String? chatId,
  }) {
    final want = symbol.trim().toUpperCase();
    if (want.isEmpty) return null;
    final String? scope;
    if (portfolioId != null) {
      scope = portfolioId.trim();
    } else if (chatId != null && chatId.trim().isNotEmpty) {
      scope = focusPortfolioKey(threadFor(chatId.trim()));
    } else {
      scope = null;
    }
    for (final thread in _state.threads) {
      if (scope != null && focusPortfolioKey(thread) != scope) continue;
      if (thread.focusSymbols.contains(want)) return thread;
    }
    return null;
  }

  /// How many chats target [portfolioId] as Autopilot portfolio.
  int chatCountForPortfolio(String portfolioId) {
    final id = portfolioId.trim();
    if (id.isEmpty) return 0;
    var count = 0;
    for (final thread in _state.threads) {
      if (thread.agentSettings.autopilotExchangeId?.trim() == id) {
        count += 1;
      }
    }
    return count;
  }

  /// Deletes every chat whose Autopilot portfolio is [portfolioId].
  ///
  /// Used when a practice book is reset or deleted — one chat targets one
  /// portfolio, so clearing that book removes its chats. Returns the removed
  /// chat ids (empty when none matched).
  Future<List<String>> deleteChatsForPortfolio(String portfolioId) async {
    final id = portfolioId.trim();
    if (id.isEmpty) return const [];
    final kept = <AgentChatThread>[];
    final removedIds = <String>[];
    for (final thread in _state.threads) {
      if (thread.agentSettings.autopilotExchangeId?.trim() == id) {
        removedIds.add(thread.chatId);
      } else {
        kept.add(thread);
      }
    }
    if (removedIds.isEmpty) return const [];
    _state = AgentChatsState(threads: kept);
    await _persist();
    notifyListeners();
    return removedIds;
  }

  /// Strip duplicate focus claims across chats for the same portfolio.
  ///
  /// Winner per (symbol, portfolio): earliest [AgentChatThread.chatId].
  Future<bool> _healFocusSymbolExclusivity() async {
    final owners = <String, String>{}; // composite → winning chatId
    final claimants = <String, List<String>>{}; // composite → chatIds
    for (final thread in _state.threads) {
      final scope = focusPortfolioKey(thread);
      for (final sym in thread.focusSymbols) {
        final key = '$scope\u0000$sym';
        (claimants[key] ??= []).add(thread.chatId);
      }
    }
    var needsHeal = false;
    for (final entry in claimants.entries) {
      final ids = List<String>.from(entry.value)..sort();
      owners[entry.key] = ids.first;
      if (ids.length > 1) needsHeal = true;
    }
    if (!needsHeal) return false;

    final healed = <AgentChatThread>[];
    var changed = false;
    for (final thread in _state.threads) {
      final scope = focusPortfolioKey(thread);
      final kept = <String>[
        for (final sym in thread.focusSymbols)
          if (owners['$scope\u0000$sym'] == thread.chatId) sym,
      ];
      if (_sameFocusSymbols(kept, thread.focusSymbols)) {
        healed.add(thread);
      } else {
        changed = true;
        healed.add(thread.copyWith(focusSymbols: kept));
      }
    }
    if (!changed) return false;
    _state = AgentChatsState(threads: healed);
    await _persist();
    return true;
  }

  /// When false, persisted threads omit legacy `roleId` / `legacyRoleId` keys.
  void setWriteLegacyRoleIdKeys(bool value) {
    _writeLegacyRoleIdKeys = value;
  }

  /// Clears in-memory legacy role ids and re-persists without legacy JSON keys.
  Future<void> stripLegacyRoleIdKeys() async {
    var changed = false;
    final migrated = <AgentChatThread>[];
    for (final thread in _state.threads) {
      if (thread.legacyRoleId != null) {
        changed = true;
        migrated.add(thread.copyWith(clearLegacyRoleId: true));
      } else {
        migrated.add(thread);
      }
    }
    if (!changed) return;
    _state = AgentChatsState(threads: migrated);
    await _persist();
    notifyListeners();
  }

  static String? _threadIdFromRaw(Map<String, dynamic> threadMap) {
    final id = (threadMap['chatId'] as String?)?.trim();
    if (id != null && id.isNotEmpty) return id;
    final legacyRoleId = threadMap['legacyRoleId'] as String? ??
        threadMap['roleId'] as String?;
    if (legacyRoleId != null && legacyRoleId.isNotEmpty) {
      return 'legacy_$legacyRoleId';
    }
    return null;
  }

  Future<void> _persist() async {
    await store?.setSlice(
      UserConfigKeys.agentChats,
      _state.toJson(writeLegacyRoleIdKeys: _writeLegacyRoleIdKeys),
    );
  }

  /// Creates an empty chat and returns it.
  Future<AgentChatThread> createChat({
    String? title,
    bool autopilotEnabled = false,
    String? autopilotExchangeId,
  }) async {
    final preferred = autopilotExchangeId?.trim();
    var thread = AgentChatThread.empty(
      chatId: AgentChatThread.newChatId(),
      title: title?.trim().isNotEmpty == true ? title!.trim() : 'New chat',
      autopilotEnabled: autopilotEnabled,
    ).copyWith(updatedAt: DateTime.now().toUtc());
    if (preferred != null && preferred.isNotEmpty) {
      thread = thread.copyWith(
        agentSettings: thread.agentSettings.copyWith(
          autopilotExchangeId: preferred,
        ),
      );
    }
    _state = _state.withThread(thread);
    await _persist();
    notifyListeners();
    return thread;
  }

  /// Most recently updated empty chat whose title matches [title], if any.
  ///
  /// Used by in-app launch CTAs so repeated taps reuse one draft chat instead
  /// of spawning duplicates.
  AgentChatThread? emptyChatWithTitle(String title) {
    final want = title.trim();
    if (want.isEmpty) return null;
    for (final thread in threads) {
      if (thread.messages.isEmpty && thread.title.trim() == want) {
        return thread;
      }
    }
    return null;
  }

  /// Bumps [AgentChatThread.updatedAt] so a reused draft floats in the list.
  Future<AgentChatThread> touchChat(String chatId) async {
    final existing = _state.byId(chatId);
    if (existing == null) return threadFor(chatId);
    final next = existing.copyWith(updatedAt: DateTime.now().toUtc());
    _state = _state.withThread(next);
    await _persist();
    notifyListeners();
    return next;
  }

  /// One-shot: if legacy global Autopilot was ON, enable it on every existing
  /// thread and clear the global flag so it does not re-apply.
  Future<void> migrateGlobalAutopilotIfNeeded(AgentAppSettings app) async {
    if (!app.autopilotEnabled) return;
    final migrated = <AgentChatThread>[];
    var anyThreadUpdated = false;
    for (final thread in _state.threads) {
      if (thread.autopilotEnabled) {
        migrated.add(thread);
      } else {
        migrated.add(thread.copyWith(autopilotEnabled: true));
        anyThreadUpdated = true;
      }
    }
    if (anyThreadUpdated) {
      _state = AgentChatsState(threads: migrated);
      await _persist();
      notifyListeners();
    }
    await app.setAutopilot(enabled: false);
  }

  /// One-shot: seed threads that lacked a per-chat `mandate` from the legacy
  /// top-level `mandate` config slice (or [ChatMandate.defaults]), then clear
  /// the global slice so it does not re-apply.
  Future<void> migrateGlobalMandateIfNeeded() async {
    final legacySlice = store?.getSlice(UserConfigKeys.mandate);
    final seed = ChatMandate.fromJson(legacySlice);
    final hasLegacySlice = legacySlice is Map;
    final needSeed = _threadsMissingMandate.isNotEmpty;
    if (!needSeed && !hasLegacySlice) return;

    if (needSeed) {
      final migrated = <AgentChatThread>[
        for (final thread in _state.threads)
          if (_threadsMissingMandate.contains(thread.chatId))
            thread.copyWith(mandate: seed)
          else
            thread,
      ];
      _state = AgentChatsState(threads: migrated);
      _threadsMissingMandate.clear();
      await _persist();
      notifyListeners();
    }

    if (hasLegacySlice) {
      await store?.setSlice(UserConfigKeys.mandate, <String, dynamic>{});
    }
  }

  /// Replaces this chat's Mandate. Does not bump [updatedAt].
  Future<AgentChatThread> setMandate(String chatId, ChatMandate mandate) async {
    final existing = _state.byId(chatId);
    if (existing == null) {
      return _state.threadFor(chatId);
    }
    if (existing.mandate == mandate) return existing;
    final next = existing.copyWith(mandate: mandate);
    _state = _state.withThread(next);
    await _persist();
    notifyListeners();
    return next;
  }

  /// One-shot: seed threads that lacked `agentSettings` from global
  /// [AgentAppSettings] mood / roles / portfolio, then clear those fields.
  Future<void> migrateGlobalAgentSettingsIfNeeded(AgentAppSettings app) async {
    final needSeed = _threadsMissingAgentSettings.isNotEmpty;
    final hasLegacyChatFields = app.hasLegacyChatScopedFields;
    if (!needSeed && !hasLegacyChatFields) return;

    if (needSeed) {
      final seed = ChatAgentSettings.fromAppSettings(app);
      final migrated = <AgentChatThread>[
        for (final thread in _state.threads)
          if (_threadsMissingAgentSettings.contains(thread.chatId))
            thread.copyWith(agentSettings: seed)
          else
            thread,
      ];
      _state = AgentChatsState(threads: migrated);
      _threadsMissingAgentSettings.clear();
      await _persist();
      notifyListeners();
    }

    if (hasLegacyChatFields) {
      await app.clearChatScopedFields();
    }
  }

  /// Replaces this chat's agent prefs. Does not bump [updatedAt].
  Future<AgentChatThread> setAgentSettings(
    String chatId,
    ChatAgentSettings settings,
  ) async {
    final existing = _state.byId(chatId);
    if (existing == null) {
      return _state.threadFor(chatId);
    }
    if (existing.agentSettings == settings) return existing;
    final next = existing.copyWith(agentSettings: settings);
    _state = _state.withThread(next);
    await _persist();
    notifyListeners();
    return next;
  }

  Future<AgentChatThread> renameChat(String chatId, String title) async {
    final existing = _state.threadFor(chatId);
    final next = existing.copyWith(
      title: title.trim().isEmpty ? existing.title : title.trim(),
      updatedAt: DateTime.now().toUtc(),
    );
    _state = _state.withThread(next);
    await _persist();
    notifyListeners();
    return next;
  }

  /// Pins or unpins a chat. Does not bump [AgentChatThread.updatedAt].
  Future<AgentChatThread> setPinned(String chatId, {required bool pinned}) async {
    final existing = _state.byId(chatId);
    if (existing == null) {
      return _state.threadFor(chatId);
    }
    if (existing.pinned == pinned) return existing;
    final next = existing.copyWith(pinned: pinned);
    _state = _state.withThread(next);
    await _persist();
    notifyListeners();
    return next;
  }

  Future<AgentChatThread> togglePinned(String chatId) async {
    final existing = _state.byId(chatId);
    if (existing == null) return _state.threadFor(chatId);
    return setPinned(chatId, pinned: !existing.pinned);
  }

  /// Enables or disables Autopilot for one chat. Does not bump [updatedAt].
  ///
  /// Enabling is refused when [autopilotEnabledCount] is already at
  /// [maxAutopilotEnabledChats] (returns the unchanged thread). A successful
  /// enable also sets [AgentChatThread.pinned] so the chat stays at the top of
  /// the list; disable leaves [pinned] unchanged.
  Future<AgentChatThread> setAutopilotEnabled(
    String chatId, {
    required bool enabled,
  }) async {
    final existing = _state.byId(chatId);
    if (existing == null) {
      return _state.threadFor(chatId);
    }
    if (existing.autopilotEnabled == enabled) return existing;
    if (enabled && !canEnableAutopilot) return existing;
    final next = enabled
        ? existing.copyWith(autopilotEnabled: true, pinned: true)
        : existing.copyWith(autopilotEnabled: false);
    _state = _state.withThread(next);
    await _persist();
    notifyListeners();
    return next;
  }

  Future<AgentChatThread> toggleAutopilotEnabled(String chatId) async {
    final existing = _state.byId(chatId);
    if (existing == null) return _state.threadFor(chatId);
    return setAutopilotEnabled(chatId, enabled: !existing.autopilotEnabled);
  }

  /// Enables or disables shared memory for one chat. Does not bump [updatedAt].
  Future<AgentChatThread> setMemoryEnabled(
    String chatId, {
    required bool enabled,
  }) async {
    final existing = _state.byId(chatId);
    if (existing == null) {
      return _state.threadFor(chatId);
    }
    if (existing.memoryEnabled == enabled) return existing;
    final next = existing.copyWith(memoryEnabled: enabled);
    _state = _state.withThread(next);
    await _persist();
    notifyListeners();
    return next;
  }

  Future<AgentChatThread> toggleMemoryEnabled(String chatId) async {
    final existing = _state.byId(chatId);
    if (existing == null) return _state.threadFor(chatId);
    return setMemoryEnabled(chatId, enabled: !existing.memoryEnabled);
  }

  /// Enables or disables Schedule for one chat. Does not bump [updatedAt].
  ///
  /// Enabling is refused when [ChatOperation.isSchedulable] is false or at
  /// [maxScheduleEnabledChats]. A successful enable also pins the chat and
  /// syncs Mandate [cadencePreference] to the interval.
  Future<AgentChatThread> setScheduleEnabled(
    String chatId, {
    required bool enabled,
  }) async {
    final existing = _state.byId(chatId);
    if (existing == null) {
      return _state.threadFor(chatId);
    }
    if (existing.scheduleEnabled == enabled) return existing;
    if (enabled) {
      if (!existing.operation.isSchedulable) return existing;
      if (!canEnableSchedule) return existing;
    }
    final next = enabled
        ? existing.copyWith(
            scheduleEnabled: true,
            pinned: true,
            mandate: existing.mandate.copyWith(
              cadencePreference: existing.scheduleInterval,
            ),
          )
        : existing.copyWith(scheduleEnabled: false);
    _state = _state.withThread(next);
    await _persist();
    notifyListeners();
    return next;
  }

  /// Updates the orchestrator-derived [ChatOperation] (and optional role id).
  ///
  /// Does not bump [updatedAt]. Clears [operationRoleId] when [roleId] is null
  /// or blank.
  Future<AgentChatThread> setOperation(
    String chatId,
    ChatOperation operation, {
    String? roleId,
  }) async {
    final existing = _state.byId(chatId);
    if (existing == null) {
      return _state.threadFor(chatId);
    }
    final trimmed = roleId?.trim();
    final nextRole =
        (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    if (existing.operation == operation &&
        existing.operationRoleId == nextRole) {
      return existing;
    }
    final next = existing.copyWith(
      operation: operation,
      operationRoleId: nextRole,
      clearOperationRoleId: nextRole == null,
    );
    _state = _state.withThread(next);
    await _persist();
    notifyListeners();
    return next;
  }

  Future<AgentChatThread> setScheduleInterval(
    String chatId,
    AgentScheduleInterval interval,
  ) async {
    final existing = _state.byId(chatId);
    if (existing == null) {
      return _state.threadFor(chatId);
    }
    if (existing.scheduleInterval == interval &&
        existing.mandate.cadencePreference == interval) {
      return existing;
    }
    final next = existing.copyWith(
      scheduleInterval: interval,
      mandate: existing.mandate.copyWith(cadencePreference: interval),
    );
    _state = _state.withThread(next);
    await _persist();
    notifyListeners();
    return next;
  }

  Future<AgentChatThread> setScheduleResetOnOpen(
    String chatId, {
    required bool enabled,
  }) async {
    final existing = _state.byId(chatId);
    if (existing == null) {
      return _state.threadFor(chatId);
    }
    if (existing.scheduleResetOnOpen == enabled) return existing;
    final next = existing.copyWith(scheduleResetOnOpen: enabled);
    _state = _state.withThread(next);
    await _persist();
    notifyListeners();
    return next;
  }

  Future<AgentChatThread> updateScheduleLastRunAt(
    String chatId,
    DateTime at,
  ) async {
    final existing = _state.byId(chatId);
    if (existing == null) {
      return _state.threadFor(chatId);
    }
    final stamped = at.toUtc();
    final next = existing.copyWith(scheduleLastRunAt: stamped);
    _state = _state.withThread(next);
    await _persist();
    notifyListeners();
    return next;
  }

  /// On app reopen: restart countdown only for chats with [scheduleResetOnOpen].
  /// Default-off chats keep [scheduleLastRunAt] so overdue intervals still fire.
  Future<void> resetSchedulesOnAppOpen(DateTime now) async {
    final stamped = now.toUtc();
    var any = false;
    final migrated = <AgentChatThread>[];
    for (final thread in _state.threads) {
      if (thread.scheduleEnabled && thread.scheduleResetOnOpen) {
        any = true;
        migrated.add(thread.copyWith(scheduleLastRunAt: stamped));
      } else {
        migrated.add(thread);
      }
    }
    if (!any) return;
    _state = AgentChatsState(threads: migrated);
    await _persist();
    notifyListeners();
  }

  /// One-shot: copy legacy global Schedule onto the linked chat, then clear it.
  Future<void> migrateGlobalScheduleIfNeeded(AgentAppSettings app) async {
    if (!app.scheduleEnabled && app.scheduleChatId == null) {
      // Still clear stale global fields if any linger with enabled false.
      if (app.scheduleLastRunAt != null ||
          app.scheduleSymbols.isNotEmpty ||
          !app.scheduleUseInvestInterest) {
        await app.clearLegacyScheduleFields();
      }
      return;
    }
    final linkedId = app.scheduleChatId?.trim();
    AgentChatThread? target;
    if (linkedId != null && linkedId.isNotEmpty) {
      target = _state.byId(linkedId);
    }
    target ??= _state.threads.isEmpty ? null : _state.threads.first;

    if (target != null && app.scheduleEnabled) {
      final next = target.copyWith(
        scheduleEnabled: true,
        scheduleInterval: app.scheduleInterval,
        scheduleLastRunAt: app.scheduleLastRunAt,
        scheduleResetOnOpen: false,
        pinned: true,
        mandate: target.mandate.copyWith(
          cadencePreference: app.scheduleInterval,
        ),
      );
      // Respect cap: if already at 5 other scheduled chats, still migrate this
      // one home chat (may exceed briefly only when already over — rare).
      _state = _state.withThread(next);
      await _persist();
      notifyListeners();
    }
    await app.clearLegacyScheduleFields();
  }

  /// Replaces this chat's focus symbols. Does not bump [updatedAt].
  ///
  /// Symbols already on another chat are omitted ([FocusSymbolPinResult.conflicts]).
  Future<FocusSymbolPinResult> setFocusSymbols(
    String chatId,
    List<String> symbols,
  ) async {
    final existing = _state.byId(chatId);
    if (existing == null) {
      return FocusSymbolPinResult(thread: _state.threadFor(chatId));
    }
    final partitioned = _partitionFocusSymbols(
      chatId: chatId,
      symbols: symbols,
    );
    final nextSymbols =
        AgentChatThread.normalizeFocusSymbols(partitioned.allowed);
    if (_sameFocusSymbols(existing.focusSymbols, nextSymbols)) {
      return FocusSymbolPinResult(
        thread: existing,
        conflicts: partitioned.conflicts,
      );
    }
    final next = existing.copyWith(focusSymbols: nextSymbols);
    _state = _state.withThread(next);
    await _persist();
    notifyListeners();
    return FocusSymbolPinResult(
      thread: next,
      conflicts: partitioned.conflicts,
    );
  }

  /// Appends symbols to this chat's focus list (deduped, capped). No [updatedAt].
  ///
  /// Symbols owned by another chat are not pinned ([FocusSymbolPinResult.conflicts]).
  Future<FocusSymbolPinResult> pinFocusSymbols(
    String chatId,
    Iterable<String> symbols,
  ) async {
    final existing = _state.byId(chatId);
    if (existing == null) {
      return FocusSymbolPinResult(thread: _state.threadFor(chatId));
    }
    final partitioned = _partitionFocusSymbols(
      chatId: chatId,
      symbols: symbols,
    );
    final nextSymbols = AgentChatThread.mergeFocusSymbols(
      existing.focusSymbols,
      partitioned.allowed,
    );
    if (_sameFocusSymbols(existing.focusSymbols, nextSymbols)) {
      return FocusSymbolPinResult(
        thread: existing,
        conflicts: partitioned.conflicts,
      );
    }
    final next = existing.copyWith(focusSymbols: nextSymbols);
    _state = _state.withThread(next);
    await _persist();
    notifyListeners();
    return FocusSymbolPinResult(
      thread: next,
      conflicts: partitioned.conflicts,
    );
  }

  /// Ensures [chatId] owns [symbol] for Confirm / Autopilot.
  ///
  /// Returns an error when another chat owns it; otherwise pins when free and
  /// returns null.
  Future<String?> ensureFocusSymbolForTrade({
    required String chatId,
    required String symbol,
  }) async {
    final want = symbol.trim().toUpperCase();
    if (want.isEmpty) return null;
    final owner = chatOwningFocusSymbol(want, chatId: chatId);
    if (owner != null && owner.chatId != chatId) {
      return 'Focus symbol $want belongs to chat "${owner.title.trim().isEmpty ? owner.chatId : owner.title.trim()}" '
          'for the same portfolio. Open that chat to trade it.';
    }
    if (owner != null) return null;
    final result = await pinFocusSymbols(chatId, [want]);
    if (result.hasConflicts) {
      final c = result.conflicts.first;
      return 'Focus symbol ${c.symbol} belongs to chat "${c.ownerLabel}" '
          'for the same portfolio. Open that chat to trade it.';
    }
    return null;
  }

  ({List<String> allowed, List<FocusSymbolOwnership> conflicts})
      _partitionFocusSymbols({
    required String chatId,
    required Iterable<String> symbols,
  }) {
    final allowed = <String>[];
    final conflicts = <FocusSymbolOwnership>[];
    final seen = <String>{};
    final scope = focusPortfolioKey(threadFor(chatId));
    for (final raw in symbols) {
      final sym = raw.trim().toUpperCase();
      if (sym.isEmpty || !seen.add(sym)) continue;
      final owner = chatOwningFocusSymbol(sym, portfolioId: scope);
      if (owner != null && owner.chatId != chatId) {
        conflicts.add(
          FocusSymbolOwnership(
            symbol: sym,
            ownerChatId: owner.chatId,
            ownerTitle: owner.title,
            portfolioId: scope,
          ),
        );
        continue;
      }
      allowed.add(sym);
    }
    return (allowed: allowed, conflicts: conflicts);
  }

  /// Removes symbols from this chat's focus list. Does not bump [updatedAt].
  Future<AgentChatThread> unpinFocusSymbols(
    String chatId,
    Iterable<String> symbols,
  ) async {
    final existing = _state.byId(chatId);
    if (existing == null) return _state.threadFor(chatId);
    final nextSymbols = AgentChatThread.withoutFocusSymbols(
      existing.focusSymbols,
      symbols,
    );
    if (_sameFocusSymbols(existing.focusSymbols, nextSymbols)) {
      return existing;
    }
    final next = existing.copyWith(focusSymbols: nextSymbols);
    _state = _state.withThread(next);
    await _persist();
    notifyListeners();
    return next;
  }

  static bool _sameFocusSymbols(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Append a muted in-chat operation timeline row for [chatId].
  ///
  /// No-ops when [chatId] is empty. Does not retitle the thread.
  Future<void> appendOperation({
    required String chatId,
    required String content,
    List<String> proposalIds = const [],
    DateTime? createdAt,
  }) async {
    final id = chatId.trim();
    if (id.isEmpty) return;
    final text = content.trim();
    if (text.isEmpty) return;
    await append(
      chatId: id,
      message: AgentChatMessage(
        id: AgentChatMessage.newId(),
        role: AgentChatRole.system,
        content: text,
        createdAt: createdAt ?? DateTime.now().toUtc(),
        kind: AgentChatMessageKind.operation,
        proposalIds: proposalIds,
      ),
    );
  }

  Future<AgentChatThread> append({
    required String chatId,
    required AgentChatMessage message,
    String? titleIfEmpty,
  }) async {
    final existing = _state.threadFor(chatId);
    final toFold = ChatContextSummary.messagesToFold(
      before: existing.messages,
      next: message,
      alreadyFoldedIds: existing.contextSummaryFoldedIds,
      maxPersist: maxMessagesPerThread,
    );
    var contextSummary = existing.contextSummary;
    var foldedIds = existing.contextSummaryFoldedIds;
    if (toFold.isNotEmpty) {
      contextSummary = ChatContextSummary.merge(
        existing: contextSummary,
        candidates: toFold,
      );
      foldedIds = ChatContextSummary.mergeFoldedIds(
        existing: foldedIds,
        folded: toFold,
      );
    }
    var messages = List<AgentChatMessage>.from(existing.messages)..add(message);
    if (messages.length > maxMessagesPerThread) {
      messages = messages.sublist(messages.length - maxMessagesPerThread);
    }
    var title = existing.title;
    if (existing.isEmpty &&
        title == 'New chat' &&
        titleIfEmpty != null &&
        titleIfEmpty.trim().isNotEmpty) {
      title = _titleFromContent(titleIfEmpty);
    } else if (existing.isEmpty &&
        title == 'New chat' &&
        message.role == AgentChatRole.user) {
      title = _titleFromContent(message.content);
    }
    final thread = existing.copyWith(
      title: title,
      messages: messages,
      // Prefer the message stamp so sidebar order follows lastActivityAt.
      updatedAt: message.createdAt.toUtc(),
      contextSummary: contextSummary,
      contextSummaryFoldedIds: foldedIds,
    );
    _state = _state.withThread(thread);
    await _persist();
    notifyListeners();
    return thread;
  }

  static String _titleFromContent(String content) {
    final t = content.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty) return 'New chat';
    return t.length <= 48 ? t : '${t.substring(0, 45)}…';
  }

  Future<void> clearThread(String chatId) async {
    final existing = _state.byId(chatId);
    if (existing == null) return;
    _state = _state.withThread(
      existing.copyWith(
        messages: const [],
        contextSummary: '',
        contextSummaryFoldedIds: const [],
        updatedAt: DateTime.now().toUtc(),
      ),
    );
    await _persist();
    notifyListeners();
  }

  Future<void> deleteChat(String chatId) async {
    _state = _state.withoutThread(chatId);
    await _persist();
    notifyListeners();
  }

  /// Clears every persisted agent chat thread on this device.
  ///
  /// Returns the chat ids that were removed (for owned-data cascade).
  Future<List<String>> clearAllThreads() async {
    final removedIds = [for (final t in _state.threads) t.chatId];
    if (removedIds.isEmpty) {
      _state = AgentChatsState.empty;
      return const [];
    }
    _state = AgentChatsState.empty;
    await _persist();
    notifyListeners();
    return removedIds;
  }
}
