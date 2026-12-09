/// Provenance for one shared agent-memory fact.
enum AgentMemorySource {
  user,
  agent;

  static AgentMemorySource fromJson(Object? raw) {
    final s = raw?.toString().trim().toLowerCase() ?? '';
    return s == 'agent' ? AgentMemorySource.agent : AgentMemorySource.user;
  }

  String get label => switch (this) {
        AgentMemorySource.user => 'You',
        AgentMemorySource.agent => 'Agent',
      };
}

/// One durable fact in the shared cross-chat memory store.
class AgentMemoryFact {
  const AgentMemoryFact({
    required this.id,
    required this.text,
    required this.updatedAt,
    this.source = AgentMemorySource.user,
    this.tags = const [],
  });

  final String id;
  final String text;
  final DateTime updatedAt;
  final AgentMemorySource source;

  /// Optional short tags for selective injection (e.g. `preference`,
  /// `lesson`, `symbol:AAPL`).
  final List<String> tags;

  AgentMemoryFact copyWith({
    String? id,
    String? text,
    DateTime? updatedAt,
    AgentMemorySource? source,
    List<String>? tags,
  }) {
    return AgentMemoryFact(
      id: id ?? this.id,
      text: text ?? this.text,
      updatedAt: updatedAt ?? this.updatedAt,
      source: source ?? this.source,
      tags: tags ?? this.tags,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'updatedAt': updatedAt.toIso8601String(),
        'source': source.name,
        if (tags.isNotEmpty) 'tags': tags,
      };

  factory AgentMemoryFact.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String?)?.trim() ?? '';
    final text = (json['text'] as String?)?.trim() ?? '';
    final updatedAt = DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0);
    return AgentMemoryFact(
      id: id,
      text: text,
      updatedAt: updatedAt.toUtc(),
      source: AgentMemorySource.fromJson(json['source']),
      tags: normalizeTags(json['tags']),
    );
  }

  static String newId() =>
      'm_${DateTime.now().toUtc().microsecondsSinceEpoch}';

  /// Normalize raw tag values into short lowercase tokens (max 24 chars each).
  static List<String> normalizeTags(Object? raw) {
    if (raw is! List) return const [];
    final out = <String>[];
    final seen = <String>{};
    for (final item in raw) {
      final t = item?.toString().trim().toLowerCase() ?? '';
      if (t.isEmpty || t.length > 24) continue;
      if (!seen.add(t)) continue;
      out.add(t);
      if (out.length >= 8) break;
    }
    return out;
  }
}
