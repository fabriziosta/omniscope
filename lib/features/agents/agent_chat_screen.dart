import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/shell_navigation.dart';
import '../../data/agents/agent_activity_repository.dart';
import '../../data/agents/agent_app_settings.dart';
import '../../data/agents/agent_chat_repository.dart';
import '../../data/agents/chat_models.dart';
import '../../data/agents/chat_schedule.dart';
import '../../data/agents/agent_memory_repository.dart';
import '../../data/agents/agent_role_prompts.dart';
import '../../data/agents/agents_repository.dart';
import '../../data/agents/genkit/genkit_agent_runner.dart';
import '../../data/agents/invest_interest_proposal.dart';
import '../../data/agents/invest_interest_proposal_repository.dart';
import '../../data/agents/llm_runtime_settings.dart';
import '../../data/agents/trade_proposal.dart';
import '../../data/agents/trade_proposal_repository.dart';
import '../../data/crypto/crypto_exchange_registry.dart';
import '../../data/market/market_data_client.dart';
import '../../data/portfolio/portfolio_repository.dart';
import '../../data/portfolio/portfolio_settings_repository.dart';
import '../../data/settings/data_source_settings.dart';
import '../../data/settings/env_secrets_repository.dart';
import '../../data/settings/favorites_repository.dart';
import '../../data/settings/settings_listen_keys.dart';
import '../../data/trading/broker_exchange_registry.dart';
import '../../data/trading/trade_executor.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_empty_view.dart';
import '../../widgets/app_haptics.dart';
import '../../widgets/app_progress.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/app_tooltip.dart';
import '../../widgets/subscreen_app_bar.dart';
import 'agent_chat_bubble.dart';
import 'agent_chat_controller.dart';
import 'agent_schedule_coordinator.dart';
import 'agent_starter_chips.dart';
import 'agent_chat_options_menu.dart';
import 'chat_activity_overview.dart';

class AgentChatScreen extends StatelessWidget {
  const AgentChatScreen({
    super.key,
    required this.chatId,
    this.initialSymbol,
    this.initialExchangeId,
    this.autoRun = false,
    this.initialSide,
    this.initialQuantity,
    this.starterRoleId,
    this.onOpenMenu,
    this.onDeleted,
  });

  final String chatId;

  /// Optional symbol for deep-link / Investigate launches.
  final String? initialSymbol;

  /// Optional live exchange id for balance-explainer launches.
  final String? initialExchangeId;

  /// When true, send a starter on first open.
  final bool autoRun;

  final String? initialSide;
  final double? initialQuantity;

  /// Catalog role id for auto-run / preferred starter (optional).
  final String? starterRoleId;

  /// Opens the Agents chat list overlay (master–detail embedding).
  final VoidCallback? onOpenMenu;

  /// Called after this chat is deleted from the shared options menu.
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (context) {
        final schedule = context.read<AgentScheduleCoordinator>();
        return AgentChatController(
          chatId: chatId,
          agents: context.read<AgentsRepository>(),
          chats: context.read<AgentChatRepository>(),
          marketData: context.read<MarketDataClient>(),
          agentRunner: context.read<GenkitAgentRunner>(),
          tradeExecutor: context.read<TradeExecutor>(),
          proposals: context.read<TradeProposalRepository>(),
          activity: context.read<AgentActivityRepository>(),
          cryptoRegistry: context.read<CryptoExchangeRegistry>(),
          brokerRegistry: context.read<BrokerExchangeRegistry>(),
          dataSources: context.read<DataSourceSettings>(),
          portfolio: context.read<PortfolioRepository>(),
          portfolioSettings: context.read<PortfolioSettingsRepository>(),
          secrets: context.read<EnvSecretsRepository>(),
          llmRuntime: context.read<LlmRuntimeSettings>(),
          appSettings: context.read<AgentAppSettings>(),
          favorites: context.read<FavoritesRepository>(),
          agentMemory: context.read<AgentMemoryRepository>(),
          investInterestProposals:
              context.read<InvestInterestProposalRepository>(),
          scheduleInFlight: () => schedule.isInFlightFor(chatId),
        );
      },
      child: _AgentChatView(
        chatId: chatId,
        initialSymbol: initialSymbol,
        initialExchangeId: initialExchangeId,
        autoRun: autoRun,
        initialSide: initialSide,
        initialQuantity: initialQuantity,
        starterRoleId: starterRoleId,
        onOpenMenu: onOpenMenu,
        onDeleted: onDeleted,
      ),
    );
  }
}

