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
import 'package:omniscope/data/agents/chat_schedule.dart';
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
      bool resetOnOpen = true,
      List<String> focus = const [],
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
      );
    }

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
      )!;
      expect(line, startsWith('Next trade check in 40m ·'));
      expect(line, contains('Confirm still required'));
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

  group('per-chat Schedule repository', () {
    test('enable / interval / reset-on-open / cap', () async {
      final store = await memoryConfig();
      final app = AgentAppSettings(store: store);
      await app.load();
      final chats = AgentChatRepository(store: store, appSettings: app);
      await chats.load();

      final a = await chats.createChat(title: 'A');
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

      await chats.setScheduleResetOnOpen(a.chatId, enabled: false);
      expect(chats.threadFor(a.chatId).scheduleResetOnOpen, isFalse);

      for (var i = 0; i < 4; i++) {
        final t = await chats.createChat(title: 'S$i');
        await chats.setScheduleEnabled(t.chatId, enabled: true);
      }
      expect(chats.scheduleEnabledCount, 5);
      final sixth = await chats.createChat(title: 'Sixth');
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
      await chats.setScheduleEnabled(a.chatId, enabled: true);
      await chats.setScheduleEnabled(b.chatId, enabled: true);
      await chats.setScheduleResetOnOpen(b.chatId, enabled: false);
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
          AgentAppSettings agentApp,
          ValueGetter<int> agentCalls,
          List<String> wakeMessages,
        })> harness({
      String Function(String lastUser)? replyFor,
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
        agentApp: agentApp,
        agentCalls: () => calls,
        wakeMessages: wakeMessages,
      );
    }

    Future<String> enableScheduleChat(
      dynamic h, {
      required List<String> focus,
      AgentScheduleInterval interval = AgentScheduleInterval.hour1,
    }) async {
      final thread = await h.chats.createChat(title: 'Sched chat');
      await h.chats.setFocusSymbols(thread.chatId, focus);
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

    test('skips Activity Alerts when a pending proposal is created', () async {
      final h = await harness(
        replyFor: (_) =>
            'Review done.\n\n```json\n'
            '{"type":"invest_interest","add":["NVDA"],"rationale":"Add growth name"}\n'
            '```\n',
      );
      await enableScheduleChat(h, focus: const ['AAPL']);

      h.coord.debugMarkResumed();
      final now = DateTime.utc(2026, 8, 1, 10);
      await h.coord.tick(now: now);

      expect(h.agentCalls(), 2);
      expect(h.investInterest.pendingActionable, isNotEmpty);
      expect(h.notifications.active, isEmpty);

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
  });
}
