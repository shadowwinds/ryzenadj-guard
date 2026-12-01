# AI Agent Step-by-Step Setup Guide (`ryzenadj-guard`)

This runbook is designed for AI coding/ops agents (Claude Code, Codex, Antigravity, Cursor, Copilot) to configure `ryzenadj-guard` safely and deterministically on a user's Windows AMD Ryzen laptop after cloning this repository.

> **Core rule**: Prefer **Scoop** for every external tool. Perform read-only discovery first, ask user confirmation before elevated or persistent changes, and verify every SMU change by double-read readback.

---

## Phase 0 — Read-Only Environment Discovery

Run the following read-only probe first to understand the user's machine before proposing any settings:

```powershell
# 1. CPU & laptop model
Get-CimInstance Win32_Processor | Select-Object Name, NumberOfCores, NumberOfLogicalProcessors, MaxClockSpeed
Get-CimInstance Win32_ComputerSystem | Select-Object Manufacturer, Model

# 2. PowerShell & Scoop availability
$PSVersionTable.PSVersion
Get-Command scoop -ErrorAction SilentlyContinue | Select-Object Name, Source
Get-Command ryzenadj.exe -ErrorAction SilentlyContinue | Select-Object Name, Source

# 3. Check existing RyzenAdj scheduled tasks (do NOT modify yet)
Get-ScheduledTask | Where-Object { $_.TaskName -match 'RyzenAdj' -or $_.TaskPath -match 'RyzenAdj' } |
  Select-Object TaskPath, TaskName, State

# 4. Check hardware monitor WMI availability (LibreHardwareMonitor / OpenHardwareMonitor)
foreach ($ns in @('root/LibreHardwareMonitor', 'root/OpenHardwareMonitor')) {
    try {
        $cnt = (Get-CimInstance -Namespace $ns -ClassName Sensor -ErrorAction Stop | Measure-Object).Count
        Write-Host "$ns : AVAILABLE ($cnt sensors)"
    } catch {
        Write-Host "$ns : not running"
    }
}

# 5. Check recent Kernel-Power Event 105 (AC/DC flaps) in the last 7 days
$ev105 = Get-WinEvent -FilterHashtable @{ LogName='System'; ProviderName='Microsoft-Windows-Kernel-Power'; Id=105; StartTime=(Get-Date).AddDays(-7) } -ErrorAction SilentlyContinue
Write-Host ("Kernel-Power Event 105 count (last 7d): {0}" -f ($ev105 | Measure-Object).Count)
```

**Decision points from Phase 0:**
- If CPU is **not** AMD Ryzen Mobile (e.g. Intel or desktop Ryzen unsupported by RyzenAdj), stop and inform the user.
- Note whether Scoop is installed.
- Note whether a legacy `\AMD\RyzenAdj` task already exists (plan a clean migration in Phase 5 rather than running two daemons concurrently).
- If `Kernel-Power` Event 105 shows frequent rapid AC/DC flaps (e.g. >10/day while plugged in), flag possible loose DC jack and keep `dcDebounceCount >= 2` (or `3`) plus offer `companions/Watch-PowerFlap.ps1`.

---

## Phase 1 — Tool Installation (Scoop First)

Ask user permission before installing tools.

### Case A: Scoop is installed (Recommended)
```powershell
# Required: RyzenAdj
scoop install ryzenadj

# Verify discovery
scoop prefix ryzenadj
```

Optional helpful tools (install only if the user agrees):
```powershell
scoop bucket add extras
# Recommended for accurate WMI CPU/GPU temperature telemetry (pick one):
scoop install librehardwaremonitor
# OR: scoop install openhardwaremonitor

# Optional for Lenovo Legion laptops only (thermal mode control via CLI):
# scoop install lenovolegiontoolkit
```

