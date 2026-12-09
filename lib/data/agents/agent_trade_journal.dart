import 'trade_proposal.dart';

/// Compact fill journal lines for agent tools.
abstract final class AgentTradeJournal {
  static const maxDefaultEntries = 12;

  /// Recent executed fills for [chatId], optionally filtered by [symbol].
  static String format({
    required Iterable<TradeProposal> proposals,
    required String chatId,
    String? symbol,
    int limit = maxDefaultEntries,
  }) {
    final chat = chatId.trim();
    if (chat.isEmpty) return 'No chat context for trade journal.';
    final sym = symbol?.trim().toUpperCase() ?? '';
    final fills = <TradeProposal>[
      for (final p in proposals)
        if (p.status == TradeProposalStatus.executed &&
            p.side != TradeProposalSide.hold &&
            p.quantity > 0 &&
            p.chatId == chat &&
            (sym.isEmpty || p.symbol == sym))
          p,
    ];
    fills.sort((a, b) {
      final aAt = a.filledAt ?? a.createdAt;
      final bAt = b.filledAt ?? b.createdAt;
      return bAt.compareTo(aAt);
    });
    if (fills.isEmpty) {
      return sym.isEmpty
          ? 'No executed agent fills in this chat yet.'
          : 'No executed agent fills for $sym in this chat.';
    }
    final take = fills.take(limit < 1 ? maxDefaultEntries : limit);
    final buf = StringBuffer(
      'Trade journal (newest first'
      '${sym.isEmpty ? '' : ', $sym'}'
      ', up to $limit):\n',
    );
    for (final p in take) {
      final at = (p.filledAt ?? p.createdAt).toUtc().toIso8601String();
      final fill = p.fillPrice != null
          ? ' @ ${p.fillPrice!.toStringAsFixed(4)}'
          : '';
      final pnl = p.realizedPnl != null
          ? ' · realized ${p.realizedPnl!.toStringAsFixed(2)}'
          : '';
      final rationale = p.rationale.trim();
      final shortRationale = rationale.length > 80
          ? '${rationale.substring(0, 77)}…'
          : rationale;
      buf.writeln(
        '- ${p.side.label} ${p.quantity} ${p.symbol}$fill$pnl · $at'
        '${shortRationale.isEmpty ? '' : ' · $shortRationale'}',
      );
    }
    return buf.toString().trimRight();
  }
}
