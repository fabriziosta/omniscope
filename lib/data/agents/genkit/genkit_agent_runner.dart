import 'dart:convert';

import 'package:genkit/experimental.dart';
import 'package:genkit/genkit.dart';
import 'package:genkit_middleware/agents.dart';
import 'package:http/http.dart' as http;

import '../../../core/lru_map.dart';
import '../agent_role_prompts.dart';
import '../agent_trade_guardrails.dart';
import '../chat_models.dart';
import '../llm_model_router.dart';
import '../llm_runtime_settings.dart';
import '../models.dart';
import '../trade_proposal.dart';
import 'agent_peer_delegation.dart';
import 'genkit_runtime_factory.dart';
import 'omniscope_agent_tools.dart';

/// Result of one in-process Genkit chat turn.
class GenkitAgentTurnResult {
  GenkitAgentTurnResult({
    required this.reply,
    Map<String, dynamic>? delegatedTradeJson,
    List<Map<String, dynamic>>? delegatedTradeJsonList,
    this.delegatedTradeRoleId,
    this.delegatedRoleIds = const [],
    this.toolOutputs = const [],
    this.acceptedTradeJsonFromDelegation = false,
    Set<String>? tradeJsonKeysFromDelegation,
  })  : delegatedTradeJsonList = _normalizeTradeJsonList(
          list: delegatedTradeJsonList,
          single: delegatedTradeJson,
        ),
        tradeJsonKeysFromDelegation = Set<String>.unmodifiable(
          tradeJsonKeysFromDelegation ?? const <String>{},
        );

  static List<Map<String, dynamic>> _normalizeTradeJsonList({
    List<Map<String, dynamic>>? list,
    Map<String, dynamic>? single,
  }) {
    if (list != null && list.isNotEmpty) {
      return List<Map<String, dynamic>>.unmodifiable(list);
    }
    if (single != null) {
      return List<Map<String, dynamic>>.unmodifiable([single]);
    }
    return const [];
  }

  /// Orchestrator final text (user-visible).
  final String reply;

  /// All trade JSON maps from trading delegation and/or the final reply.
  final List<Map<String, dynamic>> delegatedTradeJsonList;

  /// First trade JSON (legacy single-proposal callers).
  Map<String, dynamic>? get delegatedTradeJson =>
      delegatedTradeJsonList.isEmpty ? null : delegatedTradeJsonList.first;

  /// Role that produced trade JSON (usually `intradayTrading`).
  final String? delegatedTradeRoleId;

  /// Specialty role ids the `agents()` middleware delegated to this turn.
  ///
  /// Empty when the orchestrator answered without calling a specialty.
  final List<String> delegatedRoleIds;

  /// Raw Genkit tool outputs (delegation + specialty tools) for strategy gates.
  final List<({String toolName, Object? output})> toolOutputs;

  /// True when at least one trade JSON came from intradayTrading tool output.
  final bool acceptedTradeJsonFromDelegation;

  /// `symbol|side` keys sourced from trading delegation (not reply-invented).
  final Set<String> tradeJsonKeysFromDelegation;
}

/// Specialty role registered for orchestrator delegation.
class GenkitSpecialtySpec {
  const GenkitSpecialtySpec({
    required this.roleId,
    required this.description,
    required this.workload,
    this.modelIdOverride,
  });

  final String roleId;
  final String description;
  final AgentWorkload workload;
  final String? modelIdOverride;
}

/// Optional test hook that replaces the real Genkit turn.
typedef GenkitAgentTurnOverride = Future<GenkitAgentTurnResult> Function({
  required LlmResolvedEndpoint endpoint,
  required List<AgentChatMessage> messages,
  OmniscopeAgentToolDeps? toolDeps,
  List<GenkitSpecialtySpec> specialties,
  LlmRuntimeSettings? runtime,
});

/// Runs Omniscope chat turns through an in-process orchestrator + specialists.
class GenkitAgentRunner {
  GenkitAgentRunner({http.Client? httpClient, this.turnOverride})
    : _factory = GenkitRuntimeFactory(httpClient: httpClient);

  final GenkitRuntimeFactory _factory;

  /// Cap in-memory Genkit graphs (orchestrator + specialties). Keys change often
  /// as toolDeps / holdings / proposals change; without a cap the map grows
  /// unbounded for the process lifetime.
  static const int maxAgentGraphCacheEntries = 4;

  final LruMap<String, _GenkitAgentGraph> _agentGraphs = LruMap(
    maxEntries: maxAgentGraphCacheEntries,
  );

  /// Max prior user/assistant messages sent to the LLM (persistence may keep more).
  static const int maxLlmHistoryMessages = 24;

  /// History messages forwarded to nested trading peers (thesis / sizing).
  static const int nestedDelegationHistoryLength = 4;