### Case B: Scoop is NOT installed
Ask the user whether they want to install Scoop first (`irm get.scoop.sh | iex`), OR prefer manually downloading `ryzenadj-win64.zip` from [FlyGoat/RyzenAdj Releases](https://github.com/FlyGoat/RyzenAdj/releases) into a stable folder outside this repository (e.g. `C:\Tools\ryzenadj`) and setting `"ryzenAdjDir"` in `config/config.json`.

> **Never** place `.exe`/`.dll`/`.sys` files inside the `ryzenadj-guard` repository folder.

---

## Phase 2 — Read-Only Baseline Measurement

Before choosing limits, read the laptop's stock OEM SMU limits:

```powershell
# Note: First run may require Administrator if WinRing0x64.sys is not already loaded.
powershell -NoProfile -ExecutionPolicy Bypass -File .\diagnostics\Test-SmuLimits.ps1
```

Optional (recommended for dialing in exact limits):
- Run `.\diagnostics\Test-ThermalWall.ps1 -Seconds 25` to observe steady-state CPU power and temperature under load.
- Audit Windows hidden `powercfg` settings (read-only):
  ```powershell
  powershell -NoProfile -ExecutionPolicy Bypass -File .\companions\Set-PowerCfgProfile.ps1 -ShowCurrent
  ```
  If `PROCTHROTTLEMAX` is `98`/`99` or `PERFBOOSTMODE` is `4`, alert the user (see `docs/tuning-and-pitfalls.md`).

---

## Phase 3 — Choose & Confirm `config/config.json`

Translate the user's thermal goal into concrete SMU targets:
- **Thermal overshoot rule**: The SMU `tctl_temp` loop is gradual and shared-heatpipe dGPU heat adds +8 to +10°C transient spikes during heavy 3A gaming.
  - To keep real gaming peaks **≤ 90°C**: start with `tctl_temp = 80` (with `fast_limit = 45000` on 45W H-series laptops).
  - For cooler/quieter tuning: start from `presets/conservative-quiet.json` (`tctl_temp = 78`, `fast_limit = 35000`).
  - For Lenovo Legion 5 / R7000 (82GR, Ryzen 7 4800H): start from `presets/legion-82gr-r7-4800h.json`.
- **Mode & interval**: Keep `"mode": "blind"` and `"intervalSeconds": 5` on AC (`10` on battery). Avoid `1s` intervals (unnecessary SMU mailbox pressure) and avoid sentinel `"monitor"` mode on laptops whose EC/AI Engine resets SMU limits silently.
- **DC debounce**: Keep `"dcDebounceCount": 2` (or `3` if frequent Event 105 flaps were seen in Phase 0).

**Present the proposed `config/config.json` to the user and get explicit approval before creating it.**

```powershell
Copy-Item .\config\config.example.json .\config\config.json
# Edit config\config.json with the user-approved limits
```

---

## Phase 4 — Dry-Run & One-Shot Apply Verification

1. Run a dry-run smoke test (no hardware writes):
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Start-RyzenAdjGuard.ps1 -Once -DryRun -VerboseLog
   ```
2. Ask the user to approve one-shot elevated apply & verification:
   ```powershell
   # Run in an elevated (Administrator) PowerShell:
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Set-SmuLimits.ps1 -ConfigPath .\config\config.json -Profile AC
   ```
   - Confirm the output prints `Verified: SMU limits match requested values.`
   - Do **not** panic if `ryzenadj.exe` emits exit code `0xC0000005` (`-1073741819`) — `Set-SmuLimits.ps1` handles this automatically and decides pass/fail strictly from double-read SMU verification.

---

## Phase 5 — Register the Persistent Scheduled Task

Ask the user for confirmation (and mention UAC/Admin requirement).

If a legacy `\AMD\RyzenAdj` task was detected in Phase 0, ask whether the user wants to disable/remove it before registering `\RyzenAdjGuard\Daemon` so two daemons do not fight over the SMU mailbox:

```powershell
# Optional cutover from legacy upstream task (Admin):
# Disable-ScheduledTask -TaskPath '\AMD\' -TaskName 'RyzenAdj'
# Stop-ScheduledTask -TaskPath '\AMD\' -TaskName 'RyzenAdj' -ErrorAction SilentlyContinue

# Register and start ryzenadj-guard (Admin):
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Install-GuardTask.ps1
```

Verify live status (standard user PowerShell is fine once the elevated daemon has loaded WinRing0):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Get-GuardStatus.ps1
```

Expected output:
- `Task : \RyzenAdjGuard\Daemon [Running]`
- All configured limits show `Status = OK`.

---

## Phase 6 — Post-Install Verification & Optional Companions

1. **Stutter sanity check** (optional, proves 5s blind writes do not stall the system):
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\diagnostics\Test-DaemonStutter.ps1 -Seconds 30 -ExpectedIntervalSec 5
   ```
2. **Game bottleneck check** (if the user reports FPS drops while gaming):
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\diagnostics\Measure-GameBottleneck.ps1 -ProcessName <GameExeNameWithoutExt> -Seconds 60
   ```
3. **Power-flap audio/log monitor** (if Phase 0 showed frequent `Kernel-Power` 105 events):
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\companions\Watch-PowerFlap.ps1
   ```
4. **Windows `powercfg` fix** (only if Phase 2 detected landmines or user wants cooler light-load behavior):
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\companions\Set-PowerCfgProfile.ps1 -Profile Cool -SkipFreqCap
   ```

---

## Phase 7 — Complete Rollback Procedure

If the user wants to undo everything cleanly:

```powershell
# 1. Remove the scheduled task (Admin)
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Uninstall-GuardTask.ps1

# 2. Reboot to restore OEM firmware SMU defaults
```
