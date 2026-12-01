# ryzenadj-guard

> Persistent, upgrade-safe SMU thermal & power guard daemon, diagnostics toolkit, and empirical tuning handbook for AMD Ryzen laptops on Windows.

[English](README.md) | [简体中文](README.zh-CN.md) | [AI Agent Setup Guide](AGENTS.md)

[![CI](https://github.com/shadowwinds/ryzenadj-guard/actions/workflows/ci.yml/badge.svg)](https://github.com/shadowwinds/ryzenadj-guard/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

## Why `ryzenadj-guard`?

Upstream [FlyGoat/RyzenAdj](https://github.com/FlyGoat/RyzenAdj) provides an excellent CLI and `libryzenadj.dll`, plus a reference `readjustService.ps1`. However, running it daily on gaming laptops (such as Lenovo Legion with aggressive EC / AI Engine firmware) exposes four real-world failure modes:

| Pain Point | Upstream `readjustService.ps1` | `ryzenadj-guard` |
|---|---|---|
| **OEM EC / AI Engine silently overrides SMU limits on game launch** | Sentinel mode (`$monitorField`) can miss EC rewrites, letting CPU spike to 99°C | **Blind periodic reapply** (5s AC / 10s DC by default), verified zero micro-stutter (`p99.9 = 0.172 ms`) |
| **`scoop update ryzenadj` wipes customizations** | Script lives inside the package directory and gets overwritten | **Fully decoupled**: JSON config & daemon live in their own folder; auto-discovers `ryzenadj` via Scoop / `PATH` |
| **Loose DC jack / brief AC drops throttle CPU to battery wattage** | Immediately applies battery profile on a single 1s dropout | **Consecutive-sample DC debounce** (`dcDebounceCount`, default `2`) ignores transient AC flaps |
| **Task Scheduler portability & encoding bugs** | Exported XML hardcodes user SID; `.bat` writes ASCII into UTF-16 template | Native `Register-ScheduledTask` installer (`Install-GuardTask.ps1`) — zero SID/path hardcoding |
| **Renoir `ryzenadj` quirks** | `0xC0000005` exit code on set & alternating stale `ryzenadj -i` reads | **Double-read sanitized SMU verifier** (`Get-SmuSnapshot`) + readback-driven pass/fail |

`ryzenadj-guard` does **not** bundle any third-party binaries or drivers — it dynamically calls your locally installed RyzenAdj (`scoop install ryzenadj`).

---

## Using an AI Agent to Configure Your Laptop?

Clone this repo and point your AI coding assistant (Claude Code, Codex, Antigravity, Cursor, Copilot) to **[AGENTS.md](AGENTS.md)** or **[docs/agent-setup-guide.md](docs/agent-setup-guide.md)** (Chinese: [docs/agent-setup-guide.zh-CN.md](docs/agent-setup-guide.zh-CN.md)). It contains a deterministic 7-phase runbook (Scoop-first tool install, read-only baseline sampling, user confirmation gates, verification, and rollback).

---

## Quick Start (Manual)

### 1. Install RyzenAdj (Scoop recommended)

```powershell
scoop install ryzenadj
# Optional: hardware temperature/clock WMI telemetry
scoop bucket add extras
scoop install librehardwaremonitor
```

> Not using Scoop? Download the official `ryzenadj-win64.zip` from [FlyGoat/RyzenAdj Releases](https://github.com/FlyGoat/RyzenAdj/releases), extract it to a permanent folder, and set `"ryzenAdjDir"` in `config/config.json`.

### 2. Create Your Configuration

Copy the default template or a tested laptop preset:

```powershell
Copy-Item .\presets\legion-82gr-r7-4800h.json .\config\config.json
# Edit config\config.json to match your desired tctl_temp (C) and fast_limit (mW)
```

Test without touching hardware:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Start-RyzenAdjGuard.ps1 -Once -DryRun -VerboseLog
```

### 3. Register the Persistent Scheduled Task (Run as Administrator)

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Install-GuardTask.ps1
```

### 4. Verify Live SMU Limits

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Get-GuardStatus.ps1
```

---

## Configuration Reference (`config/config.json`)

```json
{
  "ryzenAdjDir": "",
  "mode": "blind",
  "monitorField": "",
  "dcDebounceCount": 2,
  "logFile": "",
  "ac": {
    "intervalSeconds": 5,
    "limits": {
      "tctl_temp": 80,
      "fast_limit": 45000
    },
    "flags": []
  },
  "battery": {
    "intervalSeconds": 10,
    "limits": {
      "tctl_temp": 80,
      "fast_limit": 30000
    },
    "flags": []
  }
}
```

- **`ryzenAdjDir`**: Leave empty `""` to auto-discover via Scoop / `PATH` / `$env:RYZENADJ_DIR`, or provide an explicit directory containing `libryzenadj.dll` & `ryzenadj.exe`.
- **`mode`**: `"blind"` (recommended; reapplies every `intervalSeconds`) or `"monitor"` (reapplies when `monitorField` drifts or power state flips).
- **`dcDebounceCount`**: Consecutive battery readings required before switching from `ac` to `battery` profile (`2` at 5s interval = ignores <5–10s AC jack flaps).
- **`limits`**: Any valid RyzenAdj numeric setter using underscores (`tctl_temp`, `fast_limit`, `slow_limit`, `stapm_limit`, `vrm_current`, `vrmmax_current`, `apu_skin_temp_limit`, `dgpu_skin_temp_limit`, etc.). Power/current values are in mW/mA; temperatures are in °C.
- **`flags`**: Optional array containing `"power_saving"` or `"max_performance"`.

---

## Script & Tool Index

### Core Daemon & Task Lifecycle (`scripts/`)
- `scripts/Start-RyzenAdjGuard.ps1` — Single-instance background daemon (direct `libryzenadj.dll` P/Invoke, blind/monitor modes, DC debounce, `-Once`, `-DryRun`).
- `scripts/Install-GuardTask.ps1` — Admin installer registering `\RyzenAdjGuard\Daemon` at logon (Highest privileges, hidden window, survives battery transitions).
- `scripts/Uninstall-GuardTask.ps1` — Admin uninstaller removing the scheduled task cleanly.
- `scripts/Get-GuardStatus.ps1` — Shows task state, active config, resolved RyzenAdj path, sanitized live SMU diff, and optional LHM/OHM temperatures.
- `scripts/Set-SmuLimits.ps1` — One-shot manual apply with automatic double-read SMU verification (handles Renoir `0xC0000005` false-failure exit code).

### SMU & Performance Diagnostics (`diagnostics/`)
- `diagnostics/Test-SmuLimits.ps1` — Read-only double-read SMU snapshot & config drift check.
- `diagnostics/Measure-SmuBottleneck.ps1` — Samples all 6 SMU walls (`Fast`, `STAPM`, `Slow`, `TDC`, `EDC`, `THM`) + LHM/OHM telemetry to identify which wall throttles the CPU.
- `diagnostics/Test-ThermalWall.ps1` — Lightweight FP steady-state CPU stress + SMU/telemetry logger (tiny RAM footprint).
- `diagnostics/Test-DaemonStutter.ps1` — High-precision `Stopwatch` scheduling-latency probe checking whether periodic SMU writes cause micro-stutter at your daemon cadence.
- `diagnostics/Measure-GameBottleneck.ps1` — Classifies Single-Thread CPU vs GPU (`nvidia-smi`) vs Thermal Wall vs Power Wall for a running game process.

### Companion Windows Utilities (`companions/`)
- `companions/Set-PowerCfgProfile.ps1` — Audits (`-ShowCurrent` via `powercfg /qh`) or applies safe AC processor power profiles while guarding known AMD Ryzen mobile landmines (`PROCTHROTTLEMAX=100`, `PERFBOOSTMODE=2`).
- `companions/Watch-PowerFlap.ps1` — Watches Windows `System` event log for `Kernel-Power` Event ID 105 (AC/DC transitions) with WAV audio alerts and millisecond logging for loose DC jacks.

---

## Deep-Dive Documentation

- [AI Agent Setup Guide (EN)](docs/agent-setup-guide.md) | [AI Agent 配置指南 (ZH)](docs/agent-setup-guide.zh-CN.md)
- [Tuning & Pitfalls Handbook (EN)](docs/tuning-and-pitfalls.md) | [调优与踩坑手册 (ZH)](docs/tuning-and-pitfalls.zh-CN.md)
- [Empirical Case Study: Lenovo Legion 82GR (Ryzen 7 4800H + RTX 2060)](docs/case-study-legion-82gr.md)

---

## Safety Disclaimer

Modifying CPU SMU power and temperature limits carries inherent risk and is performed at your own risk. Always stay well within your processor's rated Tjmax and start from conservative limits. Rebooting the machine restores OEM firmware defaults once the scheduled task is removed.

## License & Credits

- `ryzenadj-guard` is licensed under the [MIT License](LICENSE).
- Powered by user-installed [FlyGoat/RyzenAdj](https://github.com/FlyGoat/RyzenAdj) (LGPL-3.0-or-later). See [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
