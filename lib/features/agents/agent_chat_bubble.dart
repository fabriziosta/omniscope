import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/brand_colors.dart';
import '../../core/formatting.dart';
import '../../data/agents/chat_models.dart';
import '../../data/agents/invest_interest_proposal.dart';
import '../../data/agents/trade_proposal.dart';
import '../../widgets/agent_markdown_body.dart';
import '../../widgets/app_text.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/app_tooltip.dart';
import '../../widgets/themed_accordion_item.dart';
import 'agent_proposal_cards.dart';

class ChatBubble extends StatelessWidget {
  const ChatBubble({
    super.key,
    required this.message,
    this.proposal,
    this.proposals = const [],
    this.investInterestProposal,
    this.onConfirm,
    this.onDismiss,
    this.onConfirmProposal,
    this.onDismissProposal,
    this.busy = false,
  });

  final AgentChatMessage message;
  final TradeProposal? proposal;
  final List<TradeProposal> proposals;
  final InvestInterestProposal? investInterestProposal;
  final VoidCallback? onConfirm;
  final VoidCallback? onDismiss;
  final void Function(TradeProposal proposal)? onConfirmProposal;
  final void Function(TradeProposal proposal)? onDismissProposal;
  final bool busy;

  Future<void> _copyAnswer(BuildContext context) async {
    // Copy the visible prompt / answer — not the collapsed Market snapshot.
    final text = message.displayContent.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    showAppToast(
      context,
      title: 'Copied',
      description: 'Answer copied to clipboard.',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (message.isOperation) {
      return _OperationTimelineRow(message: message);
    }

    final theme = ShadTheme.of(context);
    final isUser = message.role == AgentChatRole.user;
    final align = isUser ? Alignment.centerRight : Alignment.centerLeft;
    final bg = isUser
        ? theme.colorScheme.primary
        : theme.colorScheme.secondary;
    final fg = isUser
        ? theme.colorScheme.primaryForeground
        : theme.colorScheme.secondaryForeground;
    final meta = message.generationMetaLabel;
    final body = message.displayContent;
    final snapshot = isUser ? message.marketSnapshotPreamble : null;
    final showAssistantMeta = !isUser &&
        (body.trim().isNotEmpty || meta != null);
    final showUserMeta = isUser && meta != null;

    return Align(
      alignment: align,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.86,
        ),
        child: Column(
          crossAxisAlignment:
              isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (body.trim().isNotEmpty ||
                (message.kind == AgentChatMessageKind.run && isUser))
              Container(
                margin: EdgeInsets.only(
                  top: 6,
                  bottom: (showAssistantMeta || showUserMeta) ? 2 : 6,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: theme.colorScheme.border),
                  boxShadow: [
                    BoxShadow(
                      color: BrandColors.shadowOf(context),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: DefaultSelectionStyle(
                  // Brand selection blends into secondary bubbles; tint with the
                  // bubble foreground so drag-select stays visible on both sides.
                  selectionColor: fg.withValues(alpha: 0.35),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.text,
                    child: Column(
                      crossAxisAlignment: isUser
                          ? CrossAxisAlignment.end
                          : CrossAxisAlignment.start,
                      children: [
                        if (message.kind == AgentChatMessageKind.run && isUser)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              'Run',
                              style: theme.textTheme.small.copyWith(
                                color: fg.withValues(alpha: 0.8),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        if (isUser) ...[
                          Text(
                            body,
                            style: theme.textTheme.small.copyWith(
                              color: fg,
                              height: 1.4,
                            ),
                          ),
                          if (snapshot != null && snapshot.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: ShadAccordion<String>(
                                children: [
                                  ThemedAccordionItem<String>(
                                    value: 'snapshot',
                                    title: Text(
                                      'Market snapshot',
                                      style: theme.textTheme.small.copyWith(
                                        color: fg.withValues(alpha: 0.85),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    child: Text(
                                      snapshot,
                                      style: theme.textTheme.small.copyWith(
                                        color: fg.withValues(alpha: 0.9),
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ] else if (body.trim().isNotEmpty)
                          AgentMarkdownBody(
                            data: body,
                            style: theme.textTheme.small.copyWith(
                              color: fg,
                              height: 1.4,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            if (showAssistantMeta || showUserMeta)
              SelectionContainer.disabled(
                child: Padding(
                  padding: EdgeInsets.only(
                    left: isUser ? 0 : 2,
                    right: isUser ? 2 : 0,
                    bottom: 6,
                  ),
                  child: Row(
                    mainAxisAlignment: isUser
                        ? MainAxisAlignment.end
                        : MainAxisAlignment.start,
                    children: [
                      if (!isUser && body.trim().isNotEmpty)
                        AppTooltip(
                          message: 'Copy answer',
                          child: ShadButton.ghost(
                            size: ShadButtonSize.sm,
                            width: 28,
                            height: 28,
                            padding: EdgeInsets.zero,
                            onPressed: () => _copyAnswer(context),
                            child: Icon(
                              LucideIcons.copy,
                              size: 14,
                              color: theme.colorScheme.mutedForeground,
                            ),
                          ),
                        ),
                      if (meta != null) ...[
                        if (!isUser && body.trim().isNotEmpty)
                          const SizedBox(width: 2),
                        Flexible(
                          child: AppEllipsisText(
                            meta,
                            maxLines: 1,
                            style: theme.textTheme.muted.copyWith(fontSize: 11),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            // Proposal actions sit below the answer body so taps stay reliable.
            for (final trade in proposals.isNotEmpty
                ? proposals
                : (proposal != null
                    ? <TradeProposal>[proposal!]
                    : const <TradeProposal>[]))
              SelectionContainer.disabled(
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: TradeProposalCard(
                    proposal: trade,
                    onConfirm: trade.isPendingConfirmable
                        ? () {
                            if (onConfirmProposal != null) {
                              onConfirmProposal!(trade);
                            } else {
                              onConfirm?.call();
                            }
                          }
                        : null,
                    onDismiss: trade.status == TradeProposalStatus.pending
                        ? () {
                            if (onDismissProposal != null) {
                              onDismissProposal!(trade);
                            } else {
                              onDismiss?.call();
                            }
                          }
                        : null,
                    busy: busy,
                  ),
                ),
              ),
            if (investInterestProposal != null)
              SelectionContainer.disabled(
                child: InvestInterestProposalCard(
                  proposal: investInterestProposal!,
                  onConfirm: onConfirm,
                  onDismiss: onDismiss,
                  busy: busy,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _OperationTimelineRow extends StatelessWidget {
  const _OperationTimelineRow({required this.message});

  final AgentChatMessage message;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final when = formatRelativeTime(message.createdAt);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
      child: Column(
        children: [
          Text(
            message.content,
            textAlign: TextAlign.center,
            style: theme.textTheme.small.copyWith(
              color: theme.colorScheme.mutedForeground,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            when,
            textAlign: TextAlign.center,
            style: theme.textTheme.muted.copyWith(fontSize: 11),
          ),
        ],
      ),
    );
  }
}
