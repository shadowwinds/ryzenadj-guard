<#
.SYNOPSIS
    Steady-state floating-point CPU stress test with live SMU/telemetry sampling.
.DESCRIPTION
    Spawns lightweight FP compute workers (tiny working set to avoid RAM stress) and samples
    SMU power/thermal walls to distinguish thermal-wall vs power-wall throttling at steady state.
#>
[CmdletBinding()]
param(
    [int]$Seconds = 30,
    [int]$Threads = 0,
    [int]$WarmupSeconds = 4,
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

if ($Threads -le 0) {
    $Threads = [Environment]::ProcessorCount
}
if (-not $OutCsv) {
    $OutCsv = Join-Path (Get-Location).Path ("thermal-wall-{0:yyyyMMdd-HHmmss}.csv" -f (Get-Date))
}

$stressBlock = {
    param([int]$DurationSec)
    $x = 1.0000001
    $acc = 0.0
    $end = (Get-Date).AddSeconds($DurationSec)
    while ((Get-Date) -lt $end) {
        for ($i = 0; $i -lt 2000000; $i++) {
            $acc = $acc * $x + 0.5
            $acc = $acc / 1.0000002
        }
    }
    return $acc
}

$jobs = @()
$rows = @()

try {
    Write-Host "Starting $Threads FP stress worker(s) for $Seconds s (warmup $WarmupSeconds s)..." -ForegroundColor Cyan
    $totalRun = $Seconds + $WarmupSeconds + 3
    $jobs = @(1..$Threads | ForEach-Object { Start-Job -ScriptBlock $stressBlock -ArgumentList $totalRun })
    Start-Sleep -Seconds $WarmupSeconds

    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        $smu = Get-SmuSnapshot -RyzenAdjExe $install.ExePath -Samples 2 -DelayMs 80
        $ohm = Get-HardwareSensorSnapshot
        $v = $smu.Values

        $rows += [pscustomobject]@{
            Time     = (Get-Date).ToString('HH:mm:ss')
            Load     = $ohm.CpuLoad
            ClkAvg   = $ohm.ClkAvgMHz
            OhmTemp  = $ohm.CpuTemp
            PkgW     = $ohm.CpuPkgW
            FastVal  = $v['PPT VALUE FAST']
            FastLim  = $v['PPT LIMIT FAST']
            StapmVal = $v['STAPM VALUE']
            StapmLim = $v['STAPM LIMIT']
            SlowVal  = $v['PPT VALUE SLOW']
            SlowLim  = $v['PPT LIMIT SLOW']
            ThmVal   = $v['THM VALUE CORE']
            ThmLim   = $v['THM LIMIT CORE']
            TdcVal   = $v['TDC VALUE VDD']
            TdcLim   = $v['TDC LIMIT VDD']
            EdcVal   = $v['EDC VALUE VDD']
            EdcLim   = $v['EDC LIMIT VDD']
        }
        Start-Sleep -Milliseconds 700
    }
}
finally {
    if ($jobs.Count -gt 0) {
        $jobs | Stop-Job -PassThru -ErrorAction SilentlyContinue | Remove-Job -Force -ErrorAction SilentlyContinue
    }
}

Write-Host "Stress run complete.`n" -ForegroundColor Green
$rows | Export-Csv -Path $OutCsv -NoTypeInformation -Encoding UTF8
Write-Host "Saved raw CSV: $OutCsv`n" -ForegroundColor Gray

Write-Host '=== Steady-State Samples ===' -ForegroundColor Yellow
$rows | Select-Object Time, Load, ClkAvg, OhmTemp, PkgW,
    @{ n = 'Fast';  e = { "{0}/{1}" -f $_.FastVal,  $_.FastLim } },
    @{ n = 'Stapm'; e = { "{0}/{1}" -f $_.StapmVal, $_.StapmLim } },
    @{ n = 'Slow';  e = { "{0}/{1}" -f $_.SlowVal,  $_.SlowLim } },
    @{ n = 'Thm';   e = { "{0}/{1}" -f $_.ThmVal,   $_.ThmLim } },
    @{ n = 'Edc';   e = { "{0}/{1}" -f $_.EdcVal,   $_.EdcLim } } | Format-Table -AutoSize

function Get-AvgPct {
    param($List, $ValProp, $LimProp)
    $pcts = @($List | ForEach-Object {
        if ($null -ne $_.$ValProp -and $null -ne $_.$LimProp -and [double]$_.$LimProp -gt 0) {
            100.0 * [double]$_.$ValProp / [double]$_.$LimProp
        }
    })
    if ($pcts.Count -eq 0) { return $null }
    return [math]::Round(($pcts | Measure-Object -Average).Average, 1)
}

Write-Host '=== Mean Steady-State Wall Usage (%) ===' -ForegroundColor Yellow
[pscustomobject]@{
    Fast_Pct  = Get-AvgPct $rows 'FastVal'  'FastLim'
    Stapm_Pct = Get-AvgPct $rows 'StapmVal' 'StapmLim'
    Slow_Pct  = Get-AvgPct $rows 'SlowVal'  'SlowLim'
    Thm_Pct   = Get-AvgPct $rows 'ThmVal'   'ThmLim'
    Tdc_Pct   = Get-AvgPct $rows 'TdcVal'   'TdcLim'
    Edc_Pct   = Get-AvgPct $rows 'EdcVal'   'EdcLim'
} | Format-List

Write-Host '=== Steady-State Summary ===' -ForegroundColor Yellow
$f = @($rows | ForEach-Object { $_.FastVal } | Where-Object { $null -ne $_ })
$t = @($rows | ForEach-Object { $_.ThmVal }  | Where-Object { $null -ne $_ })
$c = @($rows | ForEach-Object { $_.ClkAvg }  | Where-Object { $null -ne $_ })
if ($f.Count -gt 0) {
    Write-Host ("  PPT FAST Power : Avg {0:N1} W / Max {1:N1} W (Limit {2} W)" -f ($f | Measure-Object -Average).Average, ($f | Measure-Object -Maximum).Maximum, $rows[0].FastLim)
}
if ($t.Count -gt 0) {
    Write-Host ("  Tctl Temp      : Avg {0:N1} C / Max {1:N1} C (Wall {2} C)" -f ($t | Measure-Object -Average).Average, ($t | Measure-Object -Maximum).Maximum, $rows[0].ThmLim)
}
if ($c.Count -gt 0) {
    Write-Host ("  All-Core Clock : Avg {0:N0} MHz / Min {1:N0} MHz" -f ($c | Measure-Object -Average).Average, ($c | Measure-Object -Minimum).Minimum)
}