  /// When set (tests), skips Genkit and returns this function's result.
  final GenkitAgentTurnOverride? turnOverride;

  void dispose() => _factory.dispose();

  /// Completes one assistant turn via `omniscope_orchestrator`.
  ///
  /// [specialties] are enabled catalog roles registered as sub-agents on the
  /// same Genkit instance (in-process `agents()` middleware — no HTTP).
  Future<GenkitAgentTurnResult> complete({
    required LlmResolvedEndpoint endpoint,
    required List<AgentChatMessage> messages,
    OmniscopeAgentToolDeps? toolDeps,
    List<GenkitSpecialtySpec> specialties = const [],
    LlmRuntimeSettings? runtime,
  }) async {
    final override = turnOverride;
    if (override != null) {
      return override(
        endpoint: endpoint,
        messages: messages,
        toolDeps: toolDeps,
        specialties: specialties,
        runtime: runtime,
      );
    }

    if (toolDeps == null) {
      throw GenkitAgentException(
        'Agent tools require market data. Restart the chat and try again.',
      );
    }

    final usable = messages
        .where((m) => m.role != AgentChatRole.system)
        .where((m) => m.content.trim().isNotEmpty)
        .toList(growable: false);
    if (usable.isEmpty) {
      throw GenkitAgentException('Nothing to send to the agent.');
    }

    final last = usable.last;
    if (last.role != AgentChatRole.user) {
      throw GenkitAgentException('Last message must be from the user.');
    }

    // Sliding window for the LLM only — UI persistence may keep more.
    final windowed = usable.length <= maxLlmHistoryMessages + 1
        ? usable
        : usable.sublist(usable.length - (maxLlmHistoryMessages + 1));
    final prior = windowed.sublist(0, windowed.length - 1);
    final graphKey = _agentGraphCacheKey(
      endpoint: endpoint,
      specialties: specialties,
      runtime: runtime,
      toolDeps: toolDeps,
    );
    final cachedGraph = _agentGraphs[graphKey];
    final Agent<void> agent;
    if (cachedGraph != null) {
      agent = cachedGraph.orchestrator;
    } else {
      final built = _factory.create(endpoint);
      final ai = built.ai;
      final primaryModel = built.model;

      final peerNames = <String>[];
      final enabledRoleIds = {for (final s in specialties) s.roleId};
      final orchestratorPeerIds = AgentPeerDelegation.orchestratorPeerRoleIds(
        availableRoleIds: enabledRoleIds,
        operation: toolDeps.chatOperation,
        activityRoleId: toolDeps.activityRoleId,
      );
      final orchestratorPeerIdSet = orchestratorPeerIds.toSet();

      // Register non-trading peers first so trading can nested-delegate to them.
      final orderedSpecs = [
        for (final spec in specialties)
          if (spec.roleId != 'intradayTrading') spec,
        for (final spec in specialties)
          if (spec.roleId == 'intradayTrading') spec,
      ];

      for (final spec in orderedSpecs) {
        final peerTools = OmniscopeAgentTools.forRole(
          ai: ai,
          roleId: spec.roleId,
          deps: toolDeps,
        );
        final weight = spec.workload.preferredModelWeight;
        final specialtyModelId = spec.modelIdOverride?.trim().isNotEmpty == true
            ? spec.modelIdOverride!.trim()
            : _sameProviderModelId(
                runtime: runtime,
                provider: endpoint.provider,
                weight: weight,
              );

        final nestedPeerNames = <String>[
          if (spec.roleId == 'intradayTrading')
            for (final peerId in AgentPeerDelegation.tradingNestedPeerRoleIds)
              if (enabledRoleIds.contains(peerId))
                AgentPeerDelegation.agentName(peerId),
        ];
        final specialtyUse = <GenerateMiddlewareRef>[
          retry(),
          if (nestedPeerNames.isNotEmpty)
            agents(
              agents: nestedPeerNames,
              maxDelegations: 3,
              historyLength: nestedDelegationHistoryLength,
            ),
        ];

        ai.defineAgent(
          name: AgentPeerDelegation.agentName(spec.roleId),
          description: spec.description,
          system: AgentRolePrompts.forRoleId(
            spec.roleId,
            investInterestSymbols: toolDeps.investInterestSymbols,
            focusSymbols: toolDeps.focusSymbols,
            mandateSummary: toolDeps.mandate?.toAgentSummary(),
            diversificationSummary: _diversificationSummary(toolDeps),
            memorySummary: toolDeps.memorySummary,
            contextSummary: toolDeps.contextSummary,
            pendingOrdersSummary: toolDeps.pendingOrdersSummary,
            answerMood: toolDeps.answerMood,
            answerMoodNote: toolDeps.answerMoodNote,
            autopilotEnabled: toolDeps.autopilotEnabled,
            memoryEnabled: toolDeps.memoryEnabled,
            chatOperation: toolDeps.chatOperation,
            preferredPortfolioId: toolDeps.preferredPortfolioId,
            preferredPortfolioDisplayName:
                toolDeps.preferredPortfolioDisplayName,
          ),
          tools: peerTools,
          model: _factory.specialtyModel(
            primary: endpoint,
            primaryModel: primaryModel,
            specialtyModelId: specialtyModelId,
          ),
          use: specialtyUse,
          maxTurns: 8,
        );
        if (orchestratorPeerIdSet.contains(spec.roleId)) {
          peerNames.add(AgentPeerDelegation.agentName(spec.roleId));
        }
      }

      final middleware = <GenerateMiddlewareRef>[
        retry(),
        if (peerNames.isNotEmpty)
          agents(
            agents: peerNames,
            maxDelegations: 5,
            historyLength: nestedDelegationHistoryLength,
          ),
      ];

      final orchestrator = ai.defineAgent(
        name: AgentPeerDelegation.orchestratorName,
        description:
            'Routes user requests to the right Omniscope specialty agents '
            'and synthesizes a clear answer.',
        system: AgentRolePrompts.orchestratorSystem(
          investInterestSymbols: toolDeps.investInterestSymbols,
          focusSymbols: toolDeps.focusSymbols,
          mandateSummary: toolDeps.mandate?.toAgentSummary(),
          diversificationSummary: _diversificationSummary(toolDeps),
          memorySummary: toolDeps.memorySummary,
          contextSummary: toolDeps.contextSummary,
          pendingOrdersSummary: toolDeps.pendingOrdersSummary,
          specialtyRoleIds: orchestratorPeerIds,
          answerMood: toolDeps.answerMood,
          answerMoodNote: toolDeps.answerMoodNote,
          autopilotEnabled: toolDeps.autopilotEnabled,
          memoryEnabled: toolDeps.memoryEnabled,
          chatOperation: toolDeps.chatOperation,
          preferredPortfolioId: toolDeps.preferredPortfolioId,
          preferredPortfolioDisplayName:
              toolDeps.preferredPortfolioDisplayName,
        ),
        tools: const [],
        model: primaryModel,
        use: middleware,
        maxTurns: 10,
      );
      _agentGraphs[graphKey] = _GenkitAgentGraph(orchestrator: orchestrator);
      agent = orchestrator;
    }

    final history = <Message>[
      for (final m in prior)
        Message(
          role: m.role == AgentChatRole.assistant ? Role.model : Role.user,
          content: [
            TextPart(
              text: m.role == AgentChatRole.assistant
                  ? _llmHistoryContent(m.content)
                  : _llmPriorUserContent(m.content),
            ),
          ],
        ),
    ];

    final chat = history.isEmpty
        ? agent.chat()
        : agent.chat(state: SessionState(messages: history));

    try {
      // Keep the latest user turn intact (may include Market snapshot).
      final res = await chat.send(text: last.content);
      final text = res.text.trim();
      if (text.isEmpty) {
        throw GenkitAgentException('Empty response from the agent.');
      }

      final toolOutputs = _toolOutputsFromMessages(res.messages);
      final delegatedRoleIds = AgentPeerDelegation.extractDelegatedRoleIds(
        toolOutputs,
      );
      final delegatedMaps = AgentPeerDelegation.extractAllDelegatedTradeJson(
        toolOutputs,
      );
      // Accept trade JSON from orchestrator reply only when trading ran.
      final tradingDelegated = delegatedRoleIds.contains('intradayTrading') ||
          delegatedMaps.isNotEmpty;
      final replyMaps = tradingDelegated
          ? TradeProposalParser.extractAllJsonMaps(text)
          : const <Map<String, dynamic>>[];
      final tradeMaps = TradeProposalParser.dedupeTradeMaps([
        ...delegatedMaps,
        ...replyMaps,
      ]);
      final delegationKeys = <String>{
        for (final m in delegatedMaps)
          AgentTradeGuardrails.tradeMapKey(m),
      }..removeWhere((k) => k.startsWith('|') || k.endsWith('|'));

      return GenkitAgentTurnResult(
        reply: text,
        delegatedTradeJsonList: tradeMaps,
        delegatedTradeRoleId:
            tradeMaps.isNotEmpty ? 'intradayTrading' : null,
        delegatedRoleIds: delegatedRoleIds,
        toolOutputs: toolOutputs,
        acceptedTradeJsonFromDelegation: delegatedMaps.isNotEmpty,
        tradeJsonKeysFromDelegation: delegationKeys,
      );
    } on GenkitAgentException {
      rethrow;
    } catch (e) {
      throw GenkitAgentException.fromProviderError(e);
    }
  }

