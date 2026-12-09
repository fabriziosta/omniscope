import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/agents/agent_activity_repository.dart';
import 'package:omniscope/data/agents/agent_chat_repository.dart';
import 'package:omniscope/data/agents/agent_role_catalog.dart';
import 'package:omniscope/data/agents/agents_repository.dart';
import 'package:omniscope/data/agents/chat_models.dart';
import 'package:omniscope/data/agents/chat_operation.dart';
import 'package:omniscope/data/agents/genkit/agent_peer_delegation.dart';
import 'package:omniscope/data/agents/trade_proposal_repository.dart';
import 'package:omniscope/data/crypto/crypto_exchange_registry.dart';
import 'package:omniscope/data/portfolio/portfolio_repository.dart';
import 'package:omniscope/data/settings/data_source_settings.dart';
import 'package:omniscope/data/trading/broker_exchange_registry.dart';
import 'package:omniscope/data/trading/trade_executor.dart';
import 'package:omniscope/features/agents/agent_chat_controller.dart';

import 'support/agent_test_harness.dart';
import 'support/fake_genkit_agent_runner.dart';
import 'support/fake_market_data_client.dart';
import 'support/memory_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('agent names and delegate tools', () {
    expect(
      AgentPeerDelegation.agentName('intradayTrading'),
      'omniscope_intradayTrading',
    );
    expect(
      AgentPeerDelegation.delegateToolName('intradayTrading'),
      'delegate_to_omniscope_intradayTrading',
    );
    expect(AgentPeerDelegation.orchestratorName, 'omniscope_orchestrator');
    expect(
      AgentPeerDelegation.tradingNestedPeerRoleIds,
      ['marketResearch', 'portfolioGuide'],
    );
  });

  test('orchestratorPeerRoleIds filters by Operation / activity', () {
    const all = [
      'marketResearch',
      'liveBalanceExplainer',
      'portfolioGuide',
      'intradayTrading',
      'cryptoSpotGuide',
      'marketsLiteracy',
    ];
    expect(
      AgentPeerDelegation.orchestratorPeerRoleIds(
        availableRoleIds: all,
        operation: ChatOperation.investing,
      ),
      ['intradayTrading', 'marketResearch', 'portfolioGuide'],
    );
    expect(
      AgentPeerDelegation.orchestratorPeerRoleIds(
        availableRoleIds: all,
        operation: ChatOperation.opportunitySearch,
      ),
      isNot(contains('marketsLiteracy')),
    );
    expect(
      AgentPeerDelegation.orchestratorPeerRoleIds(
        availableRoleIds: all,
        operation: ChatOperation.tutoring,
        activityRoleId: 'marketsLiteracy',
      ),
      ['marketsLiteracy'],
    );
    expect(
      AgentPeerDelegation.orchestratorPeerRoleIds(
        availableRoleIds: all,
        activityRoleId: 'liveBalanceExplainer',
      ),
      ['liveBalanceExplainer', 'portfolioGuide'],
    );
    expect(
      AgentPeerDelegation.orchestratorPeerRoleIds(
        availableRoleIds: all,
      ),
      all,
    );
  });

  test('hasDelegatedTo detects nested peer tools', () {
    expect(
      AgentPeerDelegation.hasDelegatedTo(
        [
          (
            toolName: AgentPeerDelegation.delegateToolName('marketResearch'),
            output: 'ok',
          ),
        ],
        'marketResearch',
      ),
      isTrue,
    );
    expect(
      AgentPeerDelegation.hasDelegatedTo(const [], 'marketResearch'),
      isFalse,
    );
  });

  test('peerDescription covers trading handoffs', () {
    final trading = AgentPeerDelegation.peerDescription(
      roleId: 'intradayTrading',
      catalogDescription: 'Trade sizing',
    );
    expect(trading, contains('Invest interest'));
    expect(trading, contains('getHistory'));
    expect(trading, contains('Market Research'));
    expect(trading, contains('trade JSON'));
    expect(trading, contains('start investing'));

    final research = AgentPeerDelegation.peerDescription(
      roleId: 'marketResearch',
      catalogDescription: 'Research',
    );
    expect(research, contains('opportunity search'));
    expect(research, contains('pre-buy/sell'));
    expect(research, contains('watch list'));

    final portfolio = AgentPeerDelegation.peerDescription(
      roleId: 'portfolioGuide',
      catalogDescription: 'Allocation',
    );
    expect(portfolio, contains('concentration'));
    expect(portfolio, contains('sell'));
  });

  test('extractDelegatedTradeJson from tool outputs', () {
    final json = AgentPeerDelegation.extractDelegatedTradeJson([
      (
        toolName: AgentPeerDelegation.delegateToolName('intradayTrading'),
        output: {
          'response':
              'Check done.\n```json\n{"ticker":"AAPL","action":"buy",'
              '"quantity":1,"rationale":"ok","risk_approved":true}\n```',
        },
      ),
    ]);
    expect(json?['ticker'], 'AAPL');
    expect(json?['action'], 'buy');
  });

  test('extractAllDelegatedTradeJson collects basket trades', () {
    final maps = AgentPeerDelegation.extractAllDelegatedTradeJson([
      (
        toolName: AgentPeerDelegation.delegateToolName('intradayTrading'),
        output: {
          'response':
              'Sized both.\n'
              '```json\n{"ticker":"SPY","action":"buy","quantity":1,'
              '"rationale":"a","risk_approved":true}\n```\n'
              '```json\n{"ticker":"VEA","action":"buy","quantity":2,'
              '"rationale":"b","risk_approved":true}\n```',
        },
      ),
    ]);
    expect(maps, hasLength(2));
    expect(maps[0]['ticker'], 'SPY');
    expect(maps[1]['ticker'], 'VEA');
  });

  test('extractDelegatedRoleIds preserves first-seen order', () {
    final ids = AgentPeerDelegation.extractDelegatedRoleIds([
      (
        toolName: AgentPeerDelegation.delegateToolName('marketResearch'),
        output: {'response': 'brief'},
      ),
      (
        toolName: AgentPeerDelegation.delegateToolName('intradayTrading'),
        output: {'response': 'trade'},
      ),
      (
        toolName: AgentPeerDelegation.delegateToolName('marketResearch'),
        output: {'response': 'again'},
      ),
      (
        toolName: 'getQuotes',
        output: {'ok': true},
      ),
    ]);
    expect(ids, ['marketResearch', 'intradayTrading']);
    expect(
      AgentPeerDelegation.chatMetaLabel('marketResearch'),
      'Market Research',
    );
    expect(
      AgentPeerDelegation.chatMetaLabel('cryptoSpotGuide'),
      'Crypto Spot',
    );
    expect(
      AgentPeerDelegation.chatMetaLabel('marketsLiteracy'),
      'Markets Literacy',
    );
    expect(AgentPeerDelegation.chatMetaLabel('orchestrator'), 'Orchestrator');
  });

  test('controller upserts multiple proposals from trade JSON list', () async {
    final store = await memoryConfig();
    final roles = await AgentRoleCatalog.load();
    final agents = AgentsRepository(store: store, roleCatalog: roles);
    await agents.load(roleCatalog: roles);
    final chats = AgentChatRepository(store: store);
    await chats.load();
    final proposals = TradeProposalRepository(store: store);
    await proposals.load();
    final activity = AgentActivityRepository(store: store);
    await activity.load();
    final dataSources = DataSourceSettings(store: store);
    await dataSources.load();
    final portfolio = PortfolioRepository(store: store);
    await portfolio.load();
    final marketData = FakeMarketDataClient();
    final tradeExecutor = RoutingTradeExecutor(
      cryptoRegistry: const CryptoExchangeRegistry([]),
      brokerRegistry: BrokerExchangeRegistry.empty,
      dataSources: dataSources,
      portfolio: portfolio,
      marketData: marketData,
    );

    final harness = await buildAgentChatController(
      store: store,
      agents: agents,
      chats: chats,
      marketData: marketData,
      tradeExecutor: tradeExecutor,
      proposals: proposals,
      activity: activity,
      cryptoRegistry: const CryptoExchangeRegistry([]),
      dataSources: dataSources,
      portfolio: portfolio,
      agentRunner: fakeGenkitAgentRunner(
        reply: 'Basket sized.',
        delegatedTradeJsonListFor: (_) => [
          {
            'ticker': 'SPY',
            'action': 'buy',
            'quantity': 1,
            'rationale': 'broad',
            'risk_approved': true,
          },
          {
            'ticker': 'AGG',
            'action': 'buy',
            'quantity': 2,
            'rationale': 'bonds',
            'risk_approved': true,
          },
        ],
      ),
    );

    final result = await harness.controller.sendStarter(
      roleId: 'intradayTrading',
      symbol: 'SPY',
    );
    expect(result, isA<AgentChatSendOk>());
    final ok = result as AgentChatSendOk;
    expect(ok.proposals, hasLength(2));
    expect(
      ok.proposals.map((p) => p.symbol).toList(),
      ['SPY', 'AGG'],
    );
    expect(
      proposals.proposals.map((p) => p.symbol),
      unorderedEquals(['SPY', 'AGG']),
    );
    final assistant = chats.threads.single.messages
        .where((m) => m.role == AgentChatRole.assistant)
        .single;
    expect(assistant.proposalIds, hasLength(2));
  });

  test('controller upserts proposal from delegated trade JSON', () async {
    final store = await memoryConfig();
    final roles = await AgentRoleCatalog.load();
    final agents = AgentsRepository(store: store, roleCatalog: roles);
    await agents.load(roleCatalog: roles);
    final chats = AgentChatRepository(store: store);
    await chats.load();
    final proposals = TradeProposalRepository(store: store);
    await proposals.load();
    final activity = AgentActivityRepository(store: store);
    await activity.load();
    final dataSources = DataSourceSettings(store: store);
    await dataSources.load();
    final portfolio = PortfolioRepository(store: store);
    await portfolio.load();
    final marketData = FakeMarketDataClient();
    final tradeExecutor = RoutingTradeExecutor(
      cryptoRegistry: const CryptoExchangeRegistry([]),
      brokerRegistry: BrokerExchangeRegistry.empty,
      dataSources: dataSources,
      portfolio: portfolio,
      marketData: marketData,
    );

    final harness = await buildAgentChatController(
      store: store,
      agents: agents,
      chats: chats,
      marketData: marketData,
      tradeExecutor: tradeExecutor,
      proposals: proposals,
      activity: activity,
      cryptoRegistry: const CryptoExchangeRegistry([]),
      dataSources: dataSources,
      portfolio: portfolio,
      agentRunner: fakeGenkitAgentRunner(
        reply: 'Delegated trade check complete.',
        delegatedTradeJsonFor: (_) => {
          'ticker': 'AAPL',
          'action': 'buy',
          'quantity': 1,
          'rationale': 'test',
          'risk_approved': true,
        },
      ),
    );

    final result = await harness.controller.sendStarter(
      roleId: 'marketResearch',
      symbol: 'AAPL',
    );
    expect(result, isA<dynamic>());
    expect(proposals.proposals, isNotEmpty);
    expect(proposals.proposals.first.symbol, 'AAPL');
    expect(proposals.proposals.first.roleId, 'intradayTrading');
  });
}
