import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../data/agents/agent_activity_repository.dart';
import '../../data/agents/agent_chat_repository.dart';
import '../../data/agents/agent_launch.dart';
import '../../data/agents/agent_owned_data_cascade.dart';
import '../../data/agents/invest_interest_proposal_repository.dart';
import '../../data/agents/trade_proposal_repository.dart';
import '../../data/crypto/crypto_exchange_registry.dart';
import '../../data/notifications/app_notification_repository.dart';
import '../../data/portfolio/portfolio_catalog.dart';
import '../../data/portfolio/portfolio_repository.dart';
import '../../data/portfolio/portfolio_settings_repository.dart';
import '../../data/trading/broker_exchange_registry.dart';
import '../../data/venues/live_venue_capabilities.dart';
import '../../data/venues/venue_catalog.dart';
import '../../widgets/app_confirm_dialog.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/overflow_actions_menu.dart';
import '../agents/agent_launch_actions.dart';
import '../settings/venue_credentials_editor.dart';
import 'portfolio_actions.dart';
import 'portfolio_settings_editor.dart';

/// Shared rename / settings / reset / delete / credentials actions.
///
/// Used by the Portfolio list overflow and the content header ⋯ menu.
class PortfolioOptions {
  PortfolioOptions._();

  static Future<PracticeBookCreateResult?> createPractice(
    BuildContext context,
  ) async {
    final store = context.read<PortfolioRepository>();
    final settings = context.read<PortfolioSettingsRepository>();
    if (!store.canCreate) {
      showAppToast(
        context,
        description:
            'You can have up to ${PracticePortfolioStore.maxPracticePortfolios} '
            'practice portfolios.',
        destructive: true,
      );
      return null;
    }
    final book = await store.create();
    if (book == null || !context.mounted) return null;
    await settings.ensureDefaultsFor(book.id);
    if (!context.mounted) return null;
    showAppToast(
      context,
      title: 'Practice portfolio added',
      description: '"${book.displayName}" is ready.',
    );
    return PracticeBookCreateResult(id: book.id, displayName: book.displayName);
  }

