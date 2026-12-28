#requires -Version 5.1
<#
.SYNOPSIS
    Runs one or more sabotage steps against the dock's devices while a GPU workload is running.

.DESCRIPTION
    Elevated helper for the stress campaign. Performs a single named tamper step and logs the
    state of the dock GPU, xHCI, audio codec, and nvidia-smi after the step. Intended to be
    launched while tests\Invoke-FurMarkStress.ps1 is running in another process, or on an idle dock.

.PARAMETER Step
    One of:
      restart-gpu        pnputil /restart-device on the dock GPU (10DE:1C8D)
      disable-enable-gpu pnputil /disable-device then /enable-device on the dock GPU
      remove-scan-gpu    pnputil /remove-device on the GPU, then pnputil /scan-devices
      restart-xhci       pnputil /restart-device on the dock's Thunderbolt xHCI (8086:15D4)
      restart-tb-down    pnputil /restart-device on the GPU's parent TB downstream switch port
      restart-tb-up      pnputil /restart-device on the dock's TB upstream switch port
      restart-tb-host    pnputil /restart-device on the host Thunderbolt controller (8086:15BF)
      stop-container     stop NVDisplay.ContainerLocalSystem for 8 s, check, then start it
      nvhda-disable      set NVHDA Start=4 (disabled) and restart the audio codec (10DE:0080)
      nvhda-restore      set NVHDA Start=3 (demand) and restart the audio codec
      restart-codec      pnputil /restart-device on the GPU audio codec (10DE:0080)

.PARAMETER LogDir
    Where the transcript goes (default <repo>\logs\stress).

.EXAMPLE
    # elevated:
    .\tests\Invoke-LoadTamper.ps1 -Step restart-tb-down
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('restart-gpu', 'disable-enable-gpu', 'remove-scan-gpu', 'restart-xhci', 'restart-tb-down', 'restart-tb-up', 'restart-tb-host', 'stop-container', 'nvhda-disable', 'nvhda-restore', 'restart-codec', 'status')]
    [string]$Step,
    [string]$LogDir = ''
)

$ErrorActionPreference = 'Continue'
$repo = Split-Path -Parent $PSScriptRoot
if (-not $LogDir) { $LogDir = Join-Path $repo 'logs\stress' }
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$log = Join-Path $LogDir ("tamper-{0}-{1}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'), $Step)
Start-Transcript -Path $log -Force | Out-Null

$Ids = @{
    Gpu   = 'PCI\VEN_10DE&DEV_1C8D&SUBSYS_506717AA&REV_A1\8&274C91CE&1&0008000800E4'
    Xhci  = 'PCI\VEN_8086&DEV_15D4&SUBSYS_111117AA&REV_02\4DD1611098B7D00000'
    TbDown = 'PCI\VEN_8086&DEV_15D3&SUBSYS_111117AA&REV_02\4DD1611098B7D00008'
    TbUp  = 'PCI\VEN_8086&DEV_15D3&SUBSYS_111117AA&REV_02\U4DD1611098B7D00000'
    TbHost = 'PCI\VEN_8086&DEV_15BF&SUBSYS_22AD17AA&REV_01\EE5B3DB86BC9A00000'
    Codec = 'HDAUDIO\FUNC_01&VEN_10DE&DEV_0080&SUBSYS_17AA5067&REV_1001\9&6030DC1&0&0001'
}
$nvidiaSmi = 'C:\Windows\System32\nvidia-smi.exe'

function Show-State {
    param([string]$Label)
    "--- $Label @ $(Get-Date -Format 'HH:mm:ss') ---"
    $nodes = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match 'VEN_10DE&DEV_1C8D|VEN_10DE&DEV_0FB9|FUNC_01&VEN_10DE&DEV_0080|VEN_8086&DEV_15D[34]' }
    foreach ($n in $nodes) {
        $code = ''
        try { $code = ($n | Get-PnpDeviceProperty -KeyName 'DEVPKEY_Device_ProblemCode' -ErrorAction SilentlyContinue).Data } catch { }
        '  {0,-6} {1,-28} {2,-42} code={3}' -f $n.Status, $n.Class, $n.FriendlyName, $code
    }
    if (-not $nodes) { '  (no dock GPU/xHCI/TB nodes present)' }
    $smi = & $nvidiaSmi --query-gpu=name,temperature.gpu,utilization.gpu,memory.used,pstate --format=csv,noheader 2>&1
    "  nvidia-smi: $($smi -join ' | ')"
}

