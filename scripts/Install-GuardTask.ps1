<#
.SYNOPSIS
    Registers the ryzenadj-guard background daemon as a Windows Scheduled Task.
.DESCRIPTION
    Uses native ScheduledTasks cmdlets (no hardcoded SIDs, no hardcoded drive paths, no XML encoding bugs).
    Requires Administrator privileges.
#>
#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [string]$TaskPath = '\RyzenAdjGuard\',
    [string]$TaskName = 'Daemon',
    [string]$ConfigPath = '',
    [string]$RyzenAdjDir = '',
    [switch]$NoStart
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$modulePath = Join-Path $repoRoot 'src\RyzenAdjGuard.psm1'
Import-Module $modulePath -Force

# Ensure TaskPath starts and ends with backslash
if (-not $TaskPath.StartsWith('\')) { $TaskPath = '\' + $TaskPath }
if (-not $TaskPath.EndsWith('\')) { $TaskPath = $TaskPath + '\' }

# Ensure a local config.json exists when no explicit ConfigPath was provided
if (-not $ConfigPath) {
    $localCfg = Join-Path $repoRoot 'config\config.json'
    $exampleCfg = Join-Path $repoRoot 'config\config.example.json'
    if (-not (Test-Path $localCfg)) {
        Copy-Item -Path $exampleCfg -Destination $localCfg
        Write-Host "Created default config at: $localCfg" -ForegroundColor Cyan
    }
    $ConfigPath = $localCfg
}

# Validate config and RyzenAdj installation before registering
$cfg = Import-GuardConfig -Path $ConfigPath
$effectiveRyzenDir = if ($RyzenAdjDir) { $RyzenAdjDir } else { $cfg.RyzenAdjDir }
$install = Resolve-RyzenAdjInstall -RyzenAdjDir $effectiveRyzenDir -Required
if (-not $install.DllPath) {
    throw "libryzenadj.dll not found in '$($install.Directory)'. Install RyzenAdj via 'scoop install ryzenadj' first."
}

$daemonScript = Join-Path $PSScriptRoot 'Start-RyzenAdjGuard.ps1'
$argList = @(
    '-NoProfile',
    '-WindowStyle', 'Hidden',
    '-ExecutionPolicy', 'Bypass',
    '-File', ('"' + $daemonScript + '"'),
    '-ConfigPath', ('"' + $cfg.Path + '"')
)
if ($RyzenAdjDir) {
    $argList += @('-RyzenAdjDir', ('"' + $RyzenAdjDir + '"'))
}
$argString = $argList -join ' '

$currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name

$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $argString -WorkingDirectory $repoRoot
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $currentUser
$principal = New-ScheduledTaskPrincipal -UserId $currentUser -LogonType Interactive -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -MultipleInstances IgnoreNew `
    -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -RestartCount 10 `
    -RestartInterval (New-TimeSpan -Minutes 5) `
    -Priority 7

# Stop existing instance cleanly if updating
$existing = Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
if ($existing) {
    try { Stop-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue } catch {}
}

Register-ScheduledTask `
    -TaskPath $TaskPath `
    -TaskName $TaskName `
    -Action $action `
    -Trigger $trigger `
    -Principal $principal `
    -Settings $settings `
    -Description 'ryzenadj-guard: persistent AMD Ryzen SMU thermal/power guard daemon' `
    -Force | Out-Null

Write-Host "Registered scheduled task: $TaskPath$TaskName" -ForegroundColor Green
Write-Host "  User       : $currentUser (Highest)"
Write-Host "  Config     : $($cfg.Path)"
Write-Host "  RyzenAdj   : $($install.Directory)"
Write-Host "  Mode       : $($cfg.Mode) (AC=$($cfg.Ac.IntervalSeconds)s, Battery=$($cfg.Battery.IntervalSeconds)s, dcDebounce=$($cfg.DcDebounceCount))"

if (-not $NoStart) {
    Start-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName
    Start-Sleep -Seconds 2
    $task = Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName
    Write-Host "  State      : $($task.State)" -ForegroundColor Cyan
}

Write-Host "`nRun 'scripts\Get-GuardStatus.ps1' to verify live SMU limits." -ForegroundColor Gray
