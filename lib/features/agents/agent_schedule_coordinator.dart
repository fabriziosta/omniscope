import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/agents/agent_activity.dart';
import '../../data/agents/agent_activity_repository.dart';
import '../../data/agents/agent_app_settings.dart';
import '../../data/agents/agent_chat_repository.dart';
import '../../data/agents/agent_memory_repository.dart';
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
import 'agent_chat_controller_factory.dart';
import 'agent_schedule_batches.dart';

/// Per-chat Schedule runner (UI poll while resumed; Android WorkManager when
/// backgrounded / closed).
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
    AgentScheduleBatches? scheduleBatches,
  }) : _scheduleBatches = scheduleBatches ??
            AgentScheduleBatches(
              chats: _chats,
              proposals: _proposals,
              marketData: _marketData,
            );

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
  final AgentScheduleBatches _scheduleBatches;

  final Duration pollInterval;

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

  /// Marks the coordinator resumed without starting the UI poll timer.
  ///
  /// Used by Android WorkManager headless ticks (and tests).
  void markResumedForBackgroundTick() {
    if (_disposed) return;
    _resumed = true;
    _awaitingOpenReset = false;
    _wasTrulyBackgrounded = false;
  }

  @visibleForTesting
  void debugMarkResumed() => markResumedForBackgroundTick();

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

  bool _shouldContinueScheduleBatch() => !_disposed && _resumed;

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

    final controller = AgentChatControllerFactory.create(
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

    final shouldContinue = _shouldContinueScheduleBatch;

    switch (live.operation) {
      case ChatOperation.investing:
        await _scheduleBatches.runInvestingBatch(
          shouldContinue: shouldContinue,
          controller: controller,
          thread: live,
          symbols: symbols,
          intervalLabel: intervalLabel,
          mandateSummary: mandateSummary,
          activityEvents: activityEvents,
          notifications: notifications,
        );
      case ChatOperation.opportunitySearch:
        await _scheduleBatches.runOpportunityBatch(
          shouldContinue: shouldContinue,
          controller: controller,
          thread: live,
          symbols: symbols,
          intervalLabel: intervalLabel,
          mandateSummary: mandateSummary,
          activityEvents: activityEvents,
          notifications: notifications,
        );
      case ChatOperation.tutoring:
        await _scheduleBatches.runTutoringBatch(
          shouldContinue: shouldContinue,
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
}
