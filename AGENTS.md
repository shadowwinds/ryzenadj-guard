# AGENTS.md — Instructions for AI Coding & Ops Agents

This repository (`ryzenadj-guard`) provides a Scoop-safe Windows SMU thermal/power guard daemon, diagnostic toolkit, and companion utilities for AMD Ryzen laptops.

If a user asks you to **set up, configure, tune, or troubleshoot** their AMD Ryzen laptop using this repository, follow the deterministic step-by-step runbook in:
- English: **[docs/agent-setup-guide.md](docs/agent-setup-guide.md)**
- Simplified Chinese: **[docs/agent-setup-guide.zh-CN.md](docs/agent-setup-guide.zh-CN.md)**

---

## Mandatory Guardrails for Agents

1. **Scoop-First Tool Installation**:
   - Always check whether `scoop` is installed first (`Get-Command scoop`).
   - Install `ryzenadj` via `scoop install ryzenadj` (and optional telemetry tools like `librehardwaremonitor` / `openhardwaremonitor` / `lenovolegiontoolkit` from Scoop `extras`).
   - Do **not** manually download `.zip` binaries into this repository unless the user explicitly declines Scoop.
2. **Never Edit Inside Scoop's `current` Directory**:
   - Never modify `...\Scoop\apps\ryzenadj\current\readjustService.ps1`. Scoop updates overwrite it. Keep all configuration inside this repo's `config/config.json` (gitignored).
3. **Explicit User Consent Before Side Effects**:
   - Run Phase 0 (discovery) and Phase 2 (baseline read-only sampling) first.
   - Ask for user confirmation before: installing tools, elevating (UAC), applying SMU limits, registering scheduled tasks, or modifying Windows `powercfg`.
4. **Never Trust `ryzenadj` Exit Code Alone (Renoir Quirk)**:
   - On Renoir (e.g., Ryzen 4000H) and some other families, `ryzenadj.exe` write commands can exit with `0xC0000005` (`-1073741819`) even though the SMU write succeeded.
   - Always verify via readback (`scripts/Set-SmuLimits.ps1`, `scripts/Get-GuardStatus.ps1`, or `diagnostics/Test-SmuLimits.ps1`).
5. **Double-Read `ryzenadj -i` & Prefer LHM/OHM for Live Temps**:
   - `ryzenadj -i` intermittently alternates between real telemetry and stale/default garbage values. Always use `Get-SmuSnapshot` (`-Samples 2`) from `src/RyzenAdjGuard.psm1`, and use LibreHardwareMonitor / OpenHardwareMonitor WMI for continuous temperature/power measurements.
6. **Windows `powercfg` Landmines**:
   - Always inspect hidden attributes with `powercfg /qh` (never `/q`), or run `companions/Set-PowerCfgProfile.ps1 -ShowCurrent`.
   - Never set `PROCTHROTTLEMAX` to `98` or `99` (can lock Ryzen mobile clocks around ~1.7 GHz). Keep `100`.
   - Never set `PERFBOOSTMODE` to `4` without benchmarking (can stall full load at base clock). Prefer `2` (Aggressive).
7. **Code Contribution Rules (If Editing This Repo)**:
   - Every `.ps1` and `.psm1` file MUST be **pure 7-bit ASCII** and compatible with **both Windows PowerShell 5.1 and PowerShell 7+**.
   - Run `powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-Tests.ps1` after any edit.

---

## Repository Map

- `src/RyzenAdjGuard.psm1` — Shared core module (Scoop/PATH discovery, JSON config validator, `libryzenadj.dll` P/Invoke, DC debounce state machine, double-read SMU parser, LHM/OHM WMI reader).
- `config/config.example.json` — Default template (copy to `config/config.json`).
- `presets/` — Tested machine presets (`legion-82gr-r7-4800h.json`, `conservative-quiet.json`).
- `scripts/` — Daemon (`Start-RyzenAdjGuard.ps1`), task lifecycle (`Install-GuardTask.ps1`, `Uninstall-GuardTask.ps1`, `Get-GuardStatus.ps1`), one-shot apply (`Set-SmuLimits.ps1`).
- `diagnostics/` — `Test-SmuLimits.ps1`, `Measure-SmuBottleneck.ps1`, `Test-ThermalWall.ps1`, `Test-DaemonStutter.ps1`, `Measure-GameBottleneck.ps1`.
- `companions/` — `Set-PowerCfgProfile.ps1`, `Watch-PowerFlap.ps1`.
- `tests/Run-Tests.ps1` — Zero-dependency automated test suite.
