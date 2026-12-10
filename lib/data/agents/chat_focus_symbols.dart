import 'chat_models.dart';

/// Focus-symbol exclusivity helpers for [AgentChatRepository].
abstract final class ChatFocusSymbols {
  /// Effective portfolio key for focus exclusivity (empty when unset).
  static String portfolioKey(AgentChatThread thread) {
    return thread.agentSettings.autopilotExchangeId?.trim() ?? '';
  }

  static bool sameList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Thread that owns [symbol] for the same portfolio scope, if any.
  static AgentChatThread? ownerOf(
    AgentChatsState state,
    String symbol, {
    String? portfolioId,
    String? chatId,
  }) {
    final want = symbol.trim().toUpperCase();
    if (want.isEmpty) return null;
    final String? scope;
    if (portfolioId != null) {
      scope = portfolioId.trim();
    } else if (chatId != null && chatId.trim().isNotEmpty) {
      scope = portfolioKey(state.threadFor(chatId.trim()));
    } else {
      scope = null;
    }
    for (final thread in state.threads) {
      if (scope != null && portfolioKey(thread) != scope) continue;
      if (thread.focusSymbols.contains(want)) return thread;
    }
    return null;
  }

  /// Split [symbols] into those free for [chatId] vs owned by another chat.
  static ({List<String> allowed, List<FocusSymbolOwnership> conflicts})
      partition({
    required AgentChatsState state,
    required String chatId,
    required Iterable<String> symbols,
  }) {
    final allowed = <String>[];
    final conflicts = <FocusSymbolOwnership>[];
    final seen = <String>{};
    final scope = portfolioKey(state.threadFor(chatId));
    for (final raw in symbols) {
      final sym = raw.trim().toUpperCase();
      if (sym.isEmpty || !seen.add(sym)) continue;
      final owner = ownerOf(state, sym, portfolioId: scope);
      if (owner != null && owner.chatId != chatId) {
        conflicts.add(
          FocusSymbolOwnership(
            symbol: sym,
            ownerChatId: owner.chatId,
            ownerTitle: owner.title,
            portfolioId: scope,
          ),
        );
        continue;
      }
      allowed.add(sym);
    }
    return (allowed: allowed, conflicts: conflicts);
  }

  /// Strip duplicate focus claims across chats for the same portfolio.
  ///
  /// Winner per (symbol, portfolio): earliest [AgentChatThread.chatId].
  /// Returns null when no change is needed.
  static AgentChatsState? healExclusivity(AgentChatsState state) {
    final owners = <String, String>{};
    final claimants = <String, List<String>>{};
    for (final thread in state.threads) {
      final scope = portfolioKey(thread);
      for (final sym in thread.focusSymbols) {
        final key = '$scope\u0000$sym';
        (claimants[key] ??= []).add(thread.chatId);
      }
    }
    var needsHeal = false;
    for (final entry in claimants.entries) {
      final ids = List<String>.from(entry.value)..sort();
      owners[entry.key] = ids.first;
      if (ids.length > 1) needsHeal = true;
    }
    if (!needsHeal) return null;

    final healed = <AgentChatThread>[];
    var changed = false;
    for (final thread in state.threads) {
      final scope = portfolioKey(thread);
      final kept = <String>[
        for (final sym in thread.focusSymbols)
          if (owners['$scope\u0000$sym'] == thread.chatId) sym,
      ];
      if (sameList(kept, thread.focusSymbols)) {
        healed.add(thread);
      } else {
        changed = true;
        healed.add(thread.copyWith(focusSymbols: kept));
      }
    }
    if (!changed) return null;
    return AgentChatsState(threads: healed);
  }
}
