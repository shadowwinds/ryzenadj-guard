<#
.SYNOPSIS
    Watches Windows System event log for Kernel-Power Event ID 105 (AC/DC power transitions).
.DESCRIPTION
    Useful for diagnosing loose DC jacks or failing power adapters that cause brief (<1s) AC
    dropouts and sudden gaming frame drops. Logs every transition with millisecond timestamps
    and optionally plays distinct Windows system WAV cues.
#>
[CmdletBinding()]
param(
    [string]$LogPath = '',
    [switch]$Silent
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not $LogPath) {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $logDir = Join-Path $repoRoot 'logs'
    if (-not (Test-Path $logDir)) {
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    }
    $LogPath = Join-Path $logDir 'power-flap.log'
}

function Write-FlapLog {
    param([string]$Message)
    $line = "{0:yyyy-MM-dd HH:mm:ss.fff}  {1}" -f (Get-Date), $Message
    Add-Content -Path $LogPath -Value $line -Encoding ASCII
    Write-Host $line
}

$xpath = "*[System[Provider[@Name='Microsoft-Windows-Kernel-Power'] and EventID=105]]"
$query = New-Object System.Diagnostics.Eventing.Reader.EventLogQuery('System', [System.Diagnostics.Eventing.Reader.PathType]::LogName, $xpath)
$watcher = New-Object System.Diagnostics.Eventing.Reader.EventLogWatcher($query)
$sourceId = "RyzenAdjGuardPowerFlap_$PID"

Register-ObjectEvent -InputObject $watcher -EventName EventRecordWritten -SourceIdentifier $sourceId | Out-Null

try {
    $watcher.Enabled = $true
    Write-FlapLog "Watch-PowerFlap started (PID $PID, Silent=$Silent, Log=$LogPath)"
    Write-Host 'Press Ctrl+C to stop watching Kernel-Power Event 105...' -ForegroundColor Cyan

    while ($true) {
        $ev = Wait-Event -SourceIdentifier $sourceId
        try {
            $rec = $ev.SourceEventArgs.EventRecord
            if ($rec -and $rec.Properties.Count -gt 0) {
                $acOnline = [bool]$rec.Properties[0].Value
                Write-FlapLog ("AcOnline={0}" -f $acOnline)
                if (-not $Silent) {
                    # Use Windows audio device WAV cues (console beep is often silent on laptops)
                    $wavName = if ($acOnline) { 'Windows Hardware Insert.wav' } else { 'Windows Hardware Remove.wav' }
                    $wavPath = Join-Path $env:SystemRoot "Media\$wavName"
                    if (Test-Path $wavPath) {
                        $player = New-Object System.Media.SoundPlayer $wavPath
                        $player.PlaySync()
                    }
                }
            }
        }
        finally {
            Remove-Event -EventIdentifier $ev.EventIdentifier -ErrorAction SilentlyContinue
        }
    }
}
finally {
    try { $watcher.Enabled = $false } catch {}
    try { Unregister-Event -SourceIdentifier $sourceId -ErrorAction SilentlyContinue } catch {}
    try { $watcher.Dispose() } catch {}
}
