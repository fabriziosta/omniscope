# Development setup

Agent handbook: [`AGENTS.md`](../AGENTS.md). Product overview: [`README.md`](../README.md).

## Flutter

This machine can use a local SDK at `~/flutter` (stable). Add it to your PATH:

```bash
export PATH="$HOME/flutter/bin:$PATH"
flutter doctor
```

## Linux desktop

Install build tools (Fedora example):

```bash
sudo dnf install -y clang cmake ninja-build gtk3-devel pkgconf-pkg-config \
  xz-libs libstdc++-devel mesa-libEGL-devel
```

Then `flutter doctor` until the Linux toolchain is green.

Keep this Fedora package list aligned with the builder stage in [`Containerfile`](../Containerfile) and CI `apt-get` Linux deps. See also [`container.md`](container.md).

## App icons (`make icons`)

[`tool/regen_icons.sh`](../tool/regen_icons.sh) runs `flutter_launcher_icons`, `flutter_native_splash:create`, and a short Python step that writes Linux window icons under `linux/runner/resources/`. That step needs **Python 3** and **Pillow**:

```bash
# Fedora
sudo dnf install -y python3-pillow
# Debian/Ubuntu
sudo apt-get install -y python3-pil
```

## Android

Install Android Studio / SDK, accept licenses, and connect a device or emulator.
Release builds compile against Android SDK platform 37.0 (`flutter_local_notifications` and AndroidX core). Accept SDK licenses so Gradle can install that platform.
The `android/` tree is generated; Internet permission is already declared for market requests.

**Background Schedule / OS notifications:** With one or more chats Schedule-on, Omniscope registers a WorkManager periodic task (`AndroidBackgroundSchedule`) that can run Genkit ticks while the app is backgrounded or closed (dataSync foreground service + `POST_NOTIFICATIONS`). Agent Activity alerts also mirror to the system tray via `flutter_local_notifications`. Aggressive OEM battery savers can still delay or kill workers — whitelist Omniscope in system battery settings when testing Autopilot + Schedule hands-off. Other platforms keep foreground-only Schedule.

## Run

Prefer the root [`Makefile`](../Makefile) (`make help` lists targets). On Windows, use Git Bash or WSL (same as `tool/*.sh`).

```bash
cd /path/to/omniscope
make get
make run                 # DEVICE=linux by default
make run DEVICE=chrome   # or: windows / android / ios / macos
```

Analyze / test:

```bash
make check               # analyze + test + linux release (same as pre-push / CI)
# equivalents: make analyze | make test
# or: tool/flutter_checks.sh all
```

Underlying Flutter commands still work: `flutter pub get`, `flutter run -d linux`, `flutter analyze`, `flutter test`.

Add LLM keys in **Settings → Agents** and exchange keys under **Settings → Data sources** (Configure on each venue row; stored in `omniscope.json`). **Never commit API keys or a filled config file.** For `make venue-canary` portfolio probes, export `OMNISCOPE_*` in the process environment or rely on keys already saved in the local config.

## Pre-commit / pre-push hooks

This repo uses [`pre-commit`](https://pre-commit.com/) to block bad commits and pushes:

| When | Checks |
|------|--------|
| **commit** | merge conflicts, private keys, [gitleaks](https://github.com/gitleaks/gitleaks) secret scan, basic file hygiene |
| **push** | gitleaks again, then `tool/flutter_checks.sh all` (version verify + analyze + offline tests + `flutter build linux --release`). Requires a Linux host with the Flutter Linux desktop toolchain and GTK deps (same as `make build-linux`). |

Install once after clone (needs `pre-commit` on your PATH):

```bash
make hooks
make hooks-run           # optional: verify the whole tree
# or: pre-commit install --hook-type pre-commit --hook-type pre-push
#     pre-commit run --all-files
```

Hooks look for Flutter via `PATH`, `FLUTTER_ROOT`, or `~/flutter/bin`.

Config: [`.pre-commit-config.yaml`](../.pre-commit-config.yaml), [`.gitleaks.toml`](../.gitleaks.toml).
