import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../data/agents/agent_chat_repository.dart';
import '../../data/agents/chat_models.dart';
import '../../data/agents/invest_interest_proposal.dart';
import '../../data/agents/invest_interest_proposal_repository.dart';
import '../../data/agents/trade_proposal.dart';
import '../../data/agents/trade_proposal_repository.dart';
import '../../widgets/app_empty_view.dart';
import '../../widgets/app_progress.dart';
import 'agent_chat_bubble.dart';
import 'agent_chat_controller.dart';
import 'agent_starter_chips.dart';

class AgentChatMessageArea extends StatelessWidget {
  const AgentChatMessageArea({
    super.key,
    required this.chatId,
    required this.scrollController,
    required this.selectedStarterRoleId,
    required this.onDraftStarter,
    required this.onConfirmProposal,
    required this.onDismissProposal,
    required this.onConfirmInvestInterest,
    required this.onDismissInvestInterest,
  });

  final String chatId;
  final ScrollController scrollController;
  final String? selectedStarterRoleId;
  final void Function(String roleId) onDraftStarter;
  final Future<void> Function(TradeProposal) onConfirmProposal;
  final Future<void> Function(TradeProposal) onDismissProposal;
  final Future<void> Function(InvestInterestProposal) onConfirmInvestInterest;
  final Future<void> Function(InvestInterestProposal) onDismissInvestInterest;

  @override
  Widget build(BuildContext context) {
    final messages = context.select<AgentChatRepository, List<AgentChatMessage>>(
      (r) => r.threadFor(chatId).messages,
    );
    final ready = context.select<AgentChatController, bool>(
      (c) => c.hasLlmEndpoint,
    );
    final sending = context.select<AgentChatController, bool>(
      (c) => c.sending,
    );
    // Fingerprint only — enabledRoles allocates a new List every call, which
    // would trip select's == and rebuild forever (pumpAndSettle hang).
    context.select<AgentChatController, String>(
      (c) => c.enabledRoles.map((r) => r.id).join('\u0001'),
    );
    final starters = context.read<AgentChatController>().enabledRoles;
    final handsOff = context.select<AgentChatRepository, bool>(
      (r) => r.threadFor(chatId).isHandsOff,
    );

    if (messages.isEmpty) {
      if (handsOff) {
        return const AppEmptyView(
          'Hands-off chat — scheduled Runs will appear here.',
        );
      }
      if (ready && starters.isNotEmpty) {
        return StarterPromptList(
          roles: starters,
          enabled: !sending,
          selectedRoleId: selectedStarterRoleId,
          onSelect: onDraftStarter,
        );
      }
      return AppEmptyView(
        ready
            ? 'Start a conversation — ask anything below.'
            : 'Configure a provider key first, then come back.',
      );
    }

    return ListView.builder(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      itemCount: messages.length,
      itemBuilder: (context, index) {
        final message = messages[index];
        return AgentChatMessageTile(
          message: message,
          onConfirmProposal: onConfirmProposal,
          onDismissProposal: onDismissProposal,
          onConfirmInvestInterest: onConfirmInvestInterest,
          onDismissInvestInterest: onDismissInvestInterest,
        );
      },
    );
  }
}

class AgentChatMessageTile extends StatelessWidget {
  const AgentChatMessageTile({
    super.key,
    required this.message,
    required this.onConfirmProposal,
    required this.onDismissProposal,
    required this.onConfirmInvestInterest,
    required this.onDismissInvestInterest,
  });

  final AgentChatMessage message;
  final Future<void> Function(TradeProposal) onConfirmProposal;
  final Future<void> Function(TradeProposal) onDismissProposal;
  final Future<void> Function(InvestInterestProposal) onConfirmInvestInterest;
  final Future<void> Function(InvestInterestProposal) onDismissInvestInterest;

  @override
  Widget build(BuildContext context) {
    final ids = message.proposalIds;
    // Fingerprint so multi-proposal cards refresh after Autopilot fills.
    context.select<TradeProposalRepository, String>(
      (r) => [
        for (final id in ids) '$id:${r.byId(id)?.status.name ?? ''}',
      ].join('|'),
    );
    context.select<InvestInterestProposalRepository, String>(
      (r) => [
        for (final id in ids) '$id:${r.byId(id)?.status.name ?? ''}',
      ].join('|'),
    );

    final tradeProposals = <TradeProposal>[
      for (final id in ids)
        ?context.read<TradeProposalRepository>().byId(id),
    ];
    InvestInterestProposal? investProposal;
    for (final id in ids) {
      final ii = context.read<InvestInterestProposalRepository>().byId(id);
      if (ii != null) {
        investProposal = ii;
        break;
      }
    }
    final busy = context.select<AgentChatController, bool>(
      (c) => c.actingOnProposal,
    );

    final investPending = investProposal != null &&
        investProposal.status == InvestInterestProposalStatus.pending;

    return ChatBubble(
      key: ValueKey(message.id),
      message: message,
      proposals: tradeProposals,
      proposal: tradeProposals.isEmpty ? null : tradeProposals.first,
      investInterestProposal: investProposal,
      busy: busy,
      onConfirmProposal: (p) => onConfirmProposal(p),
      onDismissProposal: (p) => onDismissProposal(p),
      onConfirm: investPending
          ? () => onConfirmInvestInterest(investProposal!)
          : null,
      onDismiss: investPending
          ? () => onDismissInvestInterest(investProposal!)
          : null,
    );
  }
}

class AgentChatComposer extends StatelessWidget {
  const AgentChatComposer({
    super.key,
    required this.chatId,
    required this.composer,
    required this.composerFocus,
    required this.onSend,
  });

  final String chatId;
  final TextEditingController composer;
  final FocusNode composerFocus;
  final Future<void> Function() onSend;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final sending = context.select<AgentChatController, bool>(
      (c) => c.sending,
    );
    final ready = context.select<AgentChatController, bool>(
      (c) => c.hasLlmEndpoint,
    );
    final thread = context.select<AgentChatRepository, AgentChatThread>(
      (r) => r.threadFor(chatId),
    );
    final handsOff = thread.isHandsOff;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (sending)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: AppProgress(),
          ),
        if (handsOff)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Text(
              'Composer locked · Autopilot + Schedule. Turn either off in ⋯ '
              'to send messages.',
              style: theme.textTheme.muted,
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: ShadInput(
                    controller: composer,
                    focusNode: composerFocus,
                    placeholder: const Text('Message…'),
                    minLines: 2,
                    maxLines: 5,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) {
                      if (!sending && ready) onSend();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 44,
                  child: ShadButton(
                    enabled: !sending && ready,
                    onPressed: onSend,
                    child: const Text('Send'),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
