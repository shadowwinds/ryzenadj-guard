# AMD Ryzen Mobile Thermal Tuning & Pitfalls Handbook

This handbook distills five months of empirical testing and troubleshooting on AMD Ryzen mobile hardware (Renoir / Ryzen 7 4800H with shared-heatpipe discrete RTX 2060) into general, actionable engineering lessons.

---

## 1. Thermal Wall Overshoot Physics

Setting `--tctl-temp=80` does **not** mean the CPU sensor will never exceed 80°C:

- The SMU thermal control loop (`THM LIMIT CORE`) regulates frequency/voltage **gradually**, not instantaneously.
- Under heavy 3A gaming, a discrete GPU dumping 70–80W into a **shared heatpipe** preheats the CPU coldplate. Even when the CPU draws only ~25–30W, transient load jumps routinely overshoot the thermal wall by **+8 to +10°C** for 1–2 seconds.
- **Practical headroom rule**:
  - Target peak ≤ 90°C -> set `tctl_temp` around **80°C** (plus a sensible `fast_limit` like `45000` mW).
  - Target strict ≤ 85°C under 3A + dGPU heat -> requires `tctl_temp` around ~74°C, which sacrifices sustained multi-core clocks.
  - Note that `tctl_temp` controls sustained temperatures; `fast_limit` mainly caps cold-start bursts and counters OEM EC boosts (e.g. EC raising fast limit to 65W).

---

## 2. Why Sentinel Monitoring Misses OEM EC Overrides

Upstream `readjustService.ps1` defaults to sentinel monitoring (`$monitorField = "fast_limit"`), reapplying settings only when it observes a change in that field.

