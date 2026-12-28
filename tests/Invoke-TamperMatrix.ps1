#requires -Version 5.1
<#
.SYNOPSIS
    Runs a matrix of device/driver sabotage steps against the dock GPU with logging and automatic
    restart-device recovery. Elevated helper for the stress campaign.

.DESCRIPTION
    For each step: perform the sabotage, wait 6 s, snapshot GPU / dock xHCI / audio codec / nvidia-smi,
    and if the GPU is not OK try `pnputil /restart-device` on the GPU (up to 2 attempts). Events
    (nhi, nvlddmkm, Kernel-PnP) logged around each step. Transcript: <repo>\logs\stress\matrix-*.log.
    Does NOT touch host Thunderbolt controller (8086:15BF) or TB bridge ports - use
    Invoke-LoadTamper.ps1 for those high-risk steps.

.PARAMETER Steps
    Subset/order of: stop-container, restart-xhci, nvhda-disable, nvhda-restore, restart-codec,
    restart-gpu, disable-enable-gpu, remove-scan-gpu.

.EXAMPLE
    # elevated:
    .\tests\Invoke-TamperMatrix.ps1
#>
[CmdletBinding()]
param(
    [string[]]$Steps = @('stop-container', 'restart-xhci', 'nvhda-disable', 'nvhda-restore', 'restart-codec', 'restart-gpu', 'disable-enable-gpu', 'remove-scan-gpu'),
    [string]$LogDir = ''
)

$ErrorActionPreference = 'Continue'
$repo = Split-Path -Parent $PSScriptRoot
if (-not $LogDir) { $LogDir = Join-Path $repo 'logs\stress' }
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$log = Join-Path $LogDir ("matrix-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
Start-Transcript -Path $log -Force | Out-Null

$Ids = @{
    Gpu   = 'PCI\VEN_10DE&DEV_1C8D&SUBSYS_506717AA&REV_A1\8&274C91CE&1&0008000800E4'
    Xhci  = 'PCI\VEN_8086&DEV_15D4&SUBSYS_111117AA&REV_02\4DD1611098B7D00000'
    Codec = 'HDAUDIO\FUNC_01&VEN_10DE&DEV_0080&SUBSYS_17AA5067&REV_1001\9&6030DC1&0&0001'
}
$nvidiaSmi = 'C:\Windows\System32\nvidia-smi.exe'

function Get-Summary {
    $g = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_1C8D' } | Select-Object -First 1
    $x = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match 'VEN_8086&DEV_15D4' } | Select-Object -First 1
    $c = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match 'FUNC_01&VEN_10DE&DEV_0080' } | Select-Object -First 1
    $smi = & $nvidiaSmi --query-gpu=name,temperature.gpu,utilization.gpu,memory.used,pstate --format=csv,noheader 2>&1
    $hda = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\NVHDA' -ErrorAction SilentlyContinue).Start
    return ("gpu={0}/{1} xhci={2}/{3} codec={4}/{5} NVHDA.Start={6} smi=[{7}]" -f $(if ($g) { $g.Status } else { 'Absent' }), $(if ($g) { $g.Problem } else { '' }), $(if ($x) { $x.Status } else { 'Absent' }), $(if ($x) { $x.Problem } else { '' }), $(if ($c) { $c.Status } else { 'Absent' }), $(if ($c) { $c.Problem } else { '' }), $hda, (($smi | Out-String).Trim() -replace '\s+', ' '))
}

function Test-GpuOk {
    $g = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_1C8D' } | Select-Object -First 1
    return ($g -and $g.Status -eq 'OK')
}

function Show-Events {
    param([datetime]$Since)
    $ev = Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $Since } -ErrorAction SilentlyContinue | Where-Object { $_.ProviderName -match 'nhi|nvlddmkm|Kernel-PnP' -and ($_.LevelDisplayName -ne 'Information' -or ($_.ProviderName -eq 'nhi' -and $_.Id -in 9002, 9003, 9007, 9008)) } | Sort-Object TimeCreated
    if (-not $ev) { '  events: none'; return }
    foreach ($e in $ev) { '  event {0} | {1} | {2} | {3} | {4}' -f $e.TimeCreated.ToString('HH:mm:ss'), $e.ProviderName, $e.Id, $e.LevelDisplayName, (($e.Message -replace '\s+', ' ').Trim()) }
}

