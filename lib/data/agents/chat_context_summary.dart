import 'chat_models.dart';
import 'genkit/genkit_agent_runner.dart';

/// Deterministic per-chat compacted context (user asks + agent operations).
///
/// Folds messages that fall outside the LLM window or are dropped by the
/// 100-message persistence cap — not shared agent-memory facts.
abstract final class ChatContextSummary {
  static const maxChars = 4000;
  static const maxBulletChars = 160;
  static const maxFoldedIds = 200;

  /// Aligns with [GenkitAgentRunner.maxLlmHistoryMessages].
  static const llmWindow = GenkitAgentRunner.maxLlmHistoryMessages;

  /// Fold [candidates] into [existing], oldest first; drop oldest when over cap.
  static String merge({
    required String existing,
    required Iterable<AgentChatMessage> candidates,
  }) {
    final bullets = <String>[
      for (final line in existing.split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
      for (final m in candidates)
        if (_bulletFor(m) case final b?) b,
    ];
    return _trimToCap(bullets);
  }

  /// Append newly folded ids; cap length by dropping oldest ids.
  static List<String> mergeFoldedIds({
    required List<String> existing,
    required Iterable<AgentChatMessage> folded,
  }) {
    final out = <String>[...existing];
    final seen = out.toSet();
    for (final m in folded) {
      final id = m.id.trim();
      if (id.isEmpty || !seen.add(id)) continue;
      out.add(id);
    }
    if (out.length <= maxFoldedIds) return List.unmodifiable(out);
    return List.unmodifiable(out.sublist(out.length - maxFoldedIds));
  }

  /// Messages that should enter the digest before FIFO trim / LLM window cut.
  static List<AgentChatMessage> messagesToFold({
    required List<AgentChatMessage> before,
    required AgentChatMessage next,
    required Iterable<String> alreadyFoldedIds,
    int maxPersist = 100,
    int historyWindow = llmWindow,
  }) {
    final after = [...before, next];
    final seen = <String>{
      for (final id in alreadyFoldedIds)
        if (id.trim().isNotEmpty) id.trim(),
    };
    final toFold = <AgentChatMessage>[];

    void consider(AgentChatMessage m) {
      final id = m.id.trim();
      if (id.isEmpty || !seen.add(id)) return;
      if (_bulletFor(m) == null) return;
      toFold.add(m);
    }

    // Persistence FIFO drop: fold everything that will leave the thread.
    if (after.length > maxPersist) {
      final dropCount = after.length - maxPersist;
      for (final m in after.take(dropCount)) {
        consider(m);
      }
    }

    // LLM window: fold user/assistant turns that won't be in the next send.
    final usable = [
      for (final m in after)
        if (m.role != AgentChatRole.system && m.content.trim().isNotEmpty) m,
    ];
    if (usable.length > historyWindow + 1) {
      final keepFrom = usable.length - (historyWindow + 1);
      for (final m in usable.take(keepFrom)) {
        consider(m);
      }
    }

    // Operation rows never enter the LLM history — always fold when new.
    if (next.isOperation) {
      consider(next);
    }

    return toFold;
  }

  static String? _bulletFor(AgentChatMessage message) {
    if (message.isOperation) {
      final text = _truncate(message.content.trim());
      if (text.isEmpty) return null;
      return '- Op: $text';
    }
    if (message.role == AgentChatRole.user) {
      final text = _truncate(_userRequestBody(message.content));
      if (text.isEmpty) return null;
      return '- User: $text';
    }
    if (message.role == AgentChatRole.assistant &&
        message.proposalIds.isNotEmpty) {
      final text = _truncate(
        'proposal ${message.proposalIds.length} linked '
        '(${message.proposalIds.take(3).join(', ')})',
      );
      return '- Agent: $text';
    }
    return null;
  }

  /// Strip Market snapshot preamble (`…\n\n---\n\n` prompt).
  static String _userRequestBody(String raw) {
    final marker = RegExp(r'\n---\n\n');
    final match = marker.firstMatch(raw);
    if (match != null) {
      return raw.substring(match.end).trim();
    }
    return raw.trim();
  }

  static String _truncate(String text) {
    final cleaned = _sanitizeForSystemPreamble(
      text.replaceAll(RegExp(r'\s+'), ' ').trim(),
    );
    if (cleaned.length <= maxBulletChars) return cleaned;
    return '${cleaned.substring(0, maxBulletChars - 1)}…';
  }

  /// Soften prompt-injection markers in user asks folded into system prompts.
  static String _sanitizeForSystemPreamble(String text) {
    return text
        .replaceAll(
          RegExp(r'\bsystem\s*:', caseSensitive: false),
          'system_',
        )
        .replaceAll(
          RegExp(r'\bassistant\s*:', caseSensitive: false),
          'assistant_',
        )
        .replaceAll(
          RegExp(r'\bignore (all |any )?previous', caseSensitive: false),
          'ignore_previous',
        );
  }

  static String _trimToCap(List<String> bullets) {
    if (bullets.isEmpty) return '';
    var start = 0;
    String join() => bullets.sublist(start).join('\n');
    var out = join();
    while (out.length > maxChars && start < bullets.length - 1) {
      start++;
      out = join();
    }
    if (out.length > maxChars) {
      return '${out.substring(0, maxChars - 1)}…';
    }
    return out;
  }
}
