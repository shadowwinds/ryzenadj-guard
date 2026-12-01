# Empirical Case Study: Lenovo Legion 5 / R7000 (82GR, Ryzen 7 4800H + RTX 2060)

This anonymized field record summarizes the measurements that motivated `ryzenadj-guard`'s defaults (`presets/legion-82gr-r7-4800h.json`).

## Test Platform
- **Model**: Lenovo Legion 82GR (2020)
- **CPU**: AMD Ryzen 7 4800H (Renoir, 8C/16T, 2.9 GHz base / 4.2 GHz boost, Tjmax 105°C)
- **GPU**: NVIDIA GeForce RTX 2060 Mobile (shared heatpipe with CPU, up to ~80W in 3A gaming)
- **Thermal Mode**: Balanced (OEM default SMU: STAPM 45W / PPT Fast 65W / PPT Slow 54W / THM 85°C)
- **Goal**: Keep real-world gaming CPU peaks **≤ 90°C** while maximizing sustained clock speed.

---

## 1. Round 1 — Background Game Load (Soft OS Controls vs SMU Thermal Wall)

| Configuration | Avg CPU Temp | Peak CPU Temp | Peak CPU Power | Avg Clock |
|---|---:|---:|---:|---:|
| Stock Performance Mode | — | **95.8°C** | 59.3 W | ~4.20 GHz |
| Balanced + Windows `powercfg` (`PERFEPP=70`, `PERFBOOSTPOL=20`) | 82.3°C | 92.4°C | 59.2 W | 4180 MHz |
| + SMU `tctl_temp=85` | 82.4°C | 90.8°C | 34.2 W | 4177 MHz |
| + SMU `tctl_temp=80`, `fast_limit=45W` | **78.8°C** | **86.2°C** | 43.6 W | 3953 MHz |

**Takeaway**: OS-level `powercfg` alone cannot stop transient thermal spikes; SMU `tctl_temp` must be set ~8–10°C below the desired peak ceiling.

---

## 2. Round 2 — Foreground 3A Gaming (Shared Heatpipe, GPU ~77W / 65°C)

| Configuration | Avg Temp | Peak Temp | Samples >85°C | Peak CPU Power | Avg Clock |
|---|---:|---:|---:|---:|---:|
| Sentinel mode missed EC override (`fast->65W`, `THM->100°C`) | 84.6°C | **99.0°C** | 14 / 30 | 57.4 W | 4157 MHz |
| **Blind reapply + `tctl=80` / `fast=45W` (Adopted)** | **80.7°C** | **88.8°C** | 2 / 30 | 34.9 W | **4156 MHz** |
| Tightened `tctl=78` / `fast=45W` | 78.9°C | 86.5°C | 1 / 30 | 31.8 W | 4112 MHz |
| Tightened `tctl=78` / `fast=40W` | 79.4°C | 88.1°C | 2 / 45 | 30.6 W | 4098 MHz |

**Takeaway**: Replacing sentinel monitoring with blind periodic reapply immediately defeated OEM EC overrides, cutting peak temperature by **10.2°C** (`99.0°C -> 88.8°C`) at virtually identical average boost clocks (`4156 MHz`).

---

## 3. Steady-State Wall Attribution & Stutter Probe

### Full-Load FP Stress (`diagnostics/Test-ThermalWall.ps1`, 16 threads, 30s, GPU idle, `tctl=84` / `fast=45W`)
- **THM usage**: **100.1%** (`84.1°C / 84°C` — pinned on every sample)
- **PPT FAST usage**: 84.3% (**37.9 W / 45 W** — 7W headroom, never saturated)
- **STAPM**: 21.9% | **PPT SLOW**: 30.8% | **TDC**: 47.0% | **EDC**: 80.2%
- **All-core clock**: 3476 MHz avg (3194 MHz min)

**Takeaway**: `tctl_temp` is the sole steady-state bottleneck on thermally steep chassis; raising `fast_limit` above 45W yields zero steady-state gain.

### Scheduling Latency Probe (`diagnostics/Test-DaemonStutter.ps1`, 8 threads, 30s, 796,317 iterations, 5s blind reapply)
- **Median**: `0.0367 ms`
- **p99**: `0.064 ms`
- **p99.9**: `0.172 ms`
- **Spikes ≥ 4 ms**: 4 total (all in first 1.7s warmup; zero in the remaining 28.3s; **zero 5s periodicity**).

---

## 4. Real-Game Re-Verification (`tctl=84°C` vs `tctl=80°C`, GPU ~46W avg / ~80W peak)

| Metric | `tctl=84°C` / `fast=45W` (533 samples) | `tctl=80°C` / `fast=45W` (305 samples) |
|---|---:|---:|
| CPU Temp Mean | 80.12°C | 80.46°C |
| CPU Temp P95 | 86.63°C | **85.75°C** |
| CPU Temp Peak | 91.875°C | **90.25°C** |
| Samples >90°C | 4 / 533 | 1 / 305 |
| GPU Peak Temp | 65°C | 66°C |

**Takeaway**: Raising `tctl_temp` from 80°C to 84°C pushed real gaming peaks past 91.8°C (confirming the ~+8–10°C overshoot rule). Restoring `tctl_temp = 80°C` brought P95 and peaks back into the target envelope.

---

## 5. Loose DC Jack Debounce Motivation

- On the same machine, paired `Kernel-Power` Event 105 transitions (`AcOnline=false -> true`) occurred 0.34–1.20 seconds apart when the power plug wiggled.
- Adding `dcDebounceCount = 2` (at 5s AC polling interval, requiring two consecutive battery readings ≥5s apart before applying Battery limits) completely prevented transient DC jack flaps from throttling the laptop into 30W battery mode.
