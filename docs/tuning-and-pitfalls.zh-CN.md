# AMD Ryzen 移动版温控调优与踩坑手册

本手册浓缩了在 AMD Ryzen 移动平台（Renoir / Ryzen 7 4800H + 共享热管 RTX 2060 独显）上历时五个月的真实排查、对照实验与踩坑经验，供所有 Ryzen 笔记本用户及 AI Agent 参考。

---

## 1. 温度墙过冲物理规律（为什么设 80°C 仍会看到 ~89°C）

设置 `--tctl-temp=80` 并不意味着温度传感器绝对不会超过 80°C：

- SMU 的温度控制回路（`THM LIMIT CORE`）是**渐进式**降频降压，存在热响应滞后。
- 前台 3A 游戏下，独显持续输出 70–80W 热量经**共享热管**预热 CPU 底座。此时即使 CPU 自身功耗仅 25–30W，突发负载仍会在墙上方产生 **+8～10°C**、持续 1–2 秒的瞬时尖峰。
- **实用余量法则**：
  - 目标游戏峰值 **≤ 90°C**（性能优先）：建议 `tctl_temp = 80`，配合合理突发功耗墙（45W 标压本如 `fast_limit = 45000`）。
  - 目标严格 **≤ 85°C**：通常需要把 `tctl_temp` 压到 ~74°C，会明显牺牲持续频率。
  - **两堵墙的分工**：稳态散热瓶颈主要由 `tctl_temp` 决定；`fast_limit` 的真实价值在于压住冷启动瞬间突发以及对抗 EC 把突发功耗抬到 65W。

---

## 2. 为什么官方哨兵模式会失效，以及 5 秒盲重应用的卡顿证伪

官方 `readjustService.ps1` 默认使用哨兵监控模式（`$monitorField = "fast_limit"`），只在读到该字段变化时重新下发参数。

**实测失效场景**：3A 游戏启动时，厂商 EC / AI 引擎会静默把 SMU 限制重写为 `fast_limit = 65W`、`tctl_temp = 100°C`（甚至高于均衡模式默认的 85°C）。实测中守护进程仍然存活、计划任务显示 `Running`，但哨兵完全漏检，CPU 温度直接飙到 **99°C**。

**解法**：改为**盲重应用模式**（`"mode": "blind"`，默认插电 5s / 电池 10s）：
- 每 5 秒无条件重写一次 SMU 限制，不依赖哨兵读数。
- **每 5 秒写一次 SMU 会导致游戏掉帧/卡顿吗？** 使用 `diagnostics/Test-DaemonStutter.ps1`（8 线程满载 30 秒，~79.6 万次调度采样）实测证伪：
  - 中位调度延迟：**0.0367 ms**
  - p99：**0.064 ms**
  - p99.9：**0.172 ms**
  - 零 5s 周期性尖峰；守护进程常驻 9.5 小时累计仅消耗约 17 秒 CPU 时间。
- **不建议 1s 间隔**：5s 已足以压住 EC 重写窗口，同时把 SMU 邮箱写入频次降低 5 倍。

---

## 3. Renoir / `ryzenadj` 平台三大怪癖

### 坑 A：`ryzenadj.exe` 写入后返回退出码 `0xC0000005`（`-1073741819`）
在 Renoir（4000H 等）平台上，`ryzenadj.exe --tctl-temp=...` 经常在**已成功写入 SMU 后**的进程退出阶段触发访问冲突，返回 `0xC0000005`。
- **铁律**：绝不能单凭 `ryzenadj.exe` 的退出码判断成败，必须以 `ryzenadj -i` 读回的 `THM LIMIT CORE` / `PPT LIMIT FAST` 为准（`scripts/Set-SmuLimits.ps1` 已内置处理）。
- 守护进程 `Start-RyzenAdjGuard.ps1` 通过 P/Invoke 常驻调用 `libryzenadj.dll`，彻底避免了反复拉起进程与退出崩溃。

### 坑 B：`ryzenadj -i` 约一半的调用返回过时/垃圾快照
在 Renoir 上，连续调用 `ryzenadj -i` 时经常出现严格奇偶交替：坏快照恒报 `THM ≈ 47–48°C / FAST ≈ 4W / LIMIT 回退到 100 和 85`，而好快照才是真实值（`75–84°C / 25–38W / 80 和 45`）。
- 物理温度有热惯性，不可能在 0.9 秒内暴跌 30°C。
- 若直接信单次 `ryzenadj -i` 输出，极易误判为「CPU 只吃 4W 异常」或「EC 每秒都在和守护脚本打架」。
- **铁律**：
  1. 读 SMU 限制至少连读**两次**并过滤异常快照（`src/RyzenAdjGuard.psm1` 的 `Get-SmuSnapshot -Samples 2` 已内置）。
  2. 持续采温度、功耗与频率时，优先读取 **LibreHardwareMonitor** 或 **OpenHardwareMonitor** 的 WMI 传感器。

