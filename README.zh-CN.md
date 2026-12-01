# ryzenadj-guard

面向 Windows AMD Ryzen 笔记本的 [RyzenAdj](https://github.com/FlyGoat/RyzenAdj) 后台守护程序、SMU 诊断工具集与温控调优记录。

[English](README.md) | [简体中文](README.zh-CN.md) | [AI Agent 配置指南](docs/agent-setup-guide.zh-CN.md)

[![CI](https://github.com/shadowwinds/ryzenadj-guard/actions/workflows/ci.yml/badge.svg)](https://github.com/shadowwinds/ryzenadj-guard/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

---

## 背景：解决什么问题

在 AMD 锐龙游戏本上长期使用官方 `readjustService.ps1` 控温时，会反复遇到几个具体问题：

- **游戏启动后温度墙失效**：厂商 EC / AI 引擎（如联想拯救者 Legion）在 3A 游戏启动时会静默把 SMU 限制改回 `100°C / 65W`，官方哨兵监控模式（`$monitorField`）可能漏检，导致 CPU 飙到 99°C。
- **`scoop update` 覆盖定制**：直接修改 `Scoop\apps\ryzenadj\current\` 里的脚本，每次更新 RyzenAdj 都会清空个人配置。
- **电源口虚接误切电池档**：老机器 DC 口轻微晃动产生 1 秒级断电时，脚本会立刻把功耗切到 30W 电池档。
- **平台与工具链怪癖**：Renoir（4000H 等）上 `ryzenadj.exe` 写参数成功仍退出 `0xC0000005`、`ryzenadj -i` 约一半调用返回过时的默认快照，Windows 更新也会静默重置隐藏的 `powercfg` 项。

## 主要特性

- **周期盲重应用（`libryzenadj.dll` P/Invoke）**：插电每 5 秒 / 电池每 10 秒直接刷新 SMU 限制，绕过 EC 重写漏检问题；高精度调度探针实测开销极低（`p99.9 = 0.172 ms`，无 5s 周期性卡顿）。
- **与 RyzenAdj 安装目录解耦**：独立维护 `config/config.json`，自动从 Scoop 或 `PATH` 查找本机 `ryzenadj`，通过原生 `Register-ScheduledTask` 注册计划任务（无 SID 硬编码、不打包任何第三方二进制）。
- **电源口抖动防抖**：连续读到 `dcDebounceCount` 次电池状态（默认 2 次）才切电池档，过滤短时虚接；附带 `Watch-PowerFlap.ps1` 监听 `Kernel-Power` 105 事件。
- **配套诊断与排障脚本**：内置 `ryzenadj -i` 双读过滤、六道 SMU 墙主瓶颈定位、轻量浮点稳态压测、调度延迟探针、游戏单核/GPU/温控瓶颈分析，以及 `powercfg /qh` 隐藏项核查。
- **附带 AI Agent 配置手册**：提供根目录 [AGENTS.md](AGENTS.md) 与 7 阶段实操文档（[docs/agent-setup-guide.zh-CN.md](docs/agent-setup-guide.zh-CN.md)），克隆后交给 Claude Code / Codex / Antigravity / Cursor 即可按 Scoop 优先流程逐步完成勘测、配置与读回验证。

---

## 实测数据（联想拯救者 82GR · Ryzen 7 4800H + RTX 2060）

| 前台 3A 游戏（独显 ~77W 共享热管） | CPU 平均温度 | CPU 峰值温度 | 平均睿频 | 5s 重应用调度延迟 |
|---|---:|---:|---:|---:|
| 官方哨兵漏检 EC 重写（被改回 `100°C / 65W`） | 84.6°C | **99.0°C** | 4157 MHz | — |
| **`ryzenadj-guard`（`tctl=80°C / fast=45W` 5s 盲重应用）** | **80.7°C** | **88.8°C** | **4156 MHz** | **p99.9 = 0.172 ms** |

完整测试过程与踩坑记录见：[Legion 82GR 实测案例](docs/case-study-legion-82gr.md) · [调优与踩坑手册](docs/tuning-and-pitfalls.zh-CN.md)。

---

## 快速开始

### 方式 A：通过 AI Agent 辅助配置

克隆本仓库后，让你的 AI 编程工具（Claude Code / Codex / Antigravity / Cursor）按指南执行：

> 「按照仓库里的 `AGENTS.md` 和 `docs/agent-setup-guide.zh-CN.md` 帮我给这台笔记本配置 `ryzenadj-guard`，工具优先用 Scoop 安装。」

指南会引导 Agent 依次执行只读环境勘测、Scoop 安装 `ryzenadj`、基线采样、与你确认目标参数、注册计划任务和 SMU 双读校验。

### 方式 B：手动配置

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
