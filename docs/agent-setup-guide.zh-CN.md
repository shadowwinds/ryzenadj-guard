# AI Agent 自动化配置指南（`ryzenadj-guard`）

本指南专为 AI 编程/运维助手（Claude Code、Codex、Antigravity、Cursor、Copilot 等）设计：将本仓库克隆到目标 Windows AMD Ryzen 笔记本后，严格按以下 7 个阶段即可安全、可验证地完成全部配置。

> **核心原则**：所有外部工具**优先使用 Scoop 安装**；先只读勘测、再征得用户确认后执行提权/写入；所有 SMU 设置必须以**双次采样读回**为准，不可仅凭退出码判断。

---

## 阶段 0 — 只读环境勘测（不做任何修改）

先收集机型、CPU、Scoop、计划任务、硬件监控与电源切换日志现状：

```powershell
# 1. 核对 CPU 与笔记本型号
Get-CimInstance Win32_Processor | Select-Object Name, NumberOfCores, NumberOfLogicalProcessors, MaxClockSpeed
Get-CimInstance Win32_ComputerSystem | Select-Object Manufacturer, Model

# 2. 检查 PowerShell 版本与 Scoop / ryzenadj 现状
$PSVersionTable.PSVersion
Get-Command scoop -ErrorAction SilentlyContinue | Select-Object Name, Source
Get-Command ryzenadj.exe -ErrorAction SilentlyContinue | Select-Object Name, Source

# 3. 检查是否已有旧版 RyzenAdj 计划任务（先只读查看，勿动）
Get-ScheduledTask | Where-Object { $_.TaskName -match 'RyzenAdj' -or $_.TaskPath -match 'RyzenAdj' } |
  Select-Object TaskPath, TaskName, State

# 4. 检查硬件监控 WMI 是否可用（LibreHardwareMonitor / OpenHardwareMonitor）
foreach ($ns in @('root/LibreHardwareMonitor', 'root/OpenHardwareMonitor')) {
    try {
        $cnt = (Get-CimInstance -Namespace $ns -ClassName Sensor -ErrorAction Stop | Measure-Object).Count
        Write-Host "$ns : AVAILABLE ($cnt sensors)"
    } catch {
        Write-Host "$ns : not running"
    }
}

# 5. 检查近 7 天 Kernel-Power 105 事件（排查电源口松动/频繁掉电）
$ev105 = Get-WinEvent -FilterHashtable @{ LogName='System'; ProviderName='Microsoft-Windows-Kernel-Power'; Id=105; StartTime=(Get-Date).AddDays(-7) } -ErrorAction SilentlyContinue
Write-Host ("Kernel-Power Event 105 count (last 7d): {0}" -f ($ev105 | Measure-Object).Count)
```

**阶段 0 判断要点：**
- 若不是支持 RyzenAdj 的 AMD Ryzen 移动处理器，立即停止并告知用户。
- 记录本机是否已安装 Scoop。
- 若已存在旧版 `\AMD\RyzenAdj` 任务，在阶段 5 征得同意后再停用切换，切勿让两个守护进程同时写 SMU。
- 若近 7 天 `Kernel-Power` 105 事件频繁（如插电状态下每天 >10 次），提醒用户可能存在电源口虚接，保持 `dcDebounceCount >= 2`（可调至 `3`）并推荐配套工具 `companions/Watch-PowerFlap.ps1`。

---

## 阶段 1 — 工具安装（优先使用 Scoop）

安装任何软件前先征求用户同意。

### 情况 A：本机已安装 Scoop（强烈推荐）
```powershell
# 必装：RyzenAdj
scoop install ryzenadj

# 确认安装路径
scoop prefix ryzenadj
```

可选配套工具（仅在用户需要时安装）：
```powershell
scoop bucket add extras
# 推荐：提供精准 WMI 温度/频率/功耗读数（二选一即可）
scoop install librehardwaremonitor
# 或：scoop install openhardwaremonitor

# 仅限联想拯救者 Legion 机型（CLI 控制性能/均衡/安静热模式）：
# scoop install lenovolegiontoolkit
```

