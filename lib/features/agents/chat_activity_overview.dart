import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/brand_colors.dart';
import '../../core/formatting.dart';
import '../../data/agents/agent_pnl_service.dart';
import '../../data/agents/chat_models.dart';
import '../../data/agents/trade_proposal.dart';
import '../../data/agents/trade_proposal_repository.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/metric_stat.dart';
import 'agent_proposal_cards.dart';

/// Opens a scrollable dialog: this chat’s profit / loss + pending orders.
Future<void> showChatActivityOverview(
  BuildContext context,
  AgentChatThread thread,
) {
  return showAppDialog<void>(
    context: context,
    autofocusPrimaryInput: false,
    builder: (dialogContext) => _ChatActivityOverviewDialog(thread: thread),
  );
}

class _ChatActivityOverviewDialog extends StatelessWidget {
  const _ChatActivityOverviewDialog({required this.thread});

  final AgentChatThread thread;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final chatId = thread.chatId;
    // Rebuild when this chat’s proposals change (Confirm / fill / dismiss).
    context.select<TradeProposalRepository, String>(
      (r) => _fingerprint(r.proposals, chatId),
    );
    final proposals = context.read<TradeProposalRepository>().proposals;
    final totals = AgentPnlService.totalsForChat(
      proposals: proposals,
      chatId: chatId,
    );
    final bySymbol = AgentPnlService.summariesForChat(
      proposals: proposals,
      chatId: chatId,
    );
    final pending = AgentPnlService.pendingOrdersForChat(
      proposals: proposals,
      chatId: chatId,
    );

    return ShadDialog(
      title: const Text('Chat activity'),
      description: Text(
        'Profit, loss, and orders still waiting for Confirm in '
        '“${thread.title}”.',
      ),
      actions: [
        ShadButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 520),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PnlSummaryCard(totals: totals),
              const SizedBox(height: 16),
              Text(
                'By symbol',
                style: theme.textTheme.small.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              if (bySymbol.isEmpty)
                Text(
                  'No filled trades in this chat yet.',
                  style: theme.textTheme.muted,
                )
              else
                for (final row in bySymbol) ...[
                  _SymbolPnlRow(summary: row),
                  const SizedBox(height: 8),
                ],
              const SizedBox(height: 8),
              Text(
                pending.isEmpty
                    ? 'Pending orders'
                    : 'Pending orders (${pending.length})',
                style: theme.textTheme.small.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              if (pending.isEmpty)
                Text(
                  'Nothing waiting for Confirm.',
                  style: theme.textTheme.muted,
                )
              else ...[
                Text(
                  'Confirm or dismiss these from the cards in the chat.',
                  style: theme.textTheme.muted,
                ),
                const SizedBox(height: 8),
                for (final order in pending) ...[
                  _PendingOrderRow(proposal: order),
                  const SizedBox(height: 8),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PnlSummaryCard extends StatelessWidget {
  const _PnlSummaryCard({required this.totals});

  final AgentChatPnlTotals totals;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final net = totals.netRealized;
    final netColor = !totals.hasActivity
        ? theme.colorScheme.mutedForeground
        : (net >= 0
            ? BrandColors.gainOf(context)
            : BrandColors.lossOf(context));

    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.secondary.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'This chat',
              style: theme.textTheme.small.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              totals.hasActivity
                  ? '${totals.fillCount} fill'
                      '${totals.fillCount == 1 ? '' : 's'} · '
                      '${totals.symbolCount} symbol'
                      '${totals.symbolCount == 1 ? '' : 's'}'
                  : 'No fills yet — profit and loss appear after Confirm.',
              style: theme.textTheme.muted,
            ),
            const SizedBox(height: 12),
            Text('Net realized', style: theme.textTheme.muted),
            const SizedBox(height: 4),
            Text(
              totals.hasActivity ? formatSignedMoney(net) : '—',
              style: theme.textTheme.h3.copyWith(color: netColor),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final stack = constraints.maxWidth < 320;
                final stats = [
                  MetricStat(
                    label: 'Profit',
                    value: formatMoney(totals.realizedProfit),
                    valueColor: BrandColors.gainOf(context),
                  ),
                  MetricStat(
                    label: 'Loss',
                    value: formatMoney(totals.realizedLoss),
                    valueColor: BrandColors.lossOf(context),
                  ),
                ];
                if (stack) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < stats.length; i++) ...[
                        if (i > 0) const SizedBox(height: 12),
                        stats[i],
                      ],
                    ],
                  );
                }
                return Row(
                  children: [
                    for (final stat in stats) Expanded(child: stat),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _SymbolPnlRow extends StatelessWidget {
  const _SymbolPnlRow({required this.summary});

  final AgentPnlSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final net = summary.netRealized;
    final netColor = net >= 0
        ? BrandColors.gainOf(context)
        : BrandColors.lossOf(context);
    final open = summary.openBuyQty > 0
        ? ' · open ${formatShares(summary.openBuyQty)}'
        : '';

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.colorScheme.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    summary.symbol,
                    style: theme.textTheme.small.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  formatSignedMoney(net),
                  style: theme.textTheme.small.copyWith(
                    color: netColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'profit ${formatMoney(summary.realizedProfit)} · '
              'loss ${formatMoney(summary.realizedLoss)}'
              '$open · ${summary.fillCount} fill'
              '${summary.fillCount == 1 ? '' : 's'}',
              style: theme.textTheme.muted,
            ),
          ],
        ),
      ),
    );
  }
}

class _PendingOrderRow extends StatelessWidget {
  const _PendingOrderRow({required this.proposal});

  final TradeProposal proposal;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final riskColor = proposal.riskOrHoldApprovedStyle
        ? BrandColors.gainOf(context)
        : BrandColors.lossOf(context);
    final deferNote = proposal.needsScheduleRevalidation
        ? ' · Waits for Schedule'
        : '';

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.colorScheme.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${proposal.side.label} ${formatShares(proposal.quantity)} '
              '${proposal.symbol}',
              style: theme.textTheme.small.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${agentProposalPortfolioLabel(context, proposal.exchangeId)} · '
              '${proposal.activityStatusLabel}$deferNote · '
              '${formatRelativeTime(proposal.createdAt)}',
              style: theme.textTheme.muted,
            ),
            const SizedBox(height: 4),
            Text(
              proposal.riskOrHoldLabel,
              style: theme.textTheme.small.copyWith(
                color: riskColor,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (proposal.rationale.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                proposal.rationale.trim(),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.muted,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _fingerprint(List<TradeProposal> proposals, String chatId) {
  final buf = StringBuffer('$chatId:${proposals.length}');
  for (final p in proposals) {
    if (p.chatId != chatId) continue;
    buf
      ..write('|')
      ..write(p.id)
      ..write(':')
      ..write(p.status.index)
      ..write(':')
      ..write(p.realizedPnl)
      ..write(':')
      ..write(p.symbol);
  }
  return buf.toString();
}
