import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/agents/agent_position_sizing.dart';
import 'package:omniscope/data/portfolio/models.dart';
import 'package:omniscope/data/settings/mandate_settings.dart';

void main() {
  group('AgentPositionSizing', () {
    test('buy sizes from cash and floors equities', () {
      final suggestion = AgentPositionSizing.suggest(
        symbol: 'AAPL',
        side: 'buy',
        price: 100,
        practice: const PortfolioState(cash: 1050, holdings: []),
      );
      expect(suggestion, isNotNull);
      expect(suggestion!.quantity, 10);
      expect(suggestion.cappedBy, 'cash');
    });

    test('buy respects mandate max notional', () {
      final suggestion = AgentPositionSizing.suggest(
        symbol: 'AAPL',
        side: 'buy',
        price: 50,
        practice: const PortfolioState(cash: 10000, holdings: []),
        mandate: const ChatMandate(maxNotionalPerProposal: 200),
      );
      expect(suggestion!.quantity, 4);
      expect(suggestion.cappedBy, 'mandate max notional');
    });

    test('sell uses full holdings', () {
      final suggestion = AgentPositionSizing.suggest(
        symbol: 'AAPL',
        side: 'sell',
        price: 100,
        practice: const PortfolioState(
          cash: 0,
          holdings: [Holding(symbol: 'AAPL', shares: 3, avgCost: 90)],
        ),
      );
      expect(suggestion!.quantity, 3);
    });

    test('crypto keeps fractional quantity', () {
      final suggestion = AgentPositionSizing.suggest(
        symbol: 'BTC_USD',
        side: 'buy',
        price: 50000,
        practice: const PortfolioState(cash: 500, holdings: []),
      );
      expect(suggestion!.quantity, closeTo(0.01, 1e-9));
    });
  });
}
