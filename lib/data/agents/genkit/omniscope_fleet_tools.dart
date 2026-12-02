import 'package:genkit/genkit.dart';

import 'agent_tool_registry.dart';
import 'omniscope_agent_tool_helpers.dart';
import 'omniscope_agent_tools.dart';

/// Fleet, Autopilot, and per-chat focus symbol tools.
List<Tool<dynamic, dynamic>> defineOmniscopeFleetTools(
  Genkit ai,
  OmniscopeAgentToolDeps deps,
) {
  final inputSchema = OmniscopeAgentToolHelpers.symbolInput;

  final getAgentFleetStatus = ai.defineTool(
    name: AgentToolIds.getAgentFleetStatus,
    description:
        'Read device-wide operational status: Autopilot-on chats, '
        'Schedule (enabled / running / next ETA), pending Confirm counts, '
        'and today\'s Autopilot fill / realized P&L rails. '
        'No other chat messages. Input: {} (no fields required). '
        'Call before proposing duplicate trades or Invest interest adds. '
        'Autopilot is user-only: if they ask to turn it on or off, tell '
        'them to use the Autopilot pill or chat ⋯ menu — you cannot toggle it.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final get = deps.getFleetStatus;
      if (get == null) {
        return .response('Fleet status is not available in this turn.');
      }
      return .response(get());
    },
  );

  final getChatFocusSymbols = ai.defineTool(
    name: AgentToolIds.getChatFocusSymbols,
    description:
        'Read symbols pinned for THIS chat only (focus list shown above '
        'the composer). Not Markets → Invest interest. '
        'Input: {} (no fields required).',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final symbols = [
        for (final s in deps.focusSymbols)
          if (s.trim().isNotEmpty) s.trim().toUpperCase(),
      ];
      if (symbols.isEmpty) {
        return .response(
          'This chat has no focus symbols yet. Pin with pinChatSymbols '
          'when you investigate or trade a concrete ticker.',
        );
      }
      return .response('Chat focus symbols: ${symbols.join(', ')}.');
    },
  );

  final pinChatSymbols = ai.defineTool(
    name: AgentToolIds.pinChatSymbols,
    description:
        'Pin symbols onto THIS chat focus list (chips above composer). '
        'Call this whenever you name a concrete ticker in your reply — '
        'including ones already on Markets → Invest interest. Focus chips '
        'are not Invest interest; prose alone never adds a chip. '
        'Each symbol may belong to only ONE chat per Autopilot portfolio — '
        'pinning a symbol already owned by another chat with the same '
        'portfolio target is refused (no steal). Different portfolios may '
        'share a ticker. '
        'Only you can manage this list — the user has no pin/unpin UI. '
        'Applies immediately — no Confirm. Cap 12; oldest drop. '
        'Input: {"symbols":["AAPL","ETH_USD"]}.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final pin = deps.pinChatSymbols;
      if (pin == null) {
        return .response('Chat focus symbols are not available.');
      }
      final symbols = OmniscopeAgentToolHelpers.readSymbols(input);
      if (symbols.isEmpty) {
        return .response(
          'Provide symbols, e.g. {"symbols":["AAPL","ETH_USD"]}.',
        );
      }
      try {
        final result = await pin(symbols);
        final next = result.focusSymbols;
        final parts = <String>[
          if (next.isEmpty)
            'Focus list is empty after pin.'
          else
            'Chat focus symbols now: ${next.join(', ')}.',
        ];
        if (result.hasConflicts) {
          final denied = [
            for (final c in result.conflicts)
              '${c.symbol} (owned by "${c.ownerLabel}" [${c.ownerChatId}])',
          ];
          parts.add(
            'Refused (already owned by another chat — do not claim them '
            'here): ${denied.join('; ')}.',
          );
        }
        return .response(parts.join(' '));
      } catch (e) {
        return .response('Could not pin symbols: $e');
      }
    },
  );

  final unpinChatSymbols = ai.defineTool(
    name: AgentToolIds.unpinChatSymbols,
    description:
        'Unpin symbols from THIS chat focus list. Only you can manage '
        'this list — the user has no unpin control. Applies immediately. '
        'Input: {"symbols":["AAPL"]}.',
    inputSchema: inputSchema,
    fn: (input, _) async {
      final unpin = deps.unpinChatSymbols;
      if (unpin == null) {
        return .response('Chat focus symbols are not available.');
      }
      final symbols = OmniscopeAgentToolHelpers.readSymbols(input);
      if (symbols.isEmpty) {
        return .response('Provide symbols to unpin, e.g. {"symbols":["AAPL"]}.');
      }
      try {
        final next = await unpin(symbols);
        return .response(
          next.isEmpty
              ? 'Chat focus list is now empty.'
              : 'Chat focus symbols now: ${next.join(', ')}.',
        );
      } catch (e) {
        return .response('Could not unpin symbols: $e');
      }
    },
  );

  return [
    getAgentFleetStatus,
    getChatFocusSymbols,
    pinChatSymbols,
    unpinChatSymbols,
  ];
}
