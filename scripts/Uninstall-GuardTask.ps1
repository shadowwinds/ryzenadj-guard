<#
.SYNOPSIS
    Stops and unregisters the ryzenadj-guard Windows Scheduled Task.
#>
#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [string]$TaskPath = '\RyzenAdjGuard\',
    [string]$TaskName = 'Daemon'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not $TaskPath.StartsWith('\')) { $TaskPath = '\' + $TaskPath }
if (-not $TaskPath.EndsWith('\')) { $TaskPath = $TaskPath + '\' }

$task = Get-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
if (-not $task) {
    Write-Host "Scheduled task '$TaskPath$TaskName' is not installed." -ForegroundColor Yellow
    exit 0
}

try {
    Stop-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -ErrorAction SilentlyContinue
}
catch {}

Unregister-ScheduledTask -TaskPath $TaskPath -TaskName $TaskName -Confirm:$false
Write-Host "Removed scheduled task '$TaskPath$TaskName'." -ForegroundColor Green
Write-Host "Note: Current SMU limits persist in firmware until reboot or manual reset." -ForegroundColor Gray
