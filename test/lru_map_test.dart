import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/core/lru_map.dart';
import 'package:omniscope/data/agents/genkit/genkit_agent_runner.dart';

void main() {
  group('LruMap', () {
    test('evicts oldest when over capacity', () {
      final map = LruMap<String, int>(
        maxEntries: GenkitAgentRunner.maxAgentGraphCacheEntries,
      );
      map['a'] = 1;
      map['b'] = 2;
      map['c'] = 3;
      map['d'] = 4;
      expect(map.length, 4);
      expect(map.keysOldestFirst, ['a', 'b', 'c', 'd']);

      map['e'] = 5;
      expect(map.length, 4);
      expect(map.containsKey('a'), isFalse);
      expect(map.keysOldestFirst, ['b', 'c', 'd', 'e']);
    });

    test('lookup promotes key to most-recent', () {
      final map = LruMap<String, int>(maxEntries: 3);
      map['a'] = 1;
      map['b'] = 2;
      map['c'] = 3;
      expect(map['a'], 1);
      expect(map.keysOldestFirst, ['b', 'c', 'a']);

      map['d'] = 4;
      expect(map.containsKey('b'), isFalse);
      expect(map.keysOldestFirst, ['c', 'a', 'd']);
    });

    test('put on existing key refreshes recency without growing', () {
      final map = LruMap<String, int>(maxEntries: 2);
      map['a'] = 1;
      map['b'] = 2;
      map['a'] = 10;
      expect(map.length, 2);
      expect(map['a'], 10);
      expect(map.keysOldestFirst, ['b', 'a']);
    });
  });
}