  /// Pick a pending venue (if needed) and open credentials.
  static Future<bool> connectLive(
    BuildContext context, {
    required List<LiveVenueCapabilities> pending,
  }) async {
    if (pending.isEmpty) {
      showAppToast(
        context,
        description:
            'Enable a crypto venue or broker under Settings → Data sources '
            'first, then connect credentials here.',
        destructive: true,
      );
      return false;
    }
    LiveVenueCapabilities? venue = pending.length == 1 ? pending.first : null;
    venue ??= await showAppDialog<LiveVenueCapabilities>(
      context: context,
      builder: (context) {
        return ShadDialog(
          title: const Text('Connect live portfolio'),
          description: const Text(
            'Pick an exchange or broker, then enter API credentials.',
          ),
          actions: [
            ShadButton.outline(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
          ],
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final v in pending) ...[
                  ShadButton.outline(
                    width: double.infinity,
                    mainAxisAlignment: MainAxisAlignment.start,
                    onPressed: () => Navigator.of(context).pop(v),
                    child: Text(v.displayName),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
        );
      },
    );
    if (venue == null || !context.mounted) return false;
    return editCredentials(context, venueId: venue.venueId);
  }

  static Future<bool> editCredentials(
    BuildContext context, {
    required String venueId,
  }) async {
    final schema = context.read<VenueCatalog>().schemaFor(venueId);
    if (schema == null) {
      showAppToast(
        context,
        description: 'No credentials form for this venue.',
        destructive: true,
      );
      return false;
    }
    return showVenueCredentialsEditor(context, schema: schema);
  }

  static Future<bool> disconnect(
    BuildContext context, {
    required String venueId,
  }) async {
    final schema = context.read<VenueCatalog>().schemaFor(venueId);
    if (schema == null) {
      showAppToast(
        context,
        description: 'No credentials form for this venue.',
        destructive: true,
      );
      return false;
    }
    return confirmAndClearVenueCredentials(context, schema: schema);
  }

  static Future<void> renamePractice(
    BuildContext context,
    PortfolioDescriptor descriptor,
  ) async {
    if (!descriptor.isPractice) return;
    final store = context.read<PortfolioRepository>();
    final book = store.bookFor(descriptor.id);
    if (book == null) return;
    final controller = TextEditingController(text: book.displayName);
    final name = await showAppDialog<String>(
      context: context,
      builder: (context) {
        return ShadDialog(
          title: const Text('Rename practice portfolio'),
          description:
              const Text('Pick a short name you will recognize in chats.'),
          actions: [
            ShadButton.outline(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            ShadButton(
              onPressed: () =>
                  Navigator.of(context).pop(controller.text.trim()),
              child: const Text('Save'),
            ),
          ],
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ShadInput(
              controller: controller,
              autofocus: true,
              placeholder: const Text('Practice'),
              onSubmitted: (value) =>
                  Navigator.of(context).pop(value.trim()),
            ),
          ),
        );
      },
    );
    controller.dispose();
    if (name == null || name.isEmpty || !context.mounted) return;
    final ok = await store.rename(descriptor.id, name);
    if (!context.mounted || !ok) return;
    showAppToast(context, description: 'Renamed to "$name".');
  }

  static Future<void> editNickname(
    BuildContext context,
    PortfolioDescriptor descriptor,
  ) async {
    if (!descriptor.isLive) return;
    final settings = context.read<PortfolioSettingsRepository>();
    final venueName = context
            .read<CryptoExchangeRegistry>()
            .clientForId(descriptor.id)
            ?.exchange
            .displayName ??
        context
            .read<BrokerExchangeRegistry>()
            .clientForId(descriptor.id)
            ?.broker
            .displayName ??
        descriptor.id;
    final current = settings.nicknameFor(descriptor.id);
    final controller = TextEditingController(text: current ?? '');
    final result = await showAppDialog<String?>(
      context: context,
      builder: (context) {
        return ShadDialog(
          title: const Text('Nickname'),
          description: Text(
            'Optional label for $venueName. Leave blank to use the venue name.',
          ),
          actions: [
            ShadButton.outline(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            ShadButton(
              onPressed: () =>
                  Navigator.of(context).pop(controller.text.trim()),
              child: const Text('Save'),
            ),
          ],
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ShadInput(
              controller: controller,
              autofocus: true,
              placeholder: Text(venueName),
              onSubmitted: (value) =>
                  Navigator.of(context).pop(value.trim()),
            ),
          ),
        );
      },
    );
    controller.dispose();
    // null = cancelled; empty string = clear nickname
    if (result == null || !context.mounted) return;
    await settings.setNickname(
      descriptor.id,
      result.isEmpty ? null : result,
    );
    if (!context.mounted) return;
    showAppToast(
      context,
      description: result.isEmpty
          ? 'Using venue name "$venueName".'
          : 'Nickname set to "$result".',
    );
  }

  static Future<void> editSettings(
    BuildContext context,
    PortfolioDescriptor descriptor,
  ) {
    return showPortfolioSettingsEditor(context, descriptor: descriptor);
  }

  static Future<bool> resetPractice(
    BuildContext context,
    PortfolioDescriptor descriptor,
  ) {
    if (!descriptor.isPractice) return Future.value(false);
    return confirmAndResetPracticePortfolio(
      context,
      portfolioId: descriptor.id,
    );
  }

  static Future<void> reviewPractice(
    BuildContext context,
    PortfolioDescriptor descriptor,
  ) {
    if (!descriptor.isPractice) return Future.value();
    return AgentLaunchActions.launch(
      context,
      intent: AgentLaunchIntent.explainPortfolio,
    );
  }

  /// Deletes a practice book. Returns true when deleted.
  static Future<bool> deletePractice(
    BuildContext context,
    PortfolioDescriptor descriptor,
  ) async {
    if (!descriptor.isPractice) return false;
    final store = context.read<PortfolioRepository>();
    if (!store.canDelete) {
      showAppToast(
        context,
        description: 'Keep at least one practice portfolio.',
        destructive: true,
      );
      return false;
    }
    final book = store.bookFor(descriptor.id);
    if (book == null) return false;
    final chats = context.read<AgentChatRepository>();
    final chatCount = chats.chatCountForPortfolio(book.id);
    final chatWarning = chatCount == 0
        ? ''
        : ' Also deletes $chatCount agent chat'
            '${chatCount == 1 ? '' : 's'} targeting this portfolio '
            '(and their Activity alerts).';
    final ok = await confirmDestructiveAction(
      context,
      title: 'Delete "${book.displayName}"?',
      description:
          'Cash and holdings in this practice book will be removed.'
          '$chatWarning This cannot be undone.',
      confirmLabel: 'Delete',
    );
    if (!ok || !context.mounted) return false;
    final settings = context.read<PortfolioSettingsRepository>();
    final deleted = await store.delete(book.id);
    if (deleted == null || !context.mounted) return false;
    await settings.removePortfolio(deleted);
    final removedChatIds = await chats.deleteChatsForPortfolio(deleted);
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
      title: 'Practice portfolio deleted',
      description: removed > 0
          ? 'Removed "${book.displayName}" and $removed chat'
              '${removed == 1 ? '' : 's'}.'
          : '"${book.displayName}" removed.',
    );
    return true;
  }
}

class PracticeBookCreateResult {
  const PracticeBookCreateResult({
    required this.id,
    required this.displayName,
  });

