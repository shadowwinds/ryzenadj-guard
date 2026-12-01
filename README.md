# ryzenadj-guard

**Keep your AMD Ryzen laptop cool under gaming load — without OEM firmware resetting your limits, without `scoop update` breaking your scripts, and without micro-stutter.**

[English](README.md) | [简体中文](README.zh-CN.md) | [AI Agent Auto-Setup](AGENTS.md)

[![CI](https://github.com/shadowwinds/ryzenadj-guard/actions/workflows/ci.yml/badge.svg)](https://github.com/shadowwinds/ryzenadj-guard/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

---

## The Problem

If you've tried capping temperatures on an AMD Ryzen gaming laptop with [RyzenAdj](https://github.com/FlyGoat/RyzenAdj), you've probably hit at least one of these walls:

- **Your thermal cap mysteriously stops working mid-game**: Laptop EC / AI Engine firmware (e.g., Lenovo Legion) silently resets SMU limits (`tctl_temp -> 100°C`, `fast_limit -> 65W`) when launching a 3A game — and upstream `readjustService.ps1`'s sentinel mode can miss it completely.
- **Updating RyzenAdj wipes your setup**: Editing scripts inside `Scoop\apps\ryzenadj\current\` means every `scoop update ryzenadj` erases your tuned values.
- **Bumping a loose power plug tanks your FPS**: A 1-second AC dropout immediately triggers battery power limits (e.g., 30W) right in the middle of a fight.
- **Debugging RyzenAdj is full of traps**: `ryzenadj.exe` crashes with `0xC0000005` even when writes succeed, `ryzenadj -i` alternates real telemetry with bogus stale snapshots on Renoir, and Windows updates silently reset hidden `powercfg` settings.

## What `ryzenadj-guard` Gives You

- **Thermal wall that actually sticks**: Blind periodic reapply (5s AC / 10s Battery via direct `libryzenadj.dll` P/Invoke) defeats OEM EC overrides. Verified on a Ryzen 7 4800H + RTX 2060 laptop: **cut 3A gaming peaks from 99.0°C → 88.8°C** while holding **4156 MHz** avg boost, with **zero periodic stutter** (`p99.9 = 0.172 ms` scheduling latency).
- **Zero-maintenance & Scoop-upgrade safe**: External `config/config.json` + auto-discovery of your Scoop/PATH RyzenAdj install + native `Register-ScheduledTask` installer (no hardcoded user SIDs or XML encoding bugs). Zero third-party binaries bundled.
- **Loose DC-jack debounce**: Ignores brief transient AC dropouts (`dcDebounceCount = 2` consecutive battery polls before switching to battery limits), plus a `Kernel-Power` Event 105 audio/log monitor (`Watch-PowerFlap.ps1`).
- **Battle-tested diagnostics & anti-pitfall toolkit**: Built-in double-read SMU sanitizer, 6-wall bottleneck attribution (`Measure-SmuBottleneck.ps1`), steady-state thermal stress test, cadence stutter probe, game single-thread vs GPU vs SMU classifier, and safe `powercfg /qh` auditor.
- **AI-Agent Ready (1-Prompt Setup)**: Ships with [AGENTS.md](AGENTS.md) and a deterministic 7-phase runbook so Claude Code, Codex, Antigravity, or Cursor can install RyzenAdj via Scoop, benchmark your machine, configure safe limits, and verify everything for you.

---

## Real-World Result (Lenovo Legion 82GR · Ryzen 7 4800H + RTX 2060)

| Scenario (Foreground 3A Gaming, GPU ~77W shared heatpipe) | Avg CPU Temp | Peak CPU Temp | Avg Clock | 5s Stutter Overhead |
|---|---:|---:|---:|---:|
| Upstream sentinel missed EC override (`THM->100°C`, `FAST->65W`) | 84.6°C | **99.0°C** | 4157 MHz | — |
| **`ryzenadj-guard` (`tctl=80°C`, `fast=45W`, 5s blind reapply)** | **80.7°C** | **88.8°C** | **4156 MHz** | **p99.9 = 0.172 ms (none)** |

Full measurements & methodology: [Case Study](docs/case-study-legion-82gr.md) · [Tuning & Pitfalls Handbook](docs/tuning-and-pitfalls.md).

---

## Quick Start

### Option A: Let an AI Agent Configure Your Laptop (Fastest)

Clone this repo and tell your AI coding assistant (Claude Code / Codex / Antigravity / Cursor):

> *"Follow `AGENTS.md` and `docs/agent-setup-guide.md` to configure `ryzenadj-guard` for my laptop. Prefer Scoop for installing tools."*

The agent will inspect your hardware read-only, install `ryzenadj` via Scoop, measure your stock limits, confirm target temperatures with you, register the scheduled task, and verify live SMU readback.

### Option B: Manual 3-Step Setup

1. **Install RyzenAdj** (Scoop recommended; or extract official [RyzenAdj release](https://github.com/FlyGoat/RyzenAdj/releases) and set `ryzenAdjDir` in config):
   ```powershell
   scoop install ryzenadj
   # Optional: accurate WMI temp/clock sensors
   scoop bucket add extras; scoop install librehardwaremonitor
   ```
2. **Pick a preset & dry-run**:
   ```powershell
   Copy-Item .\presets\legion-82gr-r7-4800h.json .\config\config.json
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Start-RyzenAdjGuard.ps1 -Once -DryRun -VerboseLog
   ```
3. **Install the logon daemon (Admin) & verify**:
   ```powershell
   # Run in Administrator PowerShell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Install-GuardTask.ps1

   # Verify task state + double-read SMU limits (normal PowerShell works)
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Get-GuardStatus.ps1
   ```

---

## Comparison vs Upstream `readjustService.ps1`

| Area | Upstream `readjustService.ps1` | `ryzenadj-guard` |
|---|---|---|
| OEM EC / AI Engine silent resets | Sentinel (`$monitorField`) can miss rewrites | Blind periodic reapply (5s AC / 10s DC), zero stutter |
| `scoop update ryzenadj` | Overwrites customized script in app folder | Decoupled JSON config + automatic Scoop/PATH lookup |
| Loose charger / 1s AC drop | Instantly drops to battery profile | Configurable consecutive-sample DC debounce |
| Scheduled Task setup | Hardcoded SIDs & ASCII/UTF-16 XML mismatch | Native `Register-ScheduledTask` (`Install-GuardTask.ps1`) |
| Renoir `0xC0000005` & stale `-i` reads | Unhandled | Double-read sanitizer + readback-driven verification |
| Diagnostics & AI automation | None | 5 diagnostic scripts + 2 companions + `AGENTS.md` |

---

## Included Tools

| Category | Script | Purpose |
|---|---|---|
| **Daemon & Tasks** | `scripts/Start-RyzenAdjGuard.ps1` | Single-instance P/Invoke daemon (blind/monitor, DC debounce, `-Once`, `-DryRun`) |
| | `scripts/Install-GuardTask.ps1` | Register `\RyzenAdjGuard\Daemon` at logon (Admin, Highest, hidden) |
| | `scripts/Uninstall-GuardTask.ps1` | Cleanly stop & remove the scheduled task (Admin) |
| | `scripts/Get-GuardStatus.ps1` | Inspect task state, resolved RyzenAdj path, config diff & live SMU/WMI temps |
| | `scripts/Set-SmuLimits.ps1` | One-shot apply + double-read verification (handles Renoir `0xC0000005`) |
| **Diagnostics** | `diagnostics/Test-SmuLimits.ps1` | Read-only double-read SMU snapshot & config drift check |
| | `diagnostics/Measure-SmuBottleneck.ps1` | Sample all 6 SMU walls (`Fast`/`STAPM`/`Slow`/`TDC`/`EDC`/`THM`) to find the real bottleneck |
| | `diagnostics/Test-ThermalWall.ps1` | Low-RAM FP steady-state CPU stress + live SMU/WMI logger |
| | `diagnostics/Test-DaemonStutter.ps1` | High-precision `Stopwatch` probe verifying zero periodic micro-stutter |
| | `diagnostics/Measure-GameBottleneck.ps1` | Separate Single-Thread CPU vs GPU (`nvidia-smi`) vs Thermal vs Power limits |
| **Companions** | `companions/Set-PowerCfgProfile.ps1` | Audit (`-ShowCurrent` via `/qh`) or apply safe AC `powercfg` profiles |
| | `companions/Watch-PowerFlap.ps1` | Log & alert on `Kernel-Power` Event 105 (loose DC jack detector) |

---

## Configuration (`config/config.json`)

```json
{
  "ryzenAdjDir": "",
  "mode": "blind",
  "monitorField": "",
  "dcDebounceCount": 2,
  "logFile": "",
  "ac": {
    "intervalSeconds": 5,
    "limits": { "tctl_temp": 80, "fast_limit": 45000 },
    "flags": []
  },
  "battery": {
    "intervalSeconds": 10,
    "limits": { "tctl_temp": 80, "fast_limit": 30000 },
    "flags": []
  }
}
```

- `ryzenAdjDir`: Leave `""` to auto-discover via Scoop / `PATH` / `$env:RYZENADJ_DIR`, or set an explicit folder containing `libryzenadj.dll` & `ryzenadj.exe`.
- `mode`: `"blind"` (recommended) or `"monitor"` (requires `monitorField`).
- `dcDebounceCount`: Consecutive battery polls required before applying `battery` limits.
- `limits`: Any RyzenAdj numeric setter using underscores (`tctl_temp` in °C; power/current in mW/mA).
- `flags`: Optional `"power_saving"` or `"max_performance"`.

---

## Documentation

- [AI Agent Setup Guide (EN)](docs/agent-setup-guide.md) | [AI Agent 配置指南 (ZH)](docs/agent-setup-guide.zh-CN.md)
- [Tuning & Pitfalls Handbook (EN)](docs/tuning-and-pitfalls.md) | [调优与踩坑手册 (ZH)](docs/tuning-and-pitfalls.zh-CN.md)
- [Case Study: Lenovo Legion 82GR (Ryzen 7 4800H + RTX 2060)](docs/case-study-legion-82gr.md)

## Safety & License

SMU tuning is performed at your own risk; stay well below your CPU's rated Tjmax. Removing the scheduled task (`Uninstall-GuardTask.ps1`) and rebooting restores OEM defaults.

Licensed under the [MIT License](LICENSE). Uses user-installed [FlyGoat/RyzenAdj](https://github.com/FlyGoat/RyzenAdj) (LGPL-3.0-or-later) — see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
