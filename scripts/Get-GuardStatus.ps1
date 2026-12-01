<#
.SYNOPSIS
    Displays ryzenadj-guard status: Scheduled Task state, active config, resolved RyzenAdj path, and live SMU readback.
#>
[CmdletBinding()]
param(
    [string]$TaskPath = '\RyzenAdjGuard\',
    [string]$TaskName = 'Daemon',
    [string]$ConfigPath = '',
    [string]$RyzenAdjDir = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$modulePath = Join-Path $repoRoot 'src\RyzenAdjGuard.psm1'
Import-Module $modulePath -Force

if (-not $TaskPath.StartsWith('\')) { $TaskPath = '\' + $TaskPath }
if (-not $TaskPath.EndsWith('\')) { $TaskPath = $TaskPath + '\' }

$resolvedCfg = Resolve-DefaultConfigPath -ConfigPath $ConfigPath
$cfg = Import-GuardConfig -Path $resolvedCfg
$effectiveDir = if ($RyzenAdjDir) { $RyzenAdjDir } else { $cfg.RyzenAdjDir }
$install = Resolve-RyzenAdjInstall -RyzenAdjDir $effectiveDir

Write-Host '=== ryzenadj-guard Status ===' -ForegroundColor Cyan

# 1. Task status
$task = Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
if ($task) {
    $tInfo = Get-ScheduledTaskInfo -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
    Write-Host ("Task        : {0}{1} [{2}]" -f $TaskPath, $TaskName, $task.State)
    if ($tInfo) {
        Write-Host ("Last Run    : {0} (Result: {1})" -f $tInfo.LastRunTime, $tInfo.LastTaskResult)
    }
    if ($task.Actions -and $task.Actions.Count -gt 0) {
        Write-Host ("Command     : {0} {1}" -f $task.Actions[0].Execute, $task.Actions[0].Arguments)
    }
}
else {
    Write-Host ("Task        : {0}{1} [Not Installed]" -f $TaskPath, $TaskName) -ForegroundColor Yellow
    $legacy = Get-ScheduledTask -TaskPath '\AMD\' -TaskName 'RyzenAdj' -ErrorAction SilentlyContinue
    if ($legacy) {
        Write-Host ("Legacy Task : \AMD\RyzenAdj [{0}] detected" -f $legacy.State) -ForegroundColor DarkYellow
    }
}

# 2. Config & power state
$acOnline = Get-SystemAcOnline
$activeProfile = if ($acOnline) { $cfg.Ac } else { $cfg.Battery }
Write-Host ("Config      : {0}" -f $cfg.Path)
Write-Host ("Mode        : {0} | dcDebounce={1} | Power={2} (interval={3}s)" -f $cfg.Mode, $cfg.DcDebounceCount, $(if ($acOnline) { 'AC' } else { 'Battery' }), $activeProfile.IntervalSeconds)

# 3. RyzenAdj discovery
if ($install.Found) {
    Write-Host ("RyzenAdj    : {0}" -f $install.Directory)
}
else {
    Write-Host 'RyzenAdj    : NOT FOUND (install via: scoop install ryzenadj)' -ForegroundColor Red
    exit 1
}

# 4. Live SMU Readback
if ($install.ExePath) {
    Write-Host "`n=== Live SMU Readback (double-read sanitized) ===" -ForegroundColor Cyan
    $smu = Get-SmuSnapshot -RyzenAdjExe $install.ExePath -Samples 2 -ExpectedLimits $activeProfile.Limits
    if (-not $smu.Success) {
        Write-Host 'Could not read SMU table. Run as Administrator (or start the elevated daemon first so WinRing0 is loaded).' -ForegroundColor Yellow
        exit 1
    }

    Write-Host ("CPU Family  : {0} | SMU: {1} | RyzenAdj: {2} | Read: {3} ms" -f $smu.CpuFamily, $smu.SmuVersion, $smu.Version, $smu.ReadMs)
    if ($smu.SuspectAlternateRead) {
        Write-Host 'Note        : Filtered an alternating stale/default PM table snapshot (known Renoir quirk).' -ForegroundColor DarkYellow
    }

    $diff = Compare-SmuLimitsToConfig -SmuSnapshot $smu -TargetLimits $activeProfile.Limits
    $diff | Format-Table -AutoSize

    $drifts = @($diff | Where-Object { $_.Status -eq 'DRIFT' })
    if ($drifts.Count -eq 0) {
        Write-Host 'Verdict     : All verifiable limits match the active profile.' -ForegroundColor Green
    }
    else {
        Write-Host ("Verdict     : {0} limit(s) drifted from target." -f $drifts.Count) -ForegroundColor Yellow
    }
}

# 5. Optional Hardware Monitor telemetry
$ohm = Get-HardwareSensorSnapshot
if ($ohm.Source) {
    Write-Host "`n=== Hardware Monitor ($($ohm.Source)) ===" -ForegroundColor Cyan
    Write-Host ("CPU Temp: {0} C | CPU Pkg: {1} W | CPU Load: {2}% | Clock Avg/Max: {3}/{4} MHz | GPU Temp: {5} C" -f `
        $ohm.CpuTemp, $ohm.CpuPkgW, $ohm.CpuLoad, $ohm.ClkAvgMHz, $ohm.ClkMaxMHz, $ohm.GpuTemp)
}
