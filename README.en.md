# Codex Context Monitor — PowerTools-Style Status Bar

[简体中文](README.md) · English

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Platform: Windows 10/11](https://img.shields.io/badge/Platform-Windows%2010%2F11-0078D6.svg)](#requirements--quick-setup)
[![Python: 3.8+ stdlib only](https://img.shields.io/badge/Python-3.8%2B%20stdlib%20only-3776AB.svg)](#requirements--quick-setup)
[![Privacy: Local-First (Offline Mode)](https://img.shields.io/badge/Privacy-Local--First%20(Offline%20Mode)-2EA043.svg)](#security-privacy--av-safety)

A lightweight floating companion status bar for the **Windows Codex Desktop app**. It docks cleanly next to the composer toolbar and displays **context window usage, throughput speed, and account rate limits** with **Antigravity PowerTools-style** expandable cards.

**Zero Injection · Local-First (Optional Offline Mode) · Plain-Text Transparent Scripts · Stdlib-Only Python**

---

## Preview

All screenshots below are rendered directly from the application using **synthetic demo data**:

### Inline Status Bar (Full & Compact Icon Modes)

![Full status bar](docs/images/preview-bar.png)

![Compact icon-only mode](docs/images/preview-bar-compact.png)

### Three Switchable Detail Cards

| Context Breakdown | Session Stats & Dual Curve | Interactive Hover Readout | Quota & Rate Limits |
| :---: | :---: | :---: | :---: |
| ![Context window card](docs/images/preview-context.png) | ![Session stats card](docs/images/preview-stats.png) | ![Hover scrubbing crosshair](docs/images/preview-stats-hover.png) | ![Quota card](docs/images/preview-quota.png) |

---

## Features

- **Three inline pills**: Context ring & `%`, latest generation speed (`tok/s`), and 5h/7d remaining quota `%` (color-coded green / amber / red).
- **Interactive detail cards**
  - **Context window**: 6-segment stacked breakdown (Messages / System prompt / System tools / Subagents / Skills / Plugins / Remaining space) with expandable sub-items, cache reuse vs. new step input, and optional attached subagent threads.
  - **Session stats**: Turns/steps, actual model, cumulative tokens, API cost estimate, average/peak/latest speed, 14-sample dual Bezier curve (throughput + cache hit) with **hover scrubbing crosshair, frosted floating readout pill, dynamic `Output / TTFT` footer, reveal animation, and live running pulse**.
  - **Account quota**: Dynamically derives window labels & reset formatting from `window_minutes` (supports Plus 5h/7d, Pro weekly-only whether in `primary` or `secondary`, custom durations, and auto-hides the pill when no limit exists). Includes a **header refresh icon button**, date-aware timestamp, and idle auto-refresh (default **15 minutes**; switchable to **5m / 15m / 30m / 1h / Off**) to stay accurate after server-side global quota resets.
- **Native-feeling docking & Z-order stability**
  - Win32 `GW_OWNER` binding + `WinEventHook` tracks moving, resizing, maximize/restore, sidebar toggles, and growing composer height.
  - **Automatic Z-order self-healing & minimize guard**: Prevents cross-process owned WPF windows from slipping behind Codex after taskbar minimize/restore; includes a 1.5 s hidden-state watchdog to avoid getting stuck hidden.
  - **Natural popup UX**: Second click closes the same card; hovering the other two pills animates smoothly while a card is open; click outside, press `Esc`, or switch windows to dismiss.
- **Smart layout & auto-hiding**
  - Follows Codex page zoom (`Ctrl+` / `Ctrl-`) and `~/.codex/config.toml` font settings (`sansFontSize` + custom theme font families).
  - Responsive tiers: `full` → `tight` → `icons` → `hidden` on ultra-narrow windows.
  - Auto-hides on Dot (`/dots/...`), Settings, Voice, and other non-local-chat routes; **ChatGPT mode** dynamically measures left-side toolbar chips so variable-length project/tool pills are never overlapped.
- **Lightweight auto-start & mutual self-recovery**: Pure-stdlib `app/watcher.pyw` waits quietly in the background for Codex; processes recover each other cleanly if terminated unexpectedly.

---

## Data Sources & Measured Accuracy

The monitor reads only local Codex files (`sessions/**/*.jsonl`, `state_5.sqlite`, `config.toml`, and desktop route logs). It clearly distinguishes **exact reported values** from **estimates/calibrations**:

| Metric | Source | Accuracy / Definition |
| --- | --- | --- |
| **Total context %** | `total_tokens ÷ context_window` from `token_usage_record` / `token_count` | **Exact (official)** — cached tokens still occupy context |
| **Cache reuse & hit rate** | `cached_input_tokens ÷ input_tokens` | **Exact (official)** |
| **Total tokens / turns / steps / model** | Deduplicated `token_usage_record` & `turn_context` events | **Exact (official)** |
| **5h / 7d remaining quota** | Local `token_count.rate_limits` (60s cross-session tail scan) + optional official local `codex.exe app-server` (`account/rateLimits/read`) | **Exact (official)**; auto-refreshes when idle (default 15m, configurable to 5m / 30m / 1h or Off), on Codex restart/expiry — **0 tokens, no chat created, monitor never touches credentials** |
| **6-category context breakdown** | Event content estimated & proportionally calibrated to `total_tokens` | **Sum error = 0**; individual slices are estimates; rebuilds from `replacement_history` on compaction |
| **Speed (`tok/s`) & TTFT** | `item_completed` timestamps & `output_tokens` | **Per-step estimate** (includes reasoning; updates once per model step, ~3–15 s/step) |
| **API estimate (USD)** | Built-in `app/pricing.json` (checked `2026-12-27`) | **Estimate** — supports cache rates & `>272K` long-context pricing; not a subscription bill |

### Measured Performance (Windows 11, 16 cores)

- **Idle background watcher** (`watcher.pyw`): **`0.00%` CPU**, **`~17 MB`** RAM.
- **Active steady-state total** (all 3 processes): **`0.03%–0.16%` CPU**, **`~200–237 MB`** RAM (`Overlay.ps1` ~150–190 MB, `monitor.py` ~24–31 MB, `watcher.pyw` ~17 MB).
- **Large session cold parse** (`129 MB` JSONL): **`~0.7 s`** via byte-prefix fast skipping.
- **Responsiveness**: `0.25 s` active / `0.4 s` idle polling (skips file I/O when unchanged); Voice/Settings hide in **`80–120 ms`**; Z-order inversion self-heals in **`< 450 ms`**; crash recovery in **`2–6 s`**.

---

## Requirements & Quick Setup

- Windows 10 / 11 (64-bit)
- Windows Codex Desktop (`ChatGPT.exe` / `Codex.exe`)
- Python 3.8+ (stdlib only, **no `pip install` needed**)

### 2-Step Portable Setup

1. Download **`CodexContextMonitor-Portable.zip`** from [Releases](../../releases) and extract it anywhere (e.g. `D:\CodexContextMonitor`).
2. Double-click **`开启开机自启.cmd`** to enable per-user auto-start and launch immediately (or **`启动监控.cmd`** for a manual session).

### Utility Scripts

| Script | Description |
| --- | --- |
| `启动监控.cmd` | Start background watcher `app/watcher.pyw` |
| `退出监控.cmd` | Stop the current session (keeps auto-start entry intact) |
| `开启开机自启.cmd` | Register per-user `HKCU\...\Run\CodexContextMonitor` and start |
| `关闭开机自启.cmd` | Remove per-user auto-start entry |
| `打包分享版.cmd` | Build a clean shareable `release/CodexContextMonitor-Portable.zip` |

Click the **Settings** button inside the Quota card (or right-click the status bar) to open the modern preferences panel and toggle **Auto-anchor**, **Center horizontally (drag handle)**, **Light / Dark theme**, **Zoom (100%/125%/150%)**, **Refresh quota now & idle auto-refresh (5m / 15m / 30m / 1h / Off)**, and **Auto-start**. Preferences persist in `data/placement.json`.

---

## Security, Privacy & AV Safety

- **Fully auditable plain-text scripts** (`.cmd`, `.py`, `.pyw`, `.ps1`, `.xaml`, `.json`). No `.exe`, `.lnk`, or `.vbs` launchers.
- **AV-friendly**: Avoids `-WindowStyle Hidden` flags (uses `CREATE_NO_WINDOW` only) and global `SetWindowsHookEx` hooks.
- **Local-first & transparent**: Chat, context, throughput, and cost telemetry are **100% local read-only** — zero prompts, files, or telemetry leave your machine. Only when **idle quota auto-refresh** (default 15m) is enabled or you click the **header refresh icon button** does the monitor invoke the official local `codex.exe app-server` read-only method `account/rateLimits/read` (**0 tokens, no chat created, monitor never reads `auth.json` or credentials**). Set **Auto-refresh quota (idle) → Off** in the right-click menu for strict offline log-only mode.
- **Automatic unblock**: Launch scripts clear `Zone.Identifier` (Mark-of-the-Web) after downloading.

---

## Limitations

- Cannot switch the active Codex model from the overlay (no client injection). Changing models in Codex updates the display automatically.
- Quota reflects only the shared **5-hour / 7-day** windows provided in Codex's local `rate_limits` records (not per-model pools).

---

## References & Credits

- **[Cand1ePower/codex-context-monitor](https://github.com/Cand1ePower/codex-context-monitor)**: Core architecture, local JSONL/SQLite tracking, billing engine, and WPF floating bar foundation.
- **[dongyue-19/codex-statusbar](https://github.com/dongyue-19/codex-statusbar)**: Inspiration and reference for reading local Codex `rate_limits` quota and session state.
- **Antigravity PowerTools**: Visual and interaction inspiration for the three inline pills, 6-segment breakdown, interactive dual-curve chart, and quota card.

---

## License

Released under the [MIT License](LICENSE).
