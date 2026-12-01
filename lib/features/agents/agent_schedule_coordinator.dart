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
    final symbols = ChatSchedule.symbolsForRun(
      thread,
      _favorites.investInterestSymbols,
    );
    if (symbols.isEmpty) {
      // Still stamp so we do not spin every poll with an empty symbol list.
      await _chats.updateScheduleLastRunAt(thread.chatId, at);
      return;
    }

    _inFlightChatId = thread.chatId;
    if (!_disposed) notifyListeners();

    final controller = AgentChatController(
      chatId: thread.chatId,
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

    final intervalLabel = thread.scheduleInterval.shortLabel;
    final mandateSummary = thread.mandate.toAgentSummary();
    final total = symbols.length;

    await _prewarmScheduleQuotes(symbols);

    final activityEvents = <AgentActivityEvent>[];
    final notifications = <AppNotification>[];

    for (var i = 0; i < symbols.length; i++) {
      if (_disposed || !_resumed) break;
      if (!_chats.threadFor(thread.chatId).scheduleEnabled) break;

      final symbol = symbols[i];
      activityEvents.add(
        AgentActivityEvent(
          id: AgentActivityEvent.newId(),
          kind: AgentActivityKind.scheduledRun,
          roleId: 'orchestrator',
          createdAt: DateTime.now().toUtc(),
          symbol: symbol,
          summary: 'Scheduled run · $symbol',
        ),
      );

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
        if (result is AgentChatSendOk) {
          anyOk = true;
          if (result.proposals.isNotEmpty ||
              result.proposal != null ||
              result.investInterestProposal != null) {
            hasProposal = true;
          }
          return;
        }
        if (result is AgentChatSendFailed) {
          failMessage = result.message;
          activityEvents.add(
            AgentActivityEvent(
              id: AgentActivityEvent.newId(),
              kind: AgentActivityKind.scheduledRun,
              roleId: 'orchestrator',
              createdAt: DateTime.now().toUtc(),
              symbol: symbol,
              summary:
                  'Scheduled $label failed · $symbol · ${result.message}',
            ),
          );
          return;
        }
        if (result is AgentChatSendBlockedNoExchange ||
            result is AgentChatSendBlockedNoLlm ||
            result is AgentChatSendBlockedHandsOff) {
          failMessage = label == 'trade check'
              ? 'Trade target unavailable'
              : result is AgentChatSendBlockedHandsOff
                  ? 'Chat is hands-off'
                  : 'LLM unavailable';
          activityEvents.add(
            AgentActivityEvent(
              id: AgentActivityEvent.newId(),
              kind: AgentActivityKind.scheduledRun,
              roleId: 'orchestrator',
              createdAt: DateTime.now().toUtc(),
              symbol: symbol,
              summary: 'Scheduled $label blocked · $symbol · $failMessage',
            ),
          );
        }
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
          AppNotification(
            id: AppNotification.newId(),
            kind: anyOk
                ? AppNotificationKind.scheduledRunCompleted
                : AppNotificationKind.scheduledRunFailed,
            roleId: 'orchestrator',
            createdAt: DateTime.now().toUtc(),
            title: 'Scheduled agent run',
            body: anyOk
                ? 'Finished $symbol (research + trade check) — '
                    'open the chat to review.'
                : 'Run for $symbol needs attention'
                    '${failMessage.isEmpty ? '.' : ' · $failMessage'}',
            symbol: symbol,
            chatId: thread.chatId,
          ),
        );
      }
    }

    await _activity.addAll(activityEvents);
    await _notifications.enqueueAll(notifications);
    await _chats.updateScheduleLastRunAt(thread.chatId, at);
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
