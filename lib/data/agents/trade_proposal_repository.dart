import '../settings/config_list_repository.dart';
import '../settings/user_config_keys.dart';
import 'trade_proposal.dart';

class TradeProposalRepository extends ConfigListRepository<TradeProposal> {
  TradeProposalRepository({super.store})
      : super(
          sliceKey: UserConfigKeys.tradeProposals,
          listKey: 'proposals',
          maxStored: 200,
          idOf: (p) => p.id,
          fromJson: (json) {
            final p = TradeProposal.fromJson(json);
            return p.id.isNotEmpty ? p : null;
          },
          toJson: (p) => p.toJson(),
        );

  List<TradeProposal> get proposals => items;

  List<TradeProposal> pendingForRole(String roleId) => [
        for (final p in items)
          if (p.roleId == roleId && p.status == TradeProposalStatus.pending) p,
      ];

  /// Pending buy/sell proposals that still need Confirm (excludes holds).
  List<TradeProposal> get pendingActionable => [
        for (final p in items)
          if (p.status == TradeProposalStatus.pending &&
              p.side != TradeProposalSide.hold &&
              p.quantity > 0)
            p,
      ];

  int get pendingActionableCount => pendingActionable.length;

  /// Pending Confirm count for one chat (excludes holds).
  int pendingActionableCountForChat(String chatId) {
    final id = chatId.trim();
    if (id.isEmpty) return 0;
    var n = 0;
    for (final p in pendingActionable) {
      if (p.chatId == id) n++;
    }
    return n;
  }

  TradeProposal? byId(String id) {
    for (final p in items) {
      if (p.id == id) return p;
    }
    return null;
  }

  TradeProposal? bySourceMessageId(String messageId) {
    for (final p in items) {
      if (p.sourceMessageId == messageId) return p;
    }
    return null;
  }

  List<TradeProposal> forChat(String chatId) {
    final id = chatId.trim();
    return [
      for (final p in items)
        if (p.chatId == id) p,
    ];
  }

  /// Hard-removes every proposal owned by [chatId]. Returns removed ids.
  Future<List<String>> deleteForChat(String chatId) async {
    final id = chatId.trim();
    if (id.isEmpty) return const [];
    final removed = <String>[];
    final kept = <TradeProposal>[];
    for (final p in items) {
      if (p.chatId == id) {
        removed.add(p.id);
      } else {
        kept.add(p);
      }
    }
    if (removed.isEmpty) return const [];
    mutableItems = kept;
    await persistItems();
    notifyListeners();
    return removed;
  }

  /// Hard-removes proposals for any of [chatIds]. Returns removed proposal ids.
  Future<List<String>> deleteForChats(Iterable<String> chatIds) async {
    final ids = {
      for (final raw in chatIds)
        if (raw.trim().isNotEmpty) raw.trim(),
    };
    if (ids.isEmpty) return const [];
    final removed = <String>[];
    final kept = <TradeProposal>[];
    for (final p in items) {
      final chat = p.chatId?.trim() ?? '';
      if (chat.isNotEmpty && ids.contains(chat)) {
        removed.add(p.id);
      } else {
        kept.add(p);
      }
    }
    if (removed.isEmpty) return const [];
    mutableItems = kept;
    await persistItems();
    notifyListeners();
    return removed;
  }

  List<TradeProposal> executedForSymbol(String symbol) {
    final sym = symbol.trim().toUpperCase();
    return [
      for (final p in items)
        if (p.status == TradeProposalStatus.executed && p.symbol == sym) p,
    ];
  }
}