**Empirical failure mode**: When launching a 3A game, OEM firmware (e.g., Lenovo Legion EC / AI Engine) can rewrite SMU limits to `fast_limit = 65W` and `tctl_temp = 100°C` (even higher than Balanced mode's 85°C default). In real testing, the sentinel daemon stayed alive and `Running`, yet failed to detect the override — CPU temperatures spiked to **99°C**.

**Solution**: **Blind periodic reapply** (`"mode": "blind"`, default `5s` AC / `10s` Battery):
- Unconditionally reapplies limits every 5 seconds regardless of sentinel reads.
- **Does 5s blind writing cause gaming micro-stutter?** Measured with `diagnostics/Test-DaemonStutter.ps1` (8-thread load, 30s, ~796,000 loop iterations):
  - Median latency: **0.0367 ms**
  - p99: **0.064 ms**
  - p99.9: **0.172 ms**
  - Zero spikes aligned with the 5s cadence; cumulative daemon CPU time over 9.5 hours was only ~17 seconds.
- **Avoid 1s blind intervals**: 5s is fast enough to squash EC override windows while reducing SMU mailbox traffic by 5×.

---

## 3. Renoir / `ryzenadj` Tooling Quirks

### Quirk A: `ryzenadj.exe` Set Commands Exit with `0xC0000005` (`-1073741819`)
On Renoir (4000H series) and some other APUs, `ryzenadj.exe --tctl-temp=...` can crash during teardown with access violation `0xC0000005` **after** successfully writing the SMU mailbox.
- **Rule**: Never trust the CLI exit code alone. Always verify by reading back `THM LIMIT CORE` / `PPT LIMIT FAST` (automated in `scripts/Set-SmuLimits.ps1`).
- Using long-lived `libryzenadj.dll` P/Invoke inside `Start-RyzenAdjGuard.ps1` avoids repeated process-teardown crashes completely.

### Quirk B: `ryzenadj -i` Alternating Stale/Garbage PM Table Reads
On Renoir, roughly half of `ryzenadj -i` invocations can return an alternating bogus PM table snapshot (e.g., `THM VALUE CORE ~ 47–48°C`, `PPT VALUE FAST ~ 4W`, and OEM default limits `100` / `85`) immediately next to a real snapshot (`75–84°C`, `25–38W`, custom limits `80` / `45`).
- Physical temperature cannot drop 30°C in 0.9 seconds.
- Misreading those alternating snapshots can trick you into thinking the CPU is starved at 4W or that the EC is fighting the daemon every second.
- **Rule**:
  1. Always read `ryzenadj -i` at least **twice** and filter stale snapshots (`Get-SmuSnapshot -Samples 2` in `src/RyzenAdjGuard.psm1`).
  2. For continuous temperature, power, and clock telemetry, read **LibreHardwareMonitor** or **OpenHardwareMonitor** WMI (`root/LibreHardwareMonitor` / `root/OpenHardwareMonitor`) instead of `ryzenadj -i`.

### Quirk C: `% Processor Performance` Idle Underestimation
Windows performance counter `\Processor Information(*)\% Processor Performance` severely underestimates actual clock speed whenever a core is mostly idle (even per-core, not just `_Total`).
- Only trust `% Processor Performance` when a thread is pinned (`ProcessorAffinity`) to a core at 100% `% Processor Time`, or use LHM/OHM core clock sensors.

---

## 4. Windows `powercfg` Hidden Attributes & Landmines

1. **Use `/qh`, not `/q`**: Important processor controls (`PERFBOOSTMODE`, `PERFBOOSTPOL`, `PERFEPP`, `PROCFREQMAX`) are hidden in standard `powercfg /q`. Always audit with `powercfg /qh SCHEME_CURRENT SUB_PROCESSOR` or `companions/Set-PowerCfgProfile.ps1 -ShowCurrent`.
2. **Windows silently resets powercfg values**: Cumulative updates and OEM power managers periodically revert `PERFEPP`, `PERFBOOSTPOL`, or `PROCTHROTTLEMAX`. Audit them whenever thermals suddenly regress.
3. **Known AMD Ryzen mobile landmines**:
   - `PROCTHROTTLEMAX = 98` or `99`: Can lock Ryzen mobile clocks around ~1.7 GHz. Keep at **100**.
   - `PERFBOOSTMODE = 4` (Efficient Aggressive): Can stall full multi-core loads at base clock (~2.9 GHz on 4800H). Keep at **2** (Aggressive).
   - `PROCFREQMAX`: Ignored by AMD CPPC on many Renoir+ platforms; true hard temperature/power ceilings belong in the SMU layer via RyzenAdj.

---

## 5. Loose DC Jack & Transient AC Drops

A worn DC jack or heavy plug can cause 0.3–1.2 second AC dropouts when bumped:
- Logged in Windows `System` log as paired `Microsoft-Windows-Kernel-Power` **Event ID 105** (`AcOnline=false` -> `AcOnline=true`).
- Without debounce, a RyzenAdj daemon immediately drops to the battery profile (e.g., 30W / 10s interval) right in the middle of a game.
- Severe EC power-state confusion from repeated jack flaps can even latch the CPU at **400 MHz** (4.5W package power) until power is reseated or an EC hard reset is performed (shut down -> unplug AC -> hold power button 30–60s).
- **Mitigations built into `ryzenadj-guard`**:
  - `dcDebounceCount = 2` (requires two consecutive battery polls before switching to Battery limits).
  - `companions/Watch-PowerFlap.ps1` provides instant WAV audio + millisecond logging whenever Event 105 fires so you immediately know whether a stutter was power-jack related.

---

## 6. Ecosystem Tips (GPU, LLT, Fan Curves)

- **High CPU idle temps during desktop/coding? Check the dGPU first!**
  - Setting NVIDIA Control Panel **Global** Power Management Mode to *Prefer Maximum Performance* forces a mobile RTX GPU to burn 40–45W idle on the desktop, dumping heat straight into the shared CPU heatpipe.
  - **Best practice**: Keep Global mode on **Normal / Adaptive**, and set *Prefer Maximum Performance* **per-application** only for games that suffer GPU P-state oscillation (e.g. P0 ↔ P5 ↔ P8 stutter).
- **Lenovo Legion Toolkit (LLT) CLI on newer .NET SDKs**:
  - If `llt.exe` fails complaining about missing .NET 8 when only .NET 9/10 is installed, set user environment variable `DOTNET_ROLL_FORWARD=LatestMajor`.
- **Fan curve vs thermal wall**:
  - Once `tctl_temp` is actively enforcing the ceiling, maxing fans does not drastically lower average temperature or unlock massive FPS if the CPU is already near boost ceiling — it mainly trims the p95 overshoot tail above the wall. Balance noise/fan wear against your acceptable p95 temperature.
