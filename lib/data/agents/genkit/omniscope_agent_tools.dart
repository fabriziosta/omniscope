import 'package:genkit/genkit.dart';

import '../../market/market_data_client.dart';
import '../../portfolio/models.dart';
import '../../portfolio/portfolio_diversification_settings.dart';
import '../../settings/mandate_settings.dart';
import '../../venues/data_source_operations.dart';
import '../../venues/live_venue_capabilities.dart';
import '../agent_memory.dart';
import '../chat_models.dart';
import '../chat_operation.dart';
import '../models.dart';
import '../trade_proposal.dart';
import 'agent_tool_registry.dart';
import 'omniscope_fleet_tools.dart';
import 'omniscope_market_tools.dart';
import 'omniscope_memory_tools.dart';
import 'omniscope_portfolio_tools.dart';
import 'omniscope_proposal_tools.dart';

/// Resolve in-app data-source / portfolio operations for this turn.
typedef GetDataSourceOperationsFn = List<DataSourceOperationsSnapshot>
    Function();

/// Callback that creates a pending Confirm-gated Invest interest proposal.
typedef ProposeInvestInterestFn = Future<String> Function({
  required List<String> add,
  required List<String> remove,
  List<String>? setSymbols,
  required String rationale,
});

/// Store a short shared memory fact (applies immediately).
typedef RememberFactFn = Future<AgentMemoryFact?> Function(
  String text, {
  List<String> tags,
});

/// Remove a shared memory fact by id or matching text.
typedef ForgetFactFn = Future<bool> Function(String idOrText);

/// Live read of shared memory (optional query / symbol / limit).
typedef QueryAgentMemoryFn = String Function({
  String? query,
  String? symbol,
  int? limit,
});

/// Compact fleet / Autopilot / Schedule status (no sibling transcripts).
typedef GetAgentFleetStatusFn = String Function();

/// Pin symbols onto this chat's focus list (applies immediately).
///
/// Returns the resulting focus list plus any exclusivity conflicts.
typedef PinChatSymbolsFn = Future<FocusSymbolPinResult> Function(
  List<String> symbols,
);

/// Unpin symbols from this chat's focus list (applies immediately).
typedef UnpinChatSymbolsFn = Future<List<String>> Function(
  List<String> symbols,
);

/// Dependencies closed over by Genkit tools for one chat turn.
class OmniscopeAgentToolDeps {
  const OmniscopeAgentToolDeps({
    required this.marketData,
    this.practice,
    this.practiceFor,
    this.practiceDisplayNameFor,
    this.liveVenue,
    this.symbolHint,
    this.investInterestSymbols = const [],
    this.focusSymbols = const [],
    this.mandate,
    this.diversificationForPortfolio,
    this.preferredPortfolioId,
    this.answerMood = AgentAnswerMood.plain,
    this.answerMoodNote,
    this.autopilotEnabled = false,
    this.memoryEnabled = true,
    this.memorySummary,
    this.queryAgentMemory,
    this.rememberFact,
    this.forgetFact,
    this.getFleetStatus,
    this.pinChatSymbols,
    this.unpinChatSymbols,
    this.proposeInvestInterest,
    this.getDataSourceOperations,
    this.tradeProposals = const [],
    this.chatId,
    this.chatOperation = ChatOperation.unset,
    this.activityRoleId,
    this.preferredPortfolioDisplayName,
    this.contextSummary,
    this.pendingOrdersSummary,
  });

  final MarketDataClient marketData;

  /// Preferred / default practice book state for this turn (legacy).
  final PortfolioState? practice;

  /// Resolve a practice book by id (multi-practice).
  final PortfolioState? Function(String portfolioId)? practiceFor;

  /// Display name for a practice book id.
  final String Function(String portfolioId)? practiceDisplayNameFor;
  final LiveVenueCapabilities? liveVenue;
  final String? symbolHint;

  /// User's Markets → Invest interest symbols for this turn.
  final List<String> investInterestSymbols;

