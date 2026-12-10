# AGENTS.md — Omniscope

Guidance for coding agents and humans extending this repo.

## Purpose

Omniscope helps people **learn investing and personal finance** with a simple GUI.  
v0 is a Flutter POC with **no user accounts**. Supported targets: **Linux**, **Windows**, **Android**, **Apple** (**iOS** and **macOS**), and **Web**.

### Cross-platform (required)

**Every change must stay compatible** with Linux, Windows, Android, iOS, macOS, and Web. Do not ship OS-specific behavior, packages, paths, or native glue that break or omit any of those targets. See `.cursor/rules/cross-platform.mdc`.

### Non-goals (v0)

- Real brokerage, KYC, or cloud sync
- Auth / multi-user accounts
- News, fundamentals, alerts, or **remote free-universe** ticker search (Yahoo autocomplete of arbitrary listings). In-app curated symbol search (Markets quote panes over the watchlist / crypto catalog / favorites) is supported.

## Documentation map

| Read first | Path | Use when |
|------------|------|----------|
| **This file** | [`AGENTS.md`](AGENTS.md) | Code changes: stack, market data, agents, UX, commands |
| Product overview | [`README.md`](README.md) | Features, quick start, disclaimer |
| Development setup | [`docs/development.md`](docs/development.md) | Flutter, toolchains, `make run`, hooks |
| Build & release | [`docs/build-and-release.md`](docs/build-and-release.md) | `make build*`, CI workflows, `v*` tags |
| Container | [`docs/container.md`](docs/container.md) | Podman, GHCR, Containerfile sync |
| Architecture | [`docs/architecture.md`](docs/architecture.md) | `lib/` tree, market-data overview, icons/splash |

Do not duplicate long CI/release/Linux package lists here — link the doc and keep one canonical copy.

## Coding-assistant tooling

Editor AI helpers (Cursor, Codex, Claude Code, and similar) — **not** the in-app Agents tab (Genkit Dart).

**Single source of truth:** root [`AGENTS.md`](AGENTS.md) (this file) plus [`.agents/skills/`](.agents/skills/). Do **not** add parallel `.claude/` or `.codex/` instruction trees that restate product rules (brand, UX, cross-platform, in-app agents). Those rules stay in [`.cursor/rules/`](.cursor/rules/) for Cursor and in this handbook for every agent.