  final String id;
  final String displayName;
}

/// ⋯ menu with shared portfolio options (list row and content header).
class PortfolioOptionsMenu extends StatelessWidget {
  const PortfolioOptionsMenu({
    super.key,
    required this.descriptor,
    this.tooltip = 'Portfolio settings',
    this.onDeleted,
    this.onDisconnected,
    this.canDeletePractice = true,
  });

  final PortfolioDescriptor descriptor;
  final String tooltip;

  /// Called after a successful practice delete (e.g. reselect next portfolio).
  final VoidCallback? onDeleted;

  /// Called after disconnect clears live credentials.
  final VoidCallback? onDisconnected;

  final bool canDeletePractice;

  @override
  Widget build(BuildContext context) {
    if (descriptor.isPractice) {
      return OverflowActionsMenu(
        tooltip: tooltip,
        actions: [
          OverflowAction(
            label: 'Review',
            icon: LucideIcons.sparkles,
            onTap: () {
              PortfolioOptions.reviewPractice(context, descriptor);
            },
          ),
          OverflowAction(
            label: 'Rename',
            icon: LucideIcons.pencil,
            onTap: () {
              PortfolioOptions.renamePractice(context, descriptor);
            },
          ),
          OverflowAction(
            label: 'Portfolio settings…',
            icon: LucideIcons.slidersHorizontal,
            onTap: () {
              PortfolioOptions.editSettings(context, descriptor);
            },
          ),
          OverflowAction(
            label: 'Reset holdings',
            icon: LucideIcons.rotateCcw,
            onTap: () {
              PortfolioOptions.resetPractice(context, descriptor);
            },
          ),
          if (canDeletePractice)
            OverflowAction(
              label: 'Delete',
              icon: LucideIcons.trash2,
              onTap: () async {
                final deleted =
                    await PortfolioOptions.deletePractice(context, descriptor);
                if (deleted) onDeleted?.call();
              },
            ),
        ],
      );
    }

    return OverflowActionsMenu(
      tooltip: tooltip,
      actions: [
        OverflowAction(
          label: 'Nickname…',
          icon: LucideIcons.tag,
          onTap: () {
            PortfolioOptions.editNickname(context, descriptor);
          },
        ),
        OverflowAction(
          label: 'Portfolio settings…',
          icon: LucideIcons.slidersHorizontal,
          onTap: () {
            PortfolioOptions.editSettings(context, descriptor);
          },
        ),
        OverflowAction(
          label: 'Update credentials…',
          icon: LucideIcons.keyRound,
          onTap: () {
            PortfolioOptions.editCredentials(
              context,
              venueId: descriptor.id,
            );
          },
        ),
        OverflowAction(
          label: 'Disconnect…',
          icon: LucideIcons.unplug,
          onTap: () async {
            final cleared = await PortfolioOptions.disconnect(
              context,
              venueId: descriptor.id,
            );
            if (cleared) onDisconnected?.call();
          },
        ),
      ],
    );
  }
}
