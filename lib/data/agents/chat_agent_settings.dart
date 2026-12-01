import 'agent_app_settings.dart';
import 'models.dart';

/// Per-chat agent prefs: answer mood and Autopilot portfolio.
///
/// All catalog specialties are always available to the orchestrator; specialty
/// enablement is not user-configurable.
class ChatAgentSettings {
  const ChatAgentSettings({
    this.answerMood = AgentAnswerMood.plain,
    this.answerMoodNote,
    this.autopilotExchangeId,
  });

  static const defaults = ChatAgentSettings();

  final AgentAnswerMood answerMood;
  final String? answerMoodNote;
  final String? autopilotExchangeId;

  ChatAgentSettings copyWith({
    AgentAnswerMood? answerMood,
    String? answerMoodNote,
    bool clearAnswerMoodNote = false,
    String? autopilotExchangeId,
    bool clearAutopilotExchangeId = false,
  }) {
    return ChatAgentSettings(
      answerMood: answerMood ?? this.answerMood,
      answerMoodNote: clearAnswerMoodNote
          ? null
          : (answerMoodNote ?? this.answerMoodNote),
      autopilotExchangeId: clearAutopilotExchangeId
          ? null
          : (autopilotExchangeId ?? this.autopilotExchangeId),
    );
  }

  /// Seeds from legacy global [AgentAppSettings] chat-scoped fields.
  ///
  /// Legacy `disabledRoleIds` are ignored — specialties stay always on.
  factory ChatAgentSettings.fromAppSettings(AgentAppSettings app) {
    return ChatAgentSettings(
      answerMood: app.answerMood,
      answerMoodNote: app.answerMoodNote,
      autopilotExchangeId: app.autopilotExchangeId,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'answerMood': answerMood.name,
      if (answerMoodNote != null) 'answerMoodNote': answerMoodNote,
      if (autopilotExchangeId != null && autopilotExchangeId!.trim().isNotEmpty)
        'autopilotExchangeId': autopilotExchangeId!.trim(),
    };
  }

  factory ChatAgentSettings.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final map = Map<String, dynamic>.from(raw);
    final moodRaw = map['answerMood'];
    final noteRaw = map['answerMoodNote'];
    final exchangeRaw = map['autopilotExchangeId'];
    final exchange = exchangeRaw is String ? exchangeRaw.trim() : '';
    return ChatAgentSettings(
      answerMood: AgentAnswerMoodX.parse(moodRaw is String ? moodRaw : null),
      answerMoodNote: AgentAppSettings.normalizeAnswerMoodNote(
        noteRaw is String ? noteRaw : null,
      ),
      autopilotExchangeId: exchange.isEmpty ? null : exchange,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ChatAgentSettings) return false;
    return other.answerMood == answerMood &&
        other.answerMoodNote == answerMoodNote &&
        other.autopilotExchangeId == autopilotExchangeId;
  }

  @override
  int get hashCode => Object.hash(
        answerMood,
        answerMoodNote,
        autopilotExchangeId,
      );
}
