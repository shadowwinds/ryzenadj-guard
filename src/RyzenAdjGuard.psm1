# RyzenAdjGuard.psm1
# Shared PowerShell 5.1 / 7+ module for ryzenadj-guard.
# Pure ASCII on purpose: Windows PowerShell 5.1 parses BOM-less UTF-8 using the legacy ANSI code page.

Set-StrictMode -Version Latest

$script:FieldMap = [ordered]@{
    stapm_limit            = @{ Cli = '--stapm-limit';            TableKey = 'STAPM LIMIT';        Scale = 0.001 }
    fast_limit             = @{ Cli = '--fast-limit';             TableKey = 'PPT LIMIT FAST';     Scale = 0.001 }
    slow_limit             = @{ Cli = '--slow-limit';             TableKey = 'PPT LIMIT SLOW';     Scale = 0.001 }
    slow_time              = @{ Cli = '--slow-time';              TableKey = 'SlowPPTTimeConst';   Scale = 1.0   }
    stapm_time             = @{ Cli = '--stapm-time';             TableKey = 'StapmTimeConst';     Scale = 1.0   }
    tctl_temp              = @{ Cli = '--tctl-temp';              TableKey = 'THM LIMIT CORE';     Scale = 1.0   }
    vrm_current            = @{ Cli = '--vrm-current';            TableKey = 'TDC LIMIT VDD';      Scale = 0.001 }
    vrmsoc_current         = @{ Cli = '--vrmsoc-current';         TableKey = 'TDC LIMIT SOC';      Scale = 0.001 }
    vrmmax_current         = @{ Cli = '--vrmmax-current';         TableKey = 'EDC LIMIT VDD';      Scale = 0.001 }
    vrmsocmax_current      = @{ Cli = '--vrmsocmax-current';      TableKey = 'EDC LIMIT SOC';      Scale = 0.001 }
    psi0_current           = @{ Cli = '--psi0-current';           TableKey = $null;                Scale = 0.001 }
    psi0soc_current        = @{ Cli = '--psi0soc-current';        TableKey = $null;                Scale = 0.001 }
    max_gfxclk_freq        = @{ Cli = '--max-gfxclk';             TableKey = $null;                Scale = 1.0   }
    min_gfxclk_freq        = @{ Cli = '--min-gfxclk';             TableKey = $null;                Scale = 1.0   }
    max_socclk_freq        = @{ Cli = '--max-socclk-frequency';   TableKey = $null;                Scale = 1.0   }
    min_socclk_freq        = @{ Cli = '--min-socclk-frequency';   TableKey = $null;                Scale = 1.0   }
    max_fclk_freq          = @{ Cli = '--max-fclk-frequency';     TableKey = $null;                Scale = 1.0   }
    min_fclk_freq          = @{ Cli = '--min-fclk-frequency';     TableKey = $null;                Scale = 1.0   }
    max_vcn                = @{ Cli = '--max-vcn';                TableKey = $null;                Scale = 1.0   }
    min_vcn                = @{ Cli = '--min-vcn';                TableKey = $null;                Scale = 1.0   }
    max_lclk               = @{ Cli = '--max-lclk';               TableKey = $null;                Scale = 1.0   }
    min_lclk               = @{ Cli = '--min-lclk';               TableKey = $null;                Scale = 1.0   }
    prochot_deassertion_ramp = @{ Cli = '--prochot-deassertion-ramp'; TableKey = $null;            Scale = 1.0   }
    apu_skin_temp_limit    = @{ Cli = '--apu-skin-temp';          TableKey = 'STT LIMIT APU';      Scale = 1.0   }
    dgpu_skin_temp_limit   = @{ Cli = '--dgpu-skin-temp';         TableKey = 'STT LIMIT dGPU';     Scale = 1.0   }
    apu_slow_limit         = @{ Cli = '--apu-slow-limit';         TableKey = 'PPT LIMIT APU';      Scale = 0.001 }
}

$script:ValidFlags = @('power_saving', 'max_performance')

function Get-RyzenAdjFieldMap {
    return $script:FieldMap
}

function Get-GuardRepoRoot {
    return (Split-Path -Parent $PSScriptRoot)
}

