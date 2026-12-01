# ryzenadj-guard

> 面向 Windows AMD Ryzen 笔记本的持久化、升级无损 SMU 温度墙/功耗墙守护程序、诊断工具集与实战调优手册。

[English](README.md) | [简体中文](README.zh-CN.md) | [AI Agent 自动化配置指南](docs/agent-setup-guide.zh-CN.md)

[![CI](https://github.com/shadowwinds/ryzenadj-guard/actions/workflows/ci.yml/badge.svg)](https://github.com/shadowwinds/ryzenadj-guard/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

## 为什么做 `ryzenadj-guard`？

上游 [FlyGoat/RyzenAdj](https://github.com/FlyGoat/RyzenAdj) 提供了强大的 CLI 和 `libryzenadj.dll`，并附带了参考脚本 `readjustService.ps1`。但在游戏本（例如带激进 EC / AI 引擎固件的联想拯救者 Legion）上长期实战运行时，会遇到几个真实痛点：

| 痛点 | 官方 `readjustService.ps1` | `ryzenadj-guard` |
|---|---|---|
| **3A 游戏启动时 OEM EC 静默重写 SMU 限制** | 哨兵模式（`$monitorField`）可能漏检重写，导致温度冲到 99°C | **周期盲重应用模式**（默认插电 5s / 电池 10s），实测零周期性卡顿（`p99.9 = 0.172 ms`） |
| **`scoop update ryzenadj` 覆盖定制脚本** | 脚本放在包目录内，更新即丢失修改 | **完全解耦**：独立 JSON 配置与脚本目录，自动通过 Scoop / `PATH` 发现 `ryzenadj` |
| **电源口松动/瞬时掉电误切电池低功耗档** | 读到一次电池就立刻降频限瓦 | **连续采样防抖**（`dcDebounceCount`，默认 `2`），过滤 1s 级虚接抖动 |
| **计划任务 XML 跨机/重装兼容性坑** | 导出的 XML 硬编码用户 SID；批处理把 ASCII 写进 UTF-16 模板 | 原生 `Register-ScheduledTask` 安装器（`Install-GuardTask.ps1`），无 SID/路径硬编码 |
| **Renoir 平台 `ryzenadj` 读数与退出码怪癖** | `set` 命令写成功仍退出 `0xC0000005`；`ryzenadj -i` 约一半返回过时默认值 | **双次采样过滤**（`Get-SmuSnapshot`）+ 以读回验证为准 |

`ryzenadj-guard` **不打包**任何第三方二进制或驱动，运行时自动调用用户本机安装的 RyzenAdj（推荐 `scoop install ryzenadj`）。

---

## 让 AI Agent 自动帮你配置？

将本仓库克隆到本地后，让你的 AI 编程工具（Claude Code、Codex、Antigravity、Cursor、Copilot 等）直接阅读根目录的 **[AGENTS.md](AGENTS.md)** 或 **[docs/agent-setup-guide.zh-CN.md](docs/agent-setup-guide.zh-CN.md)**，即可按标准 7 步流程（Scoop 优先装工具 → 只读基线测温 → 确认目标墙 → 单次读回验证 → 注册计划任务 → 卡顿与电源检查 → 完整回滚方案）一步一步完成配置。

---

## 快速开始（手动）

### 1. 安装 RyzenAdj（优先推荐使用 Scoop）

```powershell
scoop install ryzenadj
# 可选：安装硬件监控以提供 WMI 温度/频率读数
scoop bucket add extras
scoop install librehardwaremonitor
```

> 不使用 Scoop？可从 [FlyGoat/RyzenAdj Releases](https://github.com/FlyGoat/RyzenAdj/releases) 下载官方 `ryzenadj-win64.zip` 解压到固定目录，然后在 `config/config.json` 中填写 `"ryzenAdjDir"`。

### 2. 创建配置文件

从默认模板或预置机型配置复制一份：

```powershell
Copy-Item .\presets\legion-82gr-r7-4800h.json .\config\config.json
# 按需修改 config\config.json 中的 tctl_temp（°C）与 fast_limit（mW）
```

先空跑校验配置（不触碰硬件）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Start-RyzenAdjGuard.ps1 -Once -DryRun -VerboseLog
```

### 3. 注册开机守护计划任务（需管理员权限）

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Install-GuardTask.ps1
```

### 4. 查看运行状态与 SMU 实时读回

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Get-GuardStatus.ps1
```

---

## 工具一览

### 核心守护与任务管理（`scripts/`）
- `scripts/Start-RyzenAdjGuard.ps1` — 单实例后台守护进程（P/Invoke 直调 `libryzenadj.dll`，支持盲重应用/哨兵模式、电源防抖、`-Once`、`-DryRun`）。
- `scripts/Install-GuardTask.ps1` — 管理员安装脚本，注册 `\RyzenAdjGuard\Daemon` 登录触发任务（最高权限、隐藏窗口、电池下不停止）。
- `scripts/Uninstall-GuardTask.ps1` — 管理员卸载脚本，停止并删除计划任务。
- `scripts/Get-GuardStatus.ps1` — 一键检查计划任务状态、生效配置、RyzenAdj 路径、SMU 双读校验结果与 LHM/OHM 传感器温度。
- `scripts/Set-SmuLimits.ps1` — 单次手动应用限制并自动双读回校验（兼容 Renoir `0xC0000005` 假失败退出码）。

### SMU 与性能诊断套件（`diagnostics/`）
- `diagnostics/Test-SmuLimits.ps1` — 只读 SMU 读回与配置偏移检查（内置双读过滤）。
- `diagnostics/Measure-SmuBottleneck.ps1` — 连续采样六道 SMU 墙（`Fast` / `STAPM` / `Slow` / `TDC` / `EDC` / `THM`）并自动定位主瓶颈。
- `diagnostics/Test-ThermalWall.ps1` — 轻量浮点稳态满载压测 + SMU/传感器采样（极小内存工作集，区分温度墙与功耗墙）。
- `diagnostics/Test-DaemonStutter.ps1` — 高精度 `Stopwatch` 调度延迟探针，验证周期性写 SMU 是否引入周期卡顿。
- `diagnostics/Measure-GameBottleneck.ps1` — 关联游戏最忙单线程、GPU 负载（`nvidia-smi`）、OHM/LHM 与 SMU 墙，区分单核/GPU/温控/功耗瓶颈。

### Windows 配套工具（`companions/`）
- `companions/Set-PowerCfgProfile.ps1` — 使用 `powercfg /qh` 核查（`-ShowCurrent`）或应用安全的 AC 处理器配置，避开 AMD 移动版 `PROCTHROTTLEMAX=98/99` 与 `PERFBOOSTMODE=4` 地雷。
- `companions/Watch-PowerFlap.ps1` — 监听系统日志 `Kernel-Power` 事件 105（插电/电池切换），写毫秒日志并播放系统 WAV 提示音，用于排查电源口虚接。

---

## 深度文档

- [AI Agent 自动化配置指南 (中文)](docs/agent-setup-guide.zh-CN.md) | [AI Agent Setup Guide (EN)](docs/agent-setup-guide.md)
- [AMD 移动版温控调优与踩坑手册 (中文)](docs/tuning-and-pitfalls.zh-CN.md) | [Tuning & Pitfalls Handbook (EN)](docs/tuning-and-pitfalls.md)
- [实测案例研究：Lenovo Legion 82GR (Ryzen 7 4800H + RTX 2060)](docs/case-study-legion-82gr.md)

---

## 安全声明与致谢

调整 CPU SMU 温度墙与功耗墙具有硬件操作风险，请务必留在处理器 Tjmax 安全范围内，操作风险由使用者自负。卸载计划任务并重启电脑即可恢复厂商固件默认设置。

- 本项目以 [MIT License](LICENSE) 开源。
- 依赖用户自行安装的 [FlyGoat/RyzenAdj](https://github.com/FlyGoat/RyzenAdj)（LGPL-3.0-or-later），详见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。
