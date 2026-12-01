<#
.SYNOPSIS
    Zero-dependency automated test suite for ryzenadj-guard (PowerShell 5.1 & 7+).
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$modulePath = Join-Path $repoRoot 'src\RyzenAdjGuard.psm1'

$passed = 0
$failed = 0

function Invoke-TestCase {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [Parameter(Mandatory = $true)]
        [scriptblock]$Body
    )

    try {
        & $Body
        Write-Host "[PASS] $Name" -ForegroundColor Green
        $script:passed++
    }
    catch {
        Write-Host "[FAIL] $Name :: $($_.Exception.Message)" -ForegroundColor Red
        $script:failed++
    }
}

function Assert-True {
    param([bool]$Condition, [string]$Message = 'Assertion failed')
    if (-not $Condition) { throw $Message }
}

function Assert-Equal {
    param($Expected, $Actual, [string]$Message = '')
    if ($Expected -ne $Actual) {
        $msg = if ($Message) { "$Message (expected='$Expected', actual='$Actual')" } else { "Expected '$Expected', got '$Actual'" }
        throw $msg
    }
}

Write-Host "Running ryzenadj-guard test suite on PowerShell $($PSVersionTable.PSVersion)..." -ForegroundColor Cyan

# 1. Syntax check across all .ps1 and .psm1 files
Invoke-TestCase 'All PowerShell scripts parse with zero syntax errors' {
    $psFiles = Get-ChildItem -Path $repoRoot -Recurse -Include '*.ps1', '*.psm1' -File
    Assert-True ($psFiles.Count -ge 10) "Expected at least 10 PowerShell files, found $($psFiles.Count)"
    foreach ($f in $psFiles) {
        $tokens = $null
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
        if ($errors -and $errors.Count -gt 0) {
            $errText = ($errors | ForEach-Object { "$($_.Extent.StartLineNumber): $($_.Message)" }) -join '; '
            throw "Syntax error in $($f.Name): $errText"
        }
    }
}

# 2. Pure 7-bit ASCII check on all .ps1 and .psm1 files (Windows PowerShell 5.1 safety)
Invoke-TestCase 'All .ps1 and .psm1 files are strictly 7-bit ASCII' {
    $psFiles = Get-ChildItem -Path $repoRoot -Recurse -Include '*.ps1', '*.psm1' -File
    foreach ($f in $psFiles) {
        $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
        for ($i = 0; $i -lt $bytes.Length; $i++) {
            if ($bytes[$i] -gt 127) {
                throw "Non-ASCII byte (0x$($bytes[$i].ToString('X2'))) found in $($f.Name) at offset $i"
            }
        }
    }
}

# Import module after syntax check
Import-Module $modulePath -Force

# 3. Validate config.example.json and all presets/*.json
Invoke-TestCase 'config.example.json and all presets/*.json pass schema validation' {
    $jsonFiles = @(Get-Item (Join-Path $repoRoot 'config\config.example.json'))
    $jsonFiles += @(Get-ChildItem -Path (Join-Path $repoRoot 'presets') -Filter '*.json' -File)
    Assert-True ($jsonFiles.Count -ge 3) "Expected at least 3 config/preset JSON files"
    foreach ($jf in $jsonFiles) {
        $cfg = Import-GuardConfig -Path $jf.FullName
        Assert-True ($cfg.Mode -in @('blind', 'monitor')) "Invalid mode in $($jf.Name)"
        Assert-True ($cfg.Ac.Limits.Count -gt 0) "AC limits empty in $($jf.Name)"
        Assert-True ($cfg.Battery.Limits.Count -gt 0) "Battery limits empty in $($jf.Name)"
    }
}

# 4. DC-flap debounce state machine tests
Invoke-TestCase 'DC debounce ignores single-sample AC drop and switches on consecutive drops' {
    # Steady AC
    $s1 = Step-PowerProfileState -CurrentDcStreak 0 -AcOnline $true -DebounceThreshold 2 -PreviousProfile 'ac'
    Assert-Equal 0 $s1.NextDcStreak
    Assert-Equal 'ac' $s1.ActiveProfile
    Assert-Equal $false $s1.Switched

    # First transient AC drop -> stays AC, flagged DebouncedAcDrop
    $s2 = Step-PowerProfileState -CurrentDcStreak $s1.NextDcStreak -AcOnline $false -DebounceThreshold 2 -PreviousProfile $s1.ActiveProfile
    Assert-Equal 1 $s2.NextDcStreak
    Assert-Equal 'ac' $s2.ActiveProfile
    Assert-Equal $false $s2.Switched
    Assert-Equal $true $s2.DebouncedAcDrop

    # AC returns -> streak resets to 0, stays AC
    $s3 = Step-PowerProfileState -CurrentDcStreak $s2.NextDcStreak -AcOnline $true -DebounceThreshold 2 -PreviousProfile $s2.ActiveProfile
    Assert-Equal 0 $s3.NextDcStreak
    Assert-Equal 'ac' $s3.ActiveProfile
    Assert-Equal $false $s3.DebouncedAcDrop

    # Two consecutive battery readings -> switches to battery on second
    $s4 = Step-PowerProfileState -CurrentDcStreak 0 -AcOnline $false -DebounceThreshold 2 -PreviousProfile 'ac'
    $s5 = Step-PowerProfileState -CurrentDcStreak $s4.NextDcStreak -AcOnline $false -DebounceThreshold 2 -PreviousProfile $s4.ActiveProfile
    Assert-Equal 2 $s5.NextDcStreak
    Assert-Equal 'battery' $s5.ActiveProfile
    Assert-Equal $true $s5.Switched
    Assert-Equal $false $s5.DebouncedAcDrop

    # AC returns -> immediately switches back to AC
    $s6 = Step-PowerProfileState -CurrentDcStreak $s5.NextDcStreak -AcOnline $true -DebounceThreshold 2 -PreviousProfile $s5.ActiveProfile
    Assert-Equal 0 $s6.NextDcStreak
    Assert-Equal 'ac' $s6.ActiveProfile
    Assert-Equal $true $s6.Switched
}

