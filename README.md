# Agent Island

English | [简体中文](./README_zh.md)

> **Upstream Notice & Attribution**  
> This project is a **personal extraction, replication, and adjustment** of the macOS Dynamic Island component, screen/notch geometry, mascot animations, and sound assets from **[Cindy (`makecindy/cindy`)](https://github.com/makecindy/cindy)** (Apache-2.0, Copyright 2026 XD Inc.), with `NotchShape` originally adapted from **Code Island** (MIT, Copyright (c) 2026 wxtsky).  
> We did **not** design the Dynamic Island shell or assets from scratch — this repository simply extracts Cindy's native Swift island UI into a standalone, strictly read-only macOS status hub tailored for local AI coding agents.

---

## Why & What Was Adjusted (vs. Cindy)

While Cindy provides an Electron-based desktop assistant and hook-driven approval workflows, **Agent Island** focuses purely on **non-intrusive, read-only local status monitoring**:

- **Strictly Read-Only Monitoring (Zero-Hook)**
  - Never writes to `~/.claude/hooks.json`, `~/.codex/hooks.json`, `~/.claude/settings.json`, or Antigravity configuration files.
  - Never intercepts tool execution or takes over command confirmation prompts, keeping your existing `auto-approve` / `always allow` behavior untouched.
- **Standalone Native macOS App (No Electron)**
  - Built purely with **SwiftUI + AppKit**, packaged into a standalone `/Applications/AgentIsland.app` bundle (with `AppIcon.icns`, Launchpad & Spotlight integration) and lightweight idle resource usage.
- **Three Local AI Coding Agents**
  - **Antigravity (`agy`)**, **Codex CLI / Codex Desktop**, and **Claude Code**.
- **Focused Session Lifecycle**
  - Displays only running sessions, unacknowledged completions, and recent errors (`≤ 4h`). Viewed completions automatically hide until new activity arrives; completed and error rows can be dismissed via horizontal swipe or `×`.
- **Jump to Conversation**
  - Deep-links directly to Codex Desktop (`codex://threads/<id>`), focuses live CLI terminal tabs or opens a resume command (`claude --resume` / `codex resume`), and activates Antigravity (`agy`).
- **Context Window Tracking with Token-Threshold Coloring**
  - Tracks latest-turn context occupancy (reflecting `/compact` drops), renders a clean color-coded progress bar on Dynamic Island list rows (hover to inspect exact numbers), detailed usage in detail views & menu bar popover, and **user-configurable orange/red token-count thresholds** (default `120k` / `200k`, adjustable via presets, slider, or direct `k` input in Settings).
- **Menu Bar, Skins, Sounds & Multi-Display Support**
  - Resident menu bar popover (`Active / Attention` & `Recent History`), subtle reminder mode, macOS Notification Center alerts, Cindy's 10 mascot skins and 8 sound effects, and adaptive layout for hardware notches, external monitors, and PROLED system islands.

---

## Read-Only Data Sources

| Agent | Local Read-Only Sources |
| :--- | :--- |
| **Antigravity (`agy`)** | `~/.gemini/antigravity/conversation_summaries.db` (`SQLITE_OPEN_READONLY` + immutable fallback), `annotations/*.pbtxt`, `brain/*/transcript.jsonl` |
| **Codex CLI / Codex Desktop** | `~/.codex/state_5.sqlite` (read-only + WAL fingerprint), `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` |
| **Claude Code** | `~/.claude/projects/*/*.jsonl` (optionally filters internal Cindy bot workspaces) |

---

## Requirements & Quick Start

### macOS (Native SwiftUI + AppKit)

- **macOS 14.0+**
- **Xcode / Swift 5.10+**

```bash
# 1. Run unit tests
swift test

# 2. Build, sign, install to /Applications/AgentIsland.app, and launch
chmod +x scripts/build-app.sh
./scripts/build-app.sh --install

# 3. Clicking the app icon opens Settings directly; closing with × hides Settings while the top island keeps running
open /Applications/AgentIsland.app
```

You can also inspect discovered local sessions via CLI without launching the GUI:

```bash
swift run AgentIsland --dump-sessions
```

### Windows (Electron + TypeScript Edition)

- **Windows 10 / 11 (x64)** — uses Electron's built-in Node `node:sqlite` read-only engine (zero native C++ addon compilation).
- **Strictly Read-Only (Zero-Hook)**: monitors `%USERPROFILE%\.gemini\antigravity`, `%USERPROFILE%\.codex`, and `%USERPROFILE%\.claude` without modifying any `hooks.json` or `settings.json`.
- Launching `Agent Island.exe` opens Settings directly; clicking `×` hides Settings while the top Dynamic Island and system tray stay active; re-launching or clicking the island gear icon brings Settings back.

```bash
cd windows

# 1. Install dependencies & sync Cindy mascots/sounds
npm install

# 2. Run unit tests + 400-cycle fault-injection soak test
npm test

# 3. Run live Electron E2E smoke test
npm run test:e2e

# 4. Package portable Windows x64 build (release/win-unpacked/Agent Island.exe + zip)
npm run dist:win

# On Windows, set signAndEditExecutable: true in electron-builder.yml and run:
# npm run dist:win-nsis
```

---

## Project Layout

```text
AgentIsland/
├── Package.swift
├── scripts/
│   ├── build-app.sh              # macOS Release build, icon generation, ad-hoc sign & install
│   └── generate-icon.swift
├── Sources/AgentIsland/
│   ├── App/                      # AppDelegate, MenuBar, Settings & Detail windows, Notifications
│   ├── Island/                   # Dynamic Island panel, geometry, coordinator, views & Cindy mascots
│   ├── Models/                   # Session models, ContextUsage, AppSettings
│   ├── Monitors/                 # Read-only monitors (agy, Codex, Claude), SQLite/tail helpers, HostAppNavigator
│   └── Resources/                # Cindy mascots, sounds, and running-agent.gif
├── Tests/AgentIslandTests/       # macOS monitor, store lifecycle, geometry, and threshold unit tests
├── windows/                      # Windows edition (Electron + TypeScript + node:sqlite)
│   ├── electron-builder.yml
│   ├── scripts/                  # Asset sync, ICO generator, renderer bundler & live E2E smoke test
│   ├── src/main/                 # Main process, read-only monitors, tray & multi-window managers
│   ├── src/preload/              # ContextBridge preload API
│   ├── src/renderer/             # Top Dynamic Island, Settings & Detail UIs
│   ├── src/shared/               # Shared types, token thresholds, sanitizer & Cindy asset catalog
│   └── tests/                    # Unit tests + stability soak tests
├── LICENSE
├── NOTICE
└── THIRD_PARTY_NOTICES.md
```

---

## Credits & License

- **Upstream Dynamic Island UI, Mascots, Sounds & Geometry**: **[makecindy/cindy](https://github.com/makecindy/cindy)** (Copyright 2026 XD Inc., Apache License 2.0)
- **`NotchShape` Silhouette**: **Code Island** (Copyright (c) 2026 wxtsky, MIT License)
- See [LICENSE](./LICENSE), [NOTICE](./NOTICE), and [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md) for full attribution and license terms.