function Invoke-Recovery {
    param([string]$Why)
    for ($i = 1; $i -le 2; $i++) {
        "  RECOVERY ($Why) attempt $i`: pnputil /restart-device GPU"
        & pnputil.exe /restart-device $Ids.Gpu | Out-String | ForEach-Object { "    $($_.Trim())" }
        Start-Sleep -Seconds 8
        if (Test-GpuOk) { "  RECOVERY OK: $(Get-Summary)"; return $true }
    }
    "  RECOVERY FAILED: $(Get-Summary)"
    return $false
}

"=== TamperMatrix $(Get-Date -Format o) ==="
"start: $(Get-Summary)"
if (-not (Test-GpuOk)) {
    "GPU not OK at start - trying recovery first"
    [void](Invoke-Recovery 'startup')
}

foreach ($step in $Steps) {
    $t0 = Get-Date
    "--- STEP $step @ $($t0.ToString('HH:mm:ss')) ---"
    switch ($step) {
        'stop-container' {
            $svc = Get-Service -Name 'NVDisplay.ContainerLocalSystem' -ErrorAction SilentlyContinue
            "  service before: $($svc.Status)"
            Stop-Service -Name 'NVDisplay.ContainerLocalSystem' -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 3
            "  service stopped: $((Get-Service -Name 'NVDisplay.ContainerLocalSystem' -ErrorAction SilentlyContinue).Status)"
            "  during stop: $(Get-Summary)"
            Start-Service -Name 'NVDisplay.ContainerLocalSystem' -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 3
            "  service after start: $((Get-Service -Name 'NVDisplay.ContainerLocalSystem' -ErrorAction SilentlyContinue).Status)"
        }
        'restart-xhci' { & pnputil.exe /restart-device $Ids.Xhci | Out-String | ForEach-Object { "    $($_.Trim())" } }
        'nvhda-disable' {
            & sc.exe config NVHDA start= disabled | Out-Null
            "  sc config NVHDA start= disabled -> exit $LASTEXITCODE"
            & pnputil.exe /restart-device $Ids.Codec | Out-String | ForEach-Object { "    $($_.Trim())" }
        }
        'nvhda-restore' {
            & sc.exe config NVHDA start= demand | Out-Null
            "  sc config NVHDA start= demand -> exit $LASTEXITCODE"
            & pnputil.exe /restart-device $Ids.Codec | Out-String | ForEach-Object { "    $($_.Trim())" }
        }
        'restart-codec' { & pnputil.exe /restart-device $Ids.Codec | Out-String | ForEach-Object { "    $($_.Trim())" } }
        'restart-gpu' { & pnputil.exe /restart-device $Ids.Gpu | Out-String | ForEach-Object { "    $($_.Trim())" } }
        'disable-enable-gpu' {
            & pnputil.exe /disable-device $Ids.Gpu | Out-String | ForEach-Object { "    $($_.Trim())" }
            Start-Sleep -Seconds 4
            "  after disable: $(Get-Summary)"
            & pnputil.exe /enable-device $Ids.Gpu | Out-String | ForEach-Object { "    $($_.Trim())" }
        }
        'remove-scan-gpu' {
            & pnputil.exe /remove-device $Ids.Gpu | Out-String | ForEach-Object { "    $($_.Trim())" }
            Start-Sleep -Seconds 3
            "  after remove: $(Get-Summary)"
            & pnputil.exe /scan-devices | Out-String | ForEach-Object { "    $($_.Trim())" }
        }
        default { "  unknown step $step" }
    }
    Start-Sleep -Seconds 6
    "  +6s:  $(Get-Summary)"
    Start-Sleep -Seconds 8
    "  +14s: $(Get-Summary)"
    Show-Events -Since $t0
    if (-not (Test-GpuOk)) { [void](Invoke-Recovery $step) }
}
"=== TamperMatrix end $(Get-Date -Format o) ==="
"end: $(Get-Summary)"
"log: $log"
Stop-Transcript | Out-Null
exit 0