| Path | Role |
|------|------|
| [`AGENTS.md`](AGENTS.md) | Shared project guidance for Codex, Claude Code, Cursor, and humans |
| [`.agents/skills/`](.agents/skills/) | Official Flutter + Dart [Agent Skills](https://docs.flutter.dev/ai/tools) plus [Genkit](https://genkit.dev/docs/dart/get-started/) (on-demand recipes: layouts, tests, analysis, Genkit flows, etc.) |
| [`skills-lock.json`](skills-lock.json) | Pin file for `make agent-skills` / `npx skills` — keep committed with `.agents/skills/` |
| [`.cursor/rules/`](.cursor/rules/) | Cursor-only persistent Omniscope product rules plus official [`flutter-hot-reload.mdc`](.cursor/rules/flutter-hot-reload.mdc) |
| [`.cursor/mcp.json`](.cursor/mcp.json) | Cursor Dart / Flutter MCP server (`dart mcp-server`) for analyzer, tests, and runtime hot reload |

### How each tool discovers guidance

| Tool | Instructions | Skills | Notes |
|------|--------------|--------|-------|
| **Codex** | Root `AGENTS.md` | [`.agents/skills/`](.agents/skills/) | No committed `.codex/` required. Add `.codex/config.toml` later only for shared project MCP/hooks when the project is trusted; otherwise keep Codex config in `~/.codex/`. |
| **Claude Code** | Same `AGENTS.md` (Claude can load it in place of `CLAUDE.md`) | Keep skills under `.agents/skills/` (`make agent-skills`); do not re-home them under `.claude/skills/` | No committed `.claude/` instruction mirror. Add a thin root `CLAUDE.md` (pointer + `make check` / `make run` only) or `.claude/` settings/MCP only if a real Claude Code gap appears. |
| **Cursor** | This file + [`.cursor/rules/`](.cursor/rules/) | [`.agents/skills/`](.agents/skills/) | Dart MCP via [`.cursor/mcp.json`](.cursor/mcp.json). |

Refresh vendored skills from upstream:

```bash
make agent-skills
# or:
# npx skills add flutter/agent-plugins --skill '*' --agent universal --yes
# npx skills add dart-lang/skills --skill '*' --agent universal --yes
# npx skills add genkit-ai/skills --skill developing-genkit-dart --agent universal --yes
```

Optional: install the [Dart and Flutter Cursor marketplace plugin](https://docs.flutter.dev/ai/get-started) (`/add-plugin dart-flutter` or Customize → Dart and Flutter) for a machine-local bundle of skills + MCP; the committed `.agents/skills/` and `.cursor/mcp.json` already cover the project for anyone who clones the repo.

**Hot reload vs restart:** Enable the Dart MCP server in Cursor (Tools / MCP) so [`flutter-hot-reload.mdc`](.cursor/rules/flutter-hot-reload.mdc) can call `hot_reload` / `hot_restart` against a running app. UI edits under `lib/` → hot reload. Changes to [`lib/main.dart`](lib/main.dart), the provider graph, or `initState` wiring → hot restart.

Do not confuse this with **Agents** in the app (Genkit chat / Confirm trades). [`.agents/`](.agents/) is editor skills only.

## Stack

| Layer | Choice |
|-------|--------|
| UI kit | **`shadcn_ui` only** — root app is `ShadApp` |
| Charts | In-repo `CustomPaint` ([`lib/widgets/price_line_chart.dart`](lib/widgets/price_line_chart.dart), [`lib/widgets/allocation_pie_chart.dart`](lib/widgets/allocation_pie_chart.dart)) — do **not** add `fl_chart` or other chart UI packages unless product explicitly changes this rule |
| State | `provider` |
| HTTP | `http` |
| Local persistence | `omniscope.json` via [`UserConfigStore`](lib/data/settings/user_config_store.dart) (`path_provider`; Web uses a prefs blob) |
| Market data | `MarketDataClient` → `CachingMarketDataClient` → `RoutingMarketDataClient` (Yahoo equities + crypto registry; in-memory quote/history TTL) |
| Crypto exchanges | `CryptoExchangeClient` + `CryptoExchangeRegistry` (Crypto.com first) |

Do not add Material-first screens, Cupertino app shells, or a second component library. Prefer `ShadButton`, `ShadCard`, `ShadInput`, `ShadDialog`, `ShadToast` / `ShadToaster`, `ShadProgress`, etc.

`ThemeMode` / `Brightness` may be imported from Flutter as needed to configure `ShadApp`; that does not mean building Material UIs.

## Layout conventions

```text
lib/
  main.dart                 # wire dependencies once
  app.dart                  # ShadApp + theme
  core/                     # shared pure helpers (formatting, constants, fade routes)
  data/<domain>/            # models, repositories, API clients
  features/<feature>/       # screens, feature-local widgets, screen-scoped controllers
                            # (Home tab = PortfolioScreen)
  widgets/                  # shared presentational widgets
```

- Keep **screens thin**: load state, call services, compose UI.
- Map provider-specific JSON **inside** the Yahoo / crypto exchange client, not in widgets.
- Feature folders own their screens; shared chart stays under `widgets/`.
- **Screen-scoped `ChangeNotifier`s** (provided at the route/screen with `ChangeNotifierProvider`, not in `main.dart`) own feature async: [`QuotesListController`](lib/features/quotes/quotes_list_controller.dart), [`PortfolioScreenController`](lib/features/portfolio/portfolio_screen_controller.dart), [`AssetDetailController`](lib/features/asset_detail/asset_detail_controller.dart), [`AgentChatController`](lib/features/agents/agent_chat_controller.dart). Use load-generation tokens so stale responses are ignored.
- Shared chrome: `SubscreenAppBar`, `AppEmptyView`, `QuotesAsyncBody`, `MetricStat`, `SummaryWell`, `ThemedAccordionItem`, [`MasterDetailShell`](lib/widgets/master_detail_shell.dart) / `MasterDetailNavList` / `MasterDetailNavTile` / `MasterDetailContentPane` (Portfolio, Markets, Settings, Agents — content always visible; burger toggles nav — push layout at ≥720, overlay drawer below), `pushFadePage` / `FadePageRoute`, [`AgentLaunchButton`](lib/widgets/agent_launch_button.dart) (in-context Investigate / Trade check), [`SymbolSearchBar`](lib/widgets/symbol_search.dart) (Markets quote panes curated symbol search → asset detail). Prefer [`showAppToast`](lib/widgets/app_toast.dart) over raw `ShadToaster`.
- Quote lists (Markets equity kinds + crypto exchange spot) always go through [`MarketDataClient`](lib/data/market/market_data_client.dart) — never call `CryptoExchangeClient.getQuotes` from UI.

## Market data — always use `MarketDataClient`

Widgets and portfolio code must depend on [`MarketDataClient`](lib/data/market/market_data_client.dart) only.  
**Never** call Yahoo / exchange URLs from UI code.

Default wiring in [`lib/main.dart`](lib/main.dart):

```dart
CachingMarketDataClient(
  RoutingMarketDataClient(
    equitiesRegistry: EquityDataSourceRegistry([
      EquityDataSourceEntry(
        source: YahooMarketDataClient.meta,
        client: YahooMarketDataClient(),
      ),
    ]),
    cryptoRegistry: CryptoExchangeRegistry([CryptoComExchangeClient()]),
    dataSources: dataSourceSettings, // Settings → enable/disable (config slice)
  ),
)
```

Settings persists opt-outs in the unified config `dataSources` slice ([`DataSourceSettings`](lib/data/settings/data_source_settings.dart)) so new providers default to on. Markets / Crypto / Portfolio / routing only use enabled sources.

### Current API

- `Future<List<Quote>> getQuotes(List<String> symbols)`
- `Future<List<Candle>> getHistory(String symbol, {required String range, required String interval})`

### Adding an equities / general provider

1. Create `lib/data/market/<name>_market_data_client.dart` implementing `MarketDataClient`.
2. Add a stable `EquityDataSource` meta (`id`, `displayName`, optional `description`) on the client (see `YahooMarketDataClient.meta`).
3. Map that provider’s DTOs → `Quote` / `Candle`.
4. Register an `EquityDataSourceEntry` in `EquityDataSourceRegistry` in [`lib/main.dart`](lib/main.dart).
5. Document keys, rate limits, and terms in [`README.md`](README.md) **Market data** (user-facing) and note wiring in [`docs/architecture.md`](docs/architecture.md) if needed.
6. Prefer injecting via `Provider<MarketDataClient>` so tests can fake the client.

### Yahoo notes

- Base: `https://query1.finance.yahoo.com/v8/finance/chart/{symbol}`
- Send a browser-like `User-Agent` on native targets only (browsers forbid setting it).
- **Web CORS:** Yahoo omits `Access-Control-Allow-Origin`; [`YahooMarketDataClient`](lib/data/market/yahoo_market_data_client.dart) prefixes chart URLs with `https://proxy.cors.dev/` when `kIsWeb` so Chrome/Web builds can load equities. Native keeps a direct call. Do not send custom headers that trigger preflight through the free proxy.
- Encode symbols (`^GSPC`, forex `EURUSD=X`, etc.).
- Unofficial / unstable; handle HTTP errors and empty `chart.result` gracefully.
- Educational use; do not scrape aggressively.

Default Markets watchlist: [`lib/data/market/models.dart`](lib/data/market/models.dart) (`defaultWatchlistEntries` / `defaultWatchlist`) — curated Yahoo symbols (no free “list all” API). Markets tab ([`MarketsScreen`](lib/features/markets/markets_screen.dart)) uses master–detail for **Favorites / Invest interest / Indices / ETFs / Stocks** plus each enabled **crypto exchange** ([`MarketFavoritesPane`](lib/features/markets/market_favorites_body.dart), [`MarketInvestInterestPane`](lib/features/markets/market_invest_interest_body.dart), [`MarketKindPane`](lib/features/markets/market_kind_body.dart), [`CryptoExchangePairsPane`](lib/features/crypto/crypto_exchange_pairs_body.dart)); equity kinds load `watchlistSymbolsForKind` in pages via [`QuotesListController`](lib/features/quotes/quotes_list_controller.dart) as a flat quote list (same pattern as crypto spot pairs). Favorites and Invest interest are separate ordered lists for equities and spot pairs (a symbol may be in both or either).

## Crypto exchanges — `CryptoExchangeClient`

Reusable public-market abstraction for crypto venues (spot quotes + history). UI uses the registry / router — never venue URLs.

```text
lib/data/venues/                    # shared LiveVenueCapabilities, credential schemas, VenueCatalog
lib/data/crypto/
  crypto_exchange.dart              # id, displayName, defaultSymbols
  crypto_exchange_client.dart       # abstract public API (+ optional live portfolio)
  crypto_exchange_registry.dart     # Crypto group subgroups + symbol routing
  exchange_portfolio.dart           # re-exports venues/exchange_portfolio.dart
  crypto_com/crypto_com_exchange_client.dart
lib/data/brokers/
  alpaca/                           # Alpaca paper/live portfolio + orders
```

Venues register in **one place**: [`VenueCatalog.build`](lib/data/venues/venue_catalog.dart) (wired from [`lib/main.dart`](lib/main.dart)). Settings → Data sources rows (enable + Configure) and config `secrets` key ids are **derived from the catalog** — do not hard-code per-venue Settings widgets.

### Adding a crypto exchange

1. Create `lib/data/crypto/<venue>/` with a `CryptoExchangeClient` (+ DTO mapping file).
2. Map that venue’s DTOs → `Quote` / `Candle`; implement `handlesSymbol`.
3. Optionally override `canFetchPortfolio` / `fetchPortfolio` / orders; declare a static `VenueCredentialSchema`.
4. Append one `VenueRegistration.crypto(...)` line in [`VenueCatalog.build`](lib/data/venues/venue_catalog.dart) and add the id to `VenueCatalog.knownCredentialVenueIds`.
5. Document `OMNISCOPE_<EXCHANGE_ID>_API_{KEY|SECRET|TOKEN}` as config `secrets` / canary process-env key names (Settings → Data sources).
6. It appears as one Settings → Data sources row (enable + Configure) automatically (enabled by default via [`DataSourceSettings`](lib/data/settings/data_source_settings.dart)).
7. Document public endpoints / terms in [`README.md`](README.md) **Market data** (user-facing) and note wiring in [`docs/architecture.md`](docs/architecture.md) if needed.
8. Add recorded response fixtures under `test/fixtures/venues/<id>/` and MockClient contract tests (see **Venue API health** below); extend [`tool/venue_canary.dart`](tool/venue_canary.dart) probes for the new venue.

### Adding a broker venue (stocks / ETFs)

1. Create `lib/data/brokers/<venue>/` implementing [`BrokerExchangeClient`](lib/data/trading/broker_exchange_client.dart) (+ DTO / auth helpers). Keep equities **quotes on Yahoo** / `MarketDataClient` — brokers are private portfolio + orders.
2. Override live portfolio + order methods; declare `VenueCredentialSchema` (use `supportsTradingMode` when paper/live hosts differ).
3. Append one `VenueRegistration.broker(...)` in [`VenueCatalog.build`](lib/data/venues/venue_catalog.dart) and update `knownCredentialVenueIds`.
4. Document `OMNISCOPE_<EXCHANGE_ID>_API_{KEY|SECRET|TOKEN}` (and optional `_TRADING_MODE`) as config `secrets` / canary process-env key names.
5. Settings → Data sources shows one broker row (enable + Configure) automatically; Live portfolio / Confirm stay gated until key+secret unlock `canFetchPortfolio` / `canPlaceOrders`.
6. Add fixtures + canary portfolio probe (same **Venue API health** rules as crypto).

### Venue API health

Do **not** add curl suites or live network calls to `make check` / pre-push. Track APIs with two layers:

| Layer | When | Role |
|-------|------|------|
| **Fixture contract tests** | Every PR (`make check`) | Checked-in JSON under [`test/fixtures/venues/`](test/fixtures/venues/) + [`VenueHttpFixtures`](test/support/venue_http_fixtures.dart) / `MockClient` — proves adapters still parse known shapes |
| **Live canary** | `make venue-canary` or scheduled [`.github/workflows/venue-canary.yml`](.github/workflows/venue-canary.yml) | Hits real endpoints through Dart clients ([`tool/venue_canary.dart`](tool/venue_canary.dart)); writes `build/venue-canary.json` + markdown matrix. Tag `live_canary` is excluded from [`tool/flutter_checks.sh`](tool/flutter_checks.sh) |

**Refresh ritual** when a canary fails on parse: capture a fresh public response into `test/fixtures/venues/<id>/`, fix the adapter, keep the updated fixture as the regression. Prefer fixtures over inline JSON so schema drift is visible in git diffs. Public probes always run; portfolio probes need `OMNISCOPE_*` in the process environment, local `omniscope.json` `secrets`, or optional GitHub Actions secrets. Canary **never** places live orders.

### Crypto.com notes

- Base: `https://api.crypto.com/exchange/v1/`
- Public (no key): `get-tickers`, `get-candlestick`
- Optional private credentials: `OMNISCOPE_CRYPTO_COM_API_KEY`, `_API_SECRET`, `_API_TOKEN` via Settings → Data sources → Configure (persisted in `omniscope.json` `secrets`)
- Live portfolio (key **and** secret): `POST /private/user-balance` (HMAC-SHA256) → Portfolio tab **Live** subgroup
- Live orders (same credentials): `POST /private/create-order` (+ cancel / get-order-detail) via [`canPlaceOrders`](lib/data/crypto/crypto_exchange_client.dart) → agent Confirm / Autopilot through [`TradeExecutor`](lib/data/trading/trade_executor.dart)
- Spot symbols: `BTC_USD`, `ETH_USD`, … Curated `defaultSymbols` plus live catalog from `public/get-instruments` (`browseSymbols`); exchange screen paginates quote fetches.
- Educational use; do not scrape aggressively.

### Alpaca notes

- Paper: `https://paper-api.alpaca.markets` · Live: `https://api.alpaca.markets`
- Credentials: `OMNISCOPE_ALPACA_API_KEY` / `_API_SECRET` + optional `OMNISCOPE_ALPACA_TRADING_MODE=paper|live` (Settings Paper/Live control; paper and live use **different** Alpaca key pairs)
- Live portfolio: `GET /v2/account` + `GET /v2/positions` → Portfolio **Live**
- Orders: `POST /v2/orders` (+ cancel / get) when credentials are set → agent Confirm / Autopilot
- Not a Markets quote source — equities charts stay on Yahoo
- Educational use; review Alpaca terms before redistribution

### Crypto UI

- Markets sidebar lists each enabled venue; selecting one opens [`CryptoExchangePairsPane`](lib/features/crypto/crypto_exchange_pairs_body.dart) (Spot pairs). Starred pairs join the shared Markets Favorites list.

## Agents (AI helpers)

Optional on-device LLM helpers for roles listed in the Genkit role catalog. **Agent prompts treat every portfolio as capital at risk** — do not tell agents that Practice is fake/simulated or that investing is “for learning only.” (Product UI may still label in-app Practice books as paper for humans; that framing stays out of LLM system prompts, tool descriptions, and portfolio context.) Users Confirm trade suggestions; Autopilot is a **per-chat** opt-in (Agents list pill + shared [`AgentChatOptionsMenu`](lib/features/agents/agent_chat_options_menu.dart) on list rows and the chat title ⋯).

**Practice books and live exchanges are both valid agent trade targets.** Users may keep up to **5** named practice books (create / rename / delete; always ≥1). Live venues support optional **nicknames**. Each chat can set a preferred **Autopilot portfolio** (Agents list / chat ⋯ **Agent settings…**); Confirm uses that when set, otherwise asks the user to pick (practice books + live venues). Agents list rows show status pills (Operation, portfolio, Auto-approve, Memory, Schedule) — **never** in the chat title / app bar. Autopilot requires a preferred portfolio (or a single available target). With no live credentials, the primary Practice book unlocks trading Runs and is the default target. Live venues still need credentials under Settings → Data sources.

**Chat Operation** — after each Genkit turn, Dart maps orchestrator `delegatedRoleIds` to a per-chat [`ChatOperation`](lib/data/agents/chat_operation.dart) (`investing` / `opportunitySearch` / `tutoring` / `other` / unset) plus optional `operationRoleId`. Priority when multiple specialties: Investing (`intradayTrading`) > Opportunity search (`marketResearch`) > Tutoring (`marketsLiteracy` / `cryptoSpotGuide`) > other. Updates are **sticky/monotonic**: schedulable Operations are not downgraded to `other` on orchestrator-only replies, and Schedule batches **freeze** the Operation (e.g. Investing stays Investing across a Market Research tick). Shown as [`OperationStatusPill`](lib/widgets/operation_status_pill.dart) on Agents sidebar rows. Not user-picked.

### Role → Genkit (in-process)

| Role | Framework | Workload | Model preset |
|------|-----------|----------|--------------|
| **Market Research & Analysis** | **Genkit** | Investigation | Prefer **lighter** models |
| **Live Balance Explainer** | **Genkit** | Investigation | Prefer **lighter** models |
| **Portfolio & Allocation Guide** | **Genkit** | Investigation | Prefer **lighter** models |
| **Intraday Execution & Risk Control** | **Genkit** | Trading | Prefer **heavier** models |
| **Crypto Spot Primer** | **Genkit** | Investigation | Prefer **lighter** models |
| **Markets & Instruments Tutor** | **Genkit** | Investigation | Prefer **lighter** models |

The specialty catalog is **populated from** [`assets/agents/manifest.json`](assets/agents/manifest.json). Chat turns run **in-process Genkit** via an **orchestrator** (`omniscope_orchestrator`) plus specialty `defineAgent`s and `agents()` middleware ([`GenkitAgentRunner`](lib/data/agents/genkit/genkit_agent_runner.dart)) — not HTTP agent serving and not Python.

**Default UX:** Settings → Agents holds **multi-provider** API keys plus **light/heavy** model picks ([`LlmRuntimeSettings`](lib/data/agents/llm_runtime_settings.dart) / [`LlmModelRouter`](lib/data/agents/llm_model_router.dart)), plus shared memory and Schedule help. The Agents **shell tab** is **agent-agnostic chats** + **starter prompts** (one per catalog specialty). There is **no** per-role Connect card. Catalog specialties stay registered (not user-disableable); the orchestrator’s `agents()` peer list is filtered per chat Operation / launch intent. Answer mood, Autopilot portfolio, and Schedule are **per chat** ([`ChatAgentSettings`](lib/data/agents/chat_agent_settings.dart) / thread Schedule via **Schedule…**). Autopilot on/off is also per chat. Legacy deep-link id `connections` still opens Settings → Agents.

Genkit plugins (`genkit_google_genai`, `genkit_openai`, `genkit_anthropic`) talk to providers under the hood. Investigation specialties prefer the light model; trading prefers heavy — on whichever configured provider has a key.

### Layout

```text
assets/agents/manifest.json     # role catalog (ids, workload, model presets)
assets/agents/llm_models.json   # selectable models per provider (data-driven)
omniscope.json                  # secrets + all prefs (UserConfigStore; not in git)

lib/data/agents/                # models, AgentsRepository, catalog, prompts
  genkit/                       # GenkitAgentRunner, AgentToolRegistry, tools, runtime factory
lib/data/trading/               # TradeExecutor, order models, BrokerExchangeRegistry
lib/features/agents/            # Agents tab UI (chats / starters / orchestrator)
lib/features/activity/          # Activity shell tab (historical archive)
```

### Prompt source of truth

1. **Role catalog** — [`assets/agents/manifest.json`](assets/agents/manifest.json): ids, titles, framework (`genkit`), model presets. No prompt bodies.
2. **In-app Genkit prompts** — [`agent_role_prompts.dart`](lib/data/agents/agent_role_prompts.dart): system + Run user templates for `defineAgent`.
3. **Agent tools (ACL)** — [`agent_tool_registry.dart`](lib/data/agents/genkit/agent_tool_registry.dart): catalog of tool ids + which specialty may invoke them. Implementations stay in [`OmniscopeAgentTools.defineAll`](lib/data/agents/genkit/omniscope_agent_tools.dart); `forRole`, system-prompt “Available tools”, and robustness T all read the registry.

Trade proposal fields `{ticker, action, quantity, rationale, risk_approved}` — [`TradeProposalLlmSchema.canonicalLlmKeys`](lib/data/agents/trade_proposal.dart).

### Adding an agent tool

1. Implement with `ai.defineTool` in [`OmniscopeAgentTools.defineAll`](lib/data/agents/genkit/omniscope_agent_tools.dart). Extend [`OmniscopeAgentToolDeps`](lib/data/agents/genkit/omniscope_agent_tools.dart) / chat-controller wiring if the tool needs new services.
2. Add a stable id to [`AgentToolIds`](lib/data/agents/genkit/agent_tool_registry.dart) + catalog entry, and grant it on the target role ids in `AgentToolRegistry.toolsByRole`.
3. Prompts (`AgentRolePrompts.toolsPreamble`) update from the registry — no separate hand-maintained tool lists.
4. Add/adjust unit tests in `test/agent_tool_registry_test.dart`.

### Live trade suggestions (in-app)

- The trading specialty (or orchestrator forwarding its result) emits fenced trade JSON → [`TradeProposal`](lib/data/agents/trade_proposal.dart). Confirm still gates fills.
- [`TradeExecutor`](lib/data/trading/trade_executor.dart) routes Confirm / Autopilot to Practice or live venues with `canPlaceOrders` (Crypto.com + Alpaca).
- Chat shows Confirm / Dismiss for trade and Invest interest; Autopilot is **per chat** (default **off**; **user-only** toggle via status pill on the Agents list or shared [`AgentChatOptionsMenu`](lib/features/agents/agent_chat_options_menu.dart) on list rows / chat title — agents cannot enable or disable it and must ask the user to use that UI). At most **5** chats may have Autopilot on ([`AgentChatRepository.maxAutopilotEnabledChats`](lib/data/agents/agent_chat_repository.dart)); enabling Autopilot **auto-pins** that chat (Unpin still allowed; disable leaves pin) and flushes pending add-only Invest interest. When that chat has Autopilot on, risk-approved trades auto-submit to the Settings default portfolio, and investigation roles (`marketResearch`, `portfolioGuide`) may **auto-add** Invest interest symbols (add-only — remove/set still need Confirm). Autopilot also enforces that chat’s Mandate **max notional**, **max Autopilot fills per UTC day**, and optional **max daily realized loss** (loss stop turns Autopilot off on that chat). Executed proposals store fill price / notional / optional realized P&L; chat app-bar **$** icon and ⋯ **P&L & pending…** open a chat-scoped overview (totals, per-symbol profit/loss, pending Confirm orders) via [`AgentPnlService`](lib/data/agents/agent_pnl_service.dart) / [`chat_activity_overview.dart`](lib/features/agents/chat_activity_overview.dart); trading/portfolio tools expose read-only `getAgentPnl`.
- **Shared memory** — durable facts in the `agentMemory` config slice ([`AgentMemoryRepository`](lib/data/agents/agent_memory_repository.dart)), shared across chats that have Memory on (cap **50** facts × **280** chars; optional tags like `preference`, `lesson`, `symbol:AAPL`). Per-chat **`memoryEnabled`** on [`AgentChatThread`](lib/data/agents/chat_models.dart) defaults **on** (opt-out via [`AgentChatOptionsMenu`](lib/features/agents/agent_chat_options_menu.dart)). Memory-on chats inject a **top‑K relevance subset** (focus / symbol hint, then MRU; default **12**) and get `getAgentMemory` (live query/symbol/limit) / `rememberFact` (optional tags) / `forgetFact` tools (writes apply immediately — no Confirm). Users edit/clear facts under Settings → Agents. Memory-off chats neither read nor write. LLM turns also use a **sliding history window** (strip older fenced proposal JSON) in [`GenkitAgentRunner`](lib/data/agents/genkit/genkit_agent_runner.dart) while UI persistence may keep more messages. Each chat also keeps a deterministic **`contextSummary`** ([`ChatContextSummary`](lib/data/agents/chat_context_summary.dart) on [`AgentChatThread`](lib/data/agents/chat_models.dart): user asks + operation rows, cap **4000** chars) for turns outside the 24-message LLM window or dropped by the **100**-message persist cap — injected into orchestrator/specialty system prompts; not shared `agentMemory`.
- **Chat focus symbols** — per-chat ordered list on [`AgentChatThread.focusSymbols`](lib/data/agents/chat_models.dart) (cap 12; not Markets → Invest interest). **Exclusive per Autopilot portfolio:** the same ticker may be pinned in two chats that target different portfolios; same portfolio still refuses steals (load heals legacy duplicates; `pinChatSymbols` / Confirm refuse steals). Chips appear on Agents sidebar rows — **read-only for the user** (tap → asset detail; no × unpin). Only the agent may add/remove via tools `getChatFocusSymbols` / `pinChatSymbols` / `unpinChatSymbols` (immediate on all specialties). In-app Investigate / Trade check launches **reuse the owner chat** when the symbol is already pinned for the same portfolio; otherwise auto-pin on launch and when trade / Invest interest proposals mention symbols.
- **Fleet status (operational)** — read-only `getAgentFleetStatus` ([`AgentFleetStatus`](lib/data/agents/agent_fleet_status.dart)) exposes Autopilot-on chat titles/ids (cap 5), Schedule enabled/running/ETA, pending Confirm trade + Invest interest counts (top symbols), and today’s Autopilot fill count vs Mandate daily cap plus realized P&L vs optional loss stop. No sibling transcripts. Granted on all specialties; system prompts hint the tool when Autopilot or Memory is on for the current chat.
- Shell tab **Activity** is a historical archive of proposals and events with portfolio labels; pending rows are read-only and deep-link to the originating chat.

### Persistence & keys

- All customization lives in one document managed by [`UserConfigStore`](lib/data/settings/user_config_store.dart) (see **User config file** below): `secrets`, `llmRuntime`, `agentApp`, `agentChats`, `agentMemory`, favorites, theme/display, data sources, paper portfolio (legacy `agents` connections migrate into runtime prefs).
- Chat threads: agent-agnostic `chatId` threads via [`AgentChatRepository`](lib/data/agents/agent_chat_repository.dart) (`agentChats` slice; legacy `roleId` threads migrate on load).
- API keys stay **on device only** (plaintext in the config file / Web blob; no cloud sync).
- Role list: [`AgentRoleCatalog`](lib/data/agents/agent_role_catalog.dart) ← `assets/agents/manifest.json`.
- Model IDs come from [`assets/agents/llm_models.json`](assets/agents/llm_models.json) via `LlmModelCatalog`. Custom provider uses free-text model id + base URL.
- Secrets keys use `OMNISCOPE_*` names in the config `secrets` slice via [`EnvSecretsRepository`](lib/data/settings/env_secrets_repository.dart).
  - LLM: `OMNISCOPE_<PROVIDER>_API_KEY` → Settings → Agents.
  - Exchanges: `OMNISCOPE_<EXCHANGE_ID>_API_{KEY|SECRET|TOKEN}` → Settings → Data sources (Configure on the venue row).
  - Venue canary / CI may also supply the same names as process environment variables.

### In-app chat

- Agents tab → **New chat** / starter prompts → [`AgentChatScreen`](lib/features/agents/agent_chat_screen.dart) (orchestrator).
- Turns go through [`GenkitAgentRunner`](lib/data/agents/genkit/genkit_agent_runner.dart): `omniscope_orchestrator` + catalog specialties with market/portfolio **tools**, via Genkit `agents()` middleware (`genkit_middleware` / `AgentsPlugin`) on one in-process Genkit instance — no HTTP agent server. Helpers: [`agent_peer_delegation.dart`](lib/data/agents/genkit/agent_peer_delegation.dart). **Middleware executes handoffs; Omniscope Dart owns peer ACL + strategy gates** — orchestrator `agents()` peers are filtered by chat Operation / launch intent (`orchestratorPeerRoleIds`), not always the full catalog. Trade JSON from the orchestrator reply is accepted only when trading actually ran; soft checks ([`AgentTradeGuardrails`](lib/data/agents/agent_trade_guardrails.dart)) clear `risk_approved` without a **top-level** Market Research handoff this turn (Genkit nested MR inside trading is invisible to Dart), Mandate universe mismatches, Practice cash/holdings/notional failures, missing quotes when verifying buys, or orchestrator-invented trade JSON (not present in trading tool output). Manual Confirm requires acknowledgment for deferred / non-risk-approved trades, hard-blocks Mandate universe + notional (including missing quotes when a max notional is set), and enforces Mandate open-proposal caps. Invest interest proposals persist only via `proposeInvestInterestDiff` (not freeform reply fences).
- **Trading nested handoffs** — the `intradayTrading` specialty also gets `agents()` middleware for `marketResearch` / `portfolioGuide` peers (`historyLength: 4`). The orchestrator uses the same `historyLength: 4`. Orchestrator instructions require symbol/side and a **top-level** Market Research call in the same turn before `risk_approved` (Dart soft-check enforces top-level evidence; nested research still helps trading quality). It sizes **named buy/sell / start-investing tickers** or scans Markets → Invest interest via `getHistory` / `getTechnicalSummary` / `sizePosition`, nested-delegates for opportunity search or pre-trade evaluation, then emits one or more fenced trade JSON blocks. Confirm / Autopilot gates are unchanged; only intraday produces trade JSON. Research / portfolio specialties **cannot** delegate to trading — they return thesis/sizing guidance to the orchestrator. **Invest interest is a watch list, not a fill** — freeform “start investing on these” must route to trading, not only `proposeInvestInterestDiff`.
- Freeform messages plus **starter prompt chips** (one per catalog specialty).
- **Market data for agents** — tool deps and Run snapshots use [`FreshMarketDataClient`](lib/data/market/fresh_market_data_client.dart) (skips the UI quote/history TTL on [`CachingMarketDataClient`](lib/data/market/caching_market_data_client.dart)). Investigate / scheduled Runs **with a symbol** **prepend** a [`MarketContextBuilder.buildForSymbol`](lib/data/agents/market_context_builder.dart) snapshot; **Trade check / `intradayTrading` starters** prepend [`buildForTradingSymbol`](lib/data/agents/market_context_builder.dart) (market + linked Practice/live portfolio affordability). Market Research and Trade check may also Run **without** a ticker (Invest interest discovery / chart scan — no snapshot prepend). Tools: richer `getQuotes`; `getHistory` + `getTechnicalSummary` (whitelisted range/interval, capped closes, deterministic SMA/EMA/RSI/ATR/trend via [`AgentTechnicals`](lib/data/agents/agent_technicals.dart)); `sizePosition`; `getTradeJournal`; `getPendingOrders` (this chat’s Confirm queue); `getAgentPnl` (realized + unrealized when open) — not full OHLC dumps or UI charts.
- Trade starters need a tradable exchange; otherwise the UI gates to Settings → Data sources.
- Proposal cards under assistant bubbles (trade + Invest interest): Confirm → [`TradeExecutor.submit`](lib/data/trading/trade_executor.dart) or Invest interest apply; portfolio picker when no Autopilot default. Fills are never auto-executed by delegation alone.
- Many agent-agnostic `chatId` threads; Delete is local-only.

### UI

- Shell tab **Activity** → **Alerts** (scheduled run completed/failed, **Needs confirm** / **Autopilot done** after scheduled ticks, Autopilot halt, sticky setup reminder, and **agent reply** alerts when a new assistant message lands while the user is **not viewing that chat** — including other Agents chats or any other shell tab; coalesced per chat via [`AppNotificationRepository`](lib/data/notifications/app_notification_repository.dart); on **Android**, the same alerts also mirror to OS local notifications via [`OsNotificationBridge`](lib/data/notifications/os_notification_bridge.dart); scheduled alerts link via optional `activityEventId` and are hard-removed when that event, its chat, or its proposal is deleted through [`AgentOwnedDataCascade`](lib/data/agents/agent_owned_data_cascade.dart)), plus pending + accepted/refused operations (not chat messages); Open chat deep-links to the originating thread when it still exists ([`ActivityScreen`](lib/features/activity/activity_screen.dart)). Activity tab badge = unread Alerts **plus** pending actionable trade / Invest interest proposals. Agents FAB badge = pending actionable **plus** unread agent-reply alerts; Agents chat list rows show a per-chat attention chip (pending Confirm + unread replies). Opening a chat marks that chat’s reply alerts read. Confirm / Dismiss only in Agents chats (proposal cards + dated **operation** system rows interleaved in the transcript). Shared confirm path: [`TradeProposalActions`](lib/data/trading/trade_proposal_actions.dart) / [`InvestInterestProposalActions`](lib/data/agents/invest_interest_proposal_actions.dart). Agent chats auto-scroll to the latest turn on every user/assistant append.
- Shell tab **Agents** → **chat list** + **New chat**; empty / new chat shows **starter prompt chips** (one per catalog specialty from [`agent_role_prompts.dart`](lib/data/agents/agent_role_prompts.dart)). Soft hint to Settings → Agents for models/keys. No per-role Connect cards. Chat ⋯ / list overflow: **Agent settings…** (mood, portfolio), **Mandate…**, Autopilot / Memory toggles ([`AgentChatOptionsMenu`](lib/features/agents/agent_chat_options_menu.dart)).
- Settings → **Agents** → shared memory editor and Schedule help/count ([`AgentAppSettings`](lib/data/agents/agent_app_settings.dart)). Mood / Autopilot portfolio / Schedule on/off live on [`AgentChatThread`](lib/data/agents/chat_models.dart); specialties are always on.
- **Schedule** — **per chat** via Agents list / chat ⋯ **Schedule…** ([`AgentChatThread.scheduleEnabled`](lib/data/agents/chat_models.dart)); Settings → Agents shows a count only. Enable is refused unless the chat’s [`ChatOperation`](lib/data/agents/chat_operation.dart) is schedulable (**Investing**, **Opportunity search**, or **Tutoring**) — empty / unset chats cannot turn Schedule on. [`AgentScheduleCoordinator`](lib/features/agents/agent_schedule_coordinator.dart) polls while the app is open and resumed on all targets. Cap **5** Schedule-on chats (enabling auto-pins). Due ticks replay the current Operation: **Investing** = Market Research then Trade check on **focus symbols** (else Markets → Invest interest); **Opportunity search** = Market Research only on the same symbol list; **Tutoring** = tutor Run per focus symbol (or one Markets refresher when focus is empty). Unschedulable Operation or empty Investing/Opportunity symbol lists stamp `scheduleLastRunAt` without LLM work (idle copy in Schedule tooltip / composer hint). Optional **Restart when app reopens** (`scheduleResetOnOpen`, default **off**) restarts that chat’s countdown after cold start or return from paused/detached; with it off (default), persisted `scheduleLastRunAt` survives reload and overdue chats run immediately on resume. Agents sidebar list shows [`OperationStatusPill`](lib/widgets/operation_status_pill.dart) + [`ScheduleStatusPill`](lib/widgets/schedule_status_pill.dart) (`Schedule: on` / `off`; next-run detail in tooltip) — not the chat title. **Hands-off:** Autopilot + Schedule locks the composer (scheduled `sendRun` still allowed). Activity logs `scheduledRun`; outcomes enqueue Alerts (`scheduledRunCompleted` / `scheduledRunFailed` / `scheduledProposalPending` / `scheduledAutopilotDone`). **Android background:** when Schedule is on, [`AndroidBackgroundSchedule`](lib/data/agents/android_background_schedule.dart) registers a WorkManager periodic task (15m+, network + dataSync foreground service) so due ticks still run when the UI is backgrounded or closed; [`SchedulerOwnerLock`](lib/data/runtime/scheduler_owner_lock.dart) prevents overlapping UI/background batches; shared bootstrap lives in [`OmniscopeRuntime`](lib/data/runtime/omniscope_runtime.dart). **Linux / Windows / iOS / macOS / Web** stay foreground-only (pause on background; no closed-app Genkit). OEM battery savers may still delay Android workers.

- **Invest interest context** — chat/Run injects the list into the system prompt (when non-empty) and exposes read-only `getInvestInterest` via [`OmniscopeAgentTools`](lib/data/agents/genkit/omniscope_agent_tools.dart) for market research, trading, and portfolio guidance roles. `proposeInvestInterestDiff` creates pending proposals; with that chat’s Autopilot on, add-only investigation proposals apply automatically. Markets → Invest interest rows show **You** / **Agent** provenance badges ([`investInterestProvenance`](lib/data/settings/invest_interest_provenance.dart) in the `favorites` slice). Distinct from **chat focus symbols** (per-thread chips on Agents sidebar rows).
- **Chat focus symbols UI** — Agents sidebar [`_ChatNavTile`](lib/features/agents/agents_screen.dart) shows focus chips densely when `focusSymbols` is non-empty (not above the chat composer). Users cannot add or remove chips; pin/unpin is agent-only.
- **In-app launches** — other screens deep-link into an orchestrator chat via [`AgentLaunchActions`](lib/features/agents/agent_launch_actions.dart) + [`AgentLaunchIntent`](lib/data/agents/agent_launch.dart) (`investigate` → Market Research; `tradeCheck` → Intraday; `explainLive` → Live Balance Explainer; `explainPortfolio` → Portfolio Guide; `explainCryptoSpot` → Crypto Spot Primer; `explainMarketsLiteracy` → Markets & Instruments Tutor). Shared CTA: [`AgentLaunchButton`](lib/widgets/agent_launch_button.dart).
 - Markets / crypto **quote rows** and **asset detail** share one trailing ⋯ menu ([`AssetActionsMenu`](lib/widgets/asset_actions_menu.dart) via [`QuoteListTile`](lib/widgets/quote_list_tile.dart) / asset app bar; no chevron on quote rows): **Add to favorites**, **Ask agents** (equities: Investigate + Trade check; crypto pairs also Spot primer), **Add to invest interest**. Membership shows as small star / crosshair icons beside the symbol (and in the asset detail app bar). Add further per-asset actions to that menu. Symbol search **Investigate** stays a popover with **Investigate** + **Trade check**. Both draft the matching starter into the composer (do **not** auto-send) and open Agents with the chat-list sidebar closed.
 - Markets equity kind panes offer **Markets tutor**; crypto Spot pairs panes offer **Spot primer**. Empty asset overviews deep-link to Markets tutor (equities) or Spot primer (crypto pairs).
  - Asset detail **Trade with agents** card → **Review portfolio** + **Trade check** (no manual Buy/Sell).
  - Portfolio practice holdings sparkles → Trade check.
  - Portfolio **Practice** summary **Review**; Portfolio **Live** **Balances** / **Allocation** + per-asset sparkles → Live Balance Explainer.
  - Settings → Agents **Try Investigate** when an LLM key is configured (sample symbol from the default watchlist).
  - With a key: open Agents → **reuse an empty chat** with the same intent title when one exists, otherwise create one (e.g. `Investigate asset AAPL`, `Trade check for AAPL`) → **draft** the matching starter into the composer (user sends); never auto-send from in-app CTAs. [`goToAgentChat`](lib/core/shell_navigation.dart) clears pushed tab overlays (e.g. Asset detail opened from a focus chip) so the Agents chat is visible ([`AgentLaunchActions.launch`](lib/features/agents/agent_launch_actions.dart)). Without a key: Settings → Agents.
  - [`AgentChatScreen`](lib/features/agents/agent_chat_screen.dart) is chatId-scoped and accepts starter / draft-launch args for these launches.

### Roadmap (more agent surfaces)

When adding UI that involves a symbol, P&L decision, or “what does this mean?”, prefer wiring an `AgentLaunchIntent` CTA rather than a dead-end copy-only tip. Shipped: Settings → Agents **Try Investigate**, Asset detail chart period explainers + **Trade with agents**, Portfolio Live balance explainers, Practice **Review**, **Crypto Spot Primer**, **Markets & Instruments Tutor**. Candidates still open: Mandate / risk-rails coach, Agents setup tutor. Users never place Buy/Sell themselves — fills go through agent proposals (Confirm when Autopilot is off).

## User config file

Single JSON document for secrets, favorites, and all customizations ([`UserConfigStore`](lib/data/settings/user_config_store.dart)):

- **Default path (native):** `{getApplicationSupportDirectory()}/omniscope.json` via `path_provider`.
- **Custom path:** desktop only (Linux / Windows / macOS) — Settings → Data & privacy; override stored in prefs key `omniscope.config_path.v1`.
- **Web:** no filesystem path — full document in prefs blob `omniscope.config.v1`; Import / Export in Settings → Data & privacy.
- **Slices:** `theme`, `display`, `dataSources`, `secrets`, `agents`, `llmRuntime`, `agentApp` (silent legacy caps; global Schedule migrates once into chats), `agentChats` (per-thread `mandate` + `agentSettings` + Schedule fields + `operation` / `operationRoleId`), `agentMemory`, `tradeProposals`, `investInterestProposals`, `agentActivity`, `notifications`, `paperPortfolio` (multi-book `order` + `byId`; legacy flat single-book migrates on load), `portfolioSettings` (per-portfolio diversification caps + optional live/practice `nicknames`), `favorites`. Legacy top-level `mandate` and chat-scoped `agentApp` mood/roles/portfolio are read once to seed chats, then cleared.
- **Defaults:** [`UserConfigDefaults`](lib/data/settings/user_config_defaults.dart) seeds every slice when the file is created. On load (and Import), missing top-level or nested keys are deep-merged from those defaults and written back — existing user values win; new feature fields never fail the load. **Invalid values** (wrong JSON type or unknown enum token such as a bogus theme mode / palette) are overwritten with the matching default and persisted so a hand-edited `omniscope.json` cannot crash startup. When adding a config field, update `UserConfigDefaults` (including any enum allowlist) so older files pick it up next session.
- **Config version:** [`UserConfigKeys.currentVersion`](lib/data/settings/user_config_keys.dart) is **2** (fresh installs seed v2). **v1→v2** is a one-shot upgrade on first load after repos hydrate: [`UserConfigMigrations.runOnce`](lib/data/settings/user_config_migrations.dart) (wired from [`UserConfigBootstrap`](lib/data/settings/user_config_bootstrap.dart) / cold start and Import reload) promotes legacy `agents.connections` into `llmRuntime` / `agentApp`, seeds per-chat fields from global flags, strips legacy chat `roleId` keys, clears the connections slice, then persists `version: 2`. A second load is a no-op. Legacy SharedPreferences keys still absorb once on load (separate from document version).
- **Pre-v2 legacy (v1 document):** legacy `roleId` chat threads still parse to `chatId` on load; until v2 is written, persisted chat JSON may retain transitional `roleId` / `legacyRoleId` keys. Specialty `roleId` on trade proposals / Activity is unchanged.
- Treat the file as secrets — it may contain API keys. Enter keys in Settings → Agents / Data sources (Configure on each venue row), or Import a config JSON; there is no project `.env` dual-sync.

Favorites ([`FavoritesRepository`](lib/data/settings/favorites_repository.dart)): ordered `symbols` (starred) plus ordered `investInterest` (agent-facing) under the same `favorites` slice, with optional `investInterestProvenance` map (`user` | `agent` per symbol; missing → You). Markets sidebar has **Favorites** and **Invest interest** subgroups; each pane can **Clear all** (confirm). Legacy `{ markets, crypto }` config slices migrate on load (`investInterest` defaults to `[]`). Clearing favorites does not wipe invest interest (and vice versa).

## Settings

Shell tab **Settings** (and Markets, Portfolio, Agents) use [`MasterDetailShell`](lib/widgets/master_detail_shell.dart): content always shown; switching to the tab opens the nav (burger toggles it). Wide viewports (≥720) push content beside the panel; narrower ones use an overlay drawer (barrier / destination tap closes). Switching sections unloads the previous body ([`settings_screen.dart`](lib/features/settings/settings_screen.dart)).

- **About** — tagline ([`AppCopy`](lib/core/app_copy.dart)), version ([`AppInfo`](lib/core/app_info.dart)), educational disclaimer.
- **Appearance** — brightness + color set ([`ThemeSettings`](lib/data/settings/theme_settings.dart) / [`BrandPalette`](lib/core/brand_colors.dart)), list density / price format / default chart range ([`DisplaySettings`](lib/data/settings/display_settings.dart)).
- **Mandate (per chat)** — investing goal, horizon, universe, risk rails (max Invest interest symbols, max open proposals, max Autopilot fills/day for that chat, optional max daily realized loss, optional max notional — **enforced** on Confirm/Autopilot), and preferred schedule cadence ([`ChatMandate`](lib/data/settings/mandate_settings.dart) on [`AgentChatThread`](lib/data/agents/chat_models.dart)). Edit via Agents list / chat ⋯ **Mandate…**. Agents read via `getMandate` and may propose Invest interest diffs (Confirm, or Autopilot add-only). New chats use the same defaults as before; existing chats without a mandate are seeded once from any legacy global `mandate` slice.
- **Data sources** — one row per market provider / venue (enable toggle + Configure when credentials apply). Connect live from the Portfolio tab opens the same credentials editor.
- **Agents** — LLM provider keys + **light/heavy** model picks per provider (Add/Edit via dialog; on-device only via [`EnvSecretsRepository.setLlmApiKey`](lib/data/settings/env_secrets_repository.dart) / [`LlmRuntimeSettings`](lib/data/agents/llm_runtime_settings.dart)); status: red = missing key; after **Save** or **Test**, green = Connected / red = Needs attention from a cheap list-models probe ([`LlmConnectionProbe`](lib/data/agents/llm_connection_probe.dart)); session-only ([`LlmConnectionStatusStore`](lib/data/agents/llm_connection_status_store.dart)) — never auto-clears keys. Also: exchange-credential summary + bulk clear, shared memory editor, Schedule ([`AgentAppSettings`](lib/data/agents/agent_app_settings.dart)), clear chats / proposals+activity, **Reset LLM keys & models**, **Reset agent prefs**. Per-chat mood / Autopilot portfolio ([`ChatAgentSettings`](lib/data/agents/chat_agent_settings.dart)), Autopilot on/off, Memory, and Mandate live on [`AgentChatThread`](lib/data/agents/chat_models.dart) (edit via Agents list / chat ⋯). Catalog specialties are always available to the orchestrator.
- **Data & privacy** — config path, desktop custom path, Import / Export JSON. Clear favorites / Invest interest from Markets panes; practice reset from the Portfolio tab ⋯ menu.

## Portfolio

- **Unified list** — [`PortfolioCatalog`](lib/data/portfolio/portfolio_catalog.dart) lists Practice plus each live exchange portfolio on the Portfolio tab.
- **Sidebar management** — **New practice** / **Connect live** (when a Live-capable venue still needs credentials) plus per-row [`PortfolioOptionsMenu`](lib/features/portfolio/portfolio_options_menu.dart) ⋯ (same menu on the content header). Practice: rename, starting cash + diversification, reset, delete. Live: nickname, diversification, update credentials, disconnect. Caps + nicknames live in the `portfolioSettings` slice ([`PortfolioSettingsRepository`](lib/data/portfolio/portfolio_settings_repository.dart)); Autopilot **hard-skips** buys that would breach post-trade weights; manual Confirm warns and can continue. Allocation pie via [`AllocationPieChart`](lib/widgets/allocation_pie_chart.dart). Agents read caps via `getPortfolioDiversification`.
- **Practice (paper)** — multi-book `paperPortfolio` slice via [`PracticePortfolioStore`](lib/data/portfolio/portfolio_repository.dart) (soft cap **5**; always ≥1). Fills only via agent Confirm / Autopilot when a practice book is the target (no manual Buy/Sell UI).
  - Default starting cash: **$10,000** (`PortfolioState.defaultStartingCash`); configurable per book via Portfolio ⋯ → Portfolio settings….
  - Each book: `{ displayName, cash, holdings, startingCash }`; ids `practice` (legacy) or `practice_<id>`.
  - Holdings: `{ symbol, shares, avgCost }`; buy averages cost; sell removes the row at zero shares.
  - Mark-to-market using `MarketDataClient.getQuotes` — never hard-code prices in the repository.
  - Reset restores that book’s starting cash and clears its holdings (confirm in UI; does not touch live balances). Reset and delete also **remove every agent chat** whose Autopilot portfolio points at that book (one chat → one portfolio), and cascade that chat’s trade / Invest interest proposals, Activity events, and Alerts via [`AgentOwnedDataCascade`](lib/data/agents/agent_owned_data_cascade.dart).
  - UI: secondary / muted chrome + **Paper** badge; allocation pie under the summary; create / rename / delete from the Portfolio sidebar / ⋯.
- **Live (exchange)** — when a registered `CryptoExchangeClient` has `canFetchPortfolio` (e.g. Crypto.com key+secret) and the venue is enabled in Settings, Portfolio’s master–detail sidebar adds another destination (`supportsLivePortfolio` marks venues that can unlock Live once credentials are set).
  - Fetch via `CryptoExchangeClient.fetchPortfolio()` → [`ExchangePortfolioSnapshot`](lib/data/crypto/exchange_portfolio.dart); never call venue URLs from UI.
  - UI: primary chrome + **Live** badge; read-only balances; optional nickname and Disconnect via ⋯.

## UI / UX norms

**Every new feature starts with UX.** Design and implement **mobile-first**, then scale up for larger screens (Linux / Windows / macOS / Web). Do not ship desktop-only layouts that break on phone.

### Mobile-first & responsive (required)

- **Phone is the default canvas** — layouts, touch targets, and copy must work on a narrow Android / iOS / browser viewport before widening for desktop.
- Use `SafeArea`, scrollable bodies (`ListView` / `SingleChildScrollView`), and flexible children (`Expanded` / `Flexible`) so content never clips or overflows.
- Prefer `LayoutBuilder` / `MediaQuery` (or equivalent breakpoints) when a screen needs a different arrangement on wide vs narrow; avoid hard-coded widths that assume a desktop window.
- Touch targets ≥ ~44×44 logical px; primary actions stay reachable with one thumb where practical.
- Dialogs, toasts, and trade flows must remain usable on small screens (no horizontal overflow, no unreachable buttons).
- Charts and dense rows must reflow or scroll; never assume a fixed wide chart area.
- Verify **Linux**, **Windows**, **Android**, **Apple** (iOS / macOS), and **Web** when changing UI — regressing any target is a bug.

### Brand colors (required)

Canonical tokens live in [`lib/core/brand_colors.dart`](lib/core/brand_colors.dart) as selectable [`BrandPalette`](lib/core/brand_colors.dart)s (Teal default, Ocean, Forest, Slate, Amber), each with light **and** dark variants. [`ThemeSettings`](lib/data/settings/theme_settings.dart) stores palette id separately from ThemeMode. Wired into `ShadThemeData` in [`lib/app.dart`](lib/app.dart). **Every** new icon, image tint, border, shadow, fill, focus ring, and chart accent must use the active scheme — no one-off hex colors.

| Token | Use |
|-------|-----|
| **Primary / secondary / border** | Active palette via `colorScheme` (Settings → Appearance → Color set) |
| **Gain** | `#15803D` / `#4ADE80` — positive numbers only (fixed across palettes) |
| **Loss** | `#DC2626` / `#F87171` — negative numbers / `destructive` (fixed) |

- Prefer `theme.colorScheme.primary` / `.secondary` / `.border` / `.destructive`, or `BrandColors.gainOf` / `lossOf` / `shadowOf`.
- Do **not** use primary for P&L up/down — keep gain/loss distinct so numbers stay easy to read.
- Do not invent new accent hex in widgets — add a palette in `BrandColors` if a new set is needed.
- See also `.cursor/rules/brand-colors.mdc`.

### Product UX

- One clear job per screen (Markets master–detail with equity kinds + spot venues, Asset detail, Portfolio summary, Agents chats).
- Asset detail: curated overviews for default symbols ([`asset_overviews.dart`](lib/data/market/asset_overviews.dart)); external research links ([`market_data_links.dart`](lib/data/market/market_data_links.dart)): provider attribution plus Wikipedia (when mapped), Google Finance / TradingView; open via `url_launcher` in the system browser (educational only).
- Settings → About: tagline from [`app_copy.dart`](lib/core/app_copy.dart) plus educational disclaimer.
- Loading: `ShadProgress`. Errors: short message + retry.
- Trade feedback: `ShadToaster` + `ShadToast` (use `.destructive` for failures).
- Theme: slate neutrals + brand primary/secondary via `BrandColors` in `app.dart`.
- Keep copy plain — this product is for people who find finance intimidating.
- Cold start opens the **Home** tab — [`PortfolioScreen`](lib/features/portfolio/portfolio_screen.dart) via [`ShellNavigationController.goToHome`](lib/core/shell_navigation.dart).
- Launcher / favicon / splash pipeline: edit masters under `assets/brand/` (`app_icon.png` + `app_icon_foreground.png`), then run `make icons` (or [`tool/regen_icons.sh`](tool/regen_icons.sh)) — Android / iOS / macOS / Web / Windows via `flutter_launcher_icons`, Linux `linux/runner/resources/`, plus Android / iOS / Web splash via `flutter_native_splash` (Teal `#CCFBF1` / `#134E4A`; desktop has no native splash). Needs Python 3 + Pillow — see [`docs/development.md`](docs/development.md).

## Commands

Root [`Makefile`](Makefile) is the developer catalog (`make help`). On Windows hosts, use Git Bash or WSL.

```bash
export PATH="$HOME/flutter/bin:$PATH"
make get
make check              # analyze + test + linux release (same as pre-push / CI)
make run                # DEVICE=linux by default (also: windows / android / ios / macos / chrome)
make build-linux        # via tool/flutter_checks.sh build-linux
make icons              # needs Python 3 + Pillow — see docs/development.md
make agent-skills       # refresh .agents/skills/ (pin: skills-lock.json)
```

Procedural detail lives in the docs map above — do not duplicate long CI/release/Linux package lists here:

- Setup / hooks / Linux deps: [`docs/development.md`](docs/development.md)
- Build, versioning, CI workflows, tags: [`docs/build-and-release.md`](docs/build-and-release.md)
- Podman / Containerfile / GHCR: [`docs/container.md`](docs/container.md)

Do not commit API keys, credential JSON, or a filled `omniscope.json`. Hooks: [`.pre-commit-config.yaml`](.pre-commit-config.yaml), [`.gitleaks.toml`](.gitleaks.toml).

## When changing behavior

- Prefer extending `MarketDataClient` / `CryptoExchangeClient` over leaking provider details upward.
- Prefer new feature folders over dumping widgets into `main.dart`.
- Ship UX mobile-first and responsive (see **UI / UX norms** and `.cursor/rules/ux-mobile-first.mdc`).
- Keep **all** targets working: Linux, Windows, Android, iOS, macOS, Web (see `.cursor/rules/cross-platform.mdc`).
- Adhere to **Brand colors** (and `.cursor/rules/brand-colors.mdc`) for every visual token.
- Update [`README.md`](README.md) when user-facing behavior changes; this file when architecture or dependency **rules** change; the relevant [`docs/*.md`](docs/) when procedural setup/build/release detail changes.
- If Linux build/runtime packages, Flutter channel/flags in the image, or the Linux bundle path change, update [`Containerfile`](Containerfile) in the same change (and keep [`docs/development.md`](docs/development.md) / [`docs/container.md`](docs/container.md) / CI package lists aligned).
