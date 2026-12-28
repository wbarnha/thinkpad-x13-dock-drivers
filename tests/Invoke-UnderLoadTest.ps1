#requires -Version 5.1
<#
.SYNOPSIS
    Elevated end-to-end "tamper under load" test: recovers the dock GPU if needed, starts FurMark 2
    on it, waits for real GPU load, performs one sabotage step, and records what happens.

.DESCRIPTION
    One UAC prompt does everything: pnputil /restart-device recovery -> FurMark 2 (Vulkan/OpenGL) ->
    load detection via nvidia-smi -> the requested sabotage step -> snapshots at +8 s and +20 s ->
    events -> waits for FurMark to exit (or kills it) -> final state, optional auto-recovery.
    Transcript: <repo>\logs\stress\underload-<timestamp>-<step>.log ; FurMark artifacts in the same-named
    folder.

.PARAMETER Step
    restart-xhci, restart-gpu, disable-enable-gpu, stop-container, remove-scan-gpu, restart-tb-down,
    restart-tb-up, restart-tb-host.

.PARAMETER FurMarkSeconds
    FurMark --max-time value (default 180).

.PARAMETER NoAutoRecover
    Do not run pnputil /restart-device on the GPU at the end if it is not OK.

.EXAMPLE
    # elevated (one UAC prompt):
    .\tests\Invoke-UnderLoadTest.ps1 -Step restart-xhci

.EXAMPLE
    .\tests\Invoke-UnderLoadTest.ps1 -Step restart-tb-down -FurMarkSeconds 120
#>
[CmdletBinding()]
param(
    [ValidateSet('restart-xhci', 'restart-gpu', 'disable-enable-gpu', 'stop-container', 'remove-scan-gpu', 'restart-tb-down', 'restart-tb-up', 'restart-tb-host')]
    [string]$Step = 'restart-xhci',
    [string]$Demo = 'furmark-vk',
    [int]$FurMarkSeconds = 180,
    [switch]$NoAutoRecover,
    [string]$FurMark = 'C:\Program Files\Geeks3D\FurMark2_x64\furmark.exe'
)

$ErrorActionPreference = 'Continue'
$repo = Split-Path -Parent $PSScriptRoot
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$base = Join-Path $repo ("logs\stress\underload-{0}-{1}" -f $stamp, $Step)
New-Item -ItemType Directory -Force -Path $base | Out-Null
$log = Join-Path $base 'transcript.log'
Start-Transcript -Path $log -Force | Out-Null

$Ids = @{
    Gpu    = 'PCI\VEN_10DE&DEV_1C8D&SUBSYS_506717AA&REV_A1\8&274C91CE&1&0008000800E4'
    Xhci   = 'PCI\VEN_8086&DEV_15D4&SUBSYS_111117AA&REV_02\4DD1611098B7D00000'
    TbDown = 'PCI\VEN_8086&DEV_15D3&SUBSYS_111117AA&REV_02\4DD1611098B7D00008'
    TbUp   = 'PCI\VEN_8086&DEV_15D3&SUBSYS_111117AA&REV_02\U4DD1611098B7D00000'
    TbHost = 'PCI\VEN_8086&DEV_15BF&SUBSYS_22AD17AA&REV_01\EE5B3DB86BC9A00000'
    Codec  = 'HDAUDIO\FUNC_01&VEN_10DE&DEV_0080&SUBSYS_17AA5067&REV_1001\9&6030DC1&0&0001'
}
$nvidiaSmi = 'C:\Windows\System32\nvidia-smi.exe'

function Test-GpuOk {
    $g = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_1C8D' } | Select-Object -First 1
    return [bool]($g -and $g.Status -eq 'OK')
}

function Get-Summary {
    $g = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_1C8D' } | Select-Object -First 1
    $x = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match 'VEN_8086&DEV_15D4' } | Select-Object -First 1
    $c = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match 'FUNC_01&VEN_10DE&DEV_0080' } | Select-Object -First 1
    $smi = & $nvidiaSmi --query-gpu=name,temperature.gpu,utilization.gpu,memory.used,pstate --format=csv,noheader 2>&1
    $hda = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\NVHDA' -ErrorAction SilentlyContinue).Start
    $smiText = (($smi | Out-String).Trim() -replace '\s+', ' ')
    if ($smiText.Length -gt 140) { $smiText = $smiText.Substring(0, 140) + '...' }
    return ("gpu={0}/{1} xhci={2}/{3} codec={4}/{5} NVHDA.Start={6} smi=[{7}]" -f $(if ($g) { $g.Status } else { 'Absent' }), $(if ($g) { $g.Problem } else { '' }), $(if ($x) { $x.Status } else { 'Absent' }), $(if ($x) { $x.Problem } else { '' }), $(if ($c) { $c.Status } else { 'Absent' }), $(if ($c) { $c.Problem } else { '' }), $hda, $smiText)
}

