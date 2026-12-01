import 'dart:convert';

/// Extracts a fenced or bare JSON object map from assistant text.
abstract final class FencedJsonExtractor {
  static final _fencedJson = RegExp(
    r'```(?:json)?\s*(\{[\s\S]*?\})\s*```',
    caseSensitive: false,
  );

  /// Returns the first decoded object that passes [isMatch], or null.
  static Map<String, dynamic>? extractJsonMap(
    String content,
    bool Function(Map<String, dynamic> json) isMatch,
  ) {
    final all = extractAllJsonMaps(content, isMatch);
    if (all.isNotEmpty) return all.first;
    return null;
  }

  /// All fenced objects that pass [isMatch], in document order.
  ///
  /// Falls back to a single bare / brace-sliced object when no fences match.
  static List<Map<String, dynamic>> extractAllJsonMaps(
    String content,
    bool Function(Map<String, dynamic> json) isMatch,
  ) {
    final matches = <Map<String, dynamic>>[];
    for (final m in _fencedJson.allMatches(content)) {
      final raw = m.group(1);
      if (raw == null) continue;
      final parsed = tryDecodeObject(raw);
      if (parsed != null && isMatch(parsed)) matches.add(parsed);
    }
    if (matches.isNotEmpty) return matches;

    final trimmed = content.trim();
    final whole = tryDecodeObject(trimmed);
    if (whole != null && isMatch(whole)) return [whole];

    final start = content.indexOf('{');
    final end = content.lastIndexOf('}');
    if (start >= 0 && end > start) {
      final parsed = tryDecodeObject(content.substring(start, end + 1));
      if (parsed != null && isMatch(parsed)) return [parsed];
    }
    return const [];
  }

  static Map<String, dynamic>? tryDecodeObject(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }
}
