import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/formatting.dart';
import '../../core/shell_navigation.dart';
import '../../data/agents/agent_chat_repository.dart';
import '../../data/agents/chat_models.dart';
import '../../data/agents/invest_interest_proposal_repository.dart';
import '../../data/agents/llm_model_router.dart';
import '../../data/agents/llm_runtime_settings.dart';
import '../../data/agents/trade_proposal_repository.dart';
import '../../data/notifications/app_notification_repository.dart';
import '../../data/settings/env_secrets_repository.dart';
import '../../widgets/app_empty_view.dart';
import '../../widgets/app_text.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/app_tooltip.dart';
import '../../data/trading/trade_executor.dart';
import '../../widgets/autopilot_status_pill.dart';
import '../../widgets/memory_status_pill.dart';
import '../../widgets/master_detail_shell.dart';
import '../../widgets/operation_status_pill.dart';
import '../../widgets/portfolio_status_pill.dart';
import '../../widgets/schedule_status_pill.dart';
import '../../widgets/schedule_ui_clock.dart';
import 'agent_chat_options_menu.dart';
import 'agent_chat_screen.dart';
import 'agent_focus_symbol_chips.dart';

/// Agents tab: chat history sidebar + embedded orchestrator chat.
class AgentsScreen extends StatefulWidget {
  const AgentsScreen({super.key});

  static const wideBreakpoint = MasterDetailShell.wideBreakpointDefault;

  /// Sentinel [MasterDetailShell] selection when there are no chats yet.
  static const emptySelectionId = '';

  @override
  State<AgentsScreen> createState() => _AgentsScreenState();
}

class _AgentsScreenState extends State<AgentsScreen> {
  String? _selectedChatId;

  /// One-shot launch params applied when opening from [goToAgentChat].
  String? _launchSymbol;
  String? _launchExchangeId;
  var _launchAutoRun = false;
  String? _launchSide;
  double? _launchQuantity;
  String? _launchStarterRoleId;
  var _launchGeneration = 0;

  ShellNavigationController? _shellNav;
  var _openingPendingChat = false;
  var _creatingDefaultChat = false;
  final ScheduleUiClock _scheduleClock = ScheduleUiClock();

