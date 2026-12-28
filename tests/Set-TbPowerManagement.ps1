#requires -Version 5.1
<#
.SYNOPSIS
    Toggles "Allow the computer to turn off this device to save power" (runtime D3 / RTD3) for the
    host Thunderbolt controller (8086:15BF) and the dock's Thunderbolt xHCI (8086:15D4).

.DESCRIPTION
    Uses the root\wmi MSPower_DeviceEnable WMI class (the same setting as the Device Manager
    Power Management tab). Must be run elevated. Logs to <repo>\logs\stress\pm-<timestamp>.log.

.PARAMETER Action
    Disable, Enable, or Status (read-only).

.EXAMPLE
    # elevated:
    .\tests\Set-TbPowerManagement.ps1 -Action Disable
#>
[CmdletBinding()]
param(
    [ValidateSet('Disable', 'Enable', 'Status')]
    [string]$Action = 'Status',
    [ValidateSet('Both', 'Host', 'Xhci')]
    [string]$Target = 'Both',
    [string]$LogDir = ''
)

$ErrorActionPreference = 'Continue'
$repo = Split-Path -Parent $PSScriptRoot
if (-not $LogDir) { $LogDir = Join-Path $repo 'logs\stress' }
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$log = Join-Path $LogDir ("pm-{0}-{1}-{2}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'), $Action.ToLower(), $Target.ToLower())
Start-Transcript -Path $log -Force | Out-Null

$targets = switch ($Target) {
    'Host' { @('VEN_8086&DEV_15BF') }
    'Xhci' { @('VEN_8086&DEV_15D4') }
    default { @('VEN_8086&DEV_15BF', 'VEN_8086&DEV_15D4') }
}
$items = Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable | Where-Object { $n = $_.InstanceName; ($targets | Where-Object { $n -match $_ }) }
"action: $Action  target: $Target  @ $(Get-Date -Format 'HH:mm:ss')"
foreach ($it in $items) {
    if ($Action -eq 'Status') {
        '  {0}  Enable={1} Active={2}' -f $it.InstanceName, $it.Enable, $it.Active
        continue
    }
    $desired = ($Action -eq 'Enable')
    "  before: $($it.InstanceName) Enable=$($it.Enable)"
    try {
        $it.Enable = $desired
        Set-CimInstance -InputObject $it -ErrorAction Stop
    }
    catch {
        "  Set-CimInstance failed: $($_.Exception.Message)"
    }
    Start-Sleep -Milliseconds 300
    $now = Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable | Where-Object { $_.InstanceName -eq $it.InstanceName }
    "  after:  $($now.InstanceName) Enable=$($now.Enable)"
}
"log: $log"
Stop-Transcript | Out-Null
exit 0
