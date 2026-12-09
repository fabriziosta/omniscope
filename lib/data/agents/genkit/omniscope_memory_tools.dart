import 'package:genkit/genkit.dart';

import '../agent_memory.dart';
import 'agent_tool_registry.dart';
import 'omniscope_agent_tool_helpers.dart';
import 'omniscope_agent_tools.dart';

/// Shared-memory tools (only when the chat has Memory on).
List<Tool<dynamic, dynamic>> defineOmniscopeMemoryTools(
  Genkit ai,
  OmniscopeAgentToolDeps deps,
) {
  if (!deps.memoryEnabled) return const [];

  final inputSchema = OmniscopeAgentToolHelpers.symbolInput;

  final getAgentMemory = ai.defineTool(
    name: AgentToolIds.getAgentMemory,
    description:
        'Read shared durable facts across Memory-on chats (live). '
        'Optional filters: {"query":"ETF"}, {"symbol":"AAPL"}, '
        '{"limit":20}. Empty input returns a relevance-ranked subset.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final map = OmniscopeAgentToolHelpers.asMap(input);
      final query = map['query']?.toString();
      final symbols = OmniscopeAgentToolHelpers.readSymbols(input);
      final symbol = symbols.isNotEmpty
          ? symbols.first
          : (map['symbol']?.toString().trim().toUpperCase() ?? '');
      final limitRaw = map['limit'];
      final limit = limitRaw is num
          ? limitRaw.toInt()
          : int.tryParse(limitRaw?.toString() ?? '');
      final queryFn = deps.queryAgentMemory;
      if (queryFn != null) {
        final text = queryFn(
          query: query,
          symbol: symbol.isEmpty ? null : symbol,
          limit: limit,
        ).trim();
        if (text.isEmpty) {
          return .response('Shared agent memory is empty.');
        }
        return .response(text);
      }
      final summary = deps.memorySummary?.trim() ?? '';
      if (summary.isEmpty) {
        return .response('Shared agent memory is empty.');
      }
      return .response(summary);
    },
  );

  final rememberFact = ai.defineTool(
    name: AgentToolIds.rememberFact,
    description:
        'Store a short durable fact for other Memory-on chats '
        '(max 280 chars). Optional tags help selective recall '
        '(e.g. preference, lesson, symbol:AAPL). Applies immediately — '
        'no Confirm. Input: {"text":"User prefers ETFs","tags":["preference"]}.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final remember = deps.rememberFact;
      if (remember == null) {
        return .response('Memory writes are unavailable.');
      }
      final map = OmniscopeAgentToolHelpers.asMap(input);
      final text = map['text']?.toString() ??
          map['fact']?.toString() ??
          '';
      final tags = AgentMemoryFact.normalizeTags(map['tags']);
      try {
        final fact = await remember(text, tags: tags);
        if (fact == null) {
          return .response(
            'Could not store fact (empty or over 280 characters).',
          );
        }
        final tagPart =
            fact.tags.isEmpty ? '' : ' tags=[${fact.tags.join(', ')}]';
        return .response(
          'Remembered [${fact.id}]: ${fact.text}$tagPart',
        );
      } catch (e) {
        return .response('Could not remember fact: $e');
      }
    },
  );

  final forgetFact = ai.defineTool(
    name: AgentToolIds.forgetFact,
    description:
        'Remove a shared memory fact by id or matching text. '
        'Applies immediately. Input: {"id":"m_…"} or {"text":"…"}.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final forget = deps.forgetFact;
      if (forget == null) {
        return .response('Memory writes are unavailable.');
      }
      final map = OmniscopeAgentToolHelpers.asMap(input);
      final key = (map['id'] ?? map['text'] ?? map['fact'] ?? '')
          .toString()
          .trim();
      if (key.isEmpty) {
        return .response('Provide id or text to forget.');
      }
      try {
        final ok = await forget(key);
        return .response(
          ok ? 'Forgot memory matching "$key".' : 'No matching fact found.',
        );
      } catch (e) {
        return .response('Could not forget fact: $e');
      }
    },
  );

  return [getAgentMemory, rememberFact, forgetFact];
}
