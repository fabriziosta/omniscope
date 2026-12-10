# Omniscope

Omniscope helps you **learn investing and manage personal finance** — browse markets, watch prices, practice with up to five local paper portfolios (rename them; optional nicknames for live venues), and chat with optional AI helpers. Runs on **Linux**, **Windows**, **Android**, **iOS**, **macOS**, and **Web**. No accounts.

![Omniscope Markets — Favorites, Invest interest, Indices, ETFs, Stocks, and crypto](docs/screenshots/markets.png)

![Omniscope Portfolio — Practice paper trading and Live balances](docs/screenshots/portfolio.png)

![Omniscope Agents — on-device chat with Confirm gates](docs/screenshots/agents.png)

![Omniscope Activity — alerts, pending proposals, and history](docs/screenshots/activity.png)

![Omniscope Settings — appearance, data sources, and Agents](docs/screenshots/settings.png)

## Features

- **Markets** — Favorites, Invest interest, Indices, ETFs, Stocks, and enabled crypto exchanges (Spot pairs); each symbol’s ⋯ menu favorites it, asks agents, or marks invest interest; search curated tickers by name and open asset detail
- **Asset detail** — price, day change, short overview (default symbols), 1M / 3M / 1Y chart, ⋯ menu for favorites / ask agents / invest interest, agent Trade check / Review (no manual Buy/Sell), plus research links in your browser
- **Portfolio** — practice paper trading (default $10,000 starting cash, configurable, local holdings, P&L, reset, allocation pie) plus **Live** balances when credentials are set (Crypto.com, Alpaca, …). Manage books from the Portfolio sidebar (**New practice** / **Connect live**) and each portfolio’s ⋯ menu (rename, diversification caps, nicknames, credentials). Caps (max position / min cash / max holdings) are enforced by Autopilot and followed by agents
- **Agents** — connect AI helpers with your own API key and model; chat stays on device; each chat shows which portfolio it targets; trading roles can Confirm into a Practice book or a live exchange; open **P&L & pending** from the chat $ icon or ⋯ menu for that chat’s profit, loss, and orders still waiting for Confirm. **Schedule** runs while the app is open on all platforms; on **Android** it can also continue in the background (WorkManager) with system notifications for agent activity
- **Activity** — alerts (also mirrored to Android system notifications when enabled), pending Confirm proposals, and a history of agent operations
- **Settings** — appearance, data sources & credentials, practice cash, Agents (LLM keys Save/Test; shared memory; Schedule is per chat; **Alerts & notifications** category toggles for Activity + Android tray; expired keys are flagged, never auto-deleted), data & privacy (path/backup), and About
- **No accounts** — everything stays on device in one `omniscope.json` config (Web: browser storage + import/export)

## Quick start

```bash
cd /path/to/omniscope
make get
make run                 # DEVICE=linux by default; also: chrome / windows / android / ios / macos
make check               # analyze + test + linux release
```

Setup and toolchains: [`docs/development.md`](docs/development.md).

## Market data

Equities / indices: **Yahoo Finance** (keyless, unofficial). Crypto quotes: **Crypto.com Exchange**. Brokers such as **Alpaca** power Live portfolio and agent orders, not Markets quotes. Optional credentials live on each venue row under **Settings → Data sources** (stored in `omniscope.json`).

**Settings → Data sources** lists in-app **operations** per provider or venue (quotes, live balances, market buy/sell, Schedule buy/sell recheck). Agents read the same catalog via `getDataSourceOperations`. Investing Schedule can **defer** a buy/sell (`defer_to_schedule`) and re-check the thesis on the next tick before Confirm / Autopilot fill. Practice books always support market buy/sell.

Data may be delayed; endpoints can change or rate-limit. For **educational / personal** use — check Yahoo’s, Crypto.com’s, and Alpaca’s terms before redistribution or commercial use.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Please follow the [Code of Conduct](CODE_OF_CONDUCT.md). Security reports: [SECURITY.md](SECURITY.md).

## License / disclaimer

Released under the [MIT License](LICENSE).

**Use at your own risk.** Omniscope is educational software, not a brokerage or financial-advice product. Nothing in the app is investment, legal, or tax advice. You are solely responsible for any decisions you make. Authors and contributors accept no liability for losses, damages, or data issues arising from use of this software, market data, or third-party APIs.

Not financial advice. Paper trading is simulated. Market data ownership remains with the originating exchanges and Yahoo Finance. API keys and secrets stay on your device — protect them accordingly.
