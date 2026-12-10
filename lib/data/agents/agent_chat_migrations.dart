import '../settings/mandate_settings.dart';
import '../settings/user_config_keys.dart';
import '../settings/user_config_store.dart';
import 'agent_app_settings.dart';
import 'chat_agent_settings.dart';
import 'chat_models.dart';

/// One-shot chat config migrations applied after [AgentChatRepository.load].
///
/// Pure state transforms where possible; I/O (clearing global slices) stays on
/// the caller's [AgentAppSettings] / [UserConfigStore].
abstract final class AgentChatMigrations {
  /// If legacy global Autopilot was ON, enable it on every thread.
  /// Returns the new state when any thread changed; otherwise null.
  static AgentChatsState? migrateGlobalAutopilot(AgentChatsState state) {
    final migrated = <AgentChatThread>[];
    var anyThreadUpdated = false;
    for (final thread in state.threads) {
      if (thread.autopilotEnabled) {
        migrated.add(thread);
      } else {
        migrated.add(thread.copyWith(autopilotEnabled: true));
        anyThreadUpdated = true;
      }
    }
    if (!anyThreadUpdated) return null;
    return AgentChatsState(threads: migrated);
  }

  /// Seed threads missing a mandate from [seed].
  static AgentChatsState? seedMissingMandates({
    required AgentChatsState state,
    required Set<String> missingChatIds,
    required ChatMandate seed,
  }) {
    if (missingChatIds.isEmpty) return null;
    return AgentChatsState(
      threads: [
        for (final thread in state.threads)
          if (missingChatIds.contains(thread.chatId))
            thread.copyWith(mandate: seed)
          else
            thread,
      ],
    );
  }

  /// Seed threads missing agentSettings from [seed].
  static AgentChatsState? seedMissingAgentSettings({
    required AgentChatsState state,
    required Set<String> missingChatIds,
    required ChatAgentSettings seed,
  }) {
    if (missingChatIds.isEmpty) return null;
    return AgentChatsState(
      threads: [
        for (final thread in state.threads)
          if (missingChatIds.contains(thread.chatId))
            thread.copyWith(agentSettings: seed)
          else
            thread,
      ],
    );
  }

  /// Copy legacy global Schedule onto [target] when enabled.
  static AgentChatThread? migrateGlobalScheduleOnto({
    required AgentChatThread target,
    required AgentAppSettings app,
  }) {
    if (!app.scheduleEnabled) return null;
    return target.copyWith(
      scheduleEnabled: true,
      scheduleInterval: app.scheduleInterval,
      scheduleLastRunAt: app.scheduleLastRunAt,
      scheduleResetOnOpen: false,
      pinned: true,
      mandate: target.mandate.copyWith(
        cadencePreference: app.scheduleInterval,
      ),
    );
  }

  /// Resolve which thread should receive a legacy global Schedule migration.
  static AgentChatThread? scheduleMigrationTarget({
    required AgentChatsState state,
    required AgentAppSettings app,
  }) {
    final linkedId = app.scheduleChatId?.trim();
    if (linkedId != null && linkedId.isNotEmpty) {
      final exact = state.byId(linkedId);
      if (exact != null) return exact;
    }
    return state.threads.isEmpty ? null : state.threads.first;
  }

  /// Whether the legacy top-level mandate slice should be cleared.
  static bool hasLegacyMandateSlice(UserConfigStore? store) {
    return store?.getSlice(UserConfigKeys.mandate) is Map;
  }

  static ChatMandate mandateSeedFromStore(UserConfigStore? store) {
    return ChatMandate.fromJson(store?.getSlice(UserConfigKeys.mandate));
  }
}