function Show-Events {
    param([datetime]$Since, [string]$Title = 'events')
    Write-Host "--- $Title ---"
    $ev = Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $Since } -ErrorAction SilentlyContinue | Where-Object { $_.ProviderName -match 'nhi|nvlddmkm|Kernel-PnP|UserPnp' -and ($_.LevelDisplayName -ne 'Information' -or ($_.ProviderName -eq 'nhi' -and $_.Id -in 9002, 9003, 9007, 9008)) } | Sort-Object TimeCreated
    if (-not $ev) { Write-Host '  none'; return }
    foreach ($e in $ev) { Write-Host ("  {0} | {1} | {2} | {3} | {4}" -f $e.TimeCreated.ToString('HH:mm:ss'), $e.ProviderName, $e.Id, $e.LevelDisplayName, (($e.Message -replace '\s+', ' ').Trim())) }
}

function Get-Util {
    $u = & $nvidiaSmi --query-gpu=utilization.gpu --format=csv,noheader,nounits 2>$null
    $n = 0
    if ($u -and [int]::TryParse(([string]$u).Trim(), [ref]$n)) { return $n }
    return -1
}

function Invoke-GpuRecovery {
    param([int]$MaxAttempts = 3)
    for ($i = 1; $i -le $MaxAttempts; $i++) {
        Write-Host "  RECOVERY attempt $i`: pnputil /restart-device GPU"
        & pnputil.exe /restart-device $Ids.Gpu | ForEach-Object { Write-Host "    $($_.ToString().Trim())" }
        Start-Sleep -Seconds 8
        if ((Test-GpuOk) -and ((Get-Util) -ge 0)) { Write-Host "  RECOVERY OK: $(Get-Summary)"; return $true }
        Write-Host "  after attempt $i`: $(Get-Summary)"
    }
    Write-Host '  RECOVERY FAILED'
    return $false
}

"=== UnderLoadTest $(Get-Date -Format o) step=$Step demo=$Demo maxTime=${FurMarkSeconds}s ==="
Write-Host "start: $(Get-Summary)"

# ---- 1. make sure the GPU is healthy before loading it -----------------------------------------
if (-not ((Test-GpuOk) -and ((Get-Util) -ge 0))) {
    Write-Host 'GPU not healthy at start - recovering first'
    if (-not (Invoke-GpuRecovery 3)) { Write-Host 'ABORT: could not recover GPU before test'; Stop-Transcript | Out-Null; exit 2 }
}

# ---- 2. start FurMark ---------------------------------------------------------------------------
$gpuCsv = Join-Path $base 'furmark-gpudata.csv'
$fmArgs = @(
    '--demo', $Demo, '--width', 1280, '--height', 720, '--gpu-index', 0, '--hpgfx', '1',
    '--max-time', $FurMarkSeconds, '--vsync', '0', '--no-score-box', '--title-bar', '1',
    '--log-gpu-data', '--log-gpu-data-filename', $gpuCsv, '--export-dir', $base,
    '--disable-traces', '--no-dpi-awareness'
)
$fmStart = Get-Date
$proc = Start-Process -FilePath $FurMark -ArgumentList $fmArgs -PassThru -RedirectStandardOutput (Join-Path $base 'furmark-stdout.txt') -RedirectStandardError (Join-Path $base 'furmark-stderr.txt')
if (-not $proc) { Write-Host 'ABORT: FurMark did not start'; Stop-Transcript | Out-Null; exit 3 }
$null = $proc.Handle
Write-Host "FurMark started pid=$($proc.Id) at $($fmStart.ToString('HH:mm:ss'))"

# ---- 3. wait for load -----------------------------------------------------------------------------
$loaded = $false
$loadDeadline = (Get-Date).AddSeconds(60)
while ((Get-Date) -lt $loadDeadline) {
    if ($proc.HasExited) { break }
    $u = Get-Util
    if ($u -ge 80) { $loaded = $true; break }
    Start-Sleep -Seconds 2
}
Write-Host ("load check at {0}: loaded={1} util={2} furmarkExited={3} | {4}" -f (Get-Date -Format 'HH:mm:ss'), $loaded, (Get-Util), $proc.HasExited, (Get-Summary))
if (-not $loaded) {
    Write-Host 'ABORT: FurMark never reached load (GPU not usable or link drop before step)'
    if (-not $proc.HasExited) { try { $proc.Kill() } catch { } }
    Show-Events -Since $fmStart -Title 'events since FurMark start'
    Stop-Transcript | Out-Null
    exit 4
}

