import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/agents/agent_trade_guardrails.dart';
import 'package:omniscope/data/agents/genkit/agent_peer_delegation.dart';
import 'package:omniscope/data/agents/trade_proposal.dart';

TradeProposal _buy({
  bool riskApproved = true,
  String symbol = 'AAPL',
  double quantity = 1,
}) {
  return TradeProposal(
    id: 'g1',
    roleId: 'intradayTrading',
    exchangeId: 'practice',
    symbol: symbol,
    side: TradeProposalSide.buy,
    quantity: quantity,
    rationale: 'test',
    riskApproved: riskApproved,
    status: TradeProposalStatus.pending,
    createdAt: DateTime.utc(2026, 1, 1),
    chatId: 'c1',
  );
}

void main() {
  group('AgentTradeGuardrails', () {
    test('clears risk when Market Research handoff is missing', () {
      final warnings = AgentTradeGuardrails.softRiskWarnings(
        proposal: _buy(),
        mandateAllowsSymbol: true,
        mandateUniverseLabel: 'Equities & crypto',
        toolOutputs: [
          (
            toolName: AgentPeerDelegation.delegateToolName('intradayTrading'),
            output: {'response': 'ok'},
          ),
        ],
        tradeJsonFromDelegation: true,
        practiceCash: 10000,
        quotePrice: 100,
      );
      expect(
        warnings.any((w) => w.contains('Missing Market Research')),
        isTrue,
      );
      final cleared = AgentTradeGuardrails.applySoftWarnings(_buy(), warnings);
      expect(cleared.riskApproved, isFalse);
    });

    test('keeps risk when top-level MR + delegation + cash ok', () {
      final warnings = AgentTradeGuardrails.softRiskWarnings(
        proposal: _buy(),
        mandateAllowsSymbol: true,
        mandateUniverseLabel: 'Equities & crypto',
        toolOutputs: [
          (
            toolName: AgentPeerDelegation.delegateToolName('marketResearch'),
            output: {'response': 'thesis'},
          ),
          (
            toolName: AgentPeerDelegation.delegateToolName('intradayTrading'),
            output: {'response': 'ok'},
          ),
        ],
        tradeJsonFromDelegation: true,
        practiceCash: 10000,
        quotePrice: 100,
      );
      expect(warnings, isEmpty);
    });

    test('clears risk for orchestrator-invented trade JSON', () {
      final warnings = AgentTradeGuardrails.softRiskWarnings(
        proposal: _buy(),
        mandateAllowsSymbol: true,
        mandateUniverseLabel: 'Equities & crypto',
        toolOutputs: [
          (
            toolName: AgentPeerDelegation.delegateToolName('marketResearch'),
            output: {'response': 'thesis'},
          ),
        ],
        tradeJsonFromDelegation: false,
        practiceCash: 10000,
        quotePrice: 100,
      );
      expect(
        warnings.any((w) => w.contains('orchestrator-invented')),
        isTrue,
      );
    });

    test('clears risk outside Mandate universe', () {
      final warnings = AgentTradeGuardrails.softRiskWarnings(
        proposal: _buy(symbol: 'BTC_USD'),
        mandateAllowsSymbol: false,
        mandateUniverseLabel: 'Equities',
        toolOutputs: [
          (
            toolName: AgentPeerDelegation.delegateToolName('marketResearch'),
            output: {'response': 'thesis'},
          ),
        ],
        tradeJsonFromDelegation: true,
        practiceCash: 10000,
        quotePrice: 100,
      );
      expect(warnings.any((w) => w.contains('outside Mandate')), isTrue);
    });

    test('clears risk when buy quote is missing', () {
      final warnings = AgentTradeGuardrails.softRiskWarnings(
        proposal: _buy(),
        mandateAllowsSymbol: true,
        mandateUniverseLabel: 'Equities & crypto',
        toolOutputs: [
          (
            toolName: AgentPeerDelegation.delegateToolName('marketResearch'),
            output: {'response': 'thesis'},
          ),
        ],
        tradeJsonFromDelegation: true,
        practiceCash: 10000,
        quotePrice: null,
      );
      expect(warnings.any((w) => w.contains('no usable quote')), isTrue);
    });

    test('tradeMapKey matches proposalKey', () {
      expect(
        AgentTradeGuardrails.tradeMapKey({
          'ticker': 'aapl',
          'action': 'buy',
        }),
        AgentTradeGuardrails.proposalKey(_buy()),
      );
    });
  });
}