  /// This chat's focus symbols (investigated / traded in-thread).
  final List<String> focusSymbols;

  /// This chat's investment policy (goal, universe, risk rails).
  final ChatMandate? mandate;

  /// Resolve diversification caps for a portfolio id (practice / venue).
  final PortfolioDiversificationSettings Function(String portfolioId)?
      diversificationForPortfolio;

  /// Preferred Autopilot / Confirm portfolio id for this chat when known.
  final String? preferredPortfolioId;

  /// Per-chat answer mood (delivery style).
  final AgentAnswerMood answerMood;

  /// Optional short style note from per-chat Agent settings.
  final String? answerMoodNote;

  /// Per-chat Autopilot (add-only Invest interest + trades).
  final bool autopilotEnabled;

  /// Per-chat Memory (shared facts read/write).
  final bool memoryEnabled;

  /// Compact shared-memory summary for system prompts (when Memory on).
  final String? memorySummary;

  /// Live memory read for [getAgentMemory] (avoids stale turn snapshot).
  final QueryAgentMemoryFn? queryAgentMemory;

  /// When set with [memoryEnabled], [rememberFact] tool persists a fact.
  final RememberFactFn? rememberFact;

  /// When set with [memoryEnabled], [forgetFact] tool removes a fact.
  final ForgetFactFn? forgetFact;

  /// When set, [getAgentFleetStatus] returns Autopilot / Schedule / rails.
  final GetAgentFleetStatusFn? getFleetStatus;

  /// When set, [pinChatSymbols] tool appends to this chat's focus list.
  final PinChatSymbolsFn? pinChatSymbols;

  /// When set, [unpinChatSymbols] tool removes from this chat's focus list.
  final UnpinChatSymbolsFn? unpinChatSymbols;

  /// When set, [proposeInvestInterestDiff] creates a pending proposal.
  final ProposeInvestInterestFn? proposeInvestInterest;

  /// When set, [getDataSourceOperations] returns in-app ops per source.
  final GetDataSourceOperationsFn? getDataSourceOperations;

  /// Executed/pending trade proposals for read-only P&L tools.
  final List<TradeProposal> tradeProposals;

  /// Current chat id (for chat-scoped P&L).
  final String? chatId;

  /// Persisted chat Operation (drives orchestrator peer ACL + preamble).
  final ChatOperation chatOperation;

  /// Starter / Schedule requested specialty for this turn (optional).
  final String? activityRoleId;

  /// Human label for [preferredPortfolioId] (Autopilot / Confirm target).
  final String? preferredPortfolioDisplayName;

  /// Compacted earlier-chat digest (outside LLM window / past 100 messages).
  final String? contextSummary;

  /// Short pending Confirm order lines for this chat (system preamble).
  final String? pendingOrdersSummary;
}

/// Registers market / portfolio tools on [ai] for the given [deps].
class OmniscopeAgentTools {
  OmniscopeAgentTools._();

  static List<Tool<dynamic, dynamic>> defineAll(
    Genkit ai,
    OmniscopeAgentToolDeps deps,
  ) {
    return [
      ...defineOmniscopeMarketTools(ai, deps),
      ...defineOmniscopePortfolioTools(ai, deps),
      ...defineOmniscopeProposalTools(ai, deps),
      ...defineOmniscopeFleetTools(ai, deps),
      ...defineOmniscopeMemoryTools(ai, deps),
    ];
  }

  static List<Tool<dynamic, dynamic>> forRole({
    required Genkit ai,
    required String roleId,
    required OmniscopeAgentToolDeps deps,
  }) {
    final all = defineAll(ai, deps);
    final byName = {for (final t in all) t.name: t};
    final names = AgentToolRegistry.toolIdsForRole(
      roleId,
      memoryEnabled: deps.memoryEnabled,
    );
    return [for (final n in names) if (byName[n] != null) byName[n]!];
  }
}