function Write-GuardLog {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR', 'DEBUG')]
        [string]$Level = 'INFO',
        [string]$LogFile = '',
        [switch]$QuietConsole
    )

    $line = "{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}" -f (Get-Date), $Level, $Message

    if (-not $QuietConsole) {
        switch ($Level) {
            'ERROR' { Write-Host $line -ForegroundColor Red }
            'WARN'  { Write-Host $line -ForegroundColor Yellow }
            'DEBUG' { Write-Host $line -ForegroundColor DarkGray }
            default { Write-Host $line }
        }
    }

    if ($LogFile) {
        try {
            $dir = Split-Path -Parent $LogFile
            if ($dir -and -not (Test-Path $dir)) {
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
            }
            if ((Test-Path $LogFile) -and ((Get-Item $LogFile).Length -gt 1048576)) {
                $bak = "$LogFile.1"
                if (Test-Path $bak) { Remove-Item -Path $bak -Force -ErrorAction SilentlyContinue }
                Move-Item -Path $LogFile -Destination $bak -Force
            }
            Add-Content -Path $LogFile -Value $line -Encoding ASCII
        }
        catch {
            if (-not $QuietConsole) {
                Write-Warning "Failed to write log file '$LogFile': $($_.Exception.Message)"
            }
        }
    }
}

function Resolve-DefaultConfigPath {
    param(
        [string]$ConfigPath = ''
    )

    if ($ConfigPath) {
        return $ConfigPath
    }

    $root = Get-GuardRepoRoot
    $localCfg = Join-Path $root 'config\config.json'
    if (Test-Path $localCfg) {
        return $localCfg
    }
    return (Join-Path $root 'config\config.example.json')
}

function ConvertTo-OrderedHashtable {
    param(
        [Parameter(Mandatory = $false)]
        $Object
    )

    $result = [ordered]@{}
    if ($null -eq $Object) {
        return $result
    }
    if ($Object -is [System.Collections.IDictionary]) {
        foreach ($k in $Object.Keys) {
            $result[$k] = $Object[$k]
        }
        return $result
    }
    foreach ($prop in $Object.PSObject.Properties) {
        $result[$prop.Name] = $prop.Value
    }
    return $result
}

function Import-GuardConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path $Path)) {
        throw "Configuration file not found: $Path"
    }

    $raw = Get-Content -Path $Path -Raw -Encoding UTF8
    $json = $raw | ConvertFrom-Json

    $mode = if ($json.PSObject.Properties['mode'] -and $json.mode) { [string]$json.mode } else { 'blind' }
    if ($mode -notin @('blind', 'monitor')) {
        throw "Invalid config 'mode': '$mode'. Expected 'blind' or 'monitor'."
    }

    $monitorField = if ($json.PSObject.Properties['monitorField'] -and $null -ne $json.monitorField) { [string]$json.monitorField } else { '' }
    if ($mode -eq 'monitor') {
        if (-not $monitorField) {
            throw "Config 'monitorField' must be specified when mode is 'monitor'."
        }
        if (-not $script:FieldMap.Contains($monitorField)) {
            throw "Unknown config 'monitorField': '$monitorField'."
        }
    }

    $dcDebounce = if ($json.PSObject.Properties['dcDebounceCount'] -and $null -ne $json.dcDebounceCount) { [int]$json.dcDebounceCount } else { 2 }
    if ($dcDebounce -lt 1) {
        throw "Config 'dcDebounceCount' must be >= 1 (got $dcDebounce)."
    }

    $ryzenAdjDir = if ($json.PSObject.Properties['ryzenAdjDir'] -and $null -ne $json.ryzenAdjDir) { [string]$json.ryzenAdjDir } else { '' }
    $logFile = if ($json.PSObject.Properties['logFile'] -and $null -ne $json.logFile) { [string]$json.logFile } else { '' }

    $profiles = @{}
    foreach ($pName in @('ac', 'battery')) {
        if (-not $json.PSObject.Properties[$pName] -or $null -eq $json.$pName) {
            throw "Config is missing required profile section '$pName'."
        }
        $pObj = $json.$pName
        $interval = if ($pObj.PSObject.Properties['intervalSeconds'] -and $null -ne $pObj.intervalSeconds) { [int]$pObj.intervalSeconds } else { if ($pName -eq 'ac') { 5 } else { 10 } }
        if ($interval -lt 1) {
            throw "Profile '$pName' intervalSeconds must be >= 1 (got $interval)."
        }

        $limits = [ordered]@{}
        if ($pObj.PSObject.Properties['limits'] -and $null -ne $pObj.limits) {
            $rawLimits = ConvertTo-OrderedHashtable -Object $pObj.limits
            foreach ($key in $rawLimits.Keys) {
                if (-not $script:FieldMap.Contains($key)) {
                    throw "Profile '$pName' contains unsupported RyzenAdj limit key '$key'."
                }
                $val = [uint32]$rawLimits[$key]
                $limits[$key] = $val
            }
        }

        $flags = @()
        if ($pObj.PSObject.Properties['flags'] -and $null -ne $pObj.flags) {
            foreach ($fl in @($pObj.flags)) {
                $flStr = [string]$fl
                if ($flStr -notin $script:ValidFlags) {
                    throw "Profile '$pName' contains unsupported RyzenAdj flag '$flStr'. Allowed: $($script:ValidFlags -join ', ')."
                }
                $flags += $flStr
            }
        }

        $profiles[$pName] = [pscustomobject]@{
            Name            = $pName
            IntervalSeconds = $interval
            Limits          = $limits
            Flags           = $flags
        }
    }

    return [pscustomobject]@{
        Path            = (Resolve-Path $Path).Path
        RyzenAdjDir     = $ryzenAdjDir
        Mode            = $mode
        MonitorField    = $monitorField
        DcDebounceCount = $dcDebounce
        LogFile         = $logFile
        Ac              = $profiles['ac']
        Battery         = $profiles['battery']
    }
}

