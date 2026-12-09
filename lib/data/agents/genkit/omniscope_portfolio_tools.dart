import 'package:genkit/genkit.dart';

import '../../venues/data_source_operations.dart';
import '../agent_pnl_service.dart';
import '../agent_position_sizing.dart';
import '../agent_trade_journal.dart';
import '../market_context_builder.dart';
import 'agent_tool_registry.dart';
import 'omniscope_agent_tool_helpers.dart';
import 'omniscope_agent_tools.dart';

/// Registers practice, live, mandate, invest-interest read, and P&L tools.
List<Tool<dynamic, dynamic>> defineOmniscopePortfolioTools(
  Genkit ai,
  OmniscopeAgentToolDeps deps,
) {
  final builder = MarketContextBuilder(deps.marketData);
  final inputSchema = OmniscopeAgentToolHelpers.symbolInput;

  final getPracticePortfolio = ai.defineTool(
    name: 'getPracticePortfolio',
    description:
        'Read a named portfolio book\'s cash and holdings. Optional '
        'input: {"symbol":"AAPL"} and/or {"portfolioId":"practice"}. '
        'Defaults to this chat\'s Autopilot portfolio when it is a Practice '
        'book, else the primary Practice book.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final map = OmniscopeAgentToolHelpers.asMap(input);
      final requested = (map['portfolioId'] as String?)?.trim();
      final preferred = deps.preferredPortfolioId?.trim();
      final portfolioId = (requested != null && requested.isNotEmpty)
          ? requested
          : (preferred != null &&
                  preferred.isNotEmpty &&
                  deps.practiceFor?.call(preferred) != null
              ? preferred
              : 'practice');
      final state = deps.practiceFor?.call(portfolioId) ??
          (portfolioId == 'practice' ? deps.practice : null);
      if (state == null) {
        return .response('Practice portfolio is not available.');
      }
      final hint = (map['symbol'] as String?)?.trim().toUpperCase() ??
          deps.symbolHint;
      Map<String, double>? lastPrices;
      final quoteSymbols = <String>{
        for (final h in state.holdings) h.symbol,
        if (hint != null && hint.trim().isNotEmpty) hint.trim().toUpperCase(),
      };
      if (quoteSymbols.isNotEmpty) {
        try {
          final quotes =
              await deps.marketData.getQuotes(quoteSymbols.toList());
          lastPrices = {for (final q in quotes) q.symbol: q.price};
        } catch (_) {}
      }
      final displayName =
          deps.practiceDisplayNameFor?.call(portfolioId) ?? 'Practice';
      final text = builder.buildPracticePortfolioContext(
        state: state,
        portfolioId: portfolioId,
        displayName: displayName,
        symbolHint: hint,
        listAllHoldings: true,
        lastPrices: lastPrices,
      );
      return .response(text ?? 'Practice portfolio is empty.');
    },
  );

  final getLiveBalances = ai.defineTool(
    name: 'getLiveBalances',
    description:
        'Fetch live exchange balances when credentials allow. Optional '
        'input: {"symbol":"BTC"} to focus an asset.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final client = deps.liveVenue;
      if (client == null || !client.canFetchPortfolio) {
        return .response(
          'No live exchange with portfolio credentials is available. '
          'Ask the user to connect under Settings → Data sources.',
        );
      }
      final map = OmniscopeAgentToolHelpers.asMap(input);
      final hint = (map['symbol'] as String?)?.trim().toUpperCase() ??
          deps.symbolHint;
      final text = await builder.buildLiveExchangeContext(
        client: client,
        symbolHint: hint,
        listAllBalances: true,
      );
      return .response(
        text ?? 'Could not load live balances for ${client.displayName}.',
      );
    },
  );

  final getInvestInterest = ai.defineTool(
    name: 'getInvestInterest',
    description:
        'Read the user Invest interest list — symbols they want agents '
        'to consider for investing. No input required.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final symbols = [
        for (final s in deps.investInterestSymbols)
          if (s.trim().isNotEmpty) s.trim().toUpperCase(),
      ];
      if (symbols.isEmpty) {
        return .response(
          'Invest interest list is empty. Propose changes with '
          'proposeInvestInterestDiff (user taps Confirm under the '
          'proposal card in chat), or the user can add symbols under '
          'Markets → Invest interest.',
        );
      }
      return .response('Invest interest: ${symbols.join(', ')}');
    },
  );

  final getMandate = ai.defineTool(
    name: 'getMandate',
    description:
        'Read the user Investment Mandate (goal, horizon, universe, '
        'max symbols, risk rails, preferred cadence). No input required. '
        'Always respect these constraints.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final mandate = deps.mandate;
      if (mandate == null) {
        return .response(
          'Mandate is not available. Assume goal=learn, '
          'universe=both, maxSymbols=20.',
        );
      }
      return .response(mandate.toAgentSummary());
    },
  );

  final getPortfolioDiversification = ai.defineTool(
    name: 'getPortfolioDiversification',
    description:
        'Read diversification caps for a portfolio (max single-position %, '
        'min cash %, max holdings). Optional input: '
        '{"portfolioId":"practice"} or a live venue id. Defaults to this '
        'chat\'s Autopilot portfolio or practice. Always size buys/sells '
        'within these caps.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final resolve = deps.diversificationForPortfolio;
      if (resolve == null) {
        return .response(
          'Diversification settings are not available. Assume '
          'maxSinglePosition=25%, minCash=5%, maxHoldings=15.',
        );
      }
      final map = OmniscopeAgentToolHelpers.asMap(input);
      final requested = (map['portfolioId'] as String?)?.trim();
      final portfolioId = (requested != null && requested.isNotEmpty)
          ? requested
          : (deps.preferredPortfolioId?.trim().isNotEmpty == true
              ? deps.preferredPortfolioId!.trim()
              : 'practice');
      final settings = resolve(portfolioId);
      return .response(settings.toAgentSummary(portfolioId: portfolioId));
    },
  );

  final getAgentPnl = ai.defineTool(
    name: AgentToolIds.getAgentPnl,
    description:
        'Read realized (and mark-to-market unrealized when open qty) '
        'profit/loss for agent fills on a symbol. '
        'Input: {"symbol":"AAPL"} for this chat, or '
        '{"symbol":"AAPL","roleId":"intradayTrading"} for a specialty '
        'lifetime rollup. In-app agent fill P&L — not a substitute for '
        'the venue\'s official brokerage statement.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final map = OmniscopeAgentToolHelpers.asMap(input);
      final symbols = OmniscopeAgentToolHelpers.readSymbols(input);
      final symbol = symbols.isNotEmpty
          ? symbols.first
          : (map['symbol'] as String? ?? '').trim().toUpperCase();
      if (symbol.isEmpty) {
        return .response('Provide a symbol, e.g. {"symbol":"AAPL"}.');
      }
      final roleId = (map['roleId'] as String? ?? '').trim();
      AgentPnlSummary summary;
      if (roleId.isNotEmpty) {
        summary = AgentPnlService.summaryForRoleSymbol(
          proposals: deps.tradeProposals,
          roleId: roleId,
          symbol: symbol,
        );
      } else {
        final chatId = deps.chatId?.trim() ?? '';
        if (chatId.isEmpty) {
          return .response(
            'No chat context. Pass roleId for a specialty rollup, '
            'e.g. {"symbol":"$symbol","roleId":"intradayTrading"}.',
          );
        }
        summary = AgentPnlService.summaryForChatSymbol(
          proposals: deps.tradeProposals,
          chatId: chatId,
          symbol: symbol,
        );
      }
      if (!summary.hasActivity) {
        return .response(
          'No executed agent fills for $symbol'
          '${roleId.isNotEmpty ? ' ($roleId)' : ' in this chat'}.',
        );
      }
      if (summary.openBuyQty > 0) {
        summary = await AgentPnlService.withUnrealized(
          summary: summary,
          proposals: deps.tradeProposals,
          marketData: deps.marketData,
          chatId: roleId.isEmpty ? deps.chatId : null,
          roleId: roleId.isEmpty ? null : roleId,
        );
      }
      return .response(
        '${summary.toPlainLine()} '
        '(buy notional ${summary.buyNotional.toStringAsFixed(2)}, '
        'sell notional ${summary.sellNotional.toStringAsFixed(2)}, '
        '${summary.fillCount} fills). Do not invent fills beyond this.',
      );
    },
  );

  final getTradeJournal = ai.defineTool(
    name: AgentToolIds.getTradeJournal,
    description:
        'Recent executed agent fills for this chat (action, qty, fill, '
        'rationale snippet, realized P&L when known). '
        'Input: {} or {"symbol":"AAPL"} and optional {"limit":12}.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final chatId = deps.chatId?.trim() ?? '';
      if (chatId.isEmpty) {
        return .response('No chat context for trade journal.');
      }
      final map = OmniscopeAgentToolHelpers.asMap(input);
      final symbols = OmniscopeAgentToolHelpers.readSymbols(input);
      final symbol = symbols.isNotEmpty
          ? symbols.first
          : (map['symbol'] as String? ?? '').trim().toUpperCase();
      final limitRaw = map['limit'];
      final limit = limitRaw is num
          ? limitRaw.toInt()
          : int.tryParse(limitRaw?.toString() ?? '') ??
              AgentTradeJournal.maxDefaultEntries;
      return .response(
        AgentTradeJournal.format(
          proposals: deps.tradeProposals,
          chatId: chatId,
          symbol: symbol.isEmpty ? null : symbol,
          limit: limit,
        ),
      );
    },
  );

  final sizePosition = ai.defineTool(
    name: AgentToolIds.sizePosition,
    description:
        'Suggest a buy/sell quantity from Practice cash/holdings, quote, '
        'optional risk_pct + stop_distance, and Mandate max notional. '
        'Does not place an order. Input: '
        '{"symbol":"AAPL","side":"buy","risk_pct":1,"stop_distance":2} '
        'or {"symbol":"BTC_USD","side":"buy","max_notional":250}.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final map = OmniscopeAgentToolHelpers.asMap(input);
      final symbols = OmniscopeAgentToolHelpers.readSymbols(input);
      final symbol = symbols.isNotEmpty
          ? symbols.first
          : (map['symbol'] as String? ?? '').trim().toUpperCase();
      if (symbol.isEmpty) {
        return .response('Provide symbol.');
      }
      final side = (map['side'] ?? map['action'] ?? 'buy')
          .toString()
          .trim()
          .toLowerCase();
      final riskPct = _readDouble(map['risk_pct'] ?? map['riskPct']);
      final stopDistance =
          _readDouble(map['stop_distance'] ?? map['stopDistance']);
      final maxNotional =
          _readDouble(map['max_notional'] ?? map['maxNotional']);
      try {
        final quotes = await deps.marketData.getQuotes([symbol]);
        if (quotes.isEmpty || quotes.first.price <= 0) {
          return .response('No usable quote for $symbol.');
        }
        final preferred = deps.preferredPortfolioId?.trim();
        final practice = (preferred != null &&
                preferred.isNotEmpty &&
                deps.practiceFor?.call(preferred) != null)
            ? deps.practiceFor!(preferred)
            : deps.practice;
        final suggestion = AgentPositionSizing.suggest(
          symbol: symbol,
          side: side,
          price: quotes.first.price,
          practice: practice,
          mandate: deps.mandate,
          riskPct: riskPct,
          stopDistance: stopDistance,
          maxNotionalOverride: maxNotional,
        );
        if (suggestion == null) {
          return .response(
            'Could not size position (need side buy|sell and a valid price).',
          );
        }
        return .response(suggestion.toPlainLine());
      } catch (e) {
        return .response('sizePosition failed: $e');
      }
    },
  );

  final getPendingOrders = ai.defineTool(
    name: AgentToolIds.getPendingOrders,
    description:
        'List pending Confirm / deferred trade proposals for this chat '
        '(symbol, side, qty, risk flag, defer_to_schedule, created time). '
        'In-app Confirm queue only — not exchange resting limit orders. '
        'Input: {} or optional {"limit":8}.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final chatId = deps.chatId?.trim() ?? '';
      if (chatId.isEmpty) {
        return .response('No chat context for pending orders.');
      }
      final map = OmniscopeAgentToolHelpers.asMap(input);
      final limitRaw = map['limit'];
      final limit = limitRaw is num
          ? limitRaw.toInt()
          : int.tryParse(limitRaw?.toString() ?? '') ?? 8;
      return .response(
        AgentPnlService.formatPendingOrders(
          proposals: deps.tradeProposals,
          chatId: chatId,
          maxLines: limit,
        ),
      );
    },
  );

  final getDataSourceOperations = ai.defineTool(
    name: AgentToolIds.getDataSourceOperations,
    description:
        'List in-app operations per market provider, Practice book, and '
        'live venue (quotes, live balances, market buy/sell, schedule '
        'buy/sell recheck). Fills only target this chat\'s Autopilot '
        'portfolio (Practice by default). Practice books always allow '
        'market buy/sell without live credentials. Call before assuming a '
        'fill path is available. No input required. Do not invent '
        'operations not listed.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final resolve = deps.getDataSourceOperations;
      if (resolve == null) {
        return .response(
          'Data source operations are not available this turn. '
          'Practice market buy/sell (and schedule recheck when Schedule is '
          'on for an Investing chat) remain available without live venues.',
        );
      }
      return .response(
        DataSourceOperationsCatalog.toAgentSummary(resolve()),
      );
    },
  );

  return [
    getPracticePortfolio,
    getLiveBalances,
    getInvestInterest,
    getMandate,
    getPortfolioDiversification,
    getAgentPnl,
    getTradeJournal,
    getPendingOrders,
    sizePosition,
    getDataSourceOperations,
  ];
}

double? _readDouble(Object? raw) {
  if (raw is num) return raw.toDouble();
  return double.tryParse(raw?.toString() ?? '');
}
