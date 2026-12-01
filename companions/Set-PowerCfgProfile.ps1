<#
.SYNOPSIS
    Audits or applies safe Windows powercfg AC processor profiles for AMD Ryzen laptops.
.DESCRIPTION
    Guards against known AMD Ryzen mobile powercfg landmines:
      - PROCTHROTTLEMAX must stay 100 (setting 98 or 99 can lock boost clocks down to ~1.7 GHz).
      - PERFBOOSTMODE must stay 2 (Aggressive); setting 4 (Efficient Aggressive) can stall full load at base clock.
      - SYSCOOLPOL stays 1 (Active).
    Uses 'powercfg /qh' so hidden processor attributes (PERFEPP, PERFBOOSTMODE, PERFBOOSTPOL) are visible.
    Note: AMD CPPC on Renoir+ may ignore PROCFREQMAX; use -SkipFreqCap if you prefer SMU-only thermal control.
#>
[CmdletBinding()]
param(
    [ValidateSet('Beast', 'Cool', 'Quiet')]
    [string]$Profile = 'Cool',
    [switch]$ShowCurrent,
    [switch]$SkipFreqCap
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$profiles = @{
    Beast = [ordered]@{
        PERFEPP         = 20
        PERFBOOSTMODE   = 2
        PERFBOOSTPOL    = 70
        PROCFREQMAX     = 3600
        PROCTHROTTLEMAX = 100
        PROCTHROTTLEMIN = 5
        SYSCOOLPOL      = 1
    }
    Cool = [ordered]@{
        PERFEPP         = 30
        PERFBOOSTMODE   = 2
        PERFBOOSTPOL    = 50
        PROCFREQMAX     = 3500
        PROCTHROTTLEMAX = 100
        PROCTHROTTLEMIN = 5
        SYSCOOLPOL      = 1
    }
    Quiet = [ordered]@{
        PERFEPP         = 40
        PERFBOOSTMODE   = 2
        PERFBOOSTPOL    = 30
        PROCFREQMAX     = 3200
        PROCTHROTTLEMAX = 100
        PROCTHROTTLEMIN = 5
        SYSCOOLPOL      = 1
    }
}

$auditAliases = @('PROCTHROTTLEMAX', 'PROCTHROTTLEMIN', 'PERFBOOSTMODE', 'PERFBOOSTPOL', 'PERFEPP', 'PROCFREQMAX', 'SYSCOOLPOL')

function Invoke-PowerCfg {
    param([string[]]$Arguments)
    & powercfg @Arguments | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "powercfg failed: $($Arguments -join ' ')"
    }
}

function Get-ProcessorSettingSnapshot {
    $text = (powercfg /qh SCHEME_CURRENT SUB_PROCESSOR 2>&1 | Out-String -Width 240)
    # Matches English "Power Setting GUID:" and zh-CN "\u7535\u6e90\u8bbe\u7f6e GUID:" using pure ASCII escapes
    $blocks = $text -split '(?m)(?=^\s*(?:Power Setting|\u7535\u6e90\u8bbe\u7f6e)\s+GUID:)'
    $map = @{}

    foreach ($block in $blocks) {
        $aliasMatch = [regex]::Match($block, '(?:GUID Alias|\u0047\u0055\u0049\u0044\s*\u522b\u540d):\s*([A-Z0-9_]+)')
        if (-not $aliasMatch.Success) { continue }
        $alias = $aliasMatch.Groups[1].Value.Trim()

        $acMatch = [regex]::Match($block, '(?:Current AC Power Setting Index|\u5f53\u524d\u4ea4\u6d41\u7535\u6e90\u8bbe\u7f6e\u7d22\u5f15):\s*(0x[0-9a-fA-F]+)')
        $dcMatch = [regex]::Match($block, '(?:Current DC Power Setting Index|\u5f53\u524d\u76f4\u6d41\u7535\u6e90\u8bbe\u7f6e\u7d22\u5f15):\s*(0x[0-9a-fA-F]+)')

        $acVal = if ($acMatch.Success) { [Convert]::ToInt64($acMatch.Groups[1].Value, 16) } else { $null }
        $dcVal = if ($dcMatch.Success) { [Convert]::ToInt64($dcMatch.Groups[1].Value, 16) } else { $null }

        $map[$alias] = [pscustomobject]@{
            Alias = $alias
            AC    = $acVal
            DC    = $dcVal
        }
    }
    return $map
}

if ($ShowCurrent) {
    $snap = Get-ProcessorSettingSnapshot
    Write-Host '=== Current Processor Power Settings (powercfg /qh) ===' -ForegroundColor Cyan
    $rows = foreach ($a in $auditAliases) {
        $entry = if ($snap.ContainsKey($a)) { $snap[$a] } else { $null }
        $note = ''
        if ($entry) {
            if ($a -eq 'PROCTHROTTLEMAX' -and ($entry.AC -eq 98 -or $entry.AC -eq 99)) { $note = 'WARNING: 98/99 landmine (can lock clocks!)' }
            if ($a -eq 'PERFBOOSTMODE' -and $entry.AC -eq 4) { $note = 'WARNING: mode 4 can stall boost at base clock' }
        }
        [pscustomobject]@{
            Alias = $a
            AC    = if ($entry) { $entry.AC } else { '<not found>' }
            DC    = if ($entry) { $entry.DC } else { '<not found>' }
            Note  = $note
        }
    }
    $rows | Format-Table -AutoSize
    exit 0
}

$settings = [ordered]@{}
foreach ($k in $profiles[$Profile].Keys) {
    if ($SkipFreqCap -and $k -eq 'PROCFREQMAX') { continue }
    $settings[$k] = $profiles[$Profile][$k]
}

Write-Host "Applying '$Profile' AC processor profile to SCHEME_CURRENT..." -ForegroundColor Cyan
foreach ($item in $settings.GetEnumerator()) {
    Invoke-PowerCfg -Arguments @('/setacvalueindex', 'SCHEME_CURRENT', 'SUB_PROCESSOR', $item.Key, [string]$item.Value)
}
Invoke-PowerCfg -Arguments @('/setactive', 'SCHEME_CURRENT')

$snapAfter = Get-ProcessorSettingSnapshot
Write-Host "`nReadback (AC):" -ForegroundColor Yellow
$allOk = $true
foreach ($alias in $settings.Keys) {
    $expected = $settings[$alias]
    if (-not $snapAfter.ContainsKey($alias) -or $null -eq $snapAfter[$alias].AC) {
        Write-Host ("  {0,-16} = <not found> (expected {1})" -f $alias, $expected) -ForegroundColor Yellow
        $allOk = $false
    }
    else {
        $actual = $snapAfter[$alias].AC
        $mark = if ($actual -eq $expected) { 'OK' } else { "MISMATCH (expected $expected)" }
        if ($actual -ne $expected) { $allOk = $false }
        Write-Host ("  {0,-16} = {1,-6} {2}" -f $alias, $actual, $mark)
    }
}

Write-Host ''
if ($allOk) {
    Write-Host 'All powercfg AC settings verified.' -ForegroundColor Green
}
else {
    Write-Warning 'One or more settings did not read back as expected.'
}
