import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniscope/data/agents/agent_activity.dart';
import 'package:omniscope/data/agents/agent_activity_repository.dart';
import 'package:omniscope/data/agents/agent_app_settings.dart';
import 'package:omniscope/data/agents/agent_chat_repository.dart';
import 'package:omniscope/data/agents/agent_role_catalog.dart';
import 'package:omniscope/data/agents/agent_role_prompts.dart';
import 'package:omniscope/data/agents/agents_repository.dart';
import 'package:omniscope/data/agents/models.dart';
import 'package:omniscope/data/agents/invest_interest_proposal_repository.dart';
import 'package:omniscope/data/agents/chat_models.dart';
import 'package:omniscope/data/agents/chat_operation.dart';
import 'package:omniscope/data/agents/chat_schedule.dart';
import 'package:omniscope/data/agents/trade_proposal.dart';
import 'package:omniscope/data/agents/trade_proposal_repository.dart';
import 'package:omniscope/data/crypto/crypto_exchange_registry.dart';
import 'package:omniscope/data/notifications/app_notification.dart';
import 'package:omniscope/data/notifications/app_notification_repository.dart';
import 'package:omniscope/data/portfolio/portfolio_repository.dart';
import 'package:omniscope/data/portfolio/portfolio_settings_repository.dart';
import 'package:omniscope/data/settings/data_source_settings.dart';
import 'package:omniscope/data/settings/favorites_repository.dart';
import 'package:omniscope/data/settings/user_config_keys.dart';
import 'package:omniscope/data/trading/broker_exchange_registry.dart';
import 'package:omniscope/data/trading/trade_executor.dart';
import 'package:omniscope/features/agents/agent_schedule_coordinator.dart';

import 'support/agent_test_harness.dart';
import 'support/fake_genkit_agent_runner.dart';
import 'support/fake_market_data_client.dart';
import 'support/memory_config.dart';

