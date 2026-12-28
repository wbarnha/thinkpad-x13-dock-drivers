#requires -Version 5.1
<#
.SYNOPSIS
    Runs FurMark 2 on the dock GPU (Vulkan or OpenGL) while polling nvidia-smi and PnP state.

.DESCRIPTION
    Starts Geeks3D FurMark 2 (installed via winget Geeks3D.FurMark.2) against the dock's
    GeForce GTX 1050, records GPU telemetry every PollSec seconds, stops the run if MaxTempC is
    reached, and writes a summary (monitor.csv, summary.txt, furmark stdout/stderr) to OutDir.
    No administrator rights are required.

.PARAMETER DurationSec
    FurMark --max-time value in seconds (default 120).

.PARAMETER Demo
    FurMark demo name: furmark-vk (Vulkan), furmark-gl (OpenGL), furmark-knot-vk, furmark-knot-gl.

.PARAMETER GpuIndex
    --gpu-index value. Per 'furmark --vkinfo' on this machine: 0 = NVIDIA GTX 1050, 1 = Intel UHD.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Invoke-FurMarkStress.ps1 -DurationSec 120
#>
[CmdletBinding()]
param(
    [int]$DurationSec = 120,
    [string]$Demo = 'furmark-vk',
    [int]$Width = 1280,
    [int]$Height = 720,
    [int]$GpuIndex = 0,
    [int]$MaxTempC = 88,
    [int]$PollSec = 2,
    [string]$OutDir = '',
    [string]$FurMark = 'C:\Program Files\Geeks3D\FurMark2_x64\furmark.exe'
)

$ErrorActionPreference = 'SilentlyContinue'
$repo = Split-Path -Parent $PSScriptRoot
if (-not $OutDir) { $OutDir = Join-Path $repo ("logs\stress\furmark-{0}" -f (Get-Date -Format 'yyyyMMdd-HHmmss')) }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$monitorCsv = Join-Path $OutDir 'monitor.csv'
$summaryTxt = Join-Path $OutDir 'summary.txt'
$stdoutLog = Join-Path $OutDir 'furmark-stdout.txt'
$stderrLog = Join-Path $OutDir 'furmark-stderr.txt'
$gpuCsv = Join-Path $OutDir 'furmark-gpudata.csv'

if (-not (Test-Path -LiteralPath $FurMark)) { Write-Host "FurMark not found: $FurMark"; exit 3 }
$nvidiaSmi = 'C:\Windows\System32\nvidia-smi.exe'
$gpuInstance = 'VEN_10DE&DEV_1C8D'

function Get-GpuState {
    $d = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match $gpuInstance } | Select-Object -First 1
    if (-not $d) { return 'Present=False' }
    return ("Status={0} Problem={1}" -f $d.Status, $d.Problem)
}

function Get-Telemetry {
    $line = & $nvidiaSmi --query-gpu=timestamp,temperature.gpu,utilization.gpu,utilization.memory,memory.used,clocks.sm,clocks.mem,pstate --format=csv,noheader,nounits 2>$null
    if ($line) { return ([string]$line).Trim() } else { return '' }
}

$start = Get-Date
$state0 = Get-GpuState
$tele0 = Get-Telemetry
"START $(Get-Date -Format o)  gpu=[$state0]"
"telemetry before: $tele0"

