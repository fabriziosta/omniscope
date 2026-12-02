import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/agents/agent_activity.dart';
import '../../data/agents/agent_activity_repository.dart';
import '../../data/agents/agent_app_settings.dart';
import '../../data/agents/agent_chat_repository.dart';
import '../../data/agents/agent_memory_repository.dart';
import '../../data/agents/agent_role_prompts.dart';
import '../../data/agents/agents_repository.dart';
import '../../data/agents/chat_models.dart';
import '../../data/agents/chat_operation.dart';
import '../../data/agents/chat_schedule.dart';
import '../../data/agents/genkit/genkit_agent_runner.dart';
import '../../data/agents/invest_interest_proposal_repository.dart';
import '../../data/agents/llm_runtime_settings.dart';
import '../../data/agents/models.dart';
import '../../data/agents/trade_proposal_repository.dart';
import '../../data/crypto/crypto_exchange_registry.dart';
import '../../data/market/fresh_market_data_client.dart';
import '../../data/market/market_data_client.dart';
import '../../data/notifications/app_notification.dart';
import '../../data/notifications/app_notification_repository.dart';
import '../../data/portfolio/portfolio_repository.dart';
import '../../data/portfolio/portfolio_settings_repository.dart';
import '../../data/settings/data_source_settings.dart';
import '../../data/settings/env_secrets_repository.dart';
import '../../data/settings/favorites_repository.dart';
import '../../data/trading/broker_exchange_registry.dart';
import '../../data/trading/trade_executor.dart';
import 'agent_chat_controller.dart';

/// Foreground-only scheduler: Runs due per-chat Schedules via orchestrator.
class AgentScheduleCoordinator extends ChangeNotifier {
  AgentScheduleCoordinator({
    required this._agents,
    required this._chats,
    required this._marketData,
    required this._agentRunner,
    required this._tradeExecutor,
    required this._proposals,
    required this._activity,
    required this._notifications,
    required this._cryptoRegistry,
    required this._dataSources,
    required this._portfolio,
    required this._portfolioSettings,
    required this._favorites,
    required this._secrets,
    required this._llmRuntime,
    required this._appSettings,
    this._brokerRegistry = BrokerExchangeRegistry.empty,
    this._agentMemory,
    this._investInterestProposals,
    this.pollInterval = const Duration(seconds: 60),
  });

  final AgentsRepository _agents;
  final AgentChatRepository _chats;
  final MarketDataClient _marketData;
  final GenkitAgentRunner _agentRunner;
  final TradeExecutor _tradeExecutor;
  final TradeProposalRepository _proposals;
  final AgentActivityRepository _activity;
  final AppNotificationRepository _notifications;
  final CryptoExchangeRegistry _cryptoRegistry;
  final BrokerExchangeRegistry _brokerRegistry;
  final DataSourceSettings _dataSources;
  final PortfolioRepository _portfolio;
  final PortfolioSettingsRepository _portfolioSettings;
  final FavoritesRepository _favorites;
  final EnvSecretsRepository _secrets;
  final LlmRuntimeSettings _llmRuntime;
  final AgentAppSettings _appSettings;
  final AgentMemoryRepository? _agentMemory;
  final InvestInterestProposalRepository? _investInterestProposals;

  final Duration pollInterval;

  static const _scheduleConcurrency = 2;

  Timer? _timer;
  var _resumed = false;
  var _disposed = false;
  var _inFlight = false;
  /// Cold start: first [resume] should apply reset-on-open.
  var _awaitingOpenReset = true;
  /// Set when leaving via paused/detached (not brief inactive/hidden).
  var _wasTrulyBackgrounded = false;
  String? _inFlightChatId;

  bool get isResumed => _resumed;
  bool get isPolling => _timer != null;
  bool get isInFlight => _inFlight;

  /// True when a batch is running for [chatId] (pill / status hint).
  bool isInFlightFor(String chatId) =>
      _inFlight && _inFlightChatId == chatId.trim();

