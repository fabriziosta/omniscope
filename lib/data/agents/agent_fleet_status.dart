import '../settings/mandate_settings.dart';
import 'agent_app_settings.dart';
import 'agent_chat_repository.dart';
import 'agent_pnl_service.dart';
import 'chat_models.dart';
import 'invest_interest_proposal.dart';
import 'trade_proposal.dart';

/// One Autopilot-on or Schedule-on chat listed in a fleet snapshot.
class AgentFleetAutopilotChat {
  const AgentFleetAutopilotChat({
    required this.chatId,
    required this.title,
  });

  final String chatId;
  final String title;
}

/// Compact device-wide operational status for agents (no sibling transcripts).
class AgentFleetStatus {
  const AgentFleetStatus({
    required this.autopilotChats,
    required this.autopilotCap,
    required this.scheduleChats,
    required this.scheduleCap,
    this.scheduleRunning = false,
    this.pendingTradeCount = 0,
    this.pendingInvestInterestCount = 0,
    this.topPendingTradeSymbols = const [],
    this.topPendingInvestSymbols = const [],
    this.autopilotFillsToday = 0,
    this.maxAutopilotFillsPerDay =
        ChatMandate.defaultMaxAutopilotFillsPerDay,
    this.realizedPnlToday = 0,
    this.maxDailyRealizedLoss,
    this.currentChatId,
    this.focusOwnership = const [],
  });

  final List<AgentFleetAutopilotChat> autopilotChats;
  final int autopilotCap;
  final List<AgentFleetAutopilotChat> scheduleChats;
  final int scheduleCap;
  final bool scheduleRunning;
  final int pendingTradeCount;
  final int pendingInvestInterestCount;
  final List<String> topPendingTradeSymbols;
  final List<String> topPendingInvestSymbols;
  final int autopilotFillsToday;
  final int maxAutopilotFillsPerDay;
  final double realizedPnlToday;
  final double? maxDailyRealizedLoss;
  final String? currentChatId;

  /// Compact symbol → owning chat map (exclusive focus claims).
  final List<FocusSymbolOwnership> focusOwnership;

  bool get scheduleEnabled => scheduleChats.isNotEmpty;

  static const maxTopSymbols = 5;
  static const maxFocusOwnershipEntries = 24;

  /// Builds a snapshot from live repos (no message bodies).
  static AgentFleetStatus build({
    required List<AgentChatThread> threads,
    required AgentAppSettings app,
    required Iterable<TradeProposal> tradeProposals,
    Iterable<InvestInterestProposal> investInterestProposals = const [],
    ChatMandate? mandate,
    required DateTime now,
    bool scheduleRunning = false,
    String? currentChatId,
    int autopilotCap = AgentChatRepository.maxAutopilotEnabledChats,
    int scheduleCap = AgentChatRepository.maxScheduleEnabledChats,
  }) {
    final autopilot = <AgentFleetAutopilotChat>[
      for (final t in threads)
        if (t.autopilotEnabled)
          AgentFleetAutopilotChat(
            chatId: t.chatId,
            title: t.title.trim().isEmpty ? t.chatId : t.title.trim(),
          ),
    ];
    final scheduled = <AgentFleetAutopilotChat>[
      for (final t in threads)
        if (t.scheduleEnabled)
          AgentFleetAutopilotChat(
            chatId: t.chatId,
            title: t.title.trim().isEmpty ? t.chatId : t.title.trim(),
          ),
    ];

    final pendingTrades = <TradeProposal>[
      for (final p in tradeProposals)
        if (p.status == TradeProposalStatus.pending &&
            p.side != TradeProposalSide.hold &&
            p.quantity > 0)
          p,
    ];
    final pendingIi = <InvestInterestProposal>[
      for (final p in investInterestProposals)
        if (p.isActionable) p,
    ];

    final scopedChat = currentChatId?.trim();
    ChatMandate? resolvedMandate = mandate;
    if (resolvedMandate == null &&
        scopedChat != null &&
        scopedChat.isNotEmpty) {
      for (final t in threads) {
        if (t.chatId == scopedChat) {
          resolvedMandate = t.mandate;
          break;
        }
      }
    }
    resolvedMandate ??= ChatMandate.defaults;
    final fillsCap = resolvedMandate.maxAutopilotFillsPerDay;

    return AgentFleetStatus(
      autopilotChats: autopilot,
      autopilotCap: autopilotCap,
      scheduleChats: scheduled,
      scheduleCap: scheduleCap,
      scheduleRunning: scheduleRunning && scheduled.isNotEmpty,
      pendingTradeCount: pendingTrades.length,
      pendingInvestInterestCount: pendingIi.length,
      topPendingTradeSymbols: _topSymbols([
        for (final p in pendingTrades) p.symbol,
      ]),
      topPendingInvestSymbols: _topSymbols([
        for (final p in pendingIi) ...p.add,
        for (final p in pendingIi) ...?p.setSymbols,
      ]),
      autopilotFillsToday: AgentPnlService.autopilotFillCountForUtcDay(
        proposals: tradeProposals,
        now: now,
        chatId: scopedChat,
      ),
      maxAutopilotFillsPerDay: fillsCap,
      realizedPnlToday: AgentPnlService.realizedPnlForUtcDay(
        proposals: tradeProposals,
        now: now,
        chatId: scopedChat,
      ),
      maxDailyRealizedLoss: resolvedMandate.maxDailyRealizedLoss,
      currentChatId: scopedChat,
      focusOwnership: _focusOwnership(threads),
    );
  }

