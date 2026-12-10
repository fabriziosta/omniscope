/// Insertion-ordered map with a fixed capacity. Lookups and puts move the
/// entry to the most-recent end; when full, the oldest key is dropped.
class LruMap<K, V> {
  LruMap({required this.maxEntries}) : assert(maxEntries > 0);

  final int maxEntries;
  final Map<K, V> _entries = {};

  int get length => _entries.length;

  bool containsKey(K key) => _entries.containsKey(key);

  /// Returns the value for [key], or null if absent. A hit becomes most-recent.
  V? operator [](K key) {
    if (!_entries.containsKey(key)) return null;
    final value = _entries.remove(key) as V;
    _entries[key] = value;
    return value;
  }

  void operator []=(K key, V value) {
    _entries.remove(key);
    _entries[key] = value;
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  void clear() => _entries.clear();

  /// Oldest → newest key order (for tests).
  List<K> get keysOldestFirst => _entries.keys.toList(growable: false);
}
