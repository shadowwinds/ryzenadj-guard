<#
.SYNOPSIS
    Game bottleneck classifier: separates Single-Thread CPU, GPU, Thermal Wall, and Power Wall limits.
.DESCRIPTION
    Correlates busiest single thread CPU utilization, process equivalent core count, NVIDIA GPU
    telemetry (when nvidia-smi is available), OHM/LHM telemetry, and SMU walls.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ProcessName,
    [int]$Seconds = 60,
    [int]$IntervalMs = 2000,
    [string]$RyzenAdjDir = '',
    [string]$OutCsv = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$modulePath = Join-Path $repoRoot 'src\RyzenAdjGuard.psm1'
Import-Module $modulePath -Force

$install = Resolve-RyzenAdjInstall -RyzenAdjDir $RyzenAdjDir -Required
if (-not $install.ExePath) {
    throw "ryzenadj.exe not found in '$($install.Directory)'."
}

$proc = Get-Process -Name $ProcessName -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $proc) {
    throw "Process '$ProcessName' is not running."
}

$smiCmd = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue
$smiPath = if ($smiCmd) { $smiCmd.Source } else { $null }

if (-not $OutCsv) {
    $OutCsv = Join-Path (Get-Location).Path ("game-bottleneck-{0}-{1:yyyyMMdd-HHmmss}.csv" -f $ProcessName, (Get-Date))
}

function Get-GpuTelemetry {
    param([string]$NvidiaSmi)
    if (-not $NvidiaSmi) { return $null }
    $raw = (& $NvidiaSmi --query-gpu=power.draw,temperature.gpu,clocks.sm,utilization.gpu,pstate --format=csv,noheader,nounits 2>$null | Select-Object -First 1)
    if (-not $raw) { return $null }
    $parts = $raw -split ','
    if ($parts.Count -lt 5) { return $null }
    try {
        return [pscustomobject]@{
            PowerW = [double]$parts[0].Trim()
            TempC  = [double]$parts[1].Trim()
            ClkMHz = [double]$parts[2].Trim()
            Util   = [double]$parts[3].Trim()
            PState = $parts[4].Trim()
        }
    }
    catch { return $null }
}

function Get-ThreadTimeMap {
    param([int]$TargetPid)
    $p = Get-Process -Id $TargetPid -ErrorAction SilentlyContinue
    if (-not $p) { return $null }
    $map = @{}
    foreach ($th in $p.Threads) {
        try { $map[$th.Id] = $th.TotalProcessorTime.TotalMilliseconds } catch {}
    }
    return [pscustomobject]@{
        TotalMs = $p.TotalProcessorTime.TotalMilliseconds
        Threads = $map
    }
}

Write-Host "Monitoring '$ProcessName' (PID $($proc.Id)) for $Seconds s..." -ForegroundColor Cyan

$rows = @()
$prev = Get-ThreadTimeMap -TargetPid $proc.Id
$prevTime = Get-Date
$deadline = (Get-Date).AddSeconds($Seconds)

while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds $IntervalMs
    $now = Get-ThreadTimeMap -TargetPid $proc.Id
    $nowTime = Get-Date
    if (-not $now) {
        Write-Host "Target process exited early." -ForegroundColor Yellow
        break
    }

    $wallMs = ($nowTime - $prevTime).TotalMilliseconds
    $procCores = ($now.TotalMs - $prev.TotalMs) / $wallMs

    $hotThread = 0.0
    foreach ($tid in $now.Threads.Keys) {
        if ($prev.Threads.ContainsKey($tid)) {
            $frac = ($now.Threads[$tid] - $prev.Threads[$tid]) / $wallMs
            if ($frac -gt $hotThread) { $hotThread = $frac }
        }
    }

    $smu = Get-SmuSnapshot -RyzenAdjExe $install.ExePath -Samples 2 -DelayMs 80
    $gpu = Get-GpuTelemetry -NvidiaSmi $smiPath
    $ohm = Get-HardwareSensorSnapshot
    $v = $smu.Values

    $rows += [pscustomobject]@{
        Time       = $nowTime.ToString('HH:mm:ss')
        HotThread  = [math]::Round(100.0 * $hotThread, 1)
        ProcCores  = [math]::Round($procCores, 2)
        CpuLoad    = $ohm.CpuLoad
        ClkMaxMHz  = $ohm.ClkMaxMHz
        OhmTempC   = $ohm.CpuTemp
        ThmVal     = $v['THM VALUE CORE']
        ThmLim     = $v['THM LIMIT CORE']
        FastVal    = $v['PPT VALUE FAST']
        FastLim    = $v['PPT LIMIT FAST']
        EdcVal     = $v['EDC VALUE VDD']
        EdcLim     = $v['EDC LIMIT VDD']
        GpuW       = if ($gpu) { $gpu.PowerW } else { $null }
        GpuUtil    = if ($gpu) { $gpu.Util }   else { $null }
        GpuClkMHz  = if ($gpu) { $gpu.ClkMHz } else { $null }
        GpuTempC   = if ($gpu) { $gpu.TempC }  else { $null }
        GpuPState  = if ($gpu) { $gpu.PState } else { $null }
    }

    $prev = $now
    $prevTime = $nowTime
}

