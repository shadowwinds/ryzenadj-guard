<#
.SYNOPSIS
    One-shot SMU limit applier with double-read verification.
.DESCRIPTION
    Applies explicit SMU limits or a profile from config.json via ryzenadj.exe, then reads back
    the PM table to confirm the limits actually took effect. Handles the known Renoir quirk where
    ryzenadj.exe exits with 0xC0000005 (-1073741819) even after writing values successfully.
#>
[CmdletBinding()]
param(
    [string]$ConfigPath = '',
    [ValidateSet('AC', 'Battery')]
    [string]$Profile = 'AC',
    [string]$RyzenAdjDir = '',
    [Nullable[uint32]]$TctlTemp = $null,
    [Nullable[uint32]]$FastLimit = $null,
    [Nullable[uint32]]$SlowLimit = $null,
    [Nullable[uint32]]$StapmLimit = $null,
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$modulePath = Join-Path $repoRoot 'src\RyzenAdjGuard.psm1'
Import-Module $modulePath -Force

$fieldMap = Get-RyzenAdjFieldMap
$limits = [ordered]@{}
$flags = @()
$cfgRyzenDir = ''

if ($ConfigPath -or ($null -eq $TctlTemp -and $null -eq $FastLimit -and $null -eq $SlowLimit -and $null -eq $StapmLimit)) {
    $resolvedCfg = Resolve-DefaultConfigPath -ConfigPath $ConfigPath
    $cfg = Import-GuardConfig -Path $resolvedCfg
    $cfgRyzenDir = $cfg.RyzenAdjDir
    $profObj = if ($Profile -eq 'Battery') { $cfg.Battery } else { $cfg.Ac }
    foreach ($k in $profObj.Limits.Keys) { $limits[$k] = $profObj.Limits[$k] }
    $flags = @($profObj.Flags)
}

if ($null -ne $TctlTemp)   { $limits['tctl_temp']   = [uint32]$TctlTemp }
if ($null -ne $FastLimit)  { $limits['fast_limit']  = [uint32]$FastLimit }
if ($null -ne $SlowLimit)  { $limits['slow_limit']  = [uint32]$SlowLimit }
if ($null -ne $StapmLimit) { $limits['stapm_limit'] = [uint32]$StapmLimit }

if ($limits.Count -eq 0 -and $flags.Count -eq 0) {
    throw 'No SMU limits or flags specified.'
}

$cliArgs = @()
foreach ($k in $limits.Keys) {
    $cliArgs += ("{0}={1}" -f $fieldMap[$k].Cli, $limits[$k])
}
foreach ($fl in $flags) {
    $cliArgs += ("--{0}" -f ($fl -replace '_', '-'))
}

$effectiveDir = if ($RyzenAdjDir) { $RyzenAdjDir } else { $cfgRyzenDir }
$install = Resolve-RyzenAdjInstall -RyzenAdjDir $effectiveDir -Required
if (-not $install.ExePath) {
    throw "ryzenadj.exe not found in '$($install.Directory)'."
}

Write-Host ("Command : `"{0}`" {1}" -f $install.ExePath, ($cliArgs -join ' ')) -ForegroundColor Cyan
if ($DryRun) {
    Write-Host '[DRY-RUN] Skipping SMU write and readback.' -ForegroundColor Yellow
    exit 0
}

$out = (& $install.ExePath @cliArgs 2>&1 | Out-String).Trim()
$exitCode = $LASTEXITCODE
if ($out) { Write-Host $out }

if ($exitCode -eq -1073741819 -or $exitCode -eq 3221225477) {
    Write-Host "Note: ryzenadj.exe exited with 0xC0000005 (known Renoir post-write quirk); verifying via SMU readback..." -ForegroundColor DarkYellow
}
elseif ($exitCode -ne 0) {
    Write-Host "Warning: ryzenadj.exe returned exit code $exitCode; verifying via SMU readback..." -ForegroundColor Yellow
}

Start-Sleep -Milliseconds 200
$smu = Get-SmuSnapshot -RyzenAdjExe $install.ExePath -Samples 2 -ExpectedLimits $limits
if (-not $smu.Success) {
    throw 'SMU readback failed after apply. Make sure you ran this script as Administrator.'
}

$diff = Compare-SmuLimitsToConfig -SmuSnapshot $smu -TargetLimits $limits
Write-Host "`n=== Readback Verification ===" -ForegroundColor Cyan
$diff | Format-Table -AutoSize

$drifts = @($diff | Where-Object { $_.Status -eq 'DRIFT' })
if ($drifts.Count -gt 0) {
    Write-Error ("SMU verification failed: {0} limit(s) did not match expected values." -f $drifts.Count)
    exit 1
}

Write-Host 'Verified: SMU limits match requested values.' -ForegroundColor Green
