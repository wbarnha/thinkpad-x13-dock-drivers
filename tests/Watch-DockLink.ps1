#requires -Version 5.1
<#
.SYNOPSIS
    Passive observer for the dock link: samples GPU PnP status + nvidia-smi on an interval and
    records every new nhi / nvlddmkm System event (link drops, RTD3 transitions, Event 14).

.DESCRIPTION
    Does not touch any device. Useful to measure how often the Thunderbolt link drops while idle
    or during a workload and whether Windows ends up in Code 43 or recovers by itself.

.PARAMETER DurationSec
    Observation time in seconds (default 240).

.PARAMETER PollSec
    Poll interval in seconds (default 5).

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Watch-DockLink.ps1 -DurationSec 240
#>
[CmdletBinding()]
param(
    [int]$DurationSec = 240,
    [int]$PollSec = 5,
    [string]$OutDir = ''
)

$ErrorActionPreference = 'SilentlyContinue'
$repo = Split-Path -Parent $PSScriptRoot
if (-not $OutDir) { $OutDir = Join-Path $repo ("logs\stress\watch-{0}" -f (Get-Date -Format 'yyyyMMdd-HHmmss')) }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$log = Join-Path $OutDir 'watch.log'
$csv = Join-Path $OutDir 'samples.csv'
$start = Get-Date
$seen = @{}
Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'nhi', 'nvlddmkm'; StartTime = $start.AddSeconds(-2) } | ForEach-Object { $seen[$_.RecordId] = $true }

function Write-Log { param([string]$Line) $Line | Tee-Object -FilePath $log -Append | Out-Null; Write-Host $Line }

Write-Log ("WATCH start {0}  duration={1}s poll={2}s" -f $start.ToString('o'), $DurationSec, $PollSec)
'sample_ts,gpu_present,gpu_status,gpu_problem,temp_c,util_pct,pstate,sm_mhz' | Set-Content -LiteralPath $csv -Encoding ASCII

$deadline = $start.AddSeconds($DurationSec)
$gpuStates = @{}
while ((Get-Date) -lt $deadline) {
    # new events
    $evs = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'nhi', 'nvlddmkm'; StartTime = $start.AddSeconds(-5) } | Sort-Object TimeCreated
    foreach ($e in $evs) {
        if (-not $seen.ContainsKey($e.RecordId)) {
            $seen[$e.RecordId] = $true
            $face = ($e.Properties | ForEach-Object { [string]$_.Value }) -join ' '
            Write-Log ("EVENT {0} | {1} | {2} | {3} | {4}" -f $e.TimeCreated.ToString('HH:mm:ss'), $e.ProviderName, $e.Id, $e.LevelDisplayName, (($e.Message -replace '\s+', ' ').Trim()))
        }
    }
    # sample
    $g = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_1C8D' } | Select-Object -First 1
    $present = [bool]$g
    $status = if ($g) { [string]$g.Status } else { 'Absent' }
    $problem = if ($g) { [string]$g.Problem } else { '' }
    $smi = & 'C:\Windows\System32\nvidia-smi.exe' --query-gpu=temperature.gpu,utilization.gpu,pstate,clocks.sm --format=csv,noheader,nounits 2>$null
    $parts = @()
    if ($smi) { $parts = ([string]$smi).Trim() -split '\s*,\s*' }
    $row = '{0},{1},{2},{3},{4},{5},{6},{7}' -f (Get-Date -Format 'HH:mm:ss'), $present, $status, $problem, $(if ($parts.Count -ge 4) { $parts[0] }), $(if ($parts.Count -ge 4) { $parts[1] }), $(if ($parts.Count -ge 4) { $parts[2] }), $(if ($parts.Count -ge 4) { $parts[3] })
    Add-Content -LiteralPath $csv -Value $row -Encoding ASCII
    # state transition log
    $key = "$present|$status|$problem"
    if (-not $gpuStates.ContainsKey($key)) { $gpuStates[$key] = $true; Write-Log ("STATE {0} | present={1} status={2} problem={3} smi=[{4}]" -f (Get-Date -Format 'HH:mm:ss'), $present, $status, $problem, ($parts -join ',')) }
    Start-Sleep -Seconds $PollSec
}

# drain events and summarize
$evs = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'nhi', 'nvlddmkm'; StartTime = $start.AddSeconds(-5) } | Sort-Object TimeCreated
$drops = 0; $event14 = 0; $rtd3in = 0; $rtd3out = 0
foreach ($e in $evs) {
    if (-not $seen.ContainsKey($e.RecordId)) { $seen[$e.RecordId] = $true; Write-Log ("EVENT {0} | {1} | {2} | {3}" -f $e.TimeCreated.ToString('HH:mm:ss'), $e.ProviderName, $e.Id, (($e.Message -replace '\s+', ' ').Trim())) }
}
foreach ($e in ($evs | Where-Object { $_.TimeCreated -ge $start })) {
    switch ($e.Id) { 9003 { $drops++ } 9007 { $rtd3in++ } 9008 { $rtd3out++ } 14 { if ($e.ProviderName -eq 'nvlddmkm') { $event14++ } } }
}
$endG = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_1C8D' } | Select-Object -First 1
Write-Log ("WATCH end {0}  link_disconnects(9003)={1} rtd3_enter(9007)={2} rtd3_exit(9008)={3} event14={4} gpu_end={5}/{6}" -f (Get-Date).ToString('HH:mm:ss'), $drops, $rtd3in, $rtd3out, $event14, $(if ($endG) { $endG.Status } else { 'Absent' }), $(if ($endG) { $endG.Problem } else { '' }))
Write-Log ("artifacts: {0}" -f $OutDir)
exit 0