$rows | Export-Csv -Path $OutCsv -NoTypeInformation -Encoding UTF8
Write-Host "`nSaved raw CSV: $OutCsv`n" -ForegroundColor Green

Write-Host '=== Per-Sample Telemetry ===' -ForegroundColor Yellow
$rows | Select-Object Time, HotThread, ProcCores, CpuLoad, ClkMaxMHz, OhmTempC,
    @{ n = 'Thm';  e = { "{0}/{1}" -f $_.ThmVal, $_.ThmLim } },
    @{ n = 'Fast'; e = { "{0}/{1}" -f $_.FastVal, $_.FastLim } },
    GpuW, GpuUtil, GpuClkMHz, GpuPState | Format-Table -AutoSize

function Get-Mean($List, $Prop) {
    $vals = @($List | ForEach-Object { $_.$Prop } | Where-Object { $null -ne $_ })
    if ($vals.Count -eq 0) { return 0.0 }
    return [math]::Round(($vals | Measure-Object -Average).Average, 1)
}
function Get-Max($List, $Prop) {
    $vals = @($List | ForEach-Object { $_.$Prop } | Where-Object { $null -ne $_ })
    if ($vals.Count -eq 0) { return 0.0 }
    return [math]::Round(($vals | Measure-Object -Maximum).Maximum, 1)
}

$hotAvg = Get-Mean $rows 'HotThread'
$hotMax = Get-Max  $rows 'HotThread'
$gpuAvg = Get-Mean $rows 'GpuUtil'
$clkAvg = Get-Mean $rows 'ClkMaxMHz'
$n = [math]::Max($rows.Count, 1)
$thmPinned  = [math]::Round(100.0 * @($rows | Where-Object { $_.ThmLim  -and $_.ThmLim  -gt 0 -and ($_.ThmVal  / $_.ThmLim)  -ge 0.99 }).Count / $n, 1)
$fastPinned = [math]::Round(100.0 * @($rows | Where-Object { $_.FastLim -and $_.FastLim -gt 0 -and ($_.FastVal / $_.FastLim) -ge 0.95 }).Count / $n, 1)

Write-Host '=== Bottleneck Classification ===' -ForegroundColor Yellow
Write-Host ("  Busiest Thread : Avg {0}% / Peak {1}% of one core" -f $hotAvg, $hotMax)
Write-Host ("  Process Cores  : {0}" -f (Get-Mean $rows 'ProcCores'))
Write-Host ("  GPU Util / Pwr : {0}% / {1} W" -f $gpuAvg, (Get-Mean $rows 'GpuW'))
Write-Host ("  Peak Core Clk  : {0} MHz" -f $clkAvg)
Write-Host ("  Wall Pinned    : Thermal {0}% | Fast Power {1}%" -f $thmPinned, $fastPinned)
Write-Host ''

if ($hotAvg -ge 75.0) {
    Write-Host '  >>> SINGLE-THREAD CPU BOTTLENECK (main thread saturating 1 core).' -ForegroundColor Red
}
elseif ($gpuAvg -ge 90.0) {
    Write-Host '  >>> GPU BOTTLENECK.' -ForegroundColor Red
}
elseif ($thmPinned -ge 50.0) {
    Write-Host '  >>> CPU THERMAL WALL BOTTLENECK (tctl_temp).' -ForegroundColor Red
}
elseif ($fastPinned -ge 50.0) {
    Write-Host '  >>> CPU POWER WALL BOTTLENECK (fast_limit).' -ForegroundColor Red
}
else {
    Write-Host '  >>> NO HARDWARE WALL SATURATED (check FPS cap, V-Sync, GPU P-state oscillation, or engine stall).' -ForegroundColor Green
}