class _AgentChatView extends StatefulWidget {
  const _AgentChatView({
    required this.chatId,
    this.initialSymbol,
    this.initialExchangeId,
    this.autoRun = false,
    this.initialSide,
    this.initialQuantity,
    this.starterRoleId,
    this.onOpenMenu,
    this.onDeleted,
  });

  final String chatId;
  final String? initialSymbol;
  final String? initialExchangeId;
  final bool autoRun;
  final String? initialSide;
  final double? initialQuantity;
  final String? starterRoleId;
  final VoidCallback? onOpenMenu;
  final VoidCallback? onDeleted;

  @override
  State<_AgentChatView> createState() => _AgentChatViewState();
}

class _AgentChatViewState extends State<_AgentChatView> {
  final _composer = TextEditingController();
  final _composerFocus = FocusNode();
  final _scrollController = ScrollController();
  var _autoRunStarted = false;
  var _draftLaunchStarted = false;
  String? _selectedStarterRoleId;
  AgentChatRepository? _chats;
  AgentChatController? _chatController;
  String? _scrollFingerprint;

  @override
  void initState() {
    super.initState();
    _composer.addListener(_onComposerChanged);
    _composerFocus.onKeyEvent = _onComposerKeyEvent;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeAutoRun();
      _maybeDraftLaunch();
      _scrollToLatest();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final chats = context.read<AgentChatRepository>();
    if (!identical(_chats, chats)) {
      _chats?.removeListener(_onTranscriptChanged);
      _chats = chats;
      chats.addListener(_onTranscriptChanged);
    }
    final controller = context.read<AgentChatController>();
    if (!identical(_chatController, controller)) {
      _chatController?.removeListener(_onTranscriptChanged);
      _chatController = controller;
      controller.addListener(_onTranscriptChanged);
    }
  }

  void _onTranscriptChanged() {
    if (!mounted) return;
    _scrollToLatest();
  }

  String _transcriptFingerprint() {
    final thread = _chats?.threadFor(widget.chatId);
    final messages = thread?.messages ?? const <AgentChatMessage>[];
    final lastId = messages.isEmpty ? '' : messages.last.id;
    final sending = _chatController?.sending == true;
    return '${messages.length}|$lastId|$sending';
  }

  void _onComposerChanged() {
    if (_selectedStarterRoleId == null) return;
    if (_composer.text.trim().isNotEmpty) return;
    setState(() => _selectedStarterRoleId = null);
  }

