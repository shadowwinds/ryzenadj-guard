# ryzenadj-guard

A Windows background guard daemon, diagnostic toolkit, and tuning reference for [RyzenAdj](https://github.com/FlyGoat/RyzenAdj) on AMD Ryzen laptops.

[English](README.md) | [简体中文](README.zh-CN.md) | [AI Agent Setup Guide](AGENTS.md)

[![CI](https://github.com/shadowwinds/ryzenadj-guard/actions/workflows/ci.yml/badge.svg)](https://github.com/shadowwinds/ryzenadj-guard/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

---

## Why This Exists

Running upstream RyzenAdj's `readjustService.ps1` daily on AMD Ryzen gaming laptops runs into several recurring issues:

- **OEM firmware overrides SMU limits mid-game**: Laptop EC / AI Engine firmware (e.g., Lenovo Legion) silently resets `tctl_temp` and `fast_limit` (such as `100°C / 65W`) on 3A game launch. Upstream sentinel monitoring (`$monitorField`) can miss these writes, allowing temperatures to spike to 99°C.
- **Package upgrades overwrite customizations**: Editing scripts inside `Scoop\apps\ryzenadj\current\` causes `scoop update ryzenadj` to wipe your configuration.
- **Loose DC jacks trigger false battery throttling**: Brief ~1s AC dropouts immediately switch the daemon into low-wattage battery limits mid-game.
- **Platform & tooling quirks**: On Renoir (Ryzen 4000H), `ryzenadj.exe` can exit with `0xC0000005` even after a successful write, `ryzenadj -i` intermittently returns alternating stale/default snapshots, and Windows updates quietly reset hidden `powercfg` settings.

## Features

- **Periodic blind reapply via `libryzenadj.dll` P/Invoke**: Reapplies limits every 5s on AC (10s on battery) regardless of OEM EC resets, with negligible overhead (`p99.9 = 0.172 ms`, zero 5s periodicity).
- **Decoupled from RyzenAdj binaries**: Keeps your settings in an external `config/config.json`, auto-discovers RyzenAdj from Scoop or `PATH`, and registers a clean logon task via `Register-ScheduledTask` (no hardcoded SIDs, no bundled third-party binaries).
- **AC/DC flap debounce**: Requires consecutive battery readings (`dcDebounceCount = 2` by default) before switching to battery limits, paired with a `Kernel-Power` Event 105 monitor (`Watch-PowerFlap.ps1`).
- **Diagnostics & verification scripts**: Double-read SMU sanitizer (`Get-SmuSnapshot`), 6-wall bottleneck attribution (`Measure-SmuBottleneck.ps1`), steady-state thermal stress test, scheduling-latency stutter probe, game bottleneck classifier, and a `powercfg /qh` auditor.
- **Agent-friendly runbook**: Includes [AGENTS.md](AGENTS.md) and a 7-step setup guide (`docs/agent-setup-guide.md`) so AI coding tools (Claude Code, Codex, Antigravity, Cursor) can install dependencies via Scoop, sample baseline limits, configure `config.json`, and verify readback step-by-step.

---

## Measured Results (Lenovo Legion 82GR · Ryzen 7 4800H + RTX 2060)

| Foreground 3A Gaming (dGPU ~77W shared heatpipe) | Avg CPU Temp | Peak CPU Temp | Avg Clock | 5s Reapply Latency |
|---|---:|---:|---:|---:|
| Upstream sentinel missed EC override (`THM->100°C`, `FAST->65W`) | 84.6°C | **99.0°C** | 4157 MHz | — |
| **`ryzenadj-guard` (`tctl=80°C`, `fast=45W`, 5s blind reapply)** | **80.7°C** | **88.8°C** | **4156 MHz** | **p99.9 = 0.172 ms** |

See [Case Study](docs/case-study-legion-82gr.md) and [Tuning & Pitfalls Handbook](docs/tuning-and-pitfalls.md) for the full dataset and methodology.

---

## Quick Start

### Option A: AI-Assisted Setup

Clone the repository and point your AI coding tool (Claude Code, Codex, Antigravity, Cursor) to the guide:

> *"Follow `AGENTS.md` and `docs/agent-setup-guide.md` to configure `ryzenadj-guard` on this laptop. Prefer Scoop for installing tools."*

The runbook walks through read-only hardware inspection, Scoop installation, stock SMU baseline sampling, user confirmation of target limits, scheduled task registration, and live readback verification.

### Option B: Manual Setup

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