Show-State "before $Step"

switch ($Step) {
    'restart-gpu' {
        & pnputil.exe /restart-device $Ids.Gpu
        "exit=$LASTEXITCODE"
    }
    'disable-enable-gpu' {
        & pnputil.exe /disable-device $Ids.Gpu
        "disable exit=$LASTEXITCODE"
        Start-Sleep -Seconds 4
        Show-State 'after disable'
        & pnputil.exe /enable-device $Ids.Gpu
        "enable exit=$LASTEXITCODE"
    }
    'remove-scan-gpu' {
        & pnputil.exe /remove-device $Ids.Gpu
        "remove exit=$LASTEXITCODE"
        Start-Sleep -Seconds 3
        Show-State 'after remove'
        & pnputil.exe /scan-devices
        "scan exit=$LASTEXITCODE"
    }
    'restart-xhci' {
        & pnputil.exe /restart-device $Ids.Xhci
        "exit=$LASTEXITCODE"
    }
    'restart-tb-down' {
        & pnputil.exe /restart-device $Ids.TbDown
        "exit=$LASTEXITCODE"
    }
    'restart-tb-up' {
        & pnputil.exe /restart-device $Ids.TbUp
        "exit=$LASTEXITCODE"
    }
    'restart-tb-host' {
        & pnputil.exe /restart-device $Ids.TbHost
        "exit=$LASTEXITCODE"
    }
    'stop-container' {
        $svc = Get-Service -Name 'NVDisplay.ContainerLocalSystem' -ErrorAction SilentlyContinue
        "service before: $($svc.Status)"
        Stop-Service -Name 'NVDisplay.ContainerLocalSystem' -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
        $svc = Get-Service -Name 'NVDisplay.ContainerLocalSystem' -ErrorAction SilentlyContinue
        "service after stop: $($svc.Status)"
        Start-Sleep -Seconds 6
        Show-State 'while container stopped'
        Start-Service -Name 'NVDisplay.ContainerLocalSystem' -ErrorAction SilentlyContinue
        $svc = Get-Service -Name 'NVDisplay.ContainerLocalSystem' -ErrorAction SilentlyContinue
        "service after start: $($svc.Status)"
    }
    'nvhda-disable' {
        & sc.exe config NVHDA start= disabled | Out-Null
        "sc config exit=$LASTEXITCODE"
        & pnputil.exe /restart-device $Ids.Codec
        "codec restart exit=$LASTEXITCODE"
    }
    'nvhda-restore' {
        & sc.exe config NVHDA start= demand | Out-Null
        "sc config exit=$LASTEXITCODE"
        & pnputil.exe /restart-device $Ids.Codec
        "codec restart exit=$LASTEXITCODE"
    }
    'restart-codec' {
        & pnputil.exe /restart-device $Ids.Codec
        "exit=$LASTEXITCODE"
    }
    'status' { }
}

Start-Sleep -Seconds 8
Show-State "after $Step (+8s)"
Start-Sleep -Seconds 12
Show-State "after $Step (+20s)"

$ev = Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = (Get-Date).AddSeconds(-40) } | Where-Object { $_.ProviderName -match 'nvlddmkm|nhi|Kernel-PnP|Display|Service Control Manager|UserPnp' -and ($_.LevelDisplayName -ne 'Information' -or $_.ProviderName -match 'nhi|Service Control Manager') } | Sort-Object TimeCreated
"--- events (last 40s) ---"
$ev | ForEach-Object { '  {0} | {1} | {2} | {3} | {4}' -f $_.TimeCreated.ToString('HH:mm:ss'), $_.ProviderName, $_.Id, $_.LevelDisplayName, (($_.Message -replace '\s+', ' ').Trim()) }
"log: $log"
Stop-Transcript | Out-Null
exit 0