  /// Resume polling. Applies reset-on-open after cold start or true background.
  void resume() {
    if (_disposed) return;
    final shouldReset = _awaitingOpenReset || _wasTrulyBackgrounded;
    _awaitingOpenReset = false;
    _wasTrulyBackgrounded = false;
    _resumed = true;
    _timer ??= Timer.periodic(pollInterval, (_) => unawaited(tick()));
    if (shouldReset) {
      unawaited(_resumeWithOpenReset());
    } else {
      unawaited(tick());
    }
  }

  Future<void> _resumeWithOpenReset() async {
    if (_disposed) return;
    await _chats.resetSchedulesOnAppOpen(DateTime.now().toUtc());
    if (_disposed || !_resumed) return;
    await tick();
  }

  /// Stops the poll timer. Pass [trulyBackgrounded] for paused/detached.
  void pause({bool trulyBackgrounded = false}) {
    _resumed = false;
    _timer?.cancel();
    _timer = null;
    if (trulyBackgrounded) {
      _wasTrulyBackgrounded = true;
    }
  }

  @visibleForTesting
  void debugMarkResumed() {
    if (_disposed) return;
    _resumed = true;
    _awaitingOpenReset = false;
    _wasTrulyBackgrounded = false;
  }

  @visibleForTesting
  void debugMarkAwaitingOpenReset() {
    _awaitingOpenReset = true;
  }

  @override
  void dispose() {
    _disposed = true;
    pause();
    super.dispose();
  }