  /// Test hook: number of cached Genkit graphs currently retained.
  int get debugAgentGraphCacheSize => _agentGraphs.length;

  static String? _sameProviderModelId({
    required LlmRuntimeSettings? runtime,
    required LlmProvider provider,
    required ModelWeight weight,
  }) {
    final prefs = runtime?.prefsFor(provider);
    return prefs?.resolvedModelId(weight);
  }

  static String _agentGraphCacheKey({
    required LlmResolvedEndpoint endpoint,
    required List<GenkitSpecialtySpec> specialties,
    required LlmRuntimeSettings? runtime,
    required OmniscopeAgentToolDeps toolDeps,
  }) {
    final sortedSpecs = [...specialties]
      ..sort((a, b) => a.roleId.compareTo(b.roleId));
    final rolePart = [
      for (final s in sortedSpecs) '${s.roleId}:${s.modelIdOverride ?? ''}',
    ].join(',');
    final runtimePart = runtime == null
        ? ''
        : [
            for (final prefs in runtime.providers)
              '${prefs.provider.name}:${prefs.lightModelId}:'
                  '${prefs.heavyModelId}',
          ].join(';');
    final practice = toolDeps.practice;
    final holdingsPart = practice == null
        ? ''
        : [
            practice.cash.toString(),
            for (final h in practice.holdings)
              '${h.symbol}:${h.shares}:${h.avgCost}',
          ].join('|');
    final proposalPart = [for (final p in toolDeps.tradeProposals) p.id]
      ..sort();
    final contextPart = [
      toolDeps.chatId ?? '',
      toolDeps.investInterestSymbols.join(','),
      toolDeps.focusSymbols.join(','),
      toolDeps.mandate?.toAgentSummary() ?? '',
      _hashSnippet(toolDeps.memorySummary ?? ''),
      toolDeps.answerMood.name,
      toolDeps.answerMoodNote ?? '',
      toolDeps.autopilotEnabled,
      toolDeps.memoryEnabled,
      toolDeps.symbolHint ?? '',
      toolDeps.preferredPortfolioId ?? '',
      toolDeps.chatOperation.name,
      toolDeps.activityRoleId ?? '',
      _hashSnippet(toolDeps.contextSummary ?? ''),
      _hashSnippet(toolDeps.pendingOrdersSummary ?? ''),
      holdingsPart,
      proposalPart.join(','),
    ].join('\u0002');
    return '${genkitEndpointFingerprint(endpoint)}\u0003$rolePart\u0003'
        '$runtimePart\u0003$contextPart';
  }

