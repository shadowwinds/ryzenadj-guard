<#
.SYNOPSIS
    Read-only SMU inspection and optional config comparison.
.DESCRIPTION
    Reads the Ryzen SMU PM table via ryzenadj -i using double-read sanitization to filter
    known Renoir alternating stale/default snapshots.
#>
[CmdletBinding()]
param(
    [string]$ConfigPath = '',
    [ValidateSet('AC', 'Battery', 'Auto')]
    [string]$Profile = 'Auto',
    [string]$RyzenAdjDir = '',
    [int]$Samples = 2,
    [switch]$ShowRaw
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$modulePath = Join-Path $repoRoot 'src\RyzenAdjGuard.psm1'
Import-Module $modulePath -Force

$cfg = $null
$expectedLimits = $null
$cfgRyzenDir = ''

if ($ConfigPath) {
    $cfg = Import-GuardConfig -Path $ConfigPath
    $cfgRyzenDir = $cfg.RyzenAdjDir
    $useBattery = if ($Profile -eq 'Battery') { $true } elseif ($Profile -eq 'AC') { $false } else { -not (Get-SystemAcOnline) }
    $expectedLimits = if ($useBattery) { $cfg.Battery.Limits } else { $cfg.Ac.Limits }
}

$effectiveDir = if ($RyzenAdjDir) { $RyzenAdjDir } else { $cfgRyzenDir }
$install = Resolve-RyzenAdjInstall -RyzenAdjDir $effectiveDir -Required
if (-not $install.ExePath) {
    throw "ryzenadj.exe not found in '$($install.Directory)'."
}

$smu = Get-SmuSnapshot -RyzenAdjExe $install.ExePath -Samples $Samples -ExpectedLimits $expectedLimits
if (-not $smu.Success) {
    Write-Error 'Failed to read SMU table. Run as Administrator or ensure the elevated daemon is running.'
    exit 1
}

Write-Host '=== SMU Snapshot ===' -ForegroundColor Cyan
Write-Host ("CPU Family     : {0}" -f $smu.CpuFamily)
Write-Host ("SMU Interface  : {0}" -f $smu.SmuVersion)
Write-Host ("RyzenAdj       : {0}" -f $smu.Version)
Write-Host ("PM Table       : {0}" -f $smu.PmTableVersion)
Write-Host ("Avg Read Time  : {0} ms ({1} sample(s))" -f $smu.ReadMs, $smu.SampleCount)
if ($smu.SuspectAlternateRead) {
    Write-Host 'Sanitizer Note : Filtered an alternating stale/default Renoir snapshot.' -ForegroundColor Yellow
}

if ($ShowRaw) {
    Write-Host "`n$($smu.RawText)"
}
else {
    Write-Host ''
    $rows = foreach ($k in $smu.Values.Keys) {
        [pscustomobject]@{ Metric = $k; Value = $smu.Values[$k] }
    }
    $rows | Format-Table -AutoSize
}

if ($expectedLimits) {
    Write-Host '=== Comparison Against Config ===' -ForegroundColor Cyan
    $diff = Compare-SmuLimitsToConfig -SmuSnapshot $smu -TargetLimits $expectedLimits
    $diff | Format-Table -AutoSize
    $drifts = @($diff | Where-Object { $_.Status -eq 'DRIFT' })
    if ($drifts.Count -gt 0) {
        Write-Host ("Result: {0} limit(s) drifted from target." -f $drifts.Count) -ForegroundColor Yellow
        exit 2
    }
    Write-Host 'Result: All verifiable limits match config.' -ForegroundColor Green
}