### 坑 C：`% Processor Performance` 在核心空闲时严重低估频率
Windows 性能计数器 `\Processor Information(*)\% Processor Performance` 只要核心未满载就会严重低估真实主频（逐核计数也有此问题）。只有在单核绑定亲和性且 `% Processor Time = 100%` 时该计数器才可信，日常请用 LHM/OHM 的 Core Clock 传感器。

---

## 4. Windows `powercfg` 隐藏项与已知地雷

1. **必须用 `/qh`，不要用 `/q`**：`PERFBOOSTMODE`、`PERFBOOSTPOL`、`PERFEPP`、`PROCFREQMAX` 等关键处理器参数在默认 `powercfg /q` 中是隐藏的。请使用 `powercfg /qh SCHEME_CURRENT SUB_PROCESSOR` 或 `companions/Set-PowerCfgProfile.ps1 -ShowCurrent`。
2. **Windows 更新会悄悄重置这些值**：每次遇到莫名升温或降频，先跑一次 `-ShowCurrent` 核对。
3. **AMD Ryzen 移动版地雷参数**：
   - `PROCTHROTTLEMAX = 98` 或 `99`：可能把 Ryzen 移动处理器锁死在 ~1.7 GHz。务必保持 **100**。
   - `PERFBOOSTMODE = 4`（高性能高效率）：满载时可能卡死在默频（如 2.9 GHz）。推荐保持 **2**（高性能 / Aggressive）。
   - `PROCFREQMAX`：在多数 Renoir+ AMD CPPC 平台上会被忽略，真正的硬温度/功耗墙必须在 SMU 层通过 RyzenAdj 控制。

---

## 5. 电源口松动、瞬时掉电与 400 MHz 锁频

如果笔记本 DC 电源口松动或插头受力晃动，轻微碰触即可产生 0.3–1.2 秒的瞬时断电：
- 系统日志会成对记录 `Microsoft-Windows-Kernel-Power` **事件 105**（`AcOnline=false` → `AcOnline=true`）。
- 没有防抖时，守护脚本会在游戏过程中立刻把功耗降到电池档（如 30W / 10s）。
- 频繁电源抖动还可能让 EC/固件进入异常状态，把全核钳死在 **400 MHz**（整包仅 4.5W），此时连 `ryzenadj` 都按不动，需重新插拔电源或执行**彻底断电 EC 复位**（关机 → 拔电 → 长按电源键 30–60 秒 → 插电开机）。
- **`ryzenadj-guard` 的防护**：
  - `dcDebounceCount = 2`：必须连续两次采样均为电池状态才切电池档，过滤短时虚接。
  - 配套 `companions/Watch-PowerFlap.ps1`：监听事件 105 播放系统 WAV 提示音并写毫秒日志（笔记本上 `[console]::Beep` 常无声，故改用系统音频设备），第一时间定位掉帧是否由电源接触不良引起。

---

## 6. 外围生态实用经验（GPU、LLT、风扇曲线）

- **写代码/轻载时 CPU 就 80°C？先查独显功耗！**
  - NVIDIA 控制面板把**全局**电源管理模式设为「最高性能优先」，会让移动版 RTX 独显在纯桌面下恒定空转 40–45W，直接把共享热管烤热。
  - **最佳实践**：全局保持**自适应 / 正常**，仅在**程序设置**中针对存在 GPU P-state 震荡（P0 ↔ P5 ↔ P8 反复掉档）的游戏单独设为「最高性能优先」。
- **Lenovo Legion Toolkit (LLT) CLI 遇到 .NET 版本报错**：
  - 若系统装的是 .NET 9/10 而 `llt.exe` 要求 .NET 8，设置用户环境变量 `DOTNET_ROLL_FORWARD=LatestMajor` 即可正常运行。
- **风扇曲线与温度墙的配合**：
  - 当 `tctl_temp` 温度墙正常生效时，拉满风扇转速几乎不改变平均温度或核心帧率上限，主要作用是压低墙上方的 p95 过冲尾部（例如从 88.6°C 压到 84.1°C）。可根据噪音偏好与风扇寿命权衡最高档触发温度。