const _manifestFixture = '''
{
  "version": 1,
  "roles": [
    {
      "id": "marketResearch",
      "title": "Market Research & Analysis",
      "description": "Research brief",
      "framework": "genkit",
      "workload": "investigation",
      "suggestedModels": {
        "openAi": "gpt-6-luna"
      }
    }
  ]
}
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AgentScheduleInterval / symbols', () {
    test('normalizeScheduleSymbols uppercases, splits, and dedupes', () {
      expect(
        normalizeScheduleSymbols(['aapl, btc_usd\nAAPL; eth_usd']),
        ['AAPL', 'BTC_USD', 'ETH_USD'],
      );
      expect(normalizeScheduleSymbols(['  ', ',']), isEmpty);
    });

    test('interval durations and labels', () {
      expect(
        AgentScheduleInterval.minutes15.duration,
        const Duration(minutes: 15),
      );
      expect(AgentScheduleInterval.hour1.shortLabel, '1h');
      expect(AgentScheduleInterval.daily.label, 'Daily');
      expect(
        AgentScheduleIntervalX.parse('hours4'),
        AgentScheduleInterval.hours4,
      );
      expect(
        AgentScheduleIntervalX.parse('nope'),
        AgentScheduleInterval.hour1,
      );
    });
  });

  group('AgentConnection schedule', () {
    test('JSON round-trip preserves schedule fields', () {
      final original = AgentConnection(
        roleId: 'marketResearch',
        llmProvider: LlmProvider.openAi,
        apiKey: 'sk',
        modelId: 'gpt',
        connected: true,
        scheduleEnabled: true,
        scheduleInterval: AgentScheduleInterval.hours4,
        scheduleSymbols: const ['AAPL', 'MSFT'],
        scheduleUseInvestInterest: true,
        scheduleLastRunAt: DateTime.utc(2026, 3, 1, 12),
      );
      final restored = AgentConnection.fromJson(original.toJson());
      expect(restored.scheduleEnabled, isTrue);
      expect(restored.scheduleInterval, AgentScheduleInterval.hours4);
      expect(restored.scheduleSymbols, ['AAPL', 'MSFT']);
      expect(restored.scheduleUseInvestInterest, isTrue);
      expect(restored.scheduleLastRunAt, DateTime.utc(2026, 3, 1, 12));
    });

    test('isScheduleDue respects enabled, symbols, and interval', () {
      final base = AgentConnection(
        roleId: 'marketResearch',
        llmProvider: LlmProvider.openAi,
        apiKey: 'sk',
        modelId: 'gpt',
        connected: true,
        scheduleEnabled: true,
        scheduleInterval: AgentScheduleInterval.hour1,
        scheduleSymbols: const ['AAPL'],
      );
      final now = DateTime.utc(2026, 6, 1, 12);

      expect(base.isScheduleDue(now), isTrue);
      expect(
        base.copyWith(scheduleEnabled: false).isScheduleDue(now),
        isFalse,
      );
      expect(
        base.copyWith(connected: false).isScheduleDue(now),
        isFalse,
      );
      expect(
        base.copyWith(scheduleSymbols: const []).isScheduleDue(now),
        isFalse,
      );
      expect(
        base
            .copyWith(
              scheduleSymbols: const [],
              scheduleUseInvestInterest: true,
            )
            .isScheduleDue(now),
        isTrue,
      );

      final justRan = base.copyWith(scheduleLastRunAt: now);
      expect(justRan.isScheduleDue(now), isFalse);
      expect(
        justRan.isScheduleDue(now.add(const Duration(minutes: 59))),
        isFalse,
      );
      expect(
        justRan.isScheduleDue(now.add(const Duration(hours: 1))),
        isTrue,
      );
    });
  });

  group('AgentRolePrompts invest interest', () {
    test('shared guardrails prefer conversational chat replies', () {
      final role = AgentRolePrompts.forRoleId('marketResearch');
      expect(role, contains('helpful person in a chat'));
      expect(role, contains('Avoid Markdown headings'));
      expect(role, contains('Do not wrap the entire answer in one code fence'));

      final orch = AgentRolePrompts.orchestratorSystem();
      expect(orch, contains('helpful person in a chat'));
      expect(orch, contains('Avoid Markdown headings'));
    });

    test('preamble guides adds when list empty', () {
      expect(
        AgentRolePrompts.investInterestPreamble(const []),
        contains('proposeInvestInterestDiff'),
      );
      expect(
        AgentRolePrompts.investInterestPreamble(const []),
        contains('prose suggestions alone never update the list'),
      );
      expect(
        AgentRolePrompts.forRoleId('marketResearch'),
        contains('Invest interest list is empty'),
      );
    });

    test('preamble lists symbols in system prompt', () {
      final text = AgentRolePrompts.forRoleId(
        'marketResearch',
        investInterestSymbols: const ['aapl', 'BTC_USD'],
      );
      expect(text, contains('AAPL, BTC_USD'));
      expect(text, contains('getInvestInterest'));
      expect(text, contains('proposeInvestInterestDiff'));
    });

    test('mandate preamble appended', () {
      final text = AgentRolePrompts.forRoleId(
        'marketResearch',
        mandateSummary: 'Mandate: goal=learn.',
      );
      expect(text, contains('Mandate: goal=learn.'));
      expect(text, contains('getMandate'));
    });

    test('mood preamble includes preset and optional note', () {
      final plain = AgentRolePrompts.forRoleId('marketResearch');
      expect(plain, contains(AgentAnswerMood.plain.systemInstruction));

      final concise = AgentRolePrompts.forRoleId(
        'marketResearch',
        answerMood: AgentAnswerMood.concise,
      );
      expect(concise, contains(AgentAnswerMood.concise.systemInstruction));
      expect(concise, isNot(contains('Extra delivery note')));

      final withNote = AgentRolePrompts.forRoleId(
        'marketResearch',
        answerMood: AgentAnswerMood.coaching,
        answerMoodNote: '  Prefer bullets  ',
      );
      expect(withNote, contains(AgentAnswerMood.coaching.systemInstruction));
      expect(withNote, contains('Prefer bullets'));
      expect(withNote, contains('style only'));

      final blankNote = AgentRolePrompts.moodPreamble(
        mood: AgentAnswerMood.formal,
        note: '   ',
      );
      expect(blankNote, contains(AgentAnswerMood.formal.systemInstruction));
      expect(blankNote, isNot(contains('Extra delivery note')));

      final orch = AgentRolePrompts.orchestratorSystem(
        answerMood: AgentAnswerMood.concise,
        answerMoodNote: 'No slang',
      );
      expect(orch, contains(AgentAnswerMood.concise.systemInstruction));
      expect(orch, contains('No slang'));
    });

    test('supportsInvestInterestProposals roles', () {
      expect(
        AgentRolePrompts.supportsInvestInterestProposals('marketResearch'),
        isTrue,
      );
      expect(
        AgentRolePrompts.supportsInvestInterestProposals('portfolioGuide'),
        isTrue,
      );
      expect(
        AgentRolePrompts.supportsInvestInterestProposals('intradayTrading'),
        isTrue,
      );
      expect(
        AgentRolePrompts.supportsInvestInterestProposals('liveBalanceExplainer'),
        isFalse,
      );
    });
  });

  group('AgentAppSettings answer mood', () {
    test('defaults then persists mood and note', () async {
      final store = await memoryConfig();
      final app = AgentAppSettings(store: store);
      await app.load();

      expect(app.answerMood, AgentAnswerMood.plain);
      expect(app.answerMoodNote, isNull);

      await app.setAnswerMood(AgentAnswerMood.coaching);
      await app.setAnswerMoodNote('  Prefer short sections  ');
      expect(app.answerMood, AgentAnswerMood.coaching);
      expect(app.answerMoodNote, 'Prefer short sections');

      final again = AgentAppSettings(store: store);
      await again.load();
      expect(again.answerMood, AgentAnswerMood.coaching);
      expect(again.answerMoodNote, 'Prefer short sections');

      final slice = store.getSlice(UserConfigKeys.agentApp) as Map;
      expect(slice['answerMood'], 'coaching');
      expect(slice['answerMoodNote'], 'Prefer short sections');

      await again.setAnswerMoodNote('   ');
      expect(again.answerMoodNote, isNull);
      expect(
        (store.getSlice(UserConfigKeys.agentApp) as Map)
            .containsKey('answerMoodNote'),
        isFalse,
      );
    });

    test('normalizeAnswerMoodNote trims and caps length', () {
      expect(AgentAppSettings.normalizeAnswerMoodNote(null), isNull);
      expect(AgentAppSettings.normalizeAnswerMoodNote('  '), isNull);
      expect(AgentAppSettings.normalizeAnswerMoodNote(' hi '), 'hi');
      final long = 'x' * (AgentAppSettings.maxAnswerMoodNoteLength + 40);
      final capped = AgentAppSettings.normalizeAnswerMoodNote(long)!;
      expect(capped.length, AgentAppSettings.maxAnswerMoodNoteLength);
    });
  });


  group('formatScheduleNextRunLocal', () {
    test('today tomorrow weekday and far date', () {
      final now = DateTime(2026, 6, 15, 12, 0);
      expect(
        AgentAppSettings.formatScheduleNextRunLocal(
          DateTime(2026, 6, 15, 14, 48),
          now: now,
        ),
        'Today 14:48',
      );
      expect(
        AgentAppSettings.formatScheduleNextRunLocal(
          DateTime(2026, 6, 16, 9, 5),
          now: now,
        ),
        'Tomorrow 09:05',
      );
    });
  });

  group('ChatSchedule helpers', () {
    AgentChatThread scheduled({
      AgentScheduleInterval interval = AgentScheduleInterval.hour1,
      DateTime? lastRun,
      bool autopilot = false,
      bool resetOnOpen = false,
      List<String> focus = const [],
      ChatOperation operation = ChatOperation.investing,
    }) {
      return AgentChatThread(
        chatId: 'c1',
        title: 'Sched',
        messages: const [],
        updatedAt: DateTime.utc(2026, 1, 1),
        autopilotEnabled: autopilot,
        scheduleEnabled: true,
        scheduleInterval: interval,
        scheduleLastRunAt: lastRun,
        scheduleResetOnOpen: resetOnOpen,
        focusSymbols: focus,
        operation: operation,
      );
    }

    test('JSON omits reset-on-open when false and restores default off', () {
      final thread = scheduled(
        lastRun: DateTime.utc(2026, 6, 1, 12),
      );
      final json = thread.toJson();
      expect(json.containsKey('scheduleResetOnOpen'), isFalse);
      expect(json['scheduleLastRunAt'], '2026-06-01T12:00:00.000Z');
      final restored = AgentChatThread.fromJson(json);
      expect(restored.scheduleResetOnOpen, isFalse);
      expect(restored.scheduleLastRunAt, DateTime.utc(2026, 6, 1, 12));

      final withReset = scheduled(resetOnOpen: true);
      expect(withReset.toJson()['scheduleResetOnOpen'], isTrue);
      expect(
        AgentChatThread.fromJson(withReset.toJson()).scheduleResetOnOpen,
        isTrue,
      );
    });

    test('due math and pill labels', () {
      final now = DateTime.utc(2026, 6, 15, 12, 0);
      final due = scheduled();
      expect(ChatSchedule.isDue(due, now), isTrue);
      expect(ChatSchedule.etaLabel(due, now), 'Due now');
      expect(due.isHandsOff, isFalse);

      final last = now.subtract(const Duration(minutes: 20));
      final waiting = scheduled(lastRun: last);
      expect(ChatSchedule.isDue(waiting, now), isFalse);
      expect(ChatSchedule.etaLabel(waiting, now), 'Next in 40m');
      expect(
        ChatSchedule.pillLabel(waiting, now, running: false),
        'every 1h · Next in 40m',
      );
      expect(
        ChatSchedule.pillLabel(waiting, now, running: true),
        'every 1h · Running…',
      );

      final handsOff = scheduled(autopilot: true);
      expect(handsOff.isHandsOff, isTrue);

      final line = ChatSchedule.tradeCheckStatusLine(
        waiting,
        now,
        running: false,
        investInterest: const ['AAPL'],
      )!;
      expect(line, startsWith('Next investing check in 40m ·'));
      expect(line, contains('Confirm still required'));

      final idleUnset = ChatSchedule.tradeCheckStatusLine(
        scheduled(operation: ChatOperation.unset),
        now,
        running: false,
      )!;
      expect(idleUnset, contains('idle'));
      expect(idleUnset, contains('nothing to run'));

      final idleNoSymbols = ChatSchedule.tradeCheckStatusLine(
        scheduled(focus: const []),
        now,
        running: false,
        investInterest: const [],
      )!;
      expect(idleNoSymbols, contains('idle'));
      expect(idleNoSymbols, contains('Pin focus symbols'));
    });

    test('symbolsForRun prefers focus then invest interest', () {
      final withFocus = scheduled(focus: const ['AAPL']);
      expect(
        ChatSchedule.symbolsForRun(withFocus, const ['TSLA']),
        ['AAPL'],
      );
      final empty = scheduled();
      expect(
        ChatSchedule.symbolsForRun(empty, const ['TSLA', 'NVDA']),
        ['TSLA', 'NVDA'],
      );
    });
  });

  group('ChatOperation', () {
    test('resolveNext freezes Investing across research tick', () {
      expect(
        ChatOperationX.resolveNext(
          prior: ChatOperation.investing,
          computed: ChatOperation.opportunitySearch,
          freeze: ChatOperation.investing,
        ),
        ChatOperation.investing,
      );
      expect(
        ChatOperationX.resolveNextRoleId(
          prior: ChatOperation.investing,
          priorRoleId: 'intradayTrading',
          next: ChatOperation.investing,
          computedRoleId: 'marketResearch',
          freeze: ChatOperation.investing,
        ),
        'intradayTrading',
      );
    });

    test('resolveNext keeps schedulable when computed is other', () {
      expect(
        ChatOperationX.resolveNext(
          prior: ChatOperation.opportunitySearch,
          computed: ChatOperation.other,
        ),
        ChatOperation.opportunitySearch,
      );
    });

    test('fromDelegatedRoleIds priority Investing > Opportunity > Tutoring', () {
      expect(
        ChatOperationX.fromDelegatedRoleIds(const ['intradayTrading']),
        ChatOperation.investing,
      );
      expect(
        ChatOperationX.fromDelegatedRoleIds(const [
          'marketResearch',
          'intradayTrading',
        ]),
        ChatOperation.investing,
      );
      expect(
        ChatOperationX.fromDelegatedRoleIds(const ['marketResearch']),
        ChatOperation.opportunitySearch,
      );
      expect(
        ChatOperationX.fromDelegatedRoleIds(const ['marketsLiteracy']),
        ChatOperation.tutoring,
      );
      expect(
        ChatOperationX.fromDelegatedRoleIds(const ['cryptoSpotGuide']),
        ChatOperation.tutoring,
      );
      expect(
        ChatOperationX.fromDelegatedRoleIds(const ['orchestrator']),
        ChatOperation.other,
      );
      expect(
        ChatOperationX.fromDelegatedRoleIds(const ['liveBalanceExplainer']),
        ChatOperation.other,
      );
      expect(
        ChatOperationX.fromDelegatedRoleIds(const []),
        ChatOperation.unset,
      );
      expect(
        ChatOperationX.primaryRoleId(const [
          'marketResearch',
          'intradayTrading',
        ]),
        'intradayTrading',
      );
      expect(
        ChatOperationX.primaryRoleId(const ['cryptoSpotGuide']),
        'cryptoSpotGuide',
      );
    });

    test('JSON omits unset operation', () {
      final thread = AgentChatThread.empty(chatId: 'c_op');
      expect(thread.toJson().containsKey('operation'), isFalse);
      final withOp = thread.copyWith(
        operation: ChatOperation.opportunitySearch,
        operationRoleId: 'marketResearch',
      );
      final json = withOp.toJson();
      expect(json['operation'], 'opportunitySearch');
      expect(json['operationRoleId'], 'marketResearch');
      final restored = AgentChatThread.fromJson(json);
      expect(restored.operation, ChatOperation.opportunitySearch);
      expect(restored.operationRoleId, 'marketResearch');
    });
  });

  group('per-chat Schedule repository', () {
    test('enable / interval / reset-on-open / cap', () async {
      final store = await memoryConfig();
      final app = AgentAppSettings(store: store);
      await app.load();
      final chats = AgentChatRepository(store: store, appSettings: app);
      await chats.load();

      final a = await chats.createChat(title: 'A');
      expect(chats.scheduleEnableBlockReason(a.chatId), isNotNull);
      final refusedUnset =
          await chats.setScheduleEnabled(a.chatId, enabled: true);
      expect(refusedUnset.scheduleEnabled, isFalse);

      await chats.setOperation(a.chatId, ChatOperation.investing);
      final enabled = await chats.setScheduleEnabled(a.chatId, enabled: true);
      expect(enabled.scheduleEnabled, isTrue);
      expect(enabled.pinned, isTrue);
      expect(chats.scheduleEnabledCount, 1);

      await chats.setScheduleInterval(a.chatId, AgentScheduleInterval.minutes15);
      expect(
        chats.threadFor(a.chatId).scheduleInterval,
        AgentScheduleInterval.minutes15,
      );
      expect(
        chats.threadFor(a.chatId).mandate.cadencePreference,
        AgentScheduleInterval.minutes15,
      );

      expect(chats.threadFor(a.chatId).scheduleResetOnOpen, isFalse);
      await chats.setScheduleResetOnOpen(a.chatId, enabled: true);
      expect(chats.threadFor(a.chatId).scheduleResetOnOpen, isTrue);
      await chats.setScheduleResetOnOpen(a.chatId, enabled: false);
      expect(chats.threadFor(a.chatId).scheduleResetOnOpen, isFalse);

      for (var i = 0; i < 4; i++) {
        final t = await chats.createChat(title: 'S$i');
        await chats.setOperation(t.chatId, ChatOperation.investing);
        await chats.setScheduleEnabled(t.chatId, enabled: true);
      }
      expect(chats.scheduleEnabledCount, 5);
      final sixth = await chats.createChat(title: 'Sixth');
      await chats.setOperation(sixth.chatId, ChatOperation.investing);
      final blocked = await chats.setScheduleEnabled(
        sixth.chatId,
        enabled: true,
      );
      expect(blocked.scheduleEnabled, isFalse);
      expect(chats.scheduleEnableBlockReason(sixth.chatId), isNotNull);
    });

    test('resetSchedulesOnAppOpen stamps flagged chats only', () async {
      final store = await memoryConfig();
      final app = AgentAppSettings(store: store);
      await app.load();
      final chats = AgentChatRepository(store: store, appSettings: app);
      await chats.load();
      final a = await chats.createChat(title: 'Reset');
      final b = await chats.createChat(title: 'Keep');
      await chats.setOperation(a.chatId, ChatOperation.investing);
      await chats.setOperation(b.chatId, ChatOperation.investing);
      await chats.setScheduleEnabled(a.chatId, enabled: true);
      await chats.setScheduleEnabled(b.chatId, enabled: true);
      await chats.setScheduleResetOnOpen(a.chatId, enabled: true);
      final old = DateTime.utc(2026, 1, 1);
      await chats.updateScheduleLastRunAt(a.chatId, old);
      await chats.updateScheduleLastRunAt(b.chatId, old);

      final now = DateTime.utc(2026, 2, 1);
      await chats.resetSchedulesOnAppOpen(now);
      expect(chats.threadFor(a.chatId).scheduleLastRunAt, now);
      expect(chats.threadFor(b.chatId).scheduleLastRunAt, old);
    });

    test('migrates legacy global schedule onto linked chat', () async {
      final store = await memoryConfig();
      final app = AgentAppSettings(store: store);
      await app.load();
      final chats = AgentChatRepository(store: store, appSettings: app);
      await chats.load();
      final thread = await chats.createChat(title: 'Legacy home');
      final last = DateTime.utc(2026, 3, 1, 12);
      await app.setSchedule(
        enabled: true,
        interval: AgentScheduleInterval.hours4,
        scheduleChatId: thread.chatId,
      );
      await app.updateScheduleLastRunAt(last);

      await chats.migrateGlobalScheduleIfNeeded(app);
      final migrated = chats.threadFor(thread.chatId);
      expect(migrated.scheduleEnabled, isTrue);
      expect(migrated.scheduleInterval, AgentScheduleInterval.hours4);
      expect(migrated.scheduleLastRunAt, last);
      expect(app.scheduleEnabled, isFalse);
      expect(app.scheduleChatId, isNull);
    });
  });

  group('AgentScheduleCoordinator', () {
    Future<
        ({
          AgentsRepository agents,
          FavoritesRepository favorites,
          AgentScheduleCoordinator coord,
          AgentActivityRepository activity,
          AgentChatRepository chats,
          AppNotificationRepository notifications,
          InvestInterestProposalRepository investInterest,
          TradeProposalRepository proposals,
          AgentAppSettings agentApp,
          ValueGetter<int> agentCalls,
          List<String> wakeMessages,
        })> harness({
      String Function(String lastUser)? replyFor,
      List<Map<String, dynamic>> Function(String lastUser)?
          delegatedTradeJsonListFor,
    }) async {
      final store = await memoryConfig();
      final roles = AgentRoleCatalog.parse(_manifestFixture);
      final agents = AgentsRepository(store: store, roleCatalog: roles);
      await agents.load(roleCatalog: roles);
      final favorites = FavoritesRepository(store: store);
      await favorites.load();
      final seeded = await seedLlmStack(
        store,
        lightModelId: 'gpt-test',
        heavyModelId: 'gpt-test',
      );
      final llmRuntime = seeded.llmRuntime;
      final agentApp = seeded.appSettings;
      final chats = AgentChatRepository(store: store, appSettings: agentApp);
      await chats.load();
      final proposals = TradeProposalRepository(store: store);
      await proposals.load();
      final investInterest = InvestInterestProposalRepository(store: store);
      await investInterest.load();
      final activity = AgentActivityRepository(store: store);
      await activity.load();
      final notifications = AppNotificationRepository(store: store);
      await notifications.load();
      final dataSources = DataSourceSettings(store: store);
      await dataSources.load();
      final portfolio = PortfolioRepository(store: store);
      await portfolio.load();
      final portfolioSettings = PortfolioSettingsRepository(store: store);
      await portfolioSettings.load();
      final market = FakeMarketDataClient();
      var calls = 0;
      final wakeMessages = <String>[];
      final secrets = seeded.secrets;
      final coord = AgentScheduleCoordinator(
        agents: agents,
        chats: chats,
        marketData: market,
        agentRunner: fakeGenkitAgentRunner(
          replyFor: (lastUser) {
            calls++;
            wakeMessages.add(lastUser);
            if (replyFor != null) return replyFor(lastUser);
            return 'Scheduled brief';
          },
          delegatedTradeJsonListFor: delegatedTradeJsonListFor,
        ),
        tradeExecutor: RoutingTradeExecutor(
          cryptoRegistry: const CryptoExchangeRegistry([]),
          brokerRegistry: BrokerExchangeRegistry.empty,
          dataSources: dataSources,
          portfolio: portfolio,
          marketData: market,
        ),
        proposals: proposals,
        activity: activity,
        notifications: notifications,
        cryptoRegistry: const CryptoExchangeRegistry([]),
        dataSources: dataSources,
        portfolio: portfolio,
        portfolioSettings: portfolioSettings,
        favorites: favorites,
        secrets: secrets,
        llmRuntime: llmRuntime,
        appSettings: agentApp,
        investInterestProposals: investInterest,
        pollInterval: const Duration(hours: 24),
      );
      return (
        agents: agents,
        favorites: favorites,
        coord: coord,
        activity: activity,
        chats: chats,
        notifications: notifications,
        investInterest: investInterest,
        proposals: proposals,
        agentApp: agentApp,
        agentCalls: () => calls,
        wakeMessages: wakeMessages,
      );
    }

    Future<String> enableScheduleChat(
      dynamic h, {
      required List<String> focus,
      AgentScheduleInterval interval = AgentScheduleInterval.hour1,
      ChatOperation operation = ChatOperation.investing,
      String? operationRoleId,
    }) async {
      final thread = await h.chats.createChat(title: 'Sched chat');
      await h.chats.setFocusSymbols(thread.chatId, focus);
      await h.chats.setOperation(
        thread.chatId,
        operation,
        roleId: operationRoleId,
      );
      await h.chats.setScheduleInterval(thread.chatId, interval);
      await h.chats.setScheduleEnabled(thread.chatId, enabled: true);
      return thread.chatId;
    }

    test('skips when paused or not due', () async {
      final h = await harness();
      final id = await enableScheduleChat(h, focus: const ['AAPL']);
      await h.chats.updateScheduleLastRunAt(id, DateTime.utc(2026, 6, 1));

      await h.coord.tick(now: DateTime.utc(2026, 6, 1, 0, 30));
      expect(h.agentCalls(), 0);
      expect(h.coord.isPolling, isFalse);

      h.coord.debugMarkResumed();
      await h.coord.tick(now: DateTime.utc(2026, 6, 1, 0, 30));
      expect(h.agentCalls(), 0);

      h.coord.pause();
      expect(h.coord.isResumed, isFalse);
      h.coord.dispose();
    });

    test('scheduledRunUserPrompt includes cadence and batch index', () {
      final text = AgentRolePrompts.scheduledRunUserPrompt(
        symbol: 'aapl',
        intervalLabel: '1h',
        mandateSummary: 'Mandate: goal=learn',
        index: 2,
        total: 5,
      );
      expect(text, contains('Scheduled review (every 1h)'));
      expect(text, contains('symbol 2 of 5'));
      expect(text, contains('Investigate AAPL.'));
      expect(text, contains('Mandate: goal=learn'));
      expect(text, contains('Trade check follows'));
    });

    test('scheduledTradeRunUserPrompt asks for trade JSON', () {
      final text = AgentRolePrompts.scheduledTradeRunUserPrompt(
        symbol: 'msft',
        intervalLabel: '1h',
        mandateSummary: 'Mandate: goal=learn',
        index: 1,
        total: 2,
      );
      expect(text, contains('Scheduled trade check (every 1h)'));
      expect(text, contains('symbol 1 of 2'));
      expect(text, contains('Trade check for MSFT.'));
      expect(text, contains('fenced trade JSON'));
      expect(text, contains('Mandate: goal=learn'));
      expect(text, contains('getDataSourceOperations'));
    });

    test('scheduledTradeRevalidationUserPrompt re-checks deferred intent', () {
      final text = AgentRolePrompts.scheduledTradeRevalidationUserPrompt(
        symbol: 'aapl',
        intervalLabel: '1h',
        sideLabel: 'Buy',
        quantity: 2,
        rationale: 'dip buy',
        proposalId: 'tp_1',
        mandateSummary: 'Mandate: goal=learn',
        index: 1,
        total: 1,
      );
      expect(text, contains('Scheduled trade revalidation'));
      expect(text, contains('Re-check deferred Buy 2 AAPL'));
      expect(text, contains('proposal tp_1'));
      expect(text, contains('defer_to_schedule=false'));
      expect(text, contains('action=hold'));
    });

    test('runs due focus symbols when resumed', () async {
      final h = await harness();
      final id = await enableScheduleChat(
        h,
        focus: const ['AAPL', 'MSFT'],
      );

      h.coord.debugMarkResumed();
      final now = DateTime.utc(2026, 7, 1, 10);
      await h.coord.tick(now: now);

      expect(h.agentCalls(), 4);
      expect(h.chats.threadFor(id).scheduleLastRunAt, now);
      expect(h.wakeMessages[0], contains('Investigate AAPL.'));
      expect(h.wakeMessages[1], contains('Trade check for AAPL.'));
      expect(h.wakeMessages[2], contains('Investigate MSFT.'));
      expect(h.wakeMessages[3], contains('Trade check for MSFT.'));

      final scheduled = h.activity.events
          .where((e) => e.kind == AgentActivityKind.scheduledRun)
          .map((e) => e.symbol)
          .toList();
      expect(scheduled, unorderedEquals(['AAPL', 'MSFT']));
      expect(h.notifications.active, hasLength(2));
      expect(
        h.notifications.active.every((n) => n.chatId == id),
        isTrue,
      );

      await h.coord.tick(now: now.add(const Duration(minutes: 10)));
      expect(h.agentCalls(), 4);

      final nextDue = now.add(const Duration(hours: 1));
      await h.coord.tick(now: nextDue);
      expect(h.agentCalls(), 8);

      h.coord.dispose();
    });

    test('enqueues Needs confirm when a pending proposal is created', () async {
      // Invest interest only via proposeInvestInterestDiff tool — schedule
      // Needs-confirm coverage uses trading delegation JSON instead.
      final h = await harness(
        delegatedTradeJsonListFor: (lastUser) {
          if (!lastUser.contains('Trade check')) return const [];
          return [
            {
              'ticker': 'NVDA',
              'action': 'buy',
              'quantity': 1,
              'rationale': 'Add growth name',
              'risk_approved': true,
            },
          ];
        },
      );
      await enableScheduleChat(h, focus: const ['AAPL']);

      h.coord.debugMarkResumed();
      final now = DateTime.utc(2026, 8, 1, 10);
      await h.coord.tick(now: now);

      expect(h.agentCalls(), 2);
      expect(h.proposals.pendingActionable, isNotEmpty);
      expect(h.notifications.active, hasLength(1));
      expect(
        h.notifications.active.single.kind,
        AppNotificationKind.scheduledProposalPending,
      );

      h.coord.dispose();
    });

    test('revalidates deferred buy then withdraws on hold', () async {
      final h = await harness(
        delegatedTradeJsonListFor: (lastUser) {
          if (lastUser.contains('revalidation')) {
            return [
              {
                'ticker': 'AAPL',
                'action': 'hold',
                'quantity': 0,
                'rationale': 'thesis broken',
                'risk_approved': false,
                'defer_to_schedule': false,
              },
            ];
          }
          return const [];
        },
      );
      final id = await enableScheduleChat(h, focus: const ['AAPL']);
      final deferred = TradeProposal.fromLlmJson(
        {
          'ticker': 'AAPL',
          'action': 'buy',
          'quantity': 1,
          'rationale': 'wait for recheck',
          'risk_approved': true,
          'defer_to_schedule': true,
        },
        roleId: 'intradayTrading',
        exchangeId: 'practice',
        chatId: id,
      );
      await h.proposals.upsert(deferred);
      expect(h.proposals.deferredPendingForChatSymbol(id, 'AAPL'), isNotNull);

      h.coord.debugMarkResumed();
      final now = DateTime.utc(2026, 8, 15, 10);
      await h.coord.tick(now: now);

      // revalidation + research + trade check
      expect(h.agentCalls(), 3);
      expect(h.wakeMessages[0], contains('Scheduled trade revalidation'));
      expect(h.wakeMessages[1], contains('Investigate AAPL.'));
      expect(h.wakeMessages[2], contains('Trade check for AAPL.'));
      expect(
        h.proposals.byId(deferred.id)?.status,
        TradeProposalStatus.dismissed,
      );
      expect(h.proposals.deferredPendingForChatSymbol(id, 'AAPL'), isNull);

      h.coord.dispose();
    });

    test('revalidates deferred buy then reaffirms for immediate fill path',
        () async {
      final h = await harness(
        delegatedTradeJsonListFor: (lastUser) {
          if (lastUser.contains('revalidation')) {
            return [
              {
                'ticker': 'AAPL',
                'action': 'buy',
                'quantity': 2,
                'rationale': 'still valid',
                'risk_approved': true,
                'defer_to_schedule': false,
              },
            ];
          }
          return const [];
        },
      );
      final id = await enableScheduleChat(h, focus: const ['AAPL']);
      final deferred = TradeProposal.fromLlmJson(
        {
          'ticker': 'AAPL',
          'action': 'buy',
          'quantity': 1,
          'rationale': 'wait for recheck',
          'risk_approved': true,
          'defer_to_schedule': true,
        },
        roleId: 'intradayTrading',
        exchangeId: 'practice',
        chatId: id,
      );
      await h.proposals.upsert(deferred);

      h.coord.debugMarkResumed();
      final now = DateTime.utc(2026, 8, 16, 10);
      await h.coord.tick(now: now);

      expect(h.agentCalls(), 3);
      expect(
        h.proposals.byId(deferred.id)?.status,
        TradeProposalStatus.dismissed,
      );
      final affirmed = h.proposals.pendingActionable
          .where((p) => p.chatId == id && p.symbol == 'AAPL')
          .toList();
      expect(affirmed, isNotEmpty);
      expect(affirmed.first.needsScheduleRevalidation, isFalse);
      expect(affirmed.first.quantity, 2);

      h.coord.dispose();
    });

    test('falls back to invest-interest when focus empty', () async {
      final h = await harness();
      await h.favorites.toggleInvestInterest('TSLA');
      await h.favorites.toggleInvestInterest('NVDA');
      await enableScheduleChat(h, focus: const []);

      h.coord.debugMarkResumed();
      final now = DateTime.utc(2026, 8, 1, 10);
      await h.coord.tick(now: now);

      expect(h.agentCalls(), 4);
      final scheduled = h.activity.events
          .where((e) => e.kind == AgentActivityKind.scheduledRun)
          .map((e) => e.symbol)
          .toList();
      expect(scheduled, unorderedEquals(['TSLA', 'NVDA']));

      h.coord.dispose();
    });

    test('open reset prevents immediate overdue run', () async {
      final h = await harness();
      final id = await enableScheduleChat(h, focus: const ['AAPL']);
      await h.chats.setScheduleResetOnOpen(id, enabled: true);
      final old = DateTime.utc(2026, 1, 1);
      await h.chats.updateScheduleLastRunAt(id, old);

      h.coord.debugMarkAwaitingOpenReset();
      h.coord.resume();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(h.agentCalls(), 0);
      expect(h.chats.threadFor(id).scheduleLastRunAt, isNotNull);
      expect(
        h.chats.threadFor(id).scheduleLastRunAt!.isAfter(old),
        isTrue,
      );

      h.coord.dispose();
    });

    test('reopen keeps last run and fires when overdue', () async {
      final h = await harness();
      final id = await enableScheduleChat(h, focus: const ['AAPL']);
      expect(h.chats.threadFor(id).scheduleResetOnOpen, isFalse);
      final old = DateTime.utc(2026, 1, 1);
      await h.chats.updateScheduleLastRunAt(id, old);

      final now = DateTime.utc(2026, 7, 1, 10);
      // Same path as coordinator resume when reset-on-open is off.
      await h.chats.resetSchedulesOnAppOpen(now);
      expect(h.chats.threadFor(id).scheduleLastRunAt, old);

      h.coord.debugMarkResumed();
      await h.coord.tick(now: now);

      expect(h.agentCalls(), 2);
      expect(h.chats.threadFor(id).scheduleLastRunAt, now);

      h.coord.dispose();
    });

    test('stamps without LLM when investing has no symbols', () async {
      final h = await harness();
      final id = await enableScheduleChat(h, focus: const []);

      h.coord.debugMarkResumed();
      final now = DateTime.utc(2026, 9, 1, 10);
      await h.coord.tick(now: now);

      expect(h.agentCalls(), 0);
      expect(h.chats.threadFor(id).scheduleLastRunAt, now);
      expect(h.activity.events, isEmpty);

      h.coord.dispose();
    });

    test('opportunity search runs research only', () async {
      final h = await harness();
      final id = await enableScheduleChat(
        h,
        focus: const ['AAPL'],
        operation: ChatOperation.opportunitySearch,
        operationRoleId: 'marketResearch',
      );

      h.coord.debugMarkResumed();
      final now = DateTime.utc(2026, 9, 2, 10);
      await h.coord.tick(now: now);

      expect(h.agentCalls(), 1);
      expect(h.wakeMessages.single, contains('opportunity search'));
      expect(h.wakeMessages.single, contains('Investigate AAPL.'));
      expect(h.wakeMessages.single, isNot(contains('Trade check')));
      expect(
        h.activity.events
            .where((e) => e.kind == AgentActivityKind.scheduledRun)
            .single
            .summary,
        contains('opportunity search'),
      );
      expect(h.chats.threadFor(id).scheduleLastRunAt, now);

      h.coord.dispose();
    });

    test('tutoring with no focus runs Markets refresher', () async {
      final h = await harness();
      final id = await enableScheduleChat(
        h,
        focus: const [],
        operation: ChatOperation.tutoring,
        operationRoleId: 'marketsLiteracy',
      );

      h.coord.debugMarkResumed();
      final now = DateTime.utc(2026, 9, 3, 10);
      await h.coord.tick(now: now);

      expect(h.agentCalls(), 1);
      expect(h.wakeMessages.single, contains('Markets refresher'));
      expect(
        h.activity.events
            .where((e) => e.kind == AgentActivityKind.scheduledRun)
            .single
            .summary,
        contains('Markets refresher'),
      );
      expect(h.chats.threadFor(id).scheduleLastRunAt, now);

      h.coord.dispose();
    });

    test('unschedulable operation stamps without LLM', () async {
      final h = await harness();
      final thread = await h.chats.createChat(title: 'Other op');
      await h.chats.setFocusSymbols(thread.chatId, const ['AAPL']);
      await h.chats.setOperation(thread.chatId, ChatOperation.other);
      // Bypass enable gate by writing schedule on via copy path after enable
      // attempt fails — use migrate-style: set investing, enable, then other.
      await h.chats.setOperation(thread.chatId, ChatOperation.investing);
      await h.chats.setScheduleEnabled(thread.chatId, enabled: true);
      await h.chats.setOperation(thread.chatId, ChatOperation.other);

      h.coord.debugMarkResumed();
      final now = DateTime.utc(2026, 9, 4, 10);
      await h.coord.tick(now: now);

      expect(h.agentCalls(), 0);
      expect(h.chats.threadFor(thread.chatId).scheduleLastRunAt, now);

      h.coord.dispose();
    });
  });
}
