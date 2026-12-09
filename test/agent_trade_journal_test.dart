import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/agents/agent_trade_journal.dart';
import 'package:omniscope/data/agents/trade_proposal.dart';

void main() {
  group('AgentTradeJournal', () {
    test('formats newest fills first for a chat', () {
      final older = TradeProposal(
        id: 'p1',
        roleId: 'intradayTrading',
        exchangeId: 'practice',
        symbol: 'AAPL',
        side: TradeProposalSide.buy,
        quantity: 1,
        rationale: 'entry',
        riskApproved: true,
        status: TradeProposalStatus.executed,
        createdAt: DateTime.utc(2026, 1, 1),
        chatId: 'c1',
        fillPrice: 100,
        filledAt: DateTime.utc(2026, 1, 1, 12),
      );
      final newer = TradeProposal(
        id: 'p2',
        roleId: 'intradayTrading',
        exchangeId: 'practice',
        symbol: 'AAPL',
        side: TradeProposalSide.sell,
        quantity: 1,
        rationale: 'take profit',
        riskApproved: true,
        status: TradeProposalStatus.executed,
        createdAt: DateTime.utc(2026, 1, 2),
        chatId: 'c1',
        fillPrice: 110,
        filledAt: DateTime.utc(2026, 1, 2, 12),
        realizedPnl: 10,
      );
      final text = AgentTradeJournal.format(
        proposals: [older, newer],
        chatId: 'c1',
        symbol: 'AAPL',
      );
      expect(text, contains('Trade journal'));
      expect(text.indexOf('Sell'), lessThan(text.indexOf('Buy')));
      expect(text, contains('realized 10.00'));
    });

    test('empty chat message', () {
      expect(
        AgentTradeJournal.format(proposals: const [], chatId: 'c1'),
        contains('No executed agent fills'),
      );
    });
  });
}