  /// Enter sends; Shift+Enter inserts a newline (multiline composer).
  KeyEventResult _onComposerKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final isEnter = event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!isEnter) return KeyEventResult.ignored;
    if (HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    if (!mounted) return KeyEventResult.handled;
    final controller = context.read<AgentChatController>();
    if (!controller.sending && controller.hasLlmEndpoint) {
      _sendComposer();
    }
    return KeyEventResult.handled;
  }

  Future<void> _maybeAutoRun() async {
    if (_autoRunStarted || !mounted) return;
    if (!widget.autoRun) return;
    final roleId = widget.starterRoleId ?? 'marketResearch';
    final symbol = widget.initialSymbol?.trim() ?? '';
    final canSkipSymbol = AgentRolePrompts.allowsRunWithoutSymbol(roleId);
    if (symbol.isEmpty && !canSkipSymbol) return;
    final controller = context.read<AgentChatController>();
    if (controller.sending) return;
    _autoRunStarted = true;
    final result = await controller.sendStarter(
      roleId: roleId,
      symbol: symbol,
      exchangeId: widget.initialExchangeId,
      side: widget.initialSide,
      quantity: widget.initialQuantity,
    );
    await _handleSendResult(result);
  }

  /// Prefill the composer from a deep-link launch without sending.
  void _maybeDraftLaunch() {
    if (_draftLaunchStarted || !mounted) return;
    if (widget.autoRun) return;
    final roleId = widget.starterRoleId?.trim();
    if (roleId == null || roleId.isEmpty) return;
    final handsOff =
        context.read<AgentChatRepository>().threadFor(widget.chatId).isHandsOff;
    if (handsOff) {
      _draftLaunchStarted = true;
      return;
    }
    _draftLaunchStarted = true;
    _draftStarter(roleId);
  }

  @override
  void dispose() {
    _chats?.removeListener(_onTranscriptChanged);
    _chatController?.removeListener(_onTranscriptChanged);
    _composer.removeListener(_onComposerChanged);
    _composer.dispose();
    _composerFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Keep the latest user/agent turn visible after every transcript change.
  void _scrollToLatest({bool force = false}) {
    final fingerprint = _transcriptFingerprint();
    if (!force && fingerprint == _scrollFingerprint) return;
    _scrollFingerprint = fingerprint;
    void jump() {
      if (!mounted || !_scrollController.hasClients) return;
      final max = _scrollController.position.maxScrollExtent;
      _scrollController.jumpTo(max);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      jump();
      // Markdown / proposal cards can grow after the first layout pass.
      WidgetsBinding.instance.addPostFrameCallback((_) => jump());
    });
  }

  void _scrollChatToTop() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  /// Jump to the true end of the transcript.
  ///
  /// [ListView.builder] only lays out nearby rows, so [maxScrollExtent] grows
  /// as we approach the bottom (and markdown / proposal cards can still
  /// expand). Animate once, then keep pinning until the extent settles.
  void _scrollChatToBottom() {
    if (!_scrollController.hasClients) return;
    unawaited(_scrollChatToBottomSettled());
  }

  Future<void> _scrollChatToBottomSettled() async {
    if (!mounted || !_scrollController.hasClients) return;
    var max = _scrollController.position.maxScrollExtent;
    await _scrollController.animateTo(
      max,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
    for (var i = 0; i < 16; i++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      final next = position.maxScrollExtent;
      final atEnd = (next - position.pixels).abs() < 1;
      final stable = (next - max).abs() < 1;
      if (atEnd && stable) return;
      max = next;
      _scrollController.jumpTo(next);
    }
  }

  Future<void> _handleSendResult(AgentChatSendResult result) async {
    _scrollToLatest(force: true);
    if (!mounted) return;
    if (result is AgentChatSendFailed) {
      showAppToast(
        context,
        title: result.suggestConnections ? 'LLM connection issue' : null,
        description: result.message,
        destructive: true,
      );
      if (result.suggestConnections) {
        context.read<ShellNavigationController>().goToSettings(
              sectionId: 'connections',
            );
      }
    } else if (result is AgentChatSendBlockedNoExchange) {
      showAppToast(
        context,
        title: 'No trade target',
        description:
            'Practice should always be available. Try reopening the app, or '
            'add a live exchange under Settings → Data sources.',
        destructive: true,
      );
    } else if (result is AgentChatSendBlockedNoLlm) {
      showAppToast(
        context,
        title: 'Add an LLM key',
        description:
            'Add a provider key under Settings → Agents, then try again.',
        destructive: true,
      );
      context.read<ShellNavigationController>().goToSettings(
            sectionId: 'connections',
          );
    } else if (result is AgentChatSendBlockedHandsOff) {
      showAppToast(
        context,
        description:
            'Hands-off chat — turn Autopilot or Schedule off in ⋯ to send.',
      );
    }
  }

  Future<void> _sendComposer() async {
    final text = _composer.text.trim();
    if (text.isEmpty) return;
    final controller = context.read<AgentChatController>();
    if (controller.sending) return;
    final roleId = _selectedStarterRoleId;
    if (roleId != null) {
      final placeholderError =
          AgentRolePrompts.unresolvedDraftPlaceholderMessage(
        roleId: roleId,
        text: text,
      );
      if (placeholderError != null) {
        showAppToast(
          context,
          description: placeholderError,
          destructive: true,
        );
        return;
      }
      _composer.clear();
      setState(() => _selectedStarterRoleId = null);
      _scrollToLatest(force: true);
      final result = await controller.sendStarter(
        roleId: roleId,
        content: text,
        symbol: widget.initialSymbol?.trim() ?? '',
        exchangeId: widget.initialExchangeId,
        side: widget.initialSide,
        quantity: widget.initialQuantity,
      );
      if (!mounted) return;
      await _handleSendResult(result);
      return;
    }
    _composer.clear();
    _scrollToLatest(force: true);
    final result = await controller.sendFreeform(
      text,
      exchangeId: widget.initialExchangeId,
    );
    if (!mounted) return;
    await _handleSendResult(result);
  }

  void _draftStarter(String roleId) {
    final draft = AgentRolePrompts.runUserPromptDraft(
      roleId: roleId,
      symbol: widget.initialSymbol?.trim() ?? '',
      side: widget.initialSide,
      quantity: widget.initialQuantity,
    );
    setState(() => _selectedStarterRoleId = roleId);
    _composer.value = TextEditingValue(
      text: draft,
      selection: TextSelection.collapsed(offset: draft.length),
    );
    _composerFocus.requestFocus();
  }

  Future<void> _confirmProposal(TradeProposal proposal) async {
    final controller = context.read<AgentChatController>();
    if (!controller.hasTradableExchange) {
      showAppToast(
        context,
        description: 'No tradable portfolio available.',
        destructive: true,
      );
      return;
    }
    final targetId = controller.linkedPortfolioId();
    final label = controller.portfolioDisplayName(targetId);
    var acknowledgeStrategy = false;
    final strategyBits = <String>[
      if (proposal.needsScheduleRevalidation)
        'This order is deferred to Schedule revalidation.',
      if (!proposal.riskApproved)
        'The agent did not risk-approve this trade.',
    ];
    if (strategyBits.isNotEmpty) {
      if (!mounted) return;
      final proceed = await showAppDialog<bool>(
        context: context,
        builder: (context) => ShadDialog.alert(
          title: const Text('Strategy warning'),
          description: Text(
            '${strategyBits.join('\n')}\n\nConfirm anyway for $label?',
          ),
          actions: [
            ShadButton.outline(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            ShadButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
      acknowledgeStrategy = true;
    }
    final warning = await controller.evaluateDiversificationRails(
      proposal,
      portfolioId: targetId,
    );
    var acknowledgeDiversification = false;
    if (warning != null) {
      if (!mounted) return;
      final proceed = await showAppDialog<bool>(
        context: context,
        builder: (context) => ShadDialog.alert(
          title: const Text('Diversification warning'),
          description: Text(
            'This trade would break diversification for $label:\n\n'
            '$warning\n\nContinue anyway?',
          ),
          actions: [
            ShadButton.outline(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            ShadButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
      acknowledgeDiversification = true;
    }
    final err = await controller.confirmProposal(
      proposal.id,
      targetPortfolioId: targetId,
      acknowledgeDiversificationWarning: acknowledgeDiversification,
      acknowledgeStrategyWarning: acknowledgeStrategy,
    );
    if (!mounted) return;
    if (err != null) {
      showAppToast(context, description: err, destructive: true);
    } else {
      await AppHaptics.medium();
      if (!mounted) return;
      showAppToast(
        context,
        description: 'Submitted to $label for ${proposal.symbol}',
      );
    }
  }

  Future<void> _dismissProposal(TradeProposal proposal) async {
    final err =
        await context.read<AgentChatController>().dismissProposal(proposal.id);
    if (!mounted) return;
    if (err != null) {
      showAppToast(context, description: err, destructive: true);
    }
  }

  Future<void> _confirmInvestInterest(InvestInterestProposal proposal) async {
    final err = await context
        .read<AgentChatController>()
        .confirmInvestInterestProposal(proposal.id);
    if (!mounted) return;
    if (err != null) {
      showAppToast(context, description: err, destructive: true);
    } else {
      showAppToast(context, description: 'Invest interest updated');
    }
  }

  Future<void> _dismissInvestInterest(InvestInterestProposal proposal) async {
    final err = await context
        .read<AgentChatController>()
        .dismissInvestInterestProposal(proposal.id);
    if (!mounted) return;
    if (err != null) {
      showAppToast(context, description: err, destructive: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    context.select<EnvSecretsRepository, String>(exchangeCredsFingerprint);
    context.select<DataSourceSettings, String>(dataSourceFingerprint);

    return ColoredBox(
      color: theme.colorScheme.background,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _AgentChatAppBar(
              chatId: widget.chatId,
              onOpenMenu: widget.onOpenMenu,
              onDeleted: widget.onDeleted,
              onScrollToTop: _scrollChatToTop,
              onScrollToBottom: _scrollChatToBottom,
            ),
            _AgentChatStatusHint(chatId: widget.chatId),
            Expanded(
              child: _AgentChatMessageArea(
                chatId: widget.chatId,
                scrollController: _scrollController,
                selectedStarterRoleId: _selectedStarterRoleId,
                onDraftStarter: _draftStarter,
                onConfirmProposal: _confirmProposal,
                onDismissProposal: _dismissProposal,
                onConfirmInvestInterest: _confirmInvestInterest,
                onDismissInvestInterest: _dismissInvestInterest,
              ),
            ),
            SelectionContainer.disabled(
              child: _AgentChatComposer(
                chatId: widget.chatId,
                composer: _composer,
                composerFocus: _composerFocus,
                onSend: _sendComposer,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AgentChatAppBar extends StatelessWidget {
  const _AgentChatAppBar({
    required this.chatId,
    this.onOpenMenu,
    this.onDeleted,
    this.onScrollToTop,
    this.onScrollToBottom,
  });

  final String chatId;
  final VoidCallback? onOpenMenu;
  final VoidCallback? onDeleted;
  final VoidCallback? onScrollToTop;
  final VoidCallback? onScrollToBottom;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final thread = context.select<AgentChatRepository, AgentChatThread>(
      (r) => r.threadFor(chatId),
    );
    final hasMessages = thread.messages.isNotEmpty;
    return SubscreenAppBar(
      title: thread.title,
      showBack: false,
      onOpenMenu: onOpenMenu,
      titleAlign: TextAlign.start,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasMessages &&
              onScrollToTop != null &&
              onScrollToBottom != null) ...[
            AppTooltip(
              message: 'Jump to top',
              wrapDetector: true,
              child: ShadButton.ghost(
                width: 44,
                height: 44,
                padding: EdgeInsets.zero,
                onPressed: onScrollToTop,
                child: Icon(
                  LucideIcons.chevronsUp,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            AppTooltip(
              message: 'Jump to bottom',
              wrapDetector: true,
              child: ShadButton.ghost(
                width: 44,
                height: 44,
                padding: EdgeInsets.zero,
                onPressed: onScrollToBottom,
                child: Icon(
                  LucideIcons.chevronsDown,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          ],
          AppTooltip(
            message: 'P&L & pending',
            wrapDetector: true,
            child: ShadButton.ghost(
              width: 44,
              height: 44,
              padding: EdgeInsets.zero,
              onPressed: () => showChatActivityOverview(context, thread),
              child: Icon(
                LucideIcons.circleDollarSign,
                size: 18,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          AgentChatOptionsMenu(
            thread: thread,
            onDeleted: onDeleted,
          ),
        ],
      ),
    );
  }
}

class _AgentChatStatusHint extends StatefulWidget {
  const _AgentChatStatusHint({required this.chatId});

  final String chatId;

  @override
  State<_AgentChatStatusHint> createState() => _AgentChatStatusHintState();
}

class _AgentChatStatusHintState extends State<_AgentChatStatusHint> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final ready = context.select<AgentChatController, bool>(
      (c) => c.hasLlmEndpoint,
    );
    final thread = context.select<AgentChatRepository, AgentChatThread>(
      (r) => r.threadFor(widget.chatId),
    );
    final running = thread.scheduleEnabled
        ? context.select<AgentScheduleCoordinator, bool>(
            (c) => c.isInFlightFor(widget.chatId),
          )
        : false;
    final investInterest = context.select<FavoritesRepository, List<String>>(
      (f) => f.investInterestSymbols,
    );
    final now = DateTime.now().toUtc();
    final tradeCheckLine = thread.scheduleEnabled
        ? ChatSchedule.tradeCheckStatusLine(
            thread,
            now,
            running: running,
            investInterest: investInterest,
          )
        : null;

    final String copy;
    if (!ready) {
      copy = 'Add an LLM API key under Settings → Agents to chat.';
    } else if (thread.isHandsOff) {
      copy = 'Hands-off · Autopilot + Schedule — turn either off in ⋯ to chat. '
          'Scheduled runs still apply while Omniscope is open.';
    } else if (thread.scheduleEnabled) {
      copy = tradeCheckLine ??
          'Schedule is on for this chat. Confirm still required for fills.';
    } else if (thread.autopilotEnabled) {
      copy = 'Autopilot is on for this chat: risk-approved '
          'trades and add-only Invest interest may apply without Confirm. '
          'Autopilot is not a timer — Schedule is per chat (⋯ → Schedule…) '
          'and only runs while Omniscope is open.';
    } else {
      copy = 'Omniscope routes specialists for you. Confirm still '
          'gates trade and Invest interest suggestions.';
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Text(copy, style: theme.textTheme.muted),
    );
  }
}

class _AgentChatMessageArea extends StatelessWidget {
  const _AgentChatMessageArea({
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
        return _AgentChatMessageTile(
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

class _AgentChatMessageTile extends StatelessWidget {
  const _AgentChatMessageTile({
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

class _AgentChatComposer extends StatelessWidget {
  const _AgentChatComposer({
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
