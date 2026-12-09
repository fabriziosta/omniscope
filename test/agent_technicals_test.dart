import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/agents/agent_technicals.dart';
import 'package:omniscope/data/market/models.dart';

void main() {
  group('AgentTechnicals', () {
    test('summarize includes trend and RSI for enough bars', () {
      final candles = [
        for (var i = 0; i < 30; i++)
          Candle(
            time: DateTime.utc(2026, 1, 1).add(Duration(days: i)),
            close: 100 + i.toDouble(),
            high: 101 + i.toDouble(),
            low: 99 + i.toDouble(),
          ),
      ];
      final text = AgentTechnicals.summarize(
        symbol: 'AAPL',
        range: '1mo',
        interval: '1d',
        candles: candles,
      );
      expect(text, contains('Technicals AAPL'));
      expect(text, contains('trend=up'));
      expect(text, contains('RSI14≈'));
      expect(text, contains('SMA10≈'));
    });

    test('sma / rsi edge cases', () {
      expect(AgentTechnicals.sma([1, 2, 3], 5), isNull);
      expect(AgentTechnicals.sma([1, 2, 3], 3), 2);
      expect(AgentTechnicals.rsi([1, 2, 3], 14), isNull);
      expect(AgentTechnicals.trendLabel(close: 10, smaFast: 9, smaSlow: 8), 'up');
      expect(
        AgentTechnicals.trendLabel(close: 7, smaFast: 8, smaSlow: 9),
        'down',
      );
    });
  });
}
