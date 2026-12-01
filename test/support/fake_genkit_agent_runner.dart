import 'package:omniscope/data/agents/chat_models.dart';
import 'package:omniscope/data/agents/genkit/genkit_agent_runner.dart';
import 'package:omniscope/data/agents/genkit/omniscope_agent_tools.dart';
import 'package:omniscope/data/agents/llm_model_router.dart';
import 'package:omniscope/data/agents/llm_runtime_settings.dart';

/// Test runner that returns canned assistant text (no Genkit / network).
GenkitAgentRunner fakeGenkitAgentRunner({
  String reply = 'Test agent reply.',
  String Function(String lastUser)? replyFor,
  Map<String, dynamic>? Function(String lastUser)? delegatedTradeJsonFor,
  List<Map<String, dynamic>> Function(String lastUser)?
      delegatedTradeJsonListFor,
  List<String> Function(String lastUser)? delegatedRoleIdsFor,
}) {
  return GenkitAgentRunner(
    turnOverride: ({
      required LlmResolvedEndpoint endpoint,
      required List<AgentChatMessage> messages,
      OmniscopeAgentToolDeps? toolDeps,
      List<GenkitSpecialtySpec> specialties = const [],
      LlmRuntimeSettings? runtime,
    }) async {
      final last = messages.isEmpty ? '' : messages.last.content;
      final text = replyFor != null ? replyFor(last) : reply;
      final tradeList = delegatedTradeJsonListFor != null
          ? delegatedTradeJsonListFor(last)
          : null;
      final tradeJson = tradeList == null || tradeList.isEmpty
          ? (delegatedTradeJsonFor != null
              ? delegatedTradeJsonFor(last)
              : null)
          : null;
      final maps = tradeList != null && tradeList.isNotEmpty
          ? tradeList
          : (tradeJson != null
              ? <Map<String, dynamic>>[tradeJson]
              : const <Map<String, dynamic>>[]);
      final roleIds = delegatedRoleIdsFor != null
          ? delegatedRoleIdsFor(last)
          : (maps.isNotEmpty
              ? const ['intradayTrading']
              : const <String>[]);
      return GenkitAgentTurnResult(
        reply: text,
        delegatedTradeJsonList: maps,
        delegatedTradeRoleId:
            maps.isNotEmpty ? 'intradayTrading' : null,
        delegatedRoleIds: roleIds,
      );
    },
  );
}