function Resolve-RyzenAdjInstall {
    param(
        [string]$RyzenAdjDir = '',
        [switch]$Required
    )

    $candidates = New-Object System.Collections.Generic.List[string]

    if ($RyzenAdjDir) {
        $candidates.Add($RyzenAdjDir)
    }
    if ($env:RYZENADJ_DIR) {
        $candidates.Add($env:RYZENADJ_DIR)
    }

    # Prefer Scoop discovery
    $scoopCmd = Get-Command scoop -ErrorAction SilentlyContinue
    if ($scoopCmd) {
        try {
            $prefix = (& scoop prefix ryzenadj 2>$null | Out-String).Trim()
            if ($prefix -and (Test-Path $prefix)) {
                $candidates.Add($prefix)
            }
        }
        catch {}
    }

    # Check PATH (resolving Scoop shim directories to the real app directory)
    $exeCmd = Get-Command ryzenadj.exe -ErrorAction SilentlyContinue
    if ($exeCmd -and $exeCmd.Source) {
        $exeDir = Split-Path -Parent $exeCmd.Source
        $shimFile = Join-Path $exeDir 'ryzenadj.shim'
        if (Test-Path $shimFile) {
            $shimLine = Get-Content -Path $shimFile -ErrorAction SilentlyContinue | Where-Object { $_ -match '^\s*path\s*=\s*(.+)$' } | Select-Object -First 1
            if ($shimLine -and $shimLine -match '^\s*path\s*=\s*"?([^"]+)"?\s*$') {
                $realExe = $matches[1].Trim()
                if (Test-Path $realExe) {
                    $candidates.Add((Split-Path -Parent $realExe))
                }
            }
        }
        if ((Split-Path -Leaf $exeDir) -eq 'shims') {
            $scoopRoot = Split-Path -Parent $exeDir
            $scoopApp = Join-Path $scoopRoot 'apps\ryzenadj\current'
            if (Test-Path $scoopApp) {
                $candidates.Add($scoopApp)
            }
        }
        $candidates.Add($exeDir)
    }

    # Common Scoop fallbacks
    if ($env:SCOOP) {
        $candidates.Add((Join-Path $env:SCOOP 'apps\ryzenadj\current'))
    }
    if ($env:USERPROFILE) {
        $candidates.Add((Join-Path $env:USERPROFILE 'scoop\apps\ryzenadj\current'))
    }
    $candidates.Add('C:\ProgramData\scoop\apps\ryzenadj\current')

    $seen = @{}
    foreach ($dir in $candidates) {
        if (-not $dir) { continue }
        $norm = $dir.Trim().TrimEnd('\')
        if ($seen.ContainsKey($norm.ToLowerInvariant())) { continue }
        $seen[$norm.ToLowerInvariant()] = $true

        if (-not (Test-Path $norm)) { continue }
        $exe = Join-Path $norm 'ryzenadj.exe'
        $dll = Join-Path $norm 'libryzenadj.dll'
        $sys = Join-Path $norm 'WinRing0x64.sys'

        if ((Test-Path $exe) -or (Test-Path $dll)) {
            return [pscustomobject]@{
                Found           = $true
                Directory       = $norm
                ExePath         = if (Test-Path $exe) { $exe } else { $null }
                DllPath         = if (Test-Path $dll) { $dll } else { $null }
                WinRing0SysPath = if (Test-Path $sys) { $sys } else { $null }
            }
        }
    }

    if ($Required) {
        throw "RyzenAdj installation not found. Install via 'scoop install ryzenadj' or set 'ryzenAdjDir' in config/config.json."
    }

    return [pscustomobject]@{
        Found           = $false
        Directory       = $null
        ExePath         = $null
        DllPath         = $null
        WinRing0SysPath = $null
    }
}

function Initialize-PowerStatusApi {
    if (-not ([System.Management.Automation.PSTypeName]'RyzenAdjGuard.PowerApi').Type) {
        $code = @'
using System;
using System.Runtime.InteropServices;

namespace RyzenAdjGuard {
    public static class PowerApi {
        [StructLayout(LayoutKind.Sequential)]
        public struct SystemPowerStatus {
            public byte ACLineStatus;
            public byte BatteryFlag;
            public byte BatteryLifePercent;
            public byte SystemStatusFlag;
            public int BatteryLifeTime;
            public int BatteryFullLifeTime;
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool GetSystemPowerStatus(out SystemPowerStatus status);
    }
}
'@
        Add-Type -TypeDefinition $code -Language CSharp
    }
}

function Get-SystemAcOnline {
    Initialize-PowerStatusApi
    $status = New-Object RyzenAdjGuard.PowerApi+SystemPowerStatus
    $ok = [RyzenAdjGuard.PowerApi]::GetSystemPowerStatus([ref]$status)
    if (-not $ok) {
        throw "GetSystemPowerStatus failed."
    }
    # ACLineStatus: 0 = Offline (Battery), 1 = Online (AC), 255 = Unknown (treat unknown as AC)
    return ($status.ACLineStatus -ne 0)
}

function Step-PowerProfileState {
    param(
        [Parameter(Mandatory = $true)]
        [int]$CurrentDcStreak,
        [Parameter(Mandatory = $true)]
        [bool]$AcOnline,
        [int]$DebounceThreshold = 2,
        [ValidateSet('ac', 'battery')]
        [string]$PreviousProfile = 'ac'
    )

    if ($DebounceThreshold -lt 1) {
        $DebounceThreshold = 1
    }

    $nextStreak = if ($AcOnline) { 0 } else { $CurrentDcStreak + 1 }
    $activeProfile = if ($nextStreak -ge $DebounceThreshold) { 'battery' } else { 'ac' }

    return [pscustomobject]@{
        AcOnline        = $AcOnline
        NextDcStreak    = $nextStreak
        ActiveProfile   = $activeProfile
        Switched        = ($activeProfile -ne $PreviousProfile)
        DebouncedAcDrop = ((-not $AcOnline) -and ($activeProfile -eq 'ac'))
    }
}

function Initialize-RyzenAdjNativeApi {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RyzenAdjDir
    )

    if (-not (Test-Path (Join-Path $RyzenAdjDir 'libryzenadj.dll'))) {
        throw "libryzenadj.dll not found in '$RyzenAdjDir'."
    }

    # Ensure DLL search path includes RyzenAdjDir
    $pathParts = $env:PATH -split ';'
    if ($pathParts -notcontains $RyzenAdjDir) {
        $env:PATH = "$RyzenAdjDir;$env:PATH"
    }

    # WinRing0 looks for WinRing0x64.sys beside the host executable (powershell.exe / pwsh.exe)
    $srcSys = Join-Path $RyzenAdjDir 'WinRing0x64.sys'
    if (Test-Path $srcSys) {
        try {
            $hostExe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
            $hostDir = Split-Path -Parent $hostExe
            $dstSys = Join-Path $hostDir 'WinRing0x64.sys'
            if (-not (Test-Path $dstSys)) {
                Copy-Item -Path $srcSys -Destination $dstSys -Force -ErrorAction Stop
            }
        }
        catch {
            Write-Warning "Could not stage WinRing0x64.sys next to host executable: $($_.Exception.Message)"
        }
    }

    if (-not ([System.Management.Automation.PSTypeName]'RyzenAdjGuard.NativeApi').Type) {
        $nativeCode = @'
using System;
using System.Runtime.InteropServices;

namespace RyzenAdjGuard {
    public static class NativeApi {
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern IntPtr init_ryzenadj();
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern void cleanup_ryzenadj(IntPtr ry);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int init_table(IntPtr ry);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int refresh_table(IntPtr ry);

        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_stapm_limit(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_fast_limit(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_slow_limit(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_slow_time(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_stapm_time(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_tctl_temp(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_vrm_current(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_vrmsoc_current(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_vrmmax_current(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_vrmsocmax_current(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_psi0_current(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_psi0soc_current(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_max_gfxclk_freq(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_min_gfxclk_freq(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_max_socclk_freq(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_min_socclk_freq(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_max_fclk_freq(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_min_fclk_freq(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_max_vcn(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_min_vcn(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_max_lclk(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_min_lclk(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_prochot_deassertion_ramp(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_apu_skin_temp_limit(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_dgpu_skin_temp_limit(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_apu_slow_limit(IntPtr ry, uint value);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_power_saving(IntPtr ry);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern int set_max_performance(IntPtr ry);

        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern float get_stapm_limit(IntPtr ry);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern float get_fast_limit(IntPtr ry);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern float get_slow_limit(IntPtr ry);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern float get_tctl_temp(IntPtr ry);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern float get_vrm_current(IntPtr ry);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern float get_vrmmax_current(IntPtr ry);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern float get_apu_skin_temp_limit(IntPtr ry);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern float get_dgpu_skin_temp_limit(IntPtr ry);
        [DllImport("libryzenadj.dll", CallingConvention = CallingConvention.Cdecl)] public static extern float get_apu_slow_limit(IntPtr ry);
    }
}
'@
        Add-Type -TypeDefinition $nativeCode -Language CSharp
    }
}

function Invoke-RyzenAdjSetLimit {
    param(
        [Parameter(Mandatory = $true)]
        [IntPtr]$Handle,
        [Parameter(Mandatory = $true)]
        [string]$FieldName,
        [Parameter(Mandatory = $true)]
        [uint32]$Value
    )

    $rc = switch ($FieldName) {
        'stapm_limit'              { [RyzenAdjGuard.NativeApi]::set_stapm_limit($Handle, $Value) }
        'fast_limit'               { [RyzenAdjGuard.NativeApi]::set_fast_limit($Handle, $Value) }
        'slow_limit'               { [RyzenAdjGuard.NativeApi]::set_slow_limit($Handle, $Value) }
        'slow_time'                { [RyzenAdjGuard.NativeApi]::set_slow_time($Handle, $Value) }
        'stapm_time'               { [RyzenAdjGuard.NativeApi]::set_stapm_time($Handle, $Value) }
        'tctl_temp'                { [RyzenAdjGuard.NativeApi]::set_tctl_temp($Handle, $Value) }
        'vrm_current'              { [RyzenAdjGuard.NativeApi]::set_vrm_current($Handle, $Value) }
        'vrmsoc_current'           { [RyzenAdjGuard.NativeApi]::set_vrmsoc_current($Handle, $Value) }
        'vrmmax_current'           { [RyzenAdjGuard.NativeApi]::set_vrmmax_current($Handle, $Value) }
        'vrmsocmax_current'        { [RyzenAdjGuard.NativeApi]::set_vrmsocmax_current($Handle, $Value) }
        'psi0_current'             { [RyzenAdjGuard.NativeApi]::set_psi0_current($Handle, $Value) }
        'psi0soc_current'          { [RyzenAdjGuard.NativeApi]::set_psi0soc_current($Handle, $Value) }
        'max_gfxclk_freq'          { [RyzenAdjGuard.NativeApi]::set_max_gfxclk_freq($Handle, $Value) }
        'min_gfxclk_freq'          { [RyzenAdjGuard.NativeApi]::set_min_gfxclk_freq($Handle, $Value) }
        'max_socclk_freq'          { [RyzenAdjGuard.NativeApi]::set_max_socclk_freq($Handle, $Value) }
        'min_socclk_freq'          { [RyzenAdjGuard.NativeApi]::set_min_socclk_freq($Handle, $Value) }
        'max_fclk_freq'            { [RyzenAdjGuard.NativeApi]::set_max_fclk_freq($Handle, $Value) }
        'min_fclk_freq'            { [RyzenAdjGuard.NativeApi]::set_min_fclk_freq($Handle, $Value) }
        'max_vcn'                  { [RyzenAdjGuard.NativeApi]::set_max_vcn($Handle, $Value) }
        'min_vcn'                  { [RyzenAdjGuard.NativeApi]::set_min_vcn($Handle, $Value) }
        'max_lclk'                 { [RyzenAdjGuard.NativeApi]::set_max_lclk($Handle, $Value) }
        'min_lclk'                 { [RyzenAdjGuard.NativeApi]::set_min_lclk($Handle, $Value) }
        'prochot_deassertion_ramp' { [RyzenAdjGuard.NativeApi]::set_prochot_deassertion_ramp($Handle, $Value) }
        'apu_skin_temp_limit'      { [RyzenAdjGuard.NativeApi]::set_apu_skin_temp_limit($Handle, $Value) }
        'dgpu_skin_temp_limit'     { [RyzenAdjGuard.NativeApi]::set_dgpu_skin_temp_limit($Handle, $Value) }
        'apu_slow_limit'           { [RyzenAdjGuard.NativeApi]::set_apu_slow_limit($Handle, $Value) }
        default                    { throw "Unsupported limit field: $FieldName" }
    }

    return $rc
}

function Invoke-RyzenAdjSetFlag {
    param(
        [Parameter(Mandatory = $true)]
        [IntPtr]$Handle,
        [Parameter(Mandatory = $true)]
        [string]$FlagName
    )

    switch ($FlagName) {
        'power_saving'    { return [RyzenAdjGuard.NativeApi]::set_power_saving($Handle) }
        'max_performance' { return [RyzenAdjGuard.NativeApi]::set_max_performance($Handle) }
        default           { throw "Unsupported flag: $FlagName" }
    }
}

function Get-RyzenAdjNativeField {
    param(
        [Parameter(Mandatory = $true)]
        [IntPtr]$Handle,
        [Parameter(Mandatory = $true)]
        [string]$FieldName
    )

    switch ($FieldName) {
        'stapm_limit'          { return [RyzenAdjGuard.NativeApi]::get_stapm_limit($Handle) }
        'fast_limit'           { return [RyzenAdjGuard.NativeApi]::get_fast_limit($Handle) }
        'slow_limit'           { return [RyzenAdjGuard.NativeApi]::get_slow_limit($Handle) }
        'tctl_temp'            { return [RyzenAdjGuard.NativeApi]::get_tctl_temp($Handle) }
        'vrm_current'          { return [RyzenAdjGuard.NativeApi]::get_vrm_current($Handle) }
        'vrmmax_current'       { return [RyzenAdjGuard.NativeApi]::get_vrmmax_current($Handle) }
        'apu_skin_temp_limit'  { return [RyzenAdjGuard.NativeApi]::get_apu_skin_temp_limit($Handle) }
        'dgpu_skin_temp_limit' { return [RyzenAdjGuard.NativeApi]::get_dgpu_skin_temp_limit($Handle) }
        'apu_slow_limit'       { return [RyzenAdjGuard.NativeApi]::get_apu_slow_limit($Handle) }
        default                { throw "Monitor readback is not supported for field '$FieldName'." }
    }
}

function ConvertFrom-RyzenAdjTable {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$RawText
    )

    $values = [ordered]@{}
    $meta = [ordered]@{
        CpuFamily      = $null
        SmuVersion     = $null
        Version        = $null
        PmTableVersion = $null
    }

    foreach ($line in ($RawText -split "`r?`n")) {
        if ($line -match '^\s*CPU Family:\s*(.+?)\s*$') {
            $meta['CpuFamily'] = $matches[1]
        }
        elseif ($line -match '^\s*SMU BIOS Interface Version:\s*(.+?)\s*$') {
            $meta['SmuVersion'] = $matches[1]
        }
        elseif ($line -match '^\s*Version:\s*(.+?)\s*$') {
            $meta['Version'] = $matches[1]
        }
        elseif ($line -match '^\s*PM Table Version:\s*(.+?)\s*$') {
            $meta['PmTableVersion'] = $matches[1]
        }
        elseif ($line -match '^\|\s*([^|]+?)\s*\|\s*(-?[\d.]+|nan|inf)\s*\|') {
            $k = $matches[1].Trim()
            $vStr = $matches[2].Trim()
            $parsed = 0.0
            if ([double]::TryParse($vStr, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) {
                $values[$k] = $parsed
            }
        }
    }

    return [pscustomobject]@{
        CpuFamily      = $meta['CpuFamily']
        SmuVersion     = $meta['SmuVersion']
        Version        = $meta['Version']
        PmTableVersion = $meta['PmTableVersion']
        Values         = $values
        RawText        = $RawText
    }
}

function Test-SuspectRenoirStaleSample {
    param(
        [Parameter(Mandatory = $true)]
        $Snapshot
    )

    if ($null -eq $Snapshot -or $null -eq $Snapshot.Values -or $Snapshot.Values.Count -eq 0) {
        return $true
    }
    $vals = $Snapshot.Values
    if ($vals.Contains('THM VALUE CORE') -and $vals.Contains('PPT VALUE FAST')) {
        $thmVal = [double]$vals['THM VALUE CORE']
        $fastVal = [double]$vals['PPT VALUE FAST']
        # Observed Renoir quirk: alternating garbage snapshot reports THM ~47-49C and FAST ~3-5W with OEM default limits (100 / 85 or 65)
        if (($thmVal -ge 45.0 -and $thmVal -le 50.0) -and ($fastVal -lt 6.0)) {
            return $true
        }
    }
    return $false
}

function Select-BestSmuSnapshot {
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Snapshots,
        [System.Collections.IDictionary]$ExpectedLimits = $null
    )

    $valid = @($Snapshots | Where-Object { $_ -and $_.Values -and $_.Values.Count -gt 0 })
    if ($valid.Count -eq 0) {
        return [pscustomobject]@{
            Snapshot             = $null
            SuspectAlternateRead = $false
            SampleCount          = $Snapshots.Count
        }
    }

    if ($valid.Count -eq 1) {
        return [pscustomobject]@{
            Snapshot             = $valid[0]
            SuspectAlternateRead = (Test-SuspectRenoirStaleSample -Snapshot $valid[0])
            SampleCount          = $Snapshots.Count
        }
    }

    # Detect physically impossible THM jumps (>15C within back-to-back reads) or limit flips
    $suspectFlag = $false
    $thmVals = @($valid | ForEach-Object { if ($_.Values.Contains('THM VALUE CORE')) { [double]$_.Values['THM VALUE CORE'] } })
    if ($thmVals.Count -ge 2) {
        $spread = (($thmVals | Measure-Object -Maximum).Maximum) - (($thmVals | Measure-Object -Minimum).Minimum)
        if ($spread -ge 15.0) { $suspectFlag = $true }
    }
    $thmLims = @($valid | ForEach-Object { if ($_.Values.Contains('THM LIMIT CORE')) { [double]$_.Values['THM LIMIT CORE'] } } | Select-Object -Unique)
    if ($thmLims.Count -gt 1) { $suspectFlag = $true }

    # Score each candidate: higher is better
    $best = $null
    $bestScore = -999999
    foreach ($snap in $valid) {
        $score = 0
        if (-not (Test-SuspectRenoirStaleSample -Snapshot $snap)) {
            $score += 100
        }
        if ($ExpectedLimits) {
            foreach ($key in $ExpectedLimits.Keys) {
                if ($script:FieldMap.Contains($key)) {
                    $meta = $script:FieldMap[$key]
                    if ($meta.TableKey -and $snap.Values.Contains($meta.TableKey)) {
                        $expectedUnit = [math]::Round([double]$ExpectedLimits[$key] * $meta.Scale, 3)
                        $actualUnit = [double]$snap.Values[$meta.TableKey]
                        if ([math]::Abs($actualUnit - $expectedUnit) -lt 0.5) {
                            $score += 50
                        }
                    }
                }
            }
        }
        if ($snap.Values.Contains('THM VALUE CORE')) {
            $score += [int][math]::Floor([double]$snap.Values['THM VALUE CORE'] / 10.0)
        }
        if ($score -gt $bestScore) {
            $bestScore = $score
            $best = $snap
        }
    }

    return [pscustomobject]@{
        Snapshot             = $best
        SuspectAlternateRead = $suspectFlag
        SampleCount          = $Snapshots.Count
    }
}

function Get-SmuSnapshot {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RyzenAdjExe,
        [int]$Samples = 2,
        [int]$DelayMs = 150,
        [System.Collections.IDictionary]$ExpectedLimits = $null
    )

    if (-not (Test-Path $RyzenAdjExe)) {
        throw "ryzenadj.exe not found at '$RyzenAdjExe'."
    }
    if ($Samples -lt 1) { $Samples = 1 }

    $collected = @()
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $lastExit = 0
    for ($i = 0; $i -lt $Samples; $i++) {
        $raw = (& $RyzenAdjExe -i 2>&1 | Out-String)
        $lastExit = $LASTEXITCODE
        $collected += (ConvertFrom-RyzenAdjTable -RawText $raw)
        if ($i -lt ($Samples - 1) -and $DelayMs -gt 0) {
            Start-Sleep -Milliseconds $DelayMs
        }
    }
    $sw.Stop()

    $picked = Select-BestSmuSnapshot -Snapshots $collected -ExpectedLimits $ExpectedLimits
    return [pscustomobject]@{
        Success              = ($null -ne $picked.Snapshot)
        ExitCode             = $lastExit
        ReadMs               = [math]::Round($sw.Elapsed.TotalMilliseconds / $Samples, 0)
        SuspectAlternateRead = $picked.SuspectAlternateRead
        SampleCount          = $Samples
        CpuFamily            = if ($picked.Snapshot) { $picked.Snapshot.CpuFamily } else { $null }
        SmuVersion           = if ($picked.Snapshot) { $picked.Snapshot.SmuVersion } else { $null }
        Version              = if ($picked.Snapshot) { $picked.Snapshot.Version } else { $null }
        PmTableVersion       = if ($picked.Snapshot) { $picked.Snapshot.PmTableVersion } else { $null }
        Values               = if ($picked.Snapshot) { $picked.Snapshot.Values } else { [ordered]@{} }
        RawText              = if ($picked.Snapshot) { $picked.Snapshot.RawText } else { '' }
    }
}

function Compare-SmuLimitsToConfig {
    param(
        [Parameter(Mandatory = $true)]
        $SmuSnapshot,
        [Parameter(Mandatory = $true)]
        [System.Collections.IDictionary]$TargetLimits
    )

    $rows = @()
    foreach ($field in $TargetLimits.Keys) {
        if (-not $script:FieldMap.Contains($field)) { continue }
        $meta = $script:FieldMap[$field]
        $targetDisplay = [math]::Round([double]$TargetLimits[$field] * $meta.Scale, 3)
        $actual = $null
        $status = 'UNVERIFIABLE'

        if ($meta.TableKey -and $SmuSnapshot -and $SmuSnapshot.Values -and $SmuSnapshot.Values.Contains($meta.TableKey)) {
            $actual = [double]$SmuSnapshot.Values[$meta.TableKey]
            $status = if ([math]::Abs($actual - $targetDisplay) -lt 0.5) { 'OK' } else { 'DRIFT' }
        }

        $rows += [pscustomobject]@{
            Field    = $field
            TableKey = $meta.TableKey
            Target   = $targetDisplay
            Actual   = $actual
            Status   = $status
        }
    }
    return $rows
}

function Get-HardwareSensorSnapshot {
    $namespaces = @('root/LibreHardwareMonitor', 'root/OpenHardwareMonitor')
    foreach ($ns in $namespaces) {
        try {
            $sensors = Get-CimInstance -Namespace $ns -ClassName Sensor -ErrorAction Stop
            if (-not $sensors) { continue }

            $clocks = @($sensors | Where-Object { $_.SensorType -eq 'Clock' -and $_.Name -match '^CPU Core #' -and $null -ne $_.Value } | ForEach-Object { [double]$_.Value })
            $cpuTemp = $sensors | Where-Object { $_.SensorType -eq 'Temperature' -and ($_.Name -eq 'CPU Package' -or $_.Name -eq 'Core (Tctl/Tdie)') } | Select-Object -First 1 -ExpandProperty Value
            $gpuTemp = $sensors | Where-Object { $_.SensorType -eq 'Temperature' -and $_.Name -eq 'GPU Core' } | Select-Object -First 1 -ExpandProperty Value
            $cpuLoad = $sensors | Where-Object { $_.SensorType -eq 'Load' -and $_.Name -eq 'CPU Total' } | Select-Object -First 1 -ExpandProperty Value
            $cpuPkgW = $sensors | Where-Object { $_.SensorType -eq 'Power' -and ($_.Name -eq 'CPU Package' -or $_.Name -eq 'Package') } | Select-Object -First 1 -ExpandProperty Value

            return [pscustomobject]@{
                Source    = $ns
                CpuTemp   = if ($null -ne $cpuTemp) { [math]::Round([double]$cpuTemp, 2) } else { $null }
                GpuTemp   = if ($null -ne $gpuTemp) { [math]::Round([double]$gpuTemp, 2) } else { $null }
                CpuLoad   = if ($null -ne $cpuLoad) { [math]::Round([double]$cpuLoad, 1) } else { $null }
                CpuPkgW   = if ($null -ne $cpuPkgW) { [math]::Round([double]$cpuPkgW, 2) } else { $null }
                ClkMaxMHz = if ($clocks.Count -gt 0) { [math]::Round(($clocks | Measure-Object -Maximum).Maximum, 0) } else { $null }
                ClkAvgMHz = if ($clocks.Count -gt 0) { [math]::Round(($clocks | Measure-Object -Average).Average, 0) } else { $null }
            }
        }
        catch {
            continue
        }
    }

    return [pscustomobject]@{
        Source    = $null
        CpuTemp   = $null
        GpuTemp   = $null
        CpuLoad   = $null
        CpuPkgW   = $null
        ClkMaxMHz = $null
        ClkAvgMHz = $null
    }
}

Export-ModuleMember -Function @(
    'Get-RyzenAdjFieldMap',
    'Get-GuardRepoRoot',
    'Write-GuardLog',
    'Resolve-DefaultConfigPath',
    'Import-GuardConfig',
    'Resolve-RyzenAdjInstall',
    'Get-SystemAcOnline',
    'Step-PowerProfileState',
    'Initialize-RyzenAdjNativeApi',
    'Invoke-RyzenAdjSetLimit',
    'Invoke-RyzenAdjSetFlag',
    'Get-RyzenAdjNativeField',
    'ConvertFrom-RyzenAdjTable',
    'Test-SuspectRenoirStaleSample',
    'Select-BestSmuSnapshot',
    'Get-SmuSnapshot',
    'Compare-SmuLimitsToConfig',
    'Get-HardwareSensorSnapshot'
)
