<#
.SYNOPSIS
    Background SMU thermal/power guard daemon for AMD Ryzen laptops.
.DESCRIPTION
    Decoupled from the RyzenAdj installation directory (survives Scoop upgrades).
    Supports blind periodic reapply (immune to OEM EC / AI Engine silent resets)
    and consecutive-sample DC debounce (prevents loose DC jack flaps from dropping to battery limits).
#>
[CmdletBinding()]
param(
    [string]$ConfigPath = '',
    [string]$RyzenAdjDir = '',
    [switch]$Once,
    [switch]$DryRun,
    [switch]$VerboseLog
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$modulePath = Join-Path (Split-Path -Parent $PSScriptRoot) 'src\RyzenAdjGuard.psm1'
Import-Module $modulePath -Force

$resolvedCfgPath = Resolve-DefaultConfigPath -ConfigPath $ConfigPath
$cfg = Import-GuardConfig -Path $resolvedCfgPath
$effectiveRyzenDir = if ($RyzenAdjDir) { $RyzenAdjDir } else { $cfg.RyzenAdjDir }
$logFile = $cfg.LogFile

function Invoke-ProfileApply {
    param(
        [IntPtr]$Handle,
        $ProfileObj,
        [switch]$IsDryRun,
        [switch]$IsVerbose,
        [string]$LogPath
    )

    $applied = @()
    foreach ($field in $ProfileObj.Limits.Keys) {
        $val = [uint32]$ProfileObj.Limits[$field]
        if ($IsDryRun) {
            $applied += "$field=$val"
        }
        else {
            $rc = Invoke-RyzenAdjSetLimit -Handle $Handle -FieldName $field -Value $val
            if ($rc -ne 0) {
                Write-GuardLog -Level WARN -LogFile $LogPath -Message "set_$field($val) returned code $rc"
            }
            else {
                $applied += "$field=$val"
            }
        }
    }

    foreach ($flag in $ProfileObj.Flags) {
        if ($IsDryRun) {
            $applied += "flag:$flag"
        }
        else {
            $rc = Invoke-RyzenAdjSetFlag -Handle $Handle -FlagName $flag
            if ($rc -ne 0) {
                Write-GuardLog -Level WARN -LogFile $LogPath -Message "set_$flag() returned code $rc"
            }
            else {
                $applied += "flag:$flag"
            }
        }
    }

    if ($IsVerbose -or $IsDryRun) {
        $prefix = if ($IsDryRun) { '[DRY-RUN] ' } else { '' }
        Write-GuardLog -Level INFO -LogFile $LogPath -Message ("{0}Applied profile '{1}': {2}" -f $prefix, $ProfileObj.Name, ($applied -join ', '))
    }
}

$mutex = $null
$hasMutex = $false
$handle = [IntPtr]::Zero

try {
    if (-not $DryRun) {
        $mutex = New-Object System.Threading.Mutex($false, 'Local\RyzenAdjGuardDaemon')
        try {
            $hasMutex = $mutex.WaitOne(0, $false)
        }
        catch [System.Threading.AbandonedMutexException] {
            $hasMutex = $true
        }
        if (-not $hasMutex) {
            Write-GuardLog -Level WARN -LogFile $logFile -Message 'Another ryzenadj-guard daemon instance is already running. Exiting.'
            exit 0
        }

        $install = Resolve-RyzenAdjInstall -RyzenAdjDir $effectiveRyzenDir -Required
        if (-not $install.DllPath) {
            throw "libryzenadj.dll not found in '$($install.Directory)'."
        }
        Initialize-RyzenAdjNativeApi -RyzenAdjDir $install.Directory
        $handle = [RyzenAdjGuard.NativeApi]::init_ryzenadj()
        if ($handle -eq [IntPtr]::Zero) {
            throw 'init_ryzenadj() returned null. Ensure you are running as Administrator and WinRing0x64.sys can load.'
        }
        if ($cfg.Mode -eq 'monitor') {
            [void][RyzenAdjGuard.NativeApi]::init_table($handle)
        }
        Write-GuardLog -Level INFO -LogFile $logFile -Message ("Started ryzenadj-guard (mode={0}, dcDebounce={1}, dll={2})" -f $cfg.Mode, $cfg.DcDebounceCount, $install.DllPath)
    }
    else {
        Write-GuardLog -Level INFO -LogFile $logFile -Message ("Dry-run ryzenadj-guard (config={0}, mode={1}, dcDebounce={2})" -f $cfg.Path, $cfg.Mode, $cfg.DcDebounceCount)
    }

    $acOnline = Get-SystemAcOnline
    $dcStreak = if ($acOnline) { 0 } else { $cfg.DcDebounceCount }
    $activeName = if ($acOnline) { 'ac' } else { 'battery' }
    $lastMonitoredValue = $null
    $firstPass = $true

    while ($true) {
        $acOnline = Get-SystemAcOnline
        $state = Step-PowerProfileState -CurrentDcStreak $dcStreak -AcOnline $acOnline -DebounceThreshold $cfg.DcDebounceCount -PreviousProfile $activeName
        $dcStreak = $state.NextDcStreak
        $activeName = $state.ActiveProfile
        $profileObj = if ($activeName -eq 'battery') { $cfg.Battery } else { $cfg.Ac }

        if ($state.DebouncedAcDrop) {
            Write-GuardLog -Level WARN -LogFile $logFile -Message ("Transient AC drop ignored (dcStreak={0}/{1}); keeping AC profile." -f $dcStreak, $cfg.DcDebounceCount)
        }
        elseif ($state.Switched) {
            Write-GuardLog -Level INFO -LogFile $logFile -Message ("Power profile switched to '{0}' (interval={1}s)." -f $activeName, $profileObj.IntervalSeconds)
        }

        $shouldApply = ($cfg.Mode -eq 'blind') -or $firstPass -or $state.Switched

        if ((-not $shouldApply) -and ($cfg.Mode -eq 'monitor') -and (-not $DryRun)) {
            [void][RyzenAdjGuard.NativeApi]::refresh_table($handle)
            $curVal = [math]::Round((Get-RyzenAdjNativeField -Handle $handle -FieldName $cfg.MonitorField), 3)
            if ($null -eq $lastMonitoredValue -or ([math]::Abs($curVal - $lastMonitoredValue) -ge 0.5)) {
                Write-GuardLog -Level INFO -LogFile $logFile -Message ("Monitor field '{0}' drifted ({1} -> {2}); reapplying." -f $cfg.MonitorField, $lastMonitoredValue, $curVal)
                $shouldApply = $true
            }
        }

        if ($shouldApply) {
            Invoke-ProfileApply -Handle $handle -ProfileObj $profileObj -IsDryRun:$DryRun -IsVerbose:$VerboseLog -LogPath $logFile
            if (($cfg.Mode -eq 'monitor') -and (-not $DryRun)) {
                [void][RyzenAdjGuard.NativeApi]::refresh_table($handle)
                $lastMonitoredValue = [math]::Round((Get-RyzenAdjNativeField -Handle $handle -FieldName $cfg.MonitorField), 3)
            }
        }

        $firstPass = $false
        if ($Once) { break }
        Start-Sleep -Seconds $profileObj.IntervalSeconds
    }
}
finally {
    if ($handle -ne [IntPtr]::Zero) {
        try { [RyzenAdjGuard.NativeApi]::cleanup_ryzenadj($handle) } catch {}
    }
    if ($mutex -ne $null) {
        if ($hasMutex) {
            try { $mutex.ReleaseMutex() } catch {}
        }
        $mutex.Dispose()
    }
}
