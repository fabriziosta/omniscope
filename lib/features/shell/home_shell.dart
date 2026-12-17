import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/app_copy.dart';
import '../../core/app_error_controller.dart';
import '../../core/brand_colors.dart';
import '../../core/fade_page_route.dart';
import '../../core/shell_navigation.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/app_tooltip.dart';
import '../../widgets/in_tab_back.dart';
import '../../data/agents/agent_chat_repository.dart';
import '../../data/agents/android_background_schedule.dart';
import '../../data/agents/chat_models.dart';
import '../../data/agents/invest_interest_proposal_repository.dart';
import '../../data/agents/trade_proposal_repository.dart';
import '../../data/notifications/app_notification.dart';
import '../../data/notifications/app_notification_repository.dart';
import '../../data/notifications/os_notification_bridge.dart';
import '../../data/runtime/scheduler_owner_lock.dart';
import '../../data/settings/user_config_store.dart';
import '../activity/activity_screen.dart';
import '../agents/agent_schedule_coordinator.dart';
import '../agents/agents_screen.dart';
import '../markets/markets_screen.dart';
import '../portfolio/portfolio_screen.dart';
import '../settings/settings_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  final _inTabBack = InTabBackRegistry();

  /// One stack per tab so pushes stay above the bottom nav.
  late final List<GlobalKey<NavigatorState>> _tabNavigatorKeys = List.generate(
    _pages.length,
    (_) => GlobalKey<NavigatorState>(),
  );

  /// Rebuild when a tab stack changes so [PopScope.canPop] stays accurate.
  late final List<_TabRouteObserver> _tabObservers = List.generate(
    _pages.length,
    (_) => _TabRouteObserver(_onTabStackChanged),
  );

  /// Order matches [ShellNavigationController] indices:
  /// Home · Markets · Agents · Activity · Settings.
  static const _pages = <Widget>[
    PortfolioScreen(),
    MarketsScreen(),
    AgentsScreen(),
    ActivityScreen(),
    SettingsScreen(),
  ];

  /// Side tabs only — Agents is the center FAB ([_AgentsNavFab]).
  static const _sideTabs = <(int, String, String, IconData)>[
    (
      ShellNavigationController.homeTabIndex,
      'Portfolio',
      AppCopy.tabTooltipPortfolio,
      LucideIcons.wallet,
    ),
    (
      ShellNavigationController.marketsTabIndex,
      'Markets',
      AppCopy.tabTooltipMarkets,
      LucideIcons.lineChart,
    ),
    (
      ShellNavigationController.activityTabIndex,
      'Activity',
      AppCopy.tabTooltipActivity,
      LucideIcons.activity,
    ),
    (
      ShellNavigationController.settingsTabIndex,
      'Settings',
      AppCopy.tabTooltipSettings,
      LucideIcons.settings,
    ),
  ];

  static const _agentsFabSize = 56.0;
  static const _agentsFabProtrusion = 20.0;
  static const _agentsFabSlotWidth = 72.0;

  AgentChatRepository? _chats;
  /// Last seen transcript fingerprint per chat (length + last message id/role).
  final Map<String, String> _chatMessageFingerprints = {};
  var _chatAttentionReady = false;
  final SchedulerOwnerLock _schedulerLock = SchedulerOwnerLock();
  Timer? _uiLockHeartbeat;
  var _osBridgeWired = false;
  var _launchPayloadHandled = false;
  DateTime? _lastBackExitAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_onUiResumed());
      unawaited(_handleLaunchNotification());
    });
  }

  @override
  void dispose() {
    _chats?.removeListener(_onAgentChatsChanged);
    _stopUiLockHeartbeat();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(_onUiResumed());
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        unawaited(_onUiBackgrounded(trulyBackgrounded: true));
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        // Brief OS flicker — pause poll without restart-on-open reset.
        unawaited(_onUiBackgrounded(trulyBackgrounded: false));
    }
  }

  Future<void> _onUiResumed() async {
    if (!mounted) return;
    final schedule = context.read<AgentScheduleCoordinator>();
    await _schedulerLock.tryAcquire(SchedulerOwnerLock.ui);
    if (!mounted) return;
    _startUiLockHeartbeat();
    schedule.resume();
    await _syncAndroidScheduleRegistration();
  }

  Future<void> _onUiBackgrounded({required bool trulyBackgrounded}) async {
    if (!mounted) return;
    final schedule = context.read<AgentScheduleCoordinator>();
    final config = context.read<UserConfigStore>();
    schedule.pause(trulyBackgrounded: trulyBackgrounded);
    unawaited(config.flushPersist());
    _stopUiLockHeartbeat();
    // Hold the UI lock until an in-flight Schedule batch winds down.
    while (mounted && schedule.isInFlight) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (!mounted) return;
    if (!schedule.isResumed) {
      await _schedulerLock.release(SchedulerOwnerLock.ui);
    }
  }

  void _startUiLockHeartbeat() {
    _uiLockHeartbeat?.cancel();
    _uiLockHeartbeat = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(_schedulerLock.heartbeat(SchedulerOwnerLock.ui));
    });
  }

  void _stopUiLockHeartbeat() {
    _uiLockHeartbeat?.cancel();
    _uiLockHeartbeat = null;
  }

  Future<void> _syncAndroidScheduleRegistration() async {
    if (!AndroidBackgroundSchedule.isSupported || !mounted) return;
    final chats = context.read<AgentChatRepository>();
    await AndroidBackgroundSchedule.syncRegistration(
      anyScheduleEnabled: chats.scheduleEnabledCount > 0,
    );
  }

  void _wireOsNotificationBridge(ShellNavigationController shellNav) {
    final bridge = OsNotificationBridge.instance;
    bridge.suppressForChatId = () {
      if (!mounted) return null;
      if (shellNav.tabIndex != ShellNavigationController.agentsTabIndex) {
        return null;
      }
      return shellNav.viewedAgentChatId;
    };
    bridge.onNotificationTap = (payload) {
      if (!mounted) return;
      _openFromOsNotification(payload);
    };
  }

  void _openFromOsNotification(OsNotificationPayload payload) {
    final shellNav = context.read<ShellNavigationController>();
    final chatId = payload.chatId?.trim();
    final notificationId = payload.notificationId?.trim();
    if (chatId != null && chatId.isNotEmpty) {
      shellNav.goToAgentChat(
        chatId: chatId,
        notificationId: notificationId,
      );
      return;
    }
    shellNav.goToActivity(openAlerts: true);
  }

  Future<void> _handleLaunchNotification() async {
    if (_launchPayloadHandled || !mounted) return;
    _launchPayloadHandled = true;
    final payload = await OsNotificationBridge.instance.takeLaunchPayload();
    if (!mounted || payload == null) return;
    _openFromOsNotification(payload);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    context.read<AppErrorController>().bindTabNavigators(_tabNavigatorKeys);
    final shellNav = context.read<ShellNavigationController>();
    shellNav.bindTabNavigators(_tabNavigatorKeys);
    if (!_osBridgeWired) {
      _osBridgeWired = true;
      _wireOsNotificationBridge(shellNav);
    }
    final chats = context.read<AgentChatRepository>();
    if (!identical(_chats, chats)) {
      _chats?.removeListener(_onAgentChatsChanged);
      _chats = chats;
      chats.addListener(_onAgentChatsChanged);
      _snapshotChatFingerprints(chats);
      _chatAttentionReady = true;
      unawaited(_syncAndroidScheduleRegistration());
    }
  }

  void _snapshotChatFingerprints(AgentChatRepository chats) {
    _chatMessageFingerprints
      ..clear()
      ..addAll({
        for (final thread in chats.threads)
          thread.chatId: _messageFingerprint(thread),
      });
  }

  static String _messageFingerprint(AgentChatThread thread) {
    if (thread.messages.isEmpty) return '0';
    final last = thread.messages.last;
    return '${thread.messages.length}|${last.id}|${last.role.name}';
  }

  void _onAgentChatsChanged() {
    if (!mounted || !_chatAttentionReady) return;
    final chats = _chats;
    if (chats == null) return;
    unawaited(_syncAndroidScheduleRegistration());
    final shellNav = context.read<ShellNavigationController>();
    final viewingChatId =
        shellNav.tabIndex == ShellNavigationController.agentsTabIndex
            ? shellNav.viewedAgentChatId
            : null;

    for (final thread in chats.threads) {
      final next = _messageFingerprint(thread);
      final prev = _chatMessageFingerprints[thread.chatId];
      _chatMessageFingerprints[thread.chatId] = next;
      if (prev == null || prev == next) continue;
      if (thread.messages.isEmpty) continue;
      final last = thread.messages.last;
      // Skip while the user is already looking at this chat's transcript.
      if (viewingChatId == thread.chatId ||
          last.role != AgentChatRole.assistant) {
        continue;
      }
      unawaited(_notifyUnseenAgentReply(thread, last));
    }

    // Drop fingerprints for deleted chats.
    final liveIds = {for (final t in chats.threads) t.chatId};
    _chatMessageFingerprints.removeWhere((id, _) => !liveIds.contains(id));
  }

  Future<void> _notifyUnseenAgentReply(
    AgentChatThread thread,
    AgentChatMessage last,
  ) async {
    if (!mounted) return;
    final title = thread.title.trim().isEmpty ? 'Agent chat' : thread.title.trim();
    final preview = last.displayContent.trim().replaceAll(RegExp(r'\s+'), ' ');
    final body = preview.isEmpty
        ? 'New reply in “$title”.'
        : (preview.length <= 120 ? preview : '${preview.substring(0, 117)}…');

    final notifications = context.read<AppNotificationRepository>();
    if (!notifications.prefs.allows(AppNotificationKind.agentChatReply)) {
      return;
    }
    await notifications.enqueue(
      AppNotification(
        id: AppNotification.newId(),
        kind: AppNotificationKind.agentChatReply,
        roleId: 'orchestrator',
        createdAt: DateTime.now().toUtc(),
        title: 'New reply · $title',
        body: body,
        chatId: thread.chatId,
      ),
    );
    if (!mounted) return;
    showAppToast(
      context,
      title: 'New agent reply',
      description: '“$title” — open Agents to review.',
    );
  }

  void _onTabStackChanged() {
    if (mounted) setState(() {});
  }

  void _onTabPressed(int tabIndex) {
    final shellNav = context.read<ShellNavigationController>();
    if (shellNav.tabIndex == tabIndex) {
      _tabNavigatorKeys[tabIndex]
          .currentState
          ?.popUntil((route) => route.isFirst);
      return;
    }
    shellNav.selectTab(tabIndex);
  }

  bool _activeTabCanPop(int index) {
    final nav = _tabNavigatorKeys[index].currentState;
    return nav != null && nav.canPop();
  }

  static const _doubleBackExitWindow = Duration(seconds: 2);

  void _onRootBack(BuildContext context) {
    final now = DateTime.now();
    final last = _lastBackExitAt;
    if (last != null && now.difference(last) <= _doubleBackExitWindow) {
      _lastBackExitAt = null;
      SystemNavigator.pop();
      return;
    }
    _lastBackExitAt = now;
    showAppToast(
      context,
      description: 'Press back again to exit',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final index = context.select<ShellNavigationController, int>(
      (nav) => nav.tabIndex,
    );
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return InTabBackScope(
      registry: _inTabBack,
      child: PopScope(
        // Always intercept: navigator → in-tab master–detail → double-back exit.
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          final nav = context.read<ShellNavigationController>();
          final tab = nav.tabIndex;
          if (_activeTabCanPop(tab)) {
            _lastBackExitAt = null;
            _tabNavigatorKeys[tab].currentState?.maybePop();
            return;
          }
          if (_inTabBack.handle(tab)) {
            _lastBackExitAt = null;
            return;
          }
          _onRootBack(context);
        },
        child: ColoredBox(
          color: theme.colorScheme.background,
          child: SafeArea(
            child: Column(
              children: [
                Expanded(
                  // Lift tab content above the IME so chat composers stay
                  // visible (Android phones + narrow Web).
                  child: Padding(
                    padding: EdgeInsets.only(bottom: bottomInset),
                    child: IndexedStack(
                      index: index,
                      children: [
                        for (var i = 0; i < _pages.length; i++)
                          _TabNavigator(
                            tabIndex: i,
                            navigatorKey: _tabNavigatorKeys[i],
                            observer: _tabObservers[i],
                            root: _pages[i],
                          ),
                      ],
                    ),
                  ),
                ),
                // Hide bottom chrome while the IME is open so chat composers
                // keep space (Android phones + narrow Web).
                if (bottomInset == 0)
                  Padding(
                    padding: const EdgeInsets.only(top: _agentsFabProtrusion),
                    child: Stack(
                      clipBehavior: Clip.none,
                      alignment: Alignment.bottomCenter,
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            color: theme.colorScheme.background,
                            border: Border(
                              top: BorderSide(color: theme.colorScheme.border),
                            ),
                          ),
                          padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
                          child: Row(
                            children: [
                              for (var i = 0; i < _sideTabs.length; i++) ...[
                                if (i == 2)
                                  const SizedBox(width: _agentsFabSlotWidth)
                                else if (i > 0)
                                  const SizedBox(width: 4),
                                Expanded(
                                  child: _sideTabs[i].$1 ==
                                          ShellNavigationController
                                              .activityTabIndex
                                      ? _ActivityNavTab(
                                          label: _sideTabs[i].$2,
                                          tooltip: _sideTabs[i].$3,
                                          icon: _sideTabs[i].$4,
                                          selected: index == _sideTabs[i].$1,
                                          onPressed: () =>
                                              _onTabPressed(_sideTabs[i].$1),
                                        )
                                      : _NavTab(
                                          label: _sideTabs[i].$2,
                                          tooltip: _sideTabs[i].$3,
                                          icon: _sideTabs[i].$4,
                                          selected: index == _sideTabs[i].$1,
                                          onPressed: () =>
                                              _onTabPressed(_sideTabs[i].$1),
                                        ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Positioned(
                          top: -_agentsFabProtrusion,
                          child: _AgentsNavFabWithBadge(
                            size: _agentsFabSize,
                            selected: index ==
                                ShellNavigationController.agentsTabIndex,
                            onPressed: () => _onTabPressed(
                              ShellNavigationController.agentsTabIndex,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Nested navigator so detail routes do not cover the shell bottom nav.
class _TabNavigator extends StatelessWidget {
  const _TabNavigator({
    required this.tabIndex,
    required this.navigatorKey,
    required this.observer,
    required this.root,
  });

  final int tabIndex;
  final GlobalKey<NavigatorState> navigatorKey;
  final NavigatorObserver observer;
  final Widget root;

  @override
  Widget build(BuildContext context) {
    return ShellTabIndex(
      index: tabIndex,
      child: Navigator(
        key: navigatorKey,
        observers: [observer],
        onGenerateRoute: (settings) {
          return FadePageRoute<void>(
            settings: settings,
            builder: (_) => root,
          );
        },
      ),
    );
  }
}

class _TabRouteObserver extends NavigatorObserver {
  _TabRouteObserver(this.onChanged);

  final VoidCallback onChanged;

  void _notify() {
    // Initial route install runs during build; defer so the shell can rebuild.
    WidgetsBinding.instance.addPostFrameCallback((_) => onChanged());
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // Skip the tab's first route — only detail pushes matter for PopScope.
    if (previousRoute != null) _notify();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _notify();

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _notify();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _notify();
}

/// Activity tab — unread alert badge only (narrow provider watch).
class _ActivityNavTab extends StatelessWidget {
  const _ActivityNavTab({
    required this.label,
    required this.tooltip,
    required this.icon,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final String tooltip;
  final IconData icon;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final unreadAlerts = context.select<AppNotificationRepository, int>(
      (r) => r.unreadCount,
    );
    final tradePending = context.select<TradeProposalRepository, int>(
      (r) => r.pendingActionableCount,
    );
    final investPending = context.select<InvestInterestProposalRepository, int>(
      (r) => r.pendingActionableCount,
    );
    // Pending Confirm work + unread Alerts so Activity is never silent.
    final badgeCount = unreadAlerts + tradePending + investPending;
    return _NavTab(
      label: label,
      tooltip: tooltip,
      icon: icon,
      selected: selected,
      badgeCount: badgeCount,
      onPressed: onPressed,
    );
  }
}

class _AgentsNavFabWithBadge extends StatelessWidget {
  const _AgentsNavFabWithBadge({
    required this.size,
    required this.selected,
    required this.onPressed,
  });

  final double size;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tradePending = context.select<TradeProposalRepository, int>(
      (r) => r.pendingActionableCount,
    );
    final investPending = context.select<InvestInterestProposalRepository, int>(
      (r) => r.pendingActionableCount,
    );
    final replyUnread = context.select<AppNotificationRepository, int>(
      (r) => r.unreadAgentChatReplyCount,
    );
    return _AgentsNavFab(
      size: size,
      selected: selected,
      badgeCount: tradePending + investPending + replyUnread,
      onPressed: onPressed,
    );
  }
}

/// Compact bottom-nav control that scales labels on narrow phones.
class _NavTab extends StatelessWidget {
  const _NavTab({
    required this.label,
    required this.tooltip,
    required this.icon,
    required this.selected,
    required this.onPressed,
    this.badgeCount = 0,
  });

  final String label;
  final String tooltip;
  final IconData icon;
  final bool selected;
  final VoidCallback onPressed;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final foreground = selected
        ? theme.colorScheme.secondaryForeground
        : theme.colorScheme.foreground;

    // Avoid ShadButton's intrinsic Row here: labels do not fit phone
    // width with default button padding, and the inner Row will overflow.
    return AppTooltip(
      message: tooltip,
      wrapDetector: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: selected ? theme.colorScheme.secondary : null,
                borderRadius: theme.radius,
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Icon(icon, size: 18, color: foreground),
                            if (badgeCount > 0)
                              Positioned(
                                top: -6,
                                right: -10,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.primary,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 1,
                                    ),
                                    child: Text(
                                      badgeCount > 99 ? '99+' : '$badgeCount',
                                      style: theme.textTheme.small.copyWith(
                                        color: theme
                                            .colorScheme.primaryForeground,
                                        fontSize: 9,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          label,
                          maxLines: 1,
                          style:
                              theme.textTheme.small.copyWith(color: foreground),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Center Agents CTA — primary circle that protrudes above the bottom bar.
class _AgentsNavFab extends StatelessWidget {
  const _AgentsNavFab({
    required this.size,
    required this.selected,
    required this.badgeCount,
    required this.onPressed,
  });

  final double size;
  final bool selected;
  final int badgeCount;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final scheme = theme.colorScheme;

    return AppTooltip(
      message: AppCopy.tabTooltipAgents,
      wrapDetector: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: SizedBox(
            width: size + 16,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: scheme.primary,
                    border: Border.all(
                      color: selected
                          ? scheme.secondary
                          : scheme.background,
                      width: 3,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: BrandColors.shadowOf(context),
                        blurRadius: selected ? 14 : 10,
                        spreadRadius: selected ? 1 : 0,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: SizedBox(
                    width: size,
                    height: size,
                    child: Icon(
                      LucideIcons.messagesSquare,
                      size: 26,
                      color: scheme.primaryForeground,
                    ),
                  ),
                ),
                if (badgeCount > 0)
                  Positioned(
                    top: -2,
                    right: -2,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.secondary,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: scheme.background,
                          width: 2,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        child: Text(
                          badgeCount > 99 ? '99+' : '$badgeCount',
                          style: theme.textTheme.small.copyWith(
                            color: scheme.secondaryForeground,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