  /// Plain-text block for the `getAgentFleetStatus` tool (capped, no transcripts).
  String toAgentSummary() {
    final lines = <String>[
      'Agent fleet status (operational only — no other chat messages):',
    ];

    final current = currentChatId?.trim() ?? '';
    if (autopilotChats.isEmpty) {
      lines.add(
        '- Autopilot chats: none (0/$autopilotCap).',
      );
    } else {
      final labels = [
        for (final c in autopilotChats)
          '${c.title} [${c.chatId}]'
              '${c.chatId == current ? ' (this chat)' : ''}',
      ];
      lines.add(
        '- Autopilot on (${autopilotChats.length}/$autopilotCap): '
        '${labels.join('; ')}.',
      );
    }

    if (scheduleChats.isEmpty) {
      lines.add('- Schedule: off.');
    } else {
      final labels = [
        for (final c in scheduleChats)
          '${c.title} [${c.chatId}]'
              '${c.chatId == current ? ' (this chat)' : ''}',
      ];
      if (scheduleRunning) {
        lines.add(
          '- Schedule running (${scheduleChats.length}/$scheduleCap): '
          '${labels.join('; ')}.',
        );
      } else {
        lines.add(
          '- Schedule on (${scheduleChats.length}/$scheduleCap): '
          '${labels.join('; ')}.',
        );
      }
    }

    final tradeSym = topPendingTradeSymbols.isEmpty
        ? ''
        : ' (top: ${topPendingTradeSymbols.join(', ')})';
    final iiSym = topPendingInvestSymbols.isEmpty
        ? ''
        : ' (top: ${topPendingInvestSymbols.join(', ')})';
    lines.add(
      '- Pending Confirm: $pendingTradeCount trade(s)$tradeSym; '
      '$pendingInvestInterestCount Invest interest change(s)$iiSym.',
    );

    lines.add(
      '- Autopilot fills today (UTC): $autopilotFillsToday / '
      '$maxAutopilotFillsPerDay.',
    );

    final pnl = realizedPnlToday.toStringAsFixed(2);
    final lossCap = maxDailyRealizedLoss;
    if (lossCap != null && lossCap > 0) {
      lines.add(
        '- Realized P&L today (UTC): \$$pnl '
        '(loss stop \$${lossCap.toStringAsFixed(2)}).',
      );
    } else {
      lines.add('- Realized P&L today (UTC): \$$pnl (no daily loss stop).');
    }

    if (focusOwnership.isEmpty) {
      lines.add('- Focus symbol ownership: none pinned yet.');
    } else {
      final labels = [
        for (final o in focusOwnership)
          '${o.symbol}@${o.portfolioId.isEmpty ? 'unset' : o.portfolioId}'
              '→"${o.ownerLabel}" [${o.ownerChatId}]'
              '${o.ownerChatId == current ? ' (this chat)' : ''}',
      ];
      lines.add(
        '- Focus symbol ownership (exclusive per portfolio): '
        '${labels.join('; ')}.',
      );
    }

    lines.add(
      'Use this to avoid duplicating work another Autopilot or Schedule '
      'chat is already handling on the same portfolio. Do not pin or trade '
      'a focus symbol owned by another chat for the same portfolio. Do not '
      'claim sibling chat contents.',
    );
    return lines.join('\n');
  }

  static List<FocusSymbolOwnership> _focusOwnership(
    List<AgentChatThread> threads,
  ) {
    final out = <FocusSymbolOwnership>[];
    for (final thread in threads) {
      final title =
          thread.title.trim().isEmpty ? thread.chatId : thread.title.trim();
      final portfolioId =
          thread.agentSettings.autopilotExchangeId?.trim() ?? '';
      for (final sym in thread.focusSymbols) {
        out.add(
          FocusSymbolOwnership(
            symbol: sym,
            ownerChatId: thread.chatId,
            ownerTitle: title,
            portfolioId: portfolioId,
          ),
        );
      }
    }
    out.sort((a, b) {
      final bySym = a.symbol.compareTo(b.symbol);
      if (bySym != 0) return bySym;
      return a.portfolioId.compareTo(b.portfolioId);
    });
    if (out.length <= maxFocusOwnershipEntries) return out;
    return out.sublist(0, maxFocusOwnershipEntries);
  }

  static List<String> _topSymbols(Iterable<String> raw) {
    final counts = <String, int>{};
    for (final s in raw) {
      final sym = s.trim().toUpperCase();
      if (sym.isEmpty) continue;
      counts[sym] = (counts[sym] ?? 0) + 1;
    }
    final ordered = counts.keys.toList()
      ..sort((a, b) {
        final byCount = counts[b]!.compareTo(counts[a]!);
        if (byCount != 0) return byCount;
        return a.compareTo(b);
      });
    if (ordered.length <= maxTopSymbols) return ordered;
    return ordered.sublist(0, maxTopSymbols);
  }
}
