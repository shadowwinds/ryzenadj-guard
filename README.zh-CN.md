# ryzenadj-guard

**让 AMD Ryzen 笔记本在游戏下真正稳住温度墙——不怕厂商 EC 偷偷重置、不怕 `scoop update` 覆盖配置、不怕电源口虚接掉频、零周期卡顿。**

[English](README.md) | [简体中文](README.zh-CN.md) | [AI Agent 一键引导配置](docs/agent-setup-guide.zh-CN.md)

[![CI](https://github.com/shadowwinds/ryzenadj-guard/actions/workflows/ci.yml/badge.svg)](https://github.com/shadowwinds/ryzenadj-guard/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

---

## 它解决什么痛点？

如果你用过 [RyzenAdj](https://github.com/FlyGoat/RyzenAdj) 给 AMD 锐龙笔记本控温，大概率踩过这些坑：

- **游戏一开，温度墙就莫名失效**：厂商 EC / AI 引擎（例如联想拯救者 Legion）在 3A 游戏启动时会静默把 SMU 限制改回 `100°C / 65W`，官方 `readjustService.ps1` 的哨兵监控模式会直接漏检，CPU 一路飙到 99°C。
- **更新软件配置就没了**：把脚本改在 `Scoop\apps\ryzenadj\current\` 里，每次 `scoop update ryzenadj` 都会把定制内容覆盖清空。
- **电源线轻轻一碰就掉帧**：老机器 DC 电源口松动，出现 1 秒级瞬时断电，守护脚本立刻把电脑切进 30W 电池档。
- **排查和读数到处是暗坑**：Renoir 平台上 `ryzenadj.exe` 写入成功仍报崩溃退出码 `0xC0000005`、`ryzenadj -i` 一半概率吐过时假数据、Windows 更新还会悄悄把隐藏的 `powercfg` 参数重置成锁频地雷。

## 核心卖点

- **真正压得住 3A 游戏的温度墙**：通过 `libryzenadj.dll` 原生 P/Invoke 常驻守护 + 5 秒盲重应用，彻底压住 EC 静默重写。在 Ryzen 7 4800H + RTX 2060 实测中，**3A 游戏峰值从 99.0°C 降至 88.8°C**，平均睿频维持 **4156 MHz**，高精度探针实测**零周期卡顿**（`p99.9 = 0.172 ms`）。
- **升级无损、免维护**：配置外置在 `config/config.json`，自动通过 Scoop / `PATH` 发现本机 RyzenAdj，用原生 `Register-ScheduledTask` 注册计划任务（无 SID 硬编码、无 XML 编码报错），不夹带任何第三方二进制。
- **电源口松动防抖**：连续 2 次读到电池才切换电池档（`dcDebounceCount = 2`），过滤 1 秒级虚接断电；附带 `Watch-PowerFlap.ps1` 监听 `Kernel-Power` 105 事件并实时告警。
- **开箱即用的诊断与避坑套件**：内置 `ryzenadj -i` 双读去噪、六道 SMU 墙主瓶颈定位、轻量浮点稳态压测、5 秒卡顿探针、游戏单核/GPU/温控分类器，以及 `powercfg /qh` 隐藏项安全核查。
- **AI Agent 友好（一句话自动配好）**：内置 [AGENTS.md](AGENTS.md) 与 7 阶段标准化手册，克隆后丢给 Claude Code / Codex / Antigravity / Cursor，AI 会自动优先通过 Scoop 装工具、只读测基线、找你确认温度目标、注册任务并双读验证。

---

## 真实对比效果（联想拯救者 82GR · Ryzen 7 4800H + RTX 2060）

| 前台 3A 游戏场景（独显 ~77W 共享热管） | CPU 平均温度 | CPU 峰值温度 | 平均睿频 | 5 秒守护卡顿开销 |
|---|---:|---:|---:|---:|
| 官方哨兵漏检 EC 重写（被改回 `100°C / 65W`） | 84.6°C | **99.0°C** | 4157 MHz | — |
| **`ryzenadj-guard`（`tctl=80°C / fast=45W` 5s 盲重应用）** | **80.7°C** | **88.8°C** | **4156 MHz** | **p99.9 = 0.172 ms（无感）** |

完整实测数据与方法论：[Legion 82GR 实测案例](docs/case-study-legion-82gr.md) · [调优与踩坑手册](docs/tuning-and-pitfalls.zh-CN.md)。

---

## 快速开始

### 方式 A：交给 AI Agent 一步步自动配置（最省心）

克隆本仓库后，直接对你的 AI 编程工具（Claude Code / Codex / Antigravity / Cursor）说：

> 「按照仓库里的 `AGENTS.md` 和 `docs/agent-setup-guide.zh-CN.md` 帮我给这台笔记本配置 `ryzenadj-guard`，工具优先用 Scoop 安装。」

AI 会自动完成：只读勘测硬件 → Scoop 安装 `ryzenadj` → 读取原厂基线 → 让你确认目标温度墙 → 注册计划任务 → 双读验证生效。

### 方式 B：手动 3 步上手

1. **安装 RyzenAdj**（推荐 Scoop；也可从 [RyzenAdj Releases](https://github.com/FlyGoat/RyzenAdj/releases) 下载解压并在配置里填 `ryzenAdjDir`）：
   ```powershell
   scoop install ryzenadj
   # 可选：提供精准 WMI 温度/频率传感器
   scoop bucket add extras; scoop install librehardwaremonitor
   ```
2. **复制预设并空跑验证**：
   ```powershell
   Copy-Item .\presets\legion-82gr-r7-4800h.json .\config\config.json
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Start-RyzenAdjGuard.ps1 -Once -DryRun -VerboseLog
   ```
3. **注册开机守护任务（管理员）并核验**：
   ```powershell
   # 在管理员 PowerShell 中运行
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Install-GuardTask.ps1

   # 检查任务状态与 SMU 双读回结果（普通权限即可）
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Get-GuardStatus.ps1
   ```

---

## 与官方 `readjustService.ps1` 的核心差异

| 维度 | 官方 `readjustService.ps1` | `ryzenadj-guard` |
|---|---|---|
| 厂商 EC / AI 引擎静默重写 | 哨兵模式（`$monitorField`）可能漏检 | 5s/10s 盲重应用，实测零周期卡顿 |
| `scoop update ryzenadj` | 覆盖包内脚本，定制全部丢失 | 外部 JSON 配置 + 自动 Scoop/`PATH` 发现 |
| 电源口虚接 1s 抖动 | 立刻切进低功耗电池档 | 可配置连续采样防抖（`dcDebounceCount`） |
| 计划任务注册 | 导出 XML 硬编码 SID / 编码错位 | 原生 `Register-ScheduledTask` 跨机可用 |
| Renoir `0xC0000005` & 假读数 | 未处理 | 双次采样过滤 + 读回驱动判定 |
| 诊断套件 & AI 自动化 | 无 | 5 个诊断工具 + 2 个配套脚本 + `AGENTS.md` |

---

## 工具清单

| 分类 | 脚本 | 用途 |
|---|---|---|
| **守护与任务** | `scripts/Start-RyzenAdjGuard.ps1` | 单实例 P/Invoke 后台守护（盲重应用/哨兵、电源防抖、`-Once`、`-DryRun`） |
| | `scripts/Install-GuardTask.ps1` | 注册 `\RyzenAdjGuard\Daemon` 登录自启任务（管理员、最高权限、隐藏窗口） |
| | `scripts/Uninstall-GuardTask.ps1` | 停止并卸载计划任务（管理员） |
| | `scripts/Get-GuardStatus.ps1` | 一键查看任务状态、RyzenAdj 路径、SMU 双读对比与 LHM/OHM 温度 |
| | `scripts/Set-SmuLimits.ps1` | 单次手动应用并双读校验（自动兼容 Renoir `0xC0000005` 假报错） |
| **性能诊断** | `diagnostics/Test-SmuLimits.ps1` | 只读双采样 SMU 检查与配置偏移核对 |
| | `diagnostics/Measure-SmuBottleneck.ps1` | 采样六道 SMU 墙（`Fast`/`STAPM`/`Slow`/`TDC`/`EDC`/`THM`）定位主瓶颈 |
| | `diagnostics/Test-ThermalWall.ps1` | 极小内存占用的浮点稳态压测 + SMU/WMI 记录 |
| | `diagnostics/Test-DaemonStutter.ps1` | 高精度 `Stopwatch` 调度延迟探针，证伪周期性 SMU 写入卡顿 |
| | `diagnostics/Measure-GameBottleneck.ps1` | 区分游戏单核 CPU / GPU（`nvidia-smi`）/ 温度墙 / 功耗墙瓶颈 |
| **配套工具** | `companions/Set-PowerCfgProfile.ps1` | 用 `powercfg /qh` 审计（`-ShowCurrent`）或应用安全的 AC 处理器配置 |
| | `companions/Watch-PowerFlap.ps1` | 监听 `Kernel-Power` 105 事件并播放系统 WAV 提示音与写日志 |

---

## 配置文件说明（`config/config.json`）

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

- `ryzenAdjDir`：留空 `""` 时自动按 Scoop / `PATH` / `$env:RYZENADJ_DIR` 发现，也可填包含 `libryzenadj.dll` 与 `ryzenadj.exe` 的目录。
- `mode`：`"blind"`（推荐）或 `"monitor"`（需配合 `monitorField`）。
- `dcDebounceCount`：从插电切电池档所需的连续电池读数次数。
- `limits`：支持 RyzenAdj 全部数值参数（下划线命名；温度单位 °C，功率/电流单位 mW/mA）。
- `flags`：可选 `"power_saving"` 或 `"max_performance"`。

---

## 深度文档

- [AI Agent 自动化配置指南 (中文)](docs/agent-setup-guide.zh-CN.md) | [AI Agent Setup Guide (EN)](docs/agent-setup-guide.md)
- [AMD 移动版温控调优与踩坑手册 (中文)](docs/tuning-and-pitfalls.zh-CN.md) | [Tuning & Pitfalls Handbook (EN)](docs/tuning-and-pitfalls.md)
- [实测案例研究：Lenovo Legion 82GR (Ryzen 7 4800H + RTX 2060)](docs/case-study-legion-82gr.md)

## 安全声明与开源协议

调整 CPU SMU 限制属于硬件底层操作，请确保设定值远低于处理器 Tjmax，使用风险自负。运行 `Uninstall-GuardTask.ps1` 并重启电脑即可完全恢复厂商默认设置。

本项目以 [MIT License](LICENSE) 开源；运行时调用用户自行安装的 [FlyGoat/RyzenAdj](https://github.com/FlyGoat/RyzenAdj)（LGPL-3.0-or-later），详见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。