# 5. SMU table parser + Renoir alternating stale-read filter
Invoke-TestCase 'ConvertFrom-RyzenAdjTable parses ryzenadj -i output accurately' {
    $sample = @'
CPU Family: Renoir
SMU BIOS Interface Version: 17
Version: v0.19.0
PM Table Version: 370003
|        Name         |   Value   |     Parameter      |
|---------------------|-----------|--------------------|
| STAPM LIMIT         |    45.000 | stapm-limit        |
| PPT LIMIT FAST      |    45.000 | fast-limit         |
| PPT VALUE FAST      |    23.368 |                    |
| THM LIMIT CORE      |    80.000 | tctl-temp          |
| THM VALUE CORE      |    76.066 |                    |
'@
    $parsed = ConvertFrom-RyzenAdjTable -RawText $sample
    Assert-Equal 'Renoir' $parsed.CpuFamily
    Assert-Equal 'v0.19.0' $parsed.Version
    Assert-Equal 80.0 $parsed.Values['THM LIMIT CORE']
    Assert-Equal 45.0 $parsed.Values['PPT LIMIT FAST']
    Assert-Equal 76.066 $parsed.Values['THM VALUE CORE']
}

Invoke-TestCase 'Select-BestSmuSnapshot filters alternating Renoir stale/default read' {
    $badRaw = @'
CPU Family: Renoir
| PPT LIMIT FAST      |    85.000 | fast-limit         |
| PPT VALUE FAST      |     4.120 |                    |
| THM LIMIT CORE      |   100.000 | tctl-temp          |
| THM VALUE CORE      |    47.800 |                    |
'@
    $goodRaw = @'
CPU Family: Renoir
| PPT LIMIT FAST      |    45.000 | fast-limit         |
| PPT VALUE FAST      |    28.668 |                    |
| THM LIMIT CORE      |    80.000 | tctl-temp          |
| THM VALUE CORE      |    76.500 |                    |
'@
    $sBad  = ConvertFrom-RyzenAdjTable -RawText $badRaw
    $sGood = ConvertFrom-RyzenAdjTable -RawText $goodRaw
    $picked = Select-BestSmuSnapshot -Snapshots @($sBad, $sGood) -ExpectedLimits @{ tctl_temp = 80; fast_limit = 45000 }
    Assert-True ($null -ne $picked.Snapshot) 'Expected non-null snapshot'
    Assert-Equal $true $picked.SuspectAlternateRead
    Assert-Equal 80.0 $picked.Snapshot.Values['THM LIMIT CORE']
    Assert-Equal 45.0 $picked.Snapshot.Values['PPT LIMIT FAST']
}

# 6. Compare-SmuLimitsToConfig unit test
Invoke-TestCase 'Compare-SmuLimitsToConfig detects OK vs DRIFT correctly' {
    $raw = @'
| PPT LIMIT FAST      |    65.000 | fast-limit         |
| THM LIMIT CORE      |    80.000 | tctl-temp          |
'@
    $snap = ConvertFrom-RyzenAdjTable -RawText $raw
    $diff = Compare-SmuLimitsToConfig -SmuSnapshot $snap -TargetLimits ([ordered]@{ tctl_temp = 80; fast_limit = 45000 })
    $thmRow  = $diff | Where-Object { $_.Field -eq 'tctl_temp' }
    $fastRow = $diff | Where-Object { $_.Field -eq 'fast_limit' }
    Assert-Equal 'OK' $thmRow.Status
    Assert-Equal 'DRIFT' $fastRow.Status
}

# 7. Daemon dry-run smoke test
Invoke-TestCase 'Start-RyzenAdjGuard.ps1 -Once -DryRun exits cleanly' {
    $daemon = Join-Path $repoRoot 'scripts\Start-RyzenAdjGuard.ps1'
    $cfgExample = Join-Path $repoRoot 'config\config.example.json'
    $out = (& $daemon -ConfigPath $cfgExample -Once -DryRun -VerboseLog *>&1 | Out-String)
    Assert-True ($out -match '\[DRY-RUN\]') "Expected [DRY-RUN] output, got: $out"
}

# 8. Privacy / sanitization audit
Invoke-TestCase 'Repository contains no leaked personal paths, hostnames, SIDs, or work emails' {
    $forbidden = @(
        'D:\\Projects\\other\\crash',
        'DESKTOP-H25PBVV',
        'S-1-5-21-',
        'isoftstone\.com',
        'C:\\Users\\v\\'
    )
    $selfName = 'Run-Tests.ps1'
    $allFiles = Get-ChildItem -Path $repoRoot -Recurse -File | Where-Object {
        $_.FullName -notmatch '\\\.git\\' -and $_.Name -ne $selfName
    }
    foreach ($f in $allFiles) {
        $txt = Get-Content -Path $f.FullName -Raw -ErrorAction SilentlyContinue
        if (-not $txt) { continue }
        foreach ($pat in $forbidden) {
            if ($txt -match $pat) {
                throw "Sanitization failure: pattern '$pat' matched in $($f.FullName)"
            }
        }
    }
}

Write-Host ''
Write-Host ("Test Summary: {0} passed, {1} failed" -f $passed, $failed) -ForegroundColor $(if ($failed -eq 0) { 'Green' } else { 'Red' })
if ($failed -gt 0) {
    exit 1
}
