import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../../core/formatting.dart';
import '../../data/agents/agent_activity_repository.dart';
import '../../data/agents/agent_chat_repository.dart';
import '../../data/agents/agent_owned_data_cascade.dart';
import '../../data/agents/invest_interest_proposal_repository.dart';
import '../../data/agents/trade_proposal_repository.dart';
import '../../data/notifications/app_notification_repository.dart';
import '../../data/portfolio/portfolio_repository.dart';
import '../../widgets/app_confirm_dialog.dart';
import '../../widgets/app_toast.dart';

/// Confirm + reset one practice portfolio. Returns true when reset ran.
///
/// Also deletes every agent chat that targets this portfolio (and that chat's
/// proposals, Activity events, and Alerts).
Future<bool> confirmAndResetPracticePortfolio(
  BuildContext context, {
  String? portfolioId,
}) async {
  final portfolio = context.read<PortfolioRepository>();
  final chats = context.read<AgentChatRepository>();
  final id = (portfolioId ?? portfolio.primaryId).trim();
  final book = portfolio.bookFor(id);
  if (book == null) return false;
  final cashLabel = formatMoney(book.startingCash);
  final name = book.displayName;
  final chatCount = chats.chatCountForPortfolio(id);
  final chatWarning = chatCount == 0
      ? ''
      : ' Also deletes $chatCount agent chat'
          '${chatCount == 1 ? '' : 's'} targeting this portfolio '
          '(and their Activity alerts).';
  final ok = await confirmDestructiveAction(
    context,
    title: 'Reset $name holdings?',
    description:
        'This restores $cashLabel cash and clears all holdings in "$name". '
        'Live exchange balances are not affected.$chatWarning '
        'This cannot be undone.',
    confirmLabel: 'Reset',
  );
  if (!ok || !context.mounted) return false;
  await portfolio.reset(id);
  final removedChatIds = await chats.deleteChatsForPortfolio(id);
  if (!context.mounted) return true;
  if (removedChatIds.isNotEmpty) {
    await AgentOwnedDataCascade(
      notifications: context.read<AppNotificationRepository>(),
      activity: context.read<AgentActivityRepository>(),
      trades: context.read<TradeProposalRepository>(),
      investInterest: context.read<InvestInterestProposalRepository>(),
    ).deleteForChats(removedChatIds);
  }
  if (!context.mounted) return true;
  final removed = removedChatIds.length;
  showAppToast(
    context,
    title: 'Practice holdings reset',
    description: removed > 0
        ? '"$name" is back to $cashLabel cash with no holdings. '
            'Removed $removed chat${removed == 1 ? '' : 's'}.'
        : '"$name" is back to $cashLabel cash with no holdings.',
  );
  return true;
}
