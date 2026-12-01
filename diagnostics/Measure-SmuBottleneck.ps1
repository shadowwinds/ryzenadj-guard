<#
.SYNOPSIS
    Read-only sampler to identify which SMU limit wall is throttling the CPU.
.DESCRIPTION
    Samples STAPM, PPT FAST, PPT SLOW, TDC, EDC, and THM utilization alongside optional
    LibreHardwareMonitor / OpenHardwareMonitor WMI telemetry, exports CSV, and prints a wall summary.
#>
[CmdletBinding()]
param(
    [int]$Seconds = 40,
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

if (-not $OutCsv) {
    $OutCsv = Join-Path (Get-Location).Path ("smu-bottleneck-{0:yyyyMMdd-HHmmss}.csv" -f (Get-Date))
}

function Get-Pct {
    param($Val, $Lim)
    if ($null -ne $Val -and $null -ne $Lim -and [double]$Lim -gt 0) {
        return [math]::Round(100.0 * [double]$Val / [double]$Lim, 1)
    }
    return $null
}

$rows = @()
$deadline = (Get-Date).AddSeconds($Seconds)
Write-Host "Sampling for $Seconds s every $IntervalMs ms. Keep your target workload running..." -ForegroundColor Cyan

while ((Get-Date) -lt $deadline) {
    $t0 = Get-Date
    $smu = Get-SmuSnapshot -RyzenAdjExe $install.ExePath -Samples 2 -DelayMs 100
    $smuMs = $smu.ReadMs
    $ohm = Get-HardwareSensorSnapshot
    $v = $smu.Values

    $rows += [pscustomobject]@{
        Time      = $t0.ToString('HH:mm:ss')
        SmuReadMs = $smuMs
        StapmLim  = $v['STAPM LIMIT']
        StapmVal  = $v['STAPM VALUE']
        FastLim   = $v['PPT LIMIT FAST']
        FastVal   = $v['PPT VALUE FAST']
        SlowLim   = $v['PPT LIMIT SLOW']
        SlowVal   = $v['PPT VALUE SLOW']
        ThmLim    = $v['THM LIMIT CORE']
        ThmVal    = $v['THM VALUE CORE']
        TdcLim    = $v['TDC LIMIT VDD']
        TdcVal    = $v['TDC VALUE VDD']
        EdcLim    = $v['EDC LIMIT VDD']
        EdcVal    = $v['EDC VALUE VDD']
        CclkBusy  = $v['CCLK BUSY VALUE']
        CpuTemp   = $ohm.CpuTemp
        GpuTemp   = $ohm.GpuTemp
        CpuLoad   = $ohm.CpuLoad
        ClkMaxMHz = $ohm.ClkMaxMHz
        ClkAvgMHz = $ohm.ClkAvgMHz
    }

    $sleepMs = $IntervalMs - ((Get-Date) - $t0).TotalMilliseconds
    if ($sleepMs -gt 0) {
        Start-Sleep -Milliseconds ([int]$sleepMs)
    }
}

$rows | Export-Csv -Path $OutCsv -NoTypeInformation -Encoding UTF8
Write-Host "`nSaved raw samples to: $OutCsv ($($rows.Count) rows)`n" -ForegroundColor Green

$analysis = $rows | ForEach-Object {
    [pscustomobject]@{
        Time     = $_.Time
        Load     = $_.CpuLoad
        ClkAvg   = $_.ClkAvgMHz
        Temp     = $_.CpuTemp
        FastPct  = Get-Pct $_.FastVal  $_.FastLim
        StapmPct = Get-Pct $_.StapmVal $_.StapmLim
        SlowPct  = Get-Pct $_.SlowVal  $_.SlowLim
        ThmPct   = Get-Pct $_.ThmVal   $_.ThmLim
        TdcPct   = Get-Pct $_.TdcVal   $_.TdcLim
        EdcPct   = Get-Pct $_.EdcVal   $_.EdcLim
    }
}

Write-Host '=== Per-Sample Wall Utilization (%) ===' -ForegroundColor Yellow
$analysis | Format-Table -AutoSize

Write-Host '=== Throttling Wall Attribution (Pinned >=95% power/current, >=99% thermal) ===' -ForegroundColor Yellow
$n = [math]::Max($analysis.Count, 1)
$summary = foreach ($m in @('FastPct', 'StapmPct', 'SlowPct', 'TdcPct', 'EdcPct', 'ThmPct')) {
    $vals = @($analysis | ForEach-Object { $_.$m } | Where-Object { $null -ne $_ })
    if ($vals.Count -eq 0) { continue }
    $thr = if ($m -eq 'ThmPct') { 99.0 } else { 95.0 }
    $hits = @($vals | Where-Object { $_ -ge $thr }).Count
    $pinned = [math]::Round(100.0 * $hits / $n, 1)
    [pscustomobject]@{
        Wall      = $m -replace 'Pct$', ''
        AvgPct    = [math]::Round(($vals | Measure-Object -Average).Average, 1)
        MaxPct    = [math]::Round(($vals | Measure-Object -Maximum).Maximum, 1)
        PinnedPct = $pinned
        Verdict   = if ($pinned -ge 50.0) { '<<< PRIMARY BOTTLENECK' } elseif ($pinned -ge 15.0) { 'Secondary' } else { '' }
    }
}
$summary | Sort-Object PinnedPct -Descending | Format-Table -AutoSize

Write-Host '=== SMU Read Latency (ms) ===' -ForegroundColor Yellow
$ms = @($rows | ForEach-Object { $_.SmuReadMs } | Sort-Object)
if ($ms.Count -gt 0) {
    $p95Idx = [math]::Min($ms.Count - 1, [int][math]::Floor($ms.Count * 0.95))
    Write-Host ("  Avg: {0} ms | Max: {1} ms | p95: {2} ms" -f [math]::Round(($ms | Measure-Object -Average).Average, 0), $ms[-1], $ms[$p95Idx])
}

$clk = @($rows | ForEach-Object { $_.ClkAvgMHz } | Where-Object { $null -ne $_ })
if ($clk.Count -gt 0) {
    Write-Host "`n=== CPU All-Core Clock (OHM/LHM) ===" -ForegroundColor Yellow
    Write-Host ("  Avg: {0} MHz | Min: {1} MHz | Max: {2} MHz" -f `
        [math]::Round(($clk | Measure-Object -Average).Average, 0),
        ($clk | Measure-Object -Minimum).Minimum,
        ($clk | Measure-Object -Maximum).Maximum)
}