  Future<void> tick({DateTime? now}) async {
    if (_disposed || !_resumed || _inFlight) return;
    final at = now ?? DateTime.now().toUtc();
    final due = _chats.threads
        .where((t) => ChatSchedule.isDue(t, at))
        .toList(growable: false);
    if (due.isEmpty) return;

    _inFlight = true;
    if (!_disposed) notifyListeners();
    try {
      for (final thread in due) {
        if (_disposed || !_resumed) break;
        // Re-read: user may have disabled Schedule mid-batch.
        final current = _chats.threadFor(thread.chatId);
        if (!ChatSchedule.isDue(current, at)) continue;
        await _runBatchForChat(current, at);
      }
    } finally {
      _inFlight = false;
      _inFlightChatId = null;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _runBatchForChat(AgentChatThread thread, DateTime at) async {
    // Re-read in case Operation changed since the due scan.
    final live = _chats.threadFor(thread.chatId);
    if (!live.scheduleEnabled) return;
    if (!live.operation.isSchedulable) {
      await _chats.updateScheduleLastRunAt(thread.chatId, at);
      return;
    }

    final symbols = ChatSchedule.symbolsForRun(
      live,
      _favorites.investInterestSymbols,
    );
    final needsSymbols = live.operation == ChatOperation.investing ||
        live.operation == ChatOperation.opportunitySearch;
    if (needsSymbols && symbols.isEmpty) {
      // Still stamp so we do not spin every poll with an empty symbol list.
      await _chats.updateScheduleLastRunAt(thread.chatId, at);
      return;
    }

    _inFlightChatId = live.chatId;
    if (!_disposed) notifyListeners();

    final controller = AgentChatController(
      chatId: live.chatId,
      agents: _agents,
      chats: _chats,
      marketData: _marketData,
      agentRunner: _agentRunner,
      tradeExecutor: _tradeExecutor,
      proposals: _proposals,
      activity: _activity,
      cryptoRegistry: _cryptoRegistry,
      brokerRegistry: _brokerRegistry,
      dataSources: _dataSources,
      portfolio: _portfolio,
      portfolioSettings: _portfolioSettings,
      secrets: _secrets,
      llmRuntime: _llmRuntime,
      appSettings: _appSettings,
      favorites: _favorites,
      agentMemory: _agentMemory,
      investInterestProposals: _investInterestProposals,
      scheduleInFlight: () => true,
    );

    final intervalLabel = live.scheduleInterval.shortLabel;
    final mandateSummary = live.mandate.toAgentSummary();
    final activityEvents = <AgentActivityEvent>[];
    final notifications = <AppNotification>[];

    switch (live.operation) {
      case ChatOperation.investing:
        await _runInvestingBatch(
          controller: controller,
          thread: live,
          symbols: symbols,
          intervalLabel: intervalLabel,
          mandateSummary: mandateSummary,
          activityEvents: activityEvents,
          notifications: notifications,
        );
      case ChatOperation.opportunitySearch:
        await _runOpportunityBatch(
          controller: controller,
          thread: live,
          symbols: symbols,
          intervalLabel: intervalLabel,
          mandateSummary: mandateSummary,
          activityEvents: activityEvents,
          notifications: notifications,
        );
      case ChatOperation.tutoring:
        await _runTutoringBatch(
          controller: controller,
          thread: live,
          symbols: live.focusSymbols,
          intervalLabel: intervalLabel,
          mandateSummary: mandateSummary,
          activityEvents: activityEvents,
          notifications: notifications,
        );
      case ChatOperation.unset || ChatOperation.other:
        break;
    }

    await _activity.addAll(activityEvents);
    await _notifications.enqueueAll(notifications);
    await _chats.updateScheduleLastRunAt(thread.chatId, at);
  }

  Future<void> _runInvestingBatch({
    required AgentChatController controller,
    required AgentChatThread thread,
    required List<String> symbols,
    required String intervalLabel,
    required String mandateSummary,
    required List<AgentActivityEvent> activityEvents,
    required List<AppNotification> notifications,
  }) async {
    final total = symbols.length;
    await _prewarmScheduleQuotes(symbols);

    for (var i = 0; i < symbols.length; i++) {
      if (_disposed || !_resumed) break;
      if (!_chats.threadFor(thread.chatId).scheduleEnabled) break;

      final symbol = symbols[i];
      final runEvent = _scheduledEvent(
        chatId: thread.chatId,
        summary: 'Scheduled investing · $symbol',
        symbol: symbol,
      );
      activityEvents.add(runEvent);

      final wake = AgentRolePrompts.scheduledRunUserPrompt(
        symbol: symbol,
        intervalLabel: intervalLabel,
        mandateSummary: mandateSummary,
        index: i + 1,
        total: total,
      );
      final researchResult = await controller.sendRun(
        symbol: symbol,
        roleId: 'marketResearch',
        content: wake,
      );

      var hasProposal = false;
      var anyOk = false;
      var failMessage = '';

      void absorb(AgentChatSendResult result, {required String label}) {
        _absorbScheduleResult(
          result,
          label: label,
          symbol: symbol,
          chatId: thread.chatId,
          activityEvents: activityEvents,
          onOk: (ok) {
            anyOk = true;
            if (ok.proposals.isNotEmpty ||
                ok.proposal != null ||
                ok.investInterestProposal != null) {
              hasProposal = true;
            }
          },
          onFailMessage: (msg) => failMessage = msg,
        );
      }

      absorb(researchResult, label: 'research');

      if (_disposed || !_resumed) break;
      if (!_chats.threadFor(thread.chatId).scheduleEnabled) break;

      final tradeWake = AgentRolePrompts.scheduledTradeRunUserPrompt(
        symbol: symbol,
        intervalLabel: intervalLabel,
        mandateSummary: mandateSummary,
        index: i + 1,
        total: total,
      );
      final tradeResult = await controller.sendRun(
        symbol: symbol,
        roleId: 'intradayTrading',
        content: tradeWake,
      );
      absorb(tradeResult, label: 'trade check');

      if (!hasProposal) {
        notifications.add(
          _scheduleNotification(
            chatId: thread.chatId,
            activityEventId: runEvent.id,
            symbol: symbol,
            anyOk: anyOk,
            failMessage: failMessage,
            okBody: 'Finished $symbol (research + trade check) — '
                'open the chat to review.',
          ),
        );
      }
    }
  }

  Future<void> _runOpportunityBatch({
    required AgentChatController controller,
    required AgentChatThread thread,
    required List<String> symbols,
    required String intervalLabel,
    required String mandateSummary,
    required List<AgentActivityEvent> activityEvents,
    required List<AppNotification> notifications,
  }) async {
    final total = symbols.length;
    await _prewarmScheduleQuotes(symbols);

    for (var i = 0; i < symbols.length; i++) {
      if (_disposed || !_resumed) break;
      if (!_chats.threadFor(thread.chatId).scheduleEnabled) break;

      final symbol = symbols[i];
      final runEvent = _scheduledEvent(
        chatId: thread.chatId,
        summary: 'Scheduled opportunity search · $symbol',
        symbol: symbol,
      );
      activityEvents.add(runEvent);

      final wake = AgentRolePrompts.scheduledOpportunityRunUserPrompt(
        symbol: symbol,
        intervalLabel: intervalLabel,
        mandateSummary: mandateSummary,
        index: i + 1,
        total: total,
      );
      final result = await controller.sendRun(
        symbol: symbol,
        roleId: 'marketResearch',
        content: wake,
      );

      var hasProposal = false;
      var anyOk = false;
      var failMessage = '';
      _absorbScheduleResult(
        result,
        label: 'opportunity search',
        symbol: symbol,
        chatId: thread.chatId,
        activityEvents: activityEvents,
        onOk: (ok) {
          anyOk = true;
          if (ok.proposals.isNotEmpty ||
              ok.proposal != null ||
              ok.investInterestProposal != null) {
            hasProposal = true;
          }
        },
        onFailMessage: (msg) => failMessage = msg,
      );

      if (!hasProposal) {
        notifications.add(
          _scheduleNotification(
            chatId: thread.chatId,
            activityEventId: runEvent.id,
            symbol: symbol,
            anyOk: anyOk,
            failMessage: failMessage,
            okBody: 'Finished $symbol (opportunity search) — '
                'open the chat to review.',
          ),
        );
      }
    }
  }

  Future<void> _runTutoringBatch({
    required AgentChatController controller,
    required AgentChatThread thread,
    required List<String> symbols,
    required String intervalLabel,
    required String mandateSummary,
    required List<AgentActivityEvent> activityEvents,
    required List<AppNotification> notifications,
  }) async {
    final tutorRole = thread.operationRoleId == 'cryptoSpotGuide'
        ? 'cryptoSpotGuide'
        : 'marketsLiteracy';

    if (symbols.isEmpty) {
      final runEvent = _scheduledEvent(
        chatId: thread.chatId,
        summary: 'Scheduled tutoring · Markets refresher',
      );
      activityEvents.add(runEvent);
      final wake = AgentRolePrompts.scheduledMarketsTutorRefreshPrompt(
        intervalLabel: intervalLabel,
        mandateSummary: mandateSummary,
      );
      final result = await controller.sendRun(
        symbol: '',
        roleId: 'marketsLiteracy',
        content: wake,
      );
      var anyOk = false;
      var failMessage = '';
      _absorbScheduleResult(
        result,
        label: 'tutoring',
        symbol: null,
        chatId: thread.chatId,
        activityEvents: activityEvents,
        onOk: (_) => anyOk = true,
        onFailMessage: (msg) => failMessage = msg,
      );
      notifications.add(
        _scheduleNotification(
          chatId: thread.chatId,
          activityEventId: runEvent.id,
          symbol: null,
          anyOk: anyOk,
          failMessage: failMessage,
          okBody: 'Finished Markets tutoring refresher — '
              'open the chat to review.',
        ),
      );
      return;
    }

    final total = symbols.length;
    await _prewarmScheduleQuotes(symbols);

    for (var i = 0; i < symbols.length; i++) {
      if (_disposed || !_resumed) break;
      if (!_chats.threadFor(thread.chatId).scheduleEnabled) break;

      final symbol = symbols[i];
      final runEvent = _scheduledEvent(
        chatId: thread.chatId,
        summary: 'Scheduled tutoring · $symbol',
        symbol: symbol,
      );
      activityEvents.add(runEvent);

      final wake = AgentRolePrompts.scheduledTutorRunUserPrompt(
        symbol: symbol,
        intervalLabel: intervalLabel,
        roleId: tutorRole,
        mandateSummary: mandateSummary,
        index: i + 1,
        total: total,
      );
      final result = await controller.sendRun(
        symbol: symbol,
        roleId: tutorRole,
        content: wake,
      );

      var anyOk = false;
      var failMessage = '';
      _absorbScheduleResult(
        result,
        label: 'tutoring',
        symbol: symbol,
        chatId: thread.chatId,
        activityEvents: activityEvents,
        onOk: (_) => anyOk = true,
        onFailMessage: (msg) => failMessage = msg,
      );

      notifications.add(
        _scheduleNotification(
          chatId: thread.chatId,
          activityEventId: runEvent.id,
          symbol: symbol,
          anyOk: anyOk,
          failMessage: failMessage,
          okBody: 'Finished $symbol (tutoring) — open the chat to review.',
        ),
      );
    }
  }

  AgentActivityEvent _scheduledEvent({
    required String chatId,
    required String summary,
    String? symbol,
  }) {
    return AgentActivityEvent(
      id: AgentActivityEvent.newId(),
      kind: AgentActivityKind.scheduledRun,
      roleId: 'orchestrator',
      createdAt: DateTime.now().toUtc(),
      chatId: chatId,
      symbol: symbol,
      summary: summary,
    );
  }

  AppNotification _scheduleNotification({
    required String chatId,
    required String activityEventId,
    required String? symbol,
    required bool anyOk,
    required String failMessage,
    required String okBody,
  }) {
    return AppNotification(
      id: AppNotification.newId(),
      kind: anyOk
          ? AppNotificationKind.scheduledRunCompleted
          : AppNotificationKind.scheduledRunFailed,
      roleId: 'orchestrator',
      createdAt: DateTime.now().toUtc(),
      title: 'Scheduled agent run',
      body: anyOk
          ? okBody
          : 'Run${symbol == null ? '' : ' for $symbol'} needs attention'
              '${failMessage.isEmpty ? '.' : ' · $failMessage'}',
      symbol: symbol,
      chatId: chatId,
      activityEventId: activityEventId,
    );
  }

  void _absorbScheduleResult(
    AgentChatSendResult result, {
    required String label,
    required String? symbol,
    required String chatId,
    required List<AgentActivityEvent> activityEvents,
    required void Function(AgentChatSendOk ok) onOk,
    required void Function(String message) onFailMessage,
  }) {
    final symPart = symbol == null ? '' : ' · $symbol';
    if (result is AgentChatSendOk) {
      onOk(result);
      return;
    }
    if (result is AgentChatSendFailed) {
      onFailMessage(result.message);
      activityEvents.add(
        _scheduledEvent(
          chatId: chatId,
          summary: 'Scheduled $label failed$symPart · ${result.message}',
          symbol: symbol,
        ),
      );
      return;
    }
    if (result is AgentChatSendBlockedNoExchange ||
        result is AgentChatSendBlockedNoLlm ||
        result is AgentChatSendBlockedHandsOff) {
      final failMessage = label == 'trade check'
          ? 'Trade target unavailable'
          : result is AgentChatSendBlockedHandsOff
              ? 'Chat is hands-off'
              : 'LLM unavailable';
      onFailMessage(failMessage);
      activityEvents.add(
        _scheduledEvent(
          chatId: chatId,
          summary: 'Scheduled $label blocked$symPart · $failMessage',
          symbol: symbol,
        ),
      );
    }
  }

  Future<void> _prewarmScheduleQuotes(List<String> symbols) async {
    final turnMarket = FreshMarketDataClient.forAgentTurn(_marketData);
    var next = 0;
    Future<void> worker() async {
      while (true) {
        final i = next++;
        if (i >= symbols.length) return;
        final sym = symbols[i].trim().toUpperCase();
        if (sym.isEmpty) continue;
        try {
          await turnMarket.getQuotes([sym]);
        } catch (_) {
          // Best-effort — sendRun still fetches on miss.
        }
      }
    }

    await Future.wait(
      List.generate(_scheduleConcurrency, (_) => worker()),
    );
  }
}
