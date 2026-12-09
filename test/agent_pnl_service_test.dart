import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/agents/agent_pnl_service.dart';
import 'package:omniscope/data/agents/trade_proposal.dart';

TradeProposal _fill({
  required String id,
  required String symbol,
  required TradeProposalSide side,
  required double quantity,
  required double fillPrice,
  double? realizedPnl,
  String? chatId,
  String roleId = 'intradayTrading',
  bool autopilot = false,
  DateTime? filledAt,
}) {
  return TradeProposal(
    id: id,
    roleId: roleId,
    exchangeId: 'practice',
    symbol: symbol,
    side: side,
    quantity: quantity,
    rationale: 't',
    riskApproved: true,
    status: TradeProposalStatus.executed,
    createdAt: filledAt ?? DateTime.utc(2026, 1, 1),
    chatId: chatId,
    autopilot: autopilot,
    fillPrice: fillPrice,
    fillNotional: fillPrice * quantity,
    filledAt: filledAt ?? DateTime.utc(2026, 1, 1),
    realizedPnl: realizedPnl,
  );
}

void main() {
  test('JSON missing fill fields loads as null', () {
    final p = TradeProposal.fromJson({
      'id': 'tp_legacy',
      'roleId': 'intradayTrading',
      'exchangeId': 'practice',
      'symbol': 'AAPL',
      'side': 'buy',
      'quantity': 1,
      'rationale': 'x',
      'riskApproved': true,
      'status': 'executed',
      'createdAt': '2026-01-01T00:00:00.000Z',
    });
    expect(p.fillPrice, isNull);
    expect(p.fillNotional, isNull);
    expect(p.filledAt, isNull);
    expect(p.realizedPnl, isNull);
  });

  test('summaryForChatSymbol splits profit and loss', () {
    final proposals = [
      _fill(
        id: 'b1',
        symbol: 'AAPL',
        side: TradeProposalSide.buy,
        quantity: 2,
        fillPrice: 100,
        chatId: 'c1',
      ),
      _fill(
        id: 's1',
        symbol: 'AAPL',
        side: TradeProposalSide.sell,
        quantity: 1,
        fillPrice: 120,
        realizedPnl: 20,
        chatId: 'c1',
        filledAt: DateTime.utc(2026, 1, 2),
      ),
      _fill(
        id: 's2',
        symbol: 'AAPL',
        side: TradeProposalSide.sell,
        quantity: 1,
        fillPrice: 80,
        realizedPnl: -20,
        chatId: 'c1',
        filledAt: DateTime.utc(2026, 1, 3),
      ),
      _fill(
        id: 'other',
        symbol: 'AAPL',
        side: TradeProposalSide.sell,
        quantity: 1,
        fillPrice: 200,
        realizedPnl: 50,
        chatId: 'c2',
      ),
    ];

    final summary = AgentPnlService.summaryForChatSymbol(
      proposals: proposals,
      chatId: 'c1',
      symbol: 'AAPL',
    );
    expect(summary.fillCount, 3);
    expect(summary.realizedProfit, 20);
    expect(summary.realizedLoss, 20);
    expect(summary.openBuyQty, 0);
    expect(summary.buyNotional, 200);
    expect(summary.sellNotional, 200);
  });

  test('summariesForChat and totalsForChat roll up all symbols', () {
    final proposals = [
      _fill(
        id: 'b1',
        symbol: 'AAPL',
        side: TradeProposalSide.buy,
        quantity: 1,
        fillPrice: 100,
        chatId: 'c1',
      ),
      _fill(
        id: 's1',
        symbol: 'AAPL',
        side: TradeProposalSide.sell,
        quantity: 1,
        fillPrice: 110,
        realizedPnl: 10,
        chatId: 'c1',
        filledAt: DateTime.utc(2026, 1, 2),
      ),
      _fill(
        id: 's2',
        symbol: 'MSFT',
        side: TradeProposalSide.sell,
        quantity: 1,
        fillPrice: 50,
        realizedPnl: -5,
        chatId: 'c1',
        filledAt: DateTime.utc(2026, 1, 3),
      ),
      _fill(
        id: 'other',
        symbol: 'AAPL',
        side: TradeProposalSide.sell,
        quantity: 1,
        fillPrice: 200,
        realizedPnl: 50,
        chatId: 'c2',
      ),
    ];

    final rows = AgentPnlService.summariesForChat(
      proposals: proposals,
      chatId: 'c1',
    );
    expect(rows.map((r) => r.symbol).toList(), ['MSFT', 'AAPL']);
    expect(rows.first.realizedLoss, 5);
    expect(rows.last.realizedProfit, 10);

    final totals = AgentPnlService.totalsForChat(
      proposals: proposals,
      chatId: 'c1',
    );
    expect(totals.fillCount, 3);
    expect(totals.symbolCount, 2);
    expect(totals.realizedProfit, 10);
    expect(totals.realizedLoss, 5);
    expect(totals.netRealized, 5);
  });

  test('pendingOrdersForChat lists newest confirmable buys/sells', () {
    final proposals = [
      TradeProposal(
        id: 'p1',
        roleId: 'intradayTrading',
        exchangeId: 'practice',
        symbol: 'AAPL',
        side: TradeProposalSide.buy,
        quantity: 2,
        rationale: 'a',
        riskApproved: true,
        status: TradeProposalStatus.pending,
        createdAt: DateTime.utc(2026, 1, 1),
        chatId: 'c1',
      ),
      TradeProposal(
        id: 'p2',
        roleId: 'intradayTrading',
        exchangeId: 'practice',
        symbol: 'MSFT',
        side: TradeProposalSide.sell,
        quantity: 1,
        rationale: 'b',
        riskApproved: false,
        status: TradeProposalStatus.pending,
        createdAt: DateTime.utc(2026, 1, 2),
        chatId: 'c1',
      ),
      TradeProposal(
        id: 'hold',
        roleId: 'intradayTrading',
        exchangeId: 'practice',
        symbol: 'GOOG',
        side: TradeProposalSide.hold,
        quantity: 0,
        rationale: 'c',
        riskApproved: true,
        status: TradeProposalStatus.pending,
        createdAt: DateTime.utc(2026, 1, 3),
        chatId: 'c1',
      ),
      TradeProposal(
        id: 'other',
        roleId: 'intradayTrading',
        exchangeId: 'practice',
        symbol: 'AAPL',
        side: TradeProposalSide.buy,
        quantity: 1,
        rationale: 'd',
        riskApproved: true,
        status: TradeProposalStatus.pending,
        createdAt: DateTime.utc(2026, 1, 4),
        chatId: 'c2',
      ),
      _fill(
        id: 'done',
        symbol: 'AAPL',
        side: TradeProposalSide.buy,
        quantity: 1,
        fillPrice: 10,
        chatId: 'c1',
      ),
    ];

    final pending = AgentPnlService.pendingOrdersForChat(
      proposals: proposals,
      chatId: 'c1',
    );
    expect(pending.map((p) => p.id).toList(), ['p2', 'p1']);

    final formatted = AgentPnlService.formatPendingOrders(
      proposals: proposals,
      chatId: 'c1',
    );
    expect(formatted, contains('Sell 1 MSFT'));
    expect(formatted, contains('needs review'));
    expect(formatted, contains('Buy 2 AAPL'));
    expect(formatted, contains('risk_approved'));
    expect(
      AgentPnlService.formatPendingOrders(proposals: proposals, chatId: 'none'),
      'No pending Confirm trade orders for this chat.',
    );
  });

  test('summaryForRoleSymbol and daily autopilot counters', () {
    final day = DateTime.utc(2026, 3, 10, 12);
    final proposals = [
      _fill(
        id: 'a1',
        symbol: 'MSFT',
        side: TradeProposalSide.buy,
        quantity: 1,
        fillPrice: 50,
        roleId: 'intradayTrading',
        autopilot: true,
        filledAt: day,
      ),
      _fill(
        id: 'a2',
        symbol: 'MSFT',
        side: TradeProposalSide.sell,
        quantity: 1,
        fillPrice: 40,
        realizedPnl: -10,
        roleId: 'intradayTrading',
        autopilot: true,
        filledAt: day,
      ),
      _fill(
        id: 'manual',
        symbol: 'MSFT',
        side: TradeProposalSide.sell,
        quantity: 1,
        fillPrice: 30,
        realizedPnl: -5,
        roleId: 'intradayTrading',
        autopilot: false,
        filledAt: day,
      ),
    ];

    final byRole = AgentPnlService.summaryForRoleSymbol(
      proposals: proposals,
      roleId: 'intradayTrading',
      symbol: 'MSFT',
    );
    expect(byRole.fillCount, 3);
    expect(byRole.realizedLoss, 15);

    expect(
      AgentPnlService.autopilotFillCountForUtcDay(
        proposals: proposals,
        now: day,
      ),
      2,
    );
    expect(
      AgentPnlService.realizedPnlForUtcDay(
        proposals: proposals,
        now: day,
      ),
      -15,
    );
  });
}