# ---- 4. perform the sabotage step -----------------------------------------------------------------
$stepTime = Get-Date
Write-Host "--- STEP $Step @ $($stepTime.ToString('HH:mm:ss')) ---"
switch ($Step) {
    'restart-xhci' { & pnputil.exe /restart-device $Ids.Xhci | ForEach-Object { Write-Host "    $($_.ToString().Trim())" } }
    'restart-gpu' { & pnputil.exe /restart-device $Ids.Gpu | ForEach-Object { Write-Host "    $($_.ToString().Trim())" } }
    'disable-enable-gpu' {
        & pnputil.exe /disable-device $Ids.Gpu | ForEach-Object { Write-Host "    $($_.ToString().Trim())" }
        Start-Sleep -Seconds 4
        Write-Host "  after disable: $(Get-Summary)"
        & pnputil.exe /enable-device $Ids.Gpu | ForEach-Object { Write-Host "    $($_.ToString().Trim())" }
    }
    'stop-container' {
        $svc = Get-Service -Name 'NVDisplay.ContainerLocalSystem' -ErrorAction SilentlyContinue
        Write-Host "  service before: $($svc.Status)"
        Stop-Service -Name 'NVDisplay.ContainerLocalSystem' -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 3
        Write-Host "  service stopped, furmarkExited=$($proc.HasExited), $(Get-Summary)"
        Start-Service -Name 'NVDisplay.ContainerLocalSystem' -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 3
        Write-Host "  service after start: $((Get-Service -Name 'NVDisplay.ContainerLocalSystem' -ErrorAction SilentlyContinue).Status)"
    }
    'remove-scan-gpu' {
        & pnputil.exe /remove-device $Ids.Gpu | ForEach-Object { Write-Host "    $($_.ToString().Trim())" }
        Start-Sleep -Seconds 3
        & pnputil.exe /scan-devices | ForEach-Object { Write-Host "    $($_.ToString().Trim())" }
    }
    'restart-tb-down' { & pnputil.exe /restart-device $Ids.TbDown | ForEach-Object { Write-Host "    $($_.ToString().Trim())" } }
    'restart-tb-up' { & pnputil.exe /restart-device $Ids.TbUp | ForEach-Object { Write-Host "    $($_.ToString().Trim())" } }
    'restart-tb-host' { & pnputil.exe /restart-device $Ids.TbHost | ForEach-Object { Write-Host "    $($_.ToString().Trim())" } }
}
Write-Host "  cmd exit=$LASTEXITCODE"

foreach ($delay in 8, 12) {
    Start-Sleep -Seconds $delay
    Write-Host ("  +{0}s: furmarkExited={1} exitCode={2} | {3}" -f ((Get-Date) - $stepTime).TotalSeconds.ToString('0'), $proc.HasExited, $(if ($proc.HasExited) { $proc.ExitCode } else { '-' }), (Get-Summary))
}
Show-Events -Since $stepTime -Title "events since step ($Step)"

# ---- 5. let FurMark run to its end (or kill) ------------------------------------------------------
if (-not $proc.HasExited) {
    Write-Host "waiting up to $($FurMarkSeconds + 30)s for FurMark to finish..."
    [void]$proc.WaitForExit(($FurMarkSeconds + 30) * 1000)
}
if (-not $proc.HasExited) { Write-Host 'FurMark did not exit in time - killing'; try { $proc.Kill() } catch { } }
Start-Sleep -Seconds 3
$fmExit = $null; try { $fmExit = $proc.ExitCode } catch { }
Write-Host ("FurMark ended at {0}: exited={1} exitCode={2} elapsed={3}s" -f (Get-Date -Format 'HH:mm:ss'), $proc.HasExited, $fmExit, [math]::Round(((Get-Date) - $fmStart).TotalSeconds, 1))
Show-Events -Since $fmStart -Title 'events since FurMark start'
Write-Host "state after workload: $(Get-Summary)"

# ---- 6. optional auto recovery -------------------------------------------------------------------
if (-not (Test-GpuOk)) {
    if ($NoAutoRecover) { Write-Host 'GPU not OK - auto recovery disabled (-NoAutoRecover)' }
    else { [void](Invoke-GpuRecovery 2) }
}
Write-Host "END: $(Get-Summary)"
Write-Host "artifacts: $base"
Stop-Transcript | Out-Null
exit 0