$fmArgs = @(
    '--demo', $Demo,
    '--width', $Width, '--height', $Height,
    '--gpu-index', $GpuIndex,
    '--hpgfx', '1',
    '--max-time', $DurationSec,
    '--vsync', '0',
    '--no-score-box',
    '--title-bar', '1',
    '--log-gpu-data',
    '--log-gpu-data-filename', $gpuCsv,
    '--export-dir', $OutDir,
    '--disable-traces',
    '--no-dpi-awareness'
)
Write-Host ("Launching: `"{0}`" {1}" -f $FurMark, ($fmArgs -join ' '))
$proc = Start-Process -FilePath $FurMark -ArgumentList $fmArgs -PassThru -RedirectStandardOutput $stdoutLog -RedirectStandardError $stderrLog
$null = $proc.Handle   # cache the handle so ExitCode is still readable after the process exits

'ts,temp_c,util_gpu_pct,util_mem_pct,mem_used_mb,sm_clock_mhz,mem_clock_mhz,pstate,gpu_pnp' | Set-Content -LiteralPath $monitorCsv -Encoding ASCII

$peakTemp = 0
$peakUtil = 0
$peakMem = 0
$samples = 0
$killedForTemp = $false
$sawBadState = $false
$deadline = $start.AddSeconds($DurationSec + 60)

while (-not $proc.HasExited) {
    $tele = Get-Telemetry
    $pnp = Get-GpuState
    if ($pnp -notmatch 'Status=OK') { $sawBadState = $true }
    $parts = @()
    if ($tele) { $parts = $tele -split '\s*,\s*' }
    if ($parts.Count -ge 8) {
        $temp = [double]$parts[1]; $ug = [double]$parts[2]; $um = [double]$parts[3]; $mem = [double]$parts[4]
        if ($temp -gt $peakTemp) { $peakTemp = $temp }
        if ($ug -gt $peakUtil) { $peakUtil = $ug }
        if ($mem -gt $peakMem) { $peakMem = $mem }
        $samples++
        ('{0},{1},{2},{3},{4},{5},{6},{7},"{8}"' -f (Get-Date -Format 'HH:mm:ss'), $parts[1], $parts[2], $parts[3], $parts[4], $parts[5], $parts[6], $parts[7], $pnp) | Add-Content -LiteralPath $monitorCsv -Encoding ASCII
        if ($temp -ge $MaxTempC) {
            $killedForTemp = $true
            "MAX TEMP $temp C reached (limit $MaxTempC) - stopping FurMark"
            try { $proc.Kill() } catch { }
            break
        }
    }
    else {
        ('{0},,,,,,,"{1}"' -f (Get-Date -Format 'HH:mm:ss'), $pnp) | Add-Content -LiteralPath $monitorCsv -Encoding ASCII
    }
    if ((Get-Date) -gt $deadline) {
        'HARD TIMEOUT - killing FurMark'
        try { $proc.Kill() } catch { }
        break
    }
    Start-Sleep -Seconds $PollSec
}
try { [void]$proc.WaitForExit(15000) } catch { }
$furmarkExit = $null
try { $furmarkExit = $proc.ExitCode } catch { }
$elapsed = [math]::Round(((Get-Date) - $start).TotalSeconds, 1)
$state1 = Get-GpuState
$tele1 = Get-Telemetry
$events = @()
Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $start.AddSeconds(-2) } | Where-Object { $_.ProviderName -match 'nvlddmkm|nhi|Kernel-PnP|Display' -and ($_.LevelDisplayName -ne 'Information' -or $_.ProviderName -eq 'nhi') } | Sort-Object TimeCreated | ForEach-Object {
    $events += ("{0} | {1} | {2} | {3}" -f $_.TimeCreated.ToString('HH:mm:ss'), $_.ProviderName, $_.Id, (($_.Message -replace '\s+', ' ').Trim()))
}

$lines = @()
$lines += "FurMark stress run"
$lines += "started:        $($start.ToString('o'))"
$lines += "demo:           $Demo  ${Width}x${Height}  gpu-index=$GpuIndex  vsync=0"
$lines += "duration param: ${DurationSec}s; elapsed: ${elapsed}s; exit code: $furmarkExit; killed for temp: $killedForTemp"
$lines += "samples:        $samples"
$lines += "peak temp C:    $peakTemp"
$lines += "peak gpu util:  $peakUtil %"
$lines += "peak mem used:  $peakMem MB"
$lines += "gpu before:     $state0 | $tele0"
$lines += "gpu after:      $state1 | $tele1"
$lines += "saw non-OK PnP during run: $sawBadState"
$lines += "events during run (non-info + nhi): $($events.Count)"
$events | ForEach-Object { $lines += "  $_" }
$lines += "artifacts: $OutDir"
$lines | Set-Content -LiteralPath $summaryTxt -Encoding UTF8
$lines | ForEach-Object { Write-Host $_ }

if ($killedForTemp) { exit 4 }
if ($sawBadState -or $state1 -notmatch 'Status=OK') { exit 2 }
if ($null -ne $furmarkExit -and $furmarkExit -ne 0) { exit 1 }
exit 0