### 情况 B：本机未安装 Scoop
询问用户是否愿意先安装 Scoop（`irm get.scoop.sh | iex`）；若用户明确不用 Scoop，再从 [FlyGoat/RyzenAdj Releases](https://github.com/FlyGoat/RyzenAdj/releases) 下载官方 `ryzenadj-win64.zip` 解压到仓库外的固定目录（如 `C:\Tools\ryzenadj`），并在 `config/config.json` 中填写 `"ryzenAdjDir"`。

> **严禁**把 `.exe` / `.dll` / `.sys` 二进制文件放进 `ryzenadj-guard` 仓库目录，也**严禁**直接修改 `Scoop\apps\ryzenadj\current\` 内的脚本（Scoop 更新会被覆盖）。

---

## 阶段 2 — 只读基线采样（先看数据再拍板）

读取厂商默认 SMU 限制：

```powershell
# 注：若系统尚未加载 WinRing0x64.sys，首次读取需管理员权限
powershell -NoProfile -ExecutionPolicy Bypass -File .\diagnostics\Test-SmuLimits.ps1
```

可选基线核查（强烈建议）：
- 跑 25 秒稳态压测观察散热天花板：
  ```powershell
  powershell -NoProfile -ExecutionPolicy Bypass -File .\diagnostics\Test-ThermalWall.ps1 -Seconds 25
  ```
- 只读核查 Windows 隐藏 `powercfg` 项（必须用 `/qh`，本脚本已封装）：
  ```powershell
  powershell -NoProfile -ExecutionPolicy Bypass -File .\companions\Set-PowerCfgProfile.ps1 -ShowCurrent
  ```
  若发现 `PROCTHROTTLEMAX` 为 `98`/`99` 或 `PERFBOOSTMODE` 为 `4`，提醒用户这是已知的 Ryzen 移动版锁频地雷（详见 `docs/tuning-and-pitfalls.zh-CN.md`）。

---

## 阶段 3 — 选定并确认 `config/config.json`

结合用户目标（希望最高不超过多少度 / 性能优先还是静音优先）推荐参数：
- **温度墙过冲余量规律**：SMU 温度控制回路是渐进的，且 3A 游戏下独显经共享热管加热会产生 +8~10°C 的 1–2 秒瞬时尖峰。
  - 若目标为游戏峰值 **≤ 90°C**（性能优先）：建议起步 `tctl_temp = 80`，45W 标压本配合 `fast_limit = 45000`。
  - 若追求更凉/更安静：参考 `presets/conservative-quiet.json`（`tctl_temp = 78`、`fast_limit = 35000`）。
  - 联想拯救者 Legion 5 / R7000 2020（82GR，Ryzen 7 4800H）：可直接参考 `presets/legion-82gr-r7-4800h.json`。
- **守护模式与间隔**：保持 `"mode": "blind"`、插电 `5s` / 电池 `10s`。不要用 `1s`（没必要增加 SMU 邮箱压力），也不要在带 EC/AI 引擎重写机制的机型上用 `"monitor"` 哨兵模式（会漏检重写）。
- **电源防抖**：保持 `"dcDebounceCount": 2`（电源口严重松动可设 `3`）。

**把拟定的 `config/config.json` 内容展示给用户，获得明确同意后再写入：**

```powershell
Copy-Item .\config\config.example.json .\config\config.json
# 按用户确认的参数修改 config\config.json
```

---

## 阶段 4 — 空跑检查与单次应用验证

1. 先执行空跑（不写硬件），验证配置与模块解析正常：
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Start-RyzenAdjGuard.ps1 -Once -DryRun -VerboseLog
   ```
2. 征得用户确认后，在管理员终端做一次单次应用与双读回验证：
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Set-SmuLimits.ps1 -ConfigPath .\config\config.json -Profile AC
   ```
   - 确认输出 `Verified: SMU limits match requested values.`。
   - **注意**：在 Renoir 等平台上 `ryzenadj.exe` 写参数后可能返回退出码 `0xC0000005`（`-1073741819`），这是已知怪癖；`Set-SmuLimits.ps1` 已自动以读回结果判定成败，不要误报失败。

---

## 阶段 5 — 注册持久化守护计划任务

征得用户同意后，以管理员权限注册任务。如果阶段 0 检测到旧版 `\AMD\RyzenAdj`，先向用户确认是否停用旧任务后再启用新任务：

```powershell
# 可选：停用旧版官方计划任务（管理员）
# Disable-ScheduledTask -TaskPath '\AMD\' -TaskName 'RyzenAdj'
# Stop-ScheduledTask -TaskPath '\AMD\' -TaskName 'RyzenAdj' -ErrorAction SilentlyContinue

# 注册并启动 ryzenadj-guard（管理员）
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Install-GuardTask.ps1
```

随后检查状态（守护启动加载 WinRing0 后，普通权限即可读回）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Get-GuardStatus.ps1
```

预期结果：
- `Task : \RyzenAdjGuard\Daemon [Running]`
- 所有可校验的限制项 `Status` 均为 `OK`。

---

## 阶段 6 — 上线后验证与可选配套工具

1. **周期性卡顿证伪检查**（验证 5s 盲写不造成系统卡顿）：
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\diagnostics\Test-DaemonStutter.ps1 -Seconds 30 -ExpectedIntervalSec 5
   ```
2. **游戏瓶颈诊断**（如果用户反馈游戏掉帧）：
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\diagnostics\Measure-GameBottleneck.ps1 -ProcessName <游戏进程名不含exe> -Seconds 60
   ```
3. **电源虚接抖动监听**（若阶段 0 发现大量 105 事件）：
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\companions\Watch-PowerFlap.ps1
   ```
4. **Windows `powercfg` 修正**（仅当阶段 2 查出地雷值或用户希望调整轻载行为时）：
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\companions\Set-PowerCfgProfile.ps1 -Profile Cool -SkipFreqCap
   ```

---

## 阶段 7 — 完整回滚步骤

若用户随时想彻底撤销：

```powershell
# 1. 删除计划任务（管理员）
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Uninstall-GuardTask.ps1

# 2. 重启电脑，SMU 将自动恢复为厂商固件默认值
```
