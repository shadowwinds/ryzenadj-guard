<#
.SYNOPSIS
    High-precision scheduling latency probe to test whether periodic SMU writes cause micro-stutter.
.DESCRIPTION
    Runs a tight Stopwatch loop at Highest thread priority under background CPU load, records
    scheduling gaps >= SpikeMs, and tests whether inter-spike intervals cluster around ExpectedIntervalSec.
#>
[CmdletBinding()]
param(
    [int]$Seconds = 30,
    [int]$LoadThreads = 0,
    [double]$SpikeMs = 4.0,
    [double]$ExpectedIntervalSec = 5.0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($LoadThreads -le 0) {
    $LoadThreads = [math]::Max(2, [int][math]::Floor([Environment]::ProcessorCount / 2))
}

$stressBlock = {
    param([int]$DurationSec)
    $x = 1.0000001
    $acc = 0.0
    $end = (Get-Date).AddSeconds($DurationSec)
    while ((Get-Date) -lt $end) {
        for ($i = 0; $i -lt 2000000; $i++) {
            $acc = $acc * $x + 0.5
            $acc = $acc / 1.0000002
        }
    }
    return $acc
}

$jobs = @()
$prevPriority = [System.Threading.Thread]::CurrentThread.Priority

try {
    Write-Host "Starting $LoadThreads load worker(s) + latency probe for $Seconds s (spike threshold >= $SpikeMs ms)..." -ForegroundColor Cyan
    $jobs = @(1..$LoadThreads | ForEach-Object { Start-Job -ScriptBlock $stressBlock -ArgumentList ($Seconds + 4) })
    Start-Sleep -Seconds 3

    [System.Threading.Thread]::CurrentThread.Priority = 'Highest'
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $freq = [double][System.Diagnostics.Stopwatch]::Frequency
    $deltas = New-Object System.Collections.Generic.List[double]
    $stamps = New-Object System.Collections.Generic.List[double]

    $last = $sw.ElapsedTicks
    $endTick = [long]($freq * $Seconds)
    while ($sw.ElapsedTicks -lt $endTick) {
        $now = $sw.ElapsedTicks
        $d = ($now - $last) * 1000.0 / $freq
        $deltas.Add($d)
        $stamps.Add($now / $freq)
        $last = $now
    }
    $sw.Stop()
}
finally {
    [System.Threading.Thread]::CurrentThread.Priority = $prevPriority
    if ($jobs.Count -gt 0) {
        $jobs | Stop-Job -PassThru -ErrorAction SilentlyContinue | Remove-Job -Force -ErrorAction SilentlyContinue
    }
}

$arr = $deltas.ToArray()
$sorted = [double[]]::new($arr.Length)
[Array]::Copy($arr, $sorted, $arr.Length)
[Array]::Sort($sorted)

Write-Host "`n=== Scheduling Latency Statistics ($($arr.Length) iterations) ===" -ForegroundColor Yellow
Write-Host ("  Median : {0:N4} ms" -f $sorted[[int]($sorted.Length * 0.50)])
Write-Host ("  p99    : {0:N3} ms" -f $sorted[[int]($sorted.Length * 0.99)])
Write-Host ("  p99.9  : {0:N3} ms" -f $sorted[[int]($sorted.Length * 0.999)])
Write-Host ("  Max    : {0:N2} ms" -f $sorted[$sorted.Length - 1])

$spikes = @()
for ($i = 0; $i -lt $arr.Length; $i++) {
    if ($arr[$i] -ge $SpikeMs) {
        $spikes += [pscustomobject]@{
            AtSec = [math]::Round($stamps[$i], 3)
            Ms    = [math]::Round($arr[$i], 2)
        }
    }
}

Write-Host "`n=== Latency Spikes (>= $SpikeMs ms): $($spikes.Count) ===" -ForegroundColor Yellow
if ($spikes.Count -eq 0) {
    Write-Host '  Zero spikes observed -> daemon SMU writes caused no detectable system stall.' -ForegroundColor Green
    exit 0
}

$spikes | Select-Object -First 40 | Format-Table -AutoSize

if ($spikes.Count -ge 3) {
    $lowBand = $ExpectedIntervalSec - 0.5
    $highBand = $ExpectedIntervalSec + 0.5
    $gaps = for ($i = 1; $i -lt $spikes.Count; $i++) { [math]::Round($spikes[$i].AtSec - $spikes[$i - 1].AtSec, 3) }
    Write-Host "Inter-spike gaps (s): $($gaps -join ', ')"
    $filtered = @($gaps | Where-Object { $_ -gt 0.2 })
    if ($filtered.Count -ge 2) {
        $sortedGaps = @($filtered | Sort-Object)
        $nearExpected = @($filtered | Where-Object { $_ -ge $lowBand -and $_ -le $highBand }).Count
        Write-Host ("  Median gap                  : {0:N2} s" -f $sortedGaps[[int]($sortedGaps.Count / 2)])
        Write-Host ("  Gaps in [{0:N1}s, {1:N1}s] : {2} / {3}" -f $lowBand, $highBand, $nearExpected, $filtered.Count)
        if (($nearExpected / [math]::Max($filtered.Count, 1)) -ge 0.5) {
            Write-Host "  >>> Periodic spikes align with ${ExpectedIntervalSec}s cadence; daemon SMU write may be causing stalls." -ForegroundColor Red
        }
        else {
            Write-Host "  >>> No ${ExpectedIntervalSec}s periodicity; spikes look like normal OS/GC jitter." -ForegroundColor Green
        }
    }
}