  /// Latest [MasterDetailShell] closeNav from [sidebarBuilder].
  VoidCallback? _closeNav;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shellNav = context.read<ShellNavigationController>();
    if (!identical(_shellNav, shellNav)) {
      _shellNav?.removeListener(_onShellNavChanged);
      _shellNav = shellNav;
      _shellNav!.addListener(_onShellNavChanged);
    }
    _syncScheduleClock();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handleAgentsTabFocus();
    });
  }

  @override
  void dispose() {
    _shellNav?.removeListener(_onShellNavChanged);
    _scheduleClock.dispose();
    super.dispose();
  }

  void _onShellNavChanged() {
    _syncScheduleClock();
    _handleAgentsTabFocus();
    _syncViewedAgentChat();
  }

  /// One Schedule tooltip ticker while Agents is the visible shell tab.
  void _syncScheduleClock() {
    final onAgents = _shellNav?.tabIndex ==
        ShellNavigationController.agentsTabIndex;
    if (onAgents) {
      _scheduleClock.start();
    } else {
      _scheduleClock.stop();
    }
  }

  /// Publishes the open chat id for HomeShell reply-alert gating, and clears
  /// unread reply alerts when that chat is visible on the Agents tab.
  void _syncViewedAgentChat({String? selectedChatId}) {
    if (!mounted) return;
    final shellNav = _shellNav;
    if (shellNav == null) return;

    final chats = context.read<AgentChatRepository>();
    final threads = chats.threads;
    final resolved = selectedChatId ??
        () {
          if (_selectedChatId != null &&
              threads.any((t) => t.chatId == _selectedChatId)) {
            return _selectedChatId;
          }
          return threads.isEmpty ? null : threads.first.chatId;
        }();

    final onAgents =
        shellNav.tabIndex == ShellNavigationController.agentsTabIndex;
    final viewed = onAgents ? resolved : null;
    shellNav.setViewedAgentChatId(viewed);

    if (onAgents && viewed != null) {
      unawaited(
        context.read<AppNotificationRepository>().markAgentChatRepliesRead(
              viewed,
            ),
      );
    }
  }

  /// Deep-link open first; otherwise seed an empty chat when the tab is empty.
  Future<void> _handleAgentsTabFocus() async {
    await _maybeOpenPendingChat();
    await _maybeEnsureDefaultChat();
  }

  /// When the Agents tab opens with zero chats and an LLM key is ready, create
  /// one empty thread so the navbar chat icon lands in a usable composer.
  Future<void> _maybeEnsureDefaultChat() async {
    if (!mounted || _openingPendingChat || _creatingDefaultChat) return;
    final shellNav = _shellNav;
    if (shellNav == null) return;
    if (shellNav.tabIndex != ShellNavigationController.agentsTabIndex) return;
    if (shellNav.pendingAgentChatOpen != null) return;

    final chats = context.read<AgentChatRepository>();
    if (chats.threads.isNotEmpty) return;

    final secrets = context.read<EnvSecretsRepository>();
    final runtime = context.read<LlmRuntimeSettings>();
    if (!LlmModelRouter.hasAnyEndpoint(
      runtime: runtime,
      keys: secrets.llmKeys,
    )) {
      return;
    }

    _creatingDefaultChat = true;
    try {
      final thread = await chats.createChat(
        autopilotExchangeId: _defaultPracticePortfolioId(context),
      );
      if (!mounted) return;
      setState(() {
        _clearLaunchParams();
        _selectedChatId = thread.chatId;
      });
      // MasterDetailShell defers tab auto-open to a post-frame callback. Close
      // on the next two frames so we win whether open was scheduled before or
      // after this create (composer stays visible, not the chat-list drawer).
      void closeNavSoon() {
        if (!mounted) return;
        _closeNav?.call();
      }

      WidgetsBinding.instance.addPostFrameCallback((_) {
        closeNavSoon();
        WidgetsBinding.instance.addPostFrameCallback((_) => closeNavSoon());
      });
    } finally {
      _creatingDefaultChat = false;
    }
  }

  static String? _defaultPracticePortfolioId(BuildContext context) {
    try {
      return context
          .read<TradeExecutor>()
          .tradableVenues
          .where((v) => v.isPractice)
          .map((v) => v.id)
          .firstOrNull;
    } catch (_) {
      return null;
    }
  }

  void _clearLaunchParams() {
    _launchSymbol = null;
    _launchExchangeId = null;
    _launchAutoRun = false;
    _launchSide = null;
    _launchQuantity = null;
    _launchStarterRoleId = null;
  }

  void _applyLaunchParams(PendingAgentChatOpen pending) {
    _launchSymbol = pending.symbol;
    _launchExchangeId = pending.initialExchangeId;
    _launchAutoRun = pending.autoRun;
    _launchSide = pending.initialSide;
    _launchQuantity = pending.initialQuantity;
    _launchStarterRoleId = pending.starterRoleId;
  }

  void _selectChat(String chatId, {bool fromLaunch = false}) {
    setState(() {
      if (!fromLaunch) {
        _clearLaunchParams();
      }
      _selectedChatId = chatId;
    });
    _syncViewedAgentChat(selectedChatId: chatId);
  }

  Future<void> _maybeOpenPendingChat() async {
    if (!mounted || _openingPendingChat) return;
    final shellNav = _shellNav;
    if (shellNav == null) return;
    if (shellNav.tabIndex != ShellNavigationController.agentsTabIndex) return;
    final pending = shellNav.takePendingAgentChatOpen();
    if (pending == null) return;

    _openingPendingChat = true;
    try {
      final chats = context.read<AgentChatRepository>();
      final chatId = pending.chatId ??
          (await chats.createChat(
            title: pending.symbol?.isNotEmpty == true ? pending.symbol : null,
            autopilotExchangeId: _defaultPracticePortfolioId(context),
          ))
              .chatId;
      if (!mounted) return;
      // Match [build]'s effective selection: when `_selectedChatId` is null the
      // first thread is shown implicitly, so compare against that too.
      final effectiveSelected =
          (_selectedChatId != null &&
                  chats.threads.any((t) => t.chatId == _selectedChatId))
              ? _selectedChatId
              : (chats.threads.isEmpty ? null : chats.threads.first.chatId);
      final alreadyOpen = effectiveSelected == chatId;
      _applyLaunchParams(pending);
      // Remount only when this chat is already open so draft/autoRun re-applies.
      // Switching chats remounts via chatId in the content key alone — avoid an
      // extra remount that can dispose an in-flight AgentChatController mid-send.
      setState(() {
        _selectedChatId = chatId;
        if (alreadyOpen) {
          _launchGeneration++;
        }
      });
      // Match tapping a chat tile — deep-link should show the composer, not
      // the chat-list drawer.
      _closeNav?.call();
    } finally {
      _openingPendingChat = false;
    }
  }

  Future<bool> _ensureLlmReady() async {
    final secrets = context.read<EnvSecretsRepository>();
    final runtime = context.read<LlmRuntimeSettings>();
    if (LlmModelRouter.hasAnyEndpoint(
      runtime: runtime,
      keys: secrets.llmKeys,
    )) {
      return true;
    }
    showAppToast(
      context,
      title: 'Add an LLM key',
      description: 'Settings → Agents first, then start a chat.',
      destructive: true,
    );
    context.read<ShellNavigationController>().goToSettings(
          sectionId: 'connections',
        );
    return false;
  }

  Future<void> _newChat({VoidCallback? closeNav}) async {
    if (!await _ensureLlmReady()) return;
    if (!mounted) return;
    final chats = context.read<AgentChatRepository>();
    final thread = await chats.createChat(
      autopilotExchangeId: _defaultPracticePortfolioId(context),
    );
    if (!mounted) return;
    setState(() {
      _clearLaunchParams();
      _selectedChatId = thread.chatId;
    });
    closeNav?.call();
  }

  void _onChatDeleted(String chatId) {
    final chats = context.read<AgentChatRepository>();
    setState(() {
      if (_selectedChatId == chatId) {
        final next = chats.threads.isEmpty ? null : chats.threads.first.chatId;
        _selectedChatId = next;
        _clearLaunchParams();
      }
    });
  }

  Widget _buildSidebar({
    required List<AgentChatThread> threads,
    required bool ready,
    required String? highlighted,
    required VoidCallback closeNav,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: ShadButton(
              size: ShadButtonSize.sm,
              onPressed: () => _newChat(closeNav: closeNav),
              child: const Text('New chat'),
            ),
          ),
        ),
        Expanded(
          child: SelectionContainer.disabled(
            child: threads.isEmpty
                ? AppEmptyView(
                    ready
                        ? 'No chats yet — tap New chat to start.'
                        : 'Settings → Agents → add a provider key '
                            'and pick light/heavy models.',
                  )
                : ListView.separated(
                    padding: MasterDetailNavList.listPadding,
                    itemCount: threads.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: MasterDetailNavList.tileGap),
                    itemBuilder: (context, index) {
                      final thread = threads[index];
                      return _ChatNavTile(
                        key: ValueKey(thread.chatId),
                        thread: thread,
                        selected: highlighted == thread.chatId,
                        onOpen: () {
                          _selectChat(thread.chatId);
                          closeNav();
                        },
                        onDeleted: () => _onChatDeleted(thread.chatId),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final chats = context.watch<AgentChatRepository>();
    final secrets = context.watch<EnvSecretsRepository>();
    final runtime = context.watch<LlmRuntimeSettings>();
    final ready = LlmModelRouter.hasAnyEndpoint(
      runtime: runtime,
      keys: secrets.llmKeys,
    );
    final threads = chats.threads;

    final selectedId = () {
      if (_selectedChatId != null &&
          threads.any((t) => t.chatId == _selectedChatId)) {
        return _selectedChatId!;
      }
      return threads.isEmpty
          ? AgentsScreen.emptySelectionId
          : threads.first.chatId;
    }();

    final viewedForSync =
        selectedId == AgentsScreen.emptySelectionId ? null : selectedId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncViewedAgentChat(selectedChatId: viewedForSync);
    });

    return ChangeNotifierProvider<ScheduleUiClock>.value(
      value: _scheduleClock,
      child: ColoredBox(
        color: theme.colorScheme.background,
        child: SafeArea(
          child: MasterDetailShell<String>(
            selected: selectedId,
            sidebarWidth: 300,
            sidebarBuilder: (context, highlighted, {required closeNav}) {
              _closeNav = closeNav;
              return _buildSidebar(
                threads: threads,
                ready: ready,
                highlighted: highlighted == AgentsScreen.emptySelectionId
                    ? null
                    : highlighted,
                closeNav: closeNav,
              );
            },
            contentBuilder: (context, chatId, {required onOpenMenu}) {
              if (chatId == AgentsScreen.emptySelectionId ||
                  !threads.any((t) => t.chatId == chatId)) {
                return MasterDetailContentPane(
                  title: 'Agents',
                  subtitle:
                      'Chats use your LLM keys. Specialists run in the background.',
                  onOpenMenu: onOpenMenu,
                  body: AppEmptyView(
                    ready
                        ? 'No chats yet — open the menu and tap New chat.'
                        : 'Settings → Agents → add a provider key '
                            'and pick light/heavy models.',
                  ),
                );
              }
              return KeyedSubtree(
                key: ValueKey('$chatId-$_launchGeneration'),
                child: AgentChatScreen(
                  chatId: chatId,
                  onOpenMenu: onOpenMenu,
                  onDeleted: () => _onChatDeleted(chatId),
                  initialSymbol: _launchSymbol,
                  initialExchangeId: _launchExchangeId,
                  autoRun: _launchAutoRun,
                  initialSide: _launchSide,
                  initialQuantity: _launchQuantity,
                  starterRoleId: _launchStarterRoleId,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ChatNavTile extends StatelessWidget {
  const _ChatNavTile({
    super.key,
    required this.thread,
    required this.selected,
    required this.onOpen,
    this.onDeleted,
  });

  final AgentChatThread thread;
  final bool selected;
  final VoidCallback onOpen;
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final foreground = selected
        ? theme.colorScheme.secondaryForeground
        : theme.colorScheme.foreground;
    final muted = selected
        ? theme.colorScheme.secondaryForeground.withValues(alpha: 0.8)
        : theme.colorScheme.mutedForeground;
    final pinColor = selected
        ? theme.colorScheme.secondaryForeground
        : theme.colorScheme.primary;
    final activityAt = thread.lastActivityAt;
    final updatedLabel = activityAt.millisecondsSinceEpoch == 0
        ? null
        : formatRelativeTime(activityAt);
    final tradePending = context.select<TradeProposalRepository, int>(
      (r) => r.pendingActionableCountForChat(thread.chatId),
    );
    final investPending =
        context.select<InvestInterestProposalRepository, int>(
      (r) => r.pendingActionableCountForChat(thread.chatId),
    );
    final replyUnread = context.select<AppNotificationRepository, int>(
      (r) => r.unreadAgentChatReplyCountForChat(thread.chatId),
    );
    final pendingCount = tradePending + investPending + replyUnread;
    final tooltipMessage = updatedLabel == null
        ? thread.title
        : '${thread.title} · $updatedLabel';

    return AppTooltip(
      message: tooltipMessage,
      wrapDetector: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onOpen,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: selected ? theme.colorScheme.secondary : null,
              border: Border.all(
                color: selected
                    ? theme.colorScheme.secondary
                    : theme.colorScheme.border,
              ),
              borderRadius: theme.radius,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (thread.pinned) ...[
                              Icon(
                                LucideIcons.pin,
                                size: 12,
                                color: pinColor,
                              ),
                              const SizedBox(width: 6),
                            ],
                            Flexible(
                              child: AppEllipsisText(
                                thread.title,
                                style: theme.textTheme.large
                                    .copyWith(color: foreground),
                                maxLines: 2,
                              ),
                            ),
                            if (pendingCount > 0) ...[
                              const SizedBox(width: 6),
                              Container(
                                constraints: const BoxConstraints(
                                  minWidth: 18,
                                  minHeight: 18,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primary,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  pendingCount > 99
                                      ? '99+'
                                      : '$pendingCount',
                                  style: theme.textTheme.small.copyWith(
                                    color: theme.colorScheme.primaryForeground,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AutopilotStatusPill(
                                  enabled: thread.autopilotEnabled,
                                ),
                                const SizedBox(height: 4),
                                MemoryStatusPill(
                                  enabled: thread.memoryEnabled,
                                ),
                              ],
                            ),
                            PortfolioStatusPill(
                              portfolioId:
                                  thread.agentSettings.autopilotExchangeId,
                            ),
                            OperationStatusPill(operation: thread.operation),
                            ScheduleStatusPill(chatId: thread.chatId),
                          ],
                        ),
                        if (thread.focusSymbols.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          FocusSymbolChips(
                            symbols: thread.focusSymbols,
                            dense: true,
                            showLabel: false,
                            padding: EdgeInsets.zero,
                          ),
                        ],
                        if (updatedLabel != null) ...[
                          const SizedBox(height: 2),
                          AppEllipsisText(
                            updatedLabel,
                            style: theme.textTheme.muted.copyWith(
                              color: muted,
                              fontSize: 11,
                            ),
                            maxLines: 1,
                          ),
                        ],
                      ],
                    ),
                  ),
                  AgentChatOptionsMenu(
                    thread: thread,
                    onDeleted: onDeleted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