  static List<({String toolName, Object? output})> _toolOutputsFromMessages(
    List<Message> messages,
  ) {
    final out = <({String toolName, Object? output})>[];
    for (final m in messages) {
      if (m.role != Role.tool) continue;
      for (final part in m.content) {
        final tr = part.toolResponse;
        if (tr == null) continue;
        out.add((toolName: tr.name, output: tr.output));
      }
    }
    return out;
  }

  static String? _diversificationSummary(OmniscopeAgentToolDeps toolDeps) {
    final resolve = toolDeps.diversificationForPortfolio;
    if (resolve == null) return null;
    final id = toolDeps.preferredPortfolioId?.trim().isNotEmpty == true
        ? toolDeps.preferredPortfolioId!.trim()
        : 'practice';
    return resolve(id).toAgentSummary(portfolioId: id);
  }

  /// Strip fenced proposal JSON from older assistant turns to save tokens.
  static String _llmHistoryContent(String raw) {
    final stripped = AgentChatMessage.stripLinkedProposalJson(raw);
    if (stripped.isEmpty) return '(proposal card)';
    return stripped;
  }

  /// Prior user turns drop Market snapshot preambles; the latest turn keeps
  /// its snapshot via [chat.send] of [last.content] unchanged.
  static String _llmPriorUserContent(String raw) {
    final stripped = AgentChatMessage.stripMarketSnapshotPreamble(raw);
    return stripped.isEmpty ? raw.trim() : stripped;
  }

  /// Short stable fingerprint so the graph cache key stays small.
  static String _hashSnippet(String text) {
    if (text.isEmpty) return '';
    final bytes = utf8.encode(text);
    // FNV-1a 64-bit — good enough for cache invalidation, not crypto.
    var hash = 0xcbf29ce484222325;
    for (final b in bytes) {
      hash ^= b;
      hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return hash.toRadixString(16);
  }
}

class _GenkitAgentGraph {
  const _GenkitAgentGraph({required this.orchestrator});

  final Agent<void> orchestrator;
}
