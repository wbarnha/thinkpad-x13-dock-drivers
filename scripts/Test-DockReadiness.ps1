#requires -Version 5.1
<#
.SYNOPSIS
    Read-only readiness check for the Lenovo Thunderbolt 3 Graphics Dock on this ThinkPad X13 Yoga Gen 1.

.DESCRIPTION
    Collects Thunderbolt host, dock, GPU, audio, DriverStore, and staged-installer state and
    prints a PASS / WARN / FAIL / INFO table plus a one-line verdict. Makes no changes.
    Run as a normal user (no elevation required).

.PARAMETER Root
    Folder holding installers\, extracted\, tools\. Defaults to the parent of this script's folder.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Test-DockReadiness.ps1
#>
[CmdletBinding()]
param(
    [string]$Root = ''
)

if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
$ErrorActionPreference = 'SilentlyContinue'

$InstallerName = '582.78-desktop-win10-win11-64bit-international-dch-whql.exe'
$ExpectedSha256 = 'B1E687CC29392DE4338831FAB23D66B4A331FB2EE0F4CA1E4901D38FD48E8DAE'
$ExpectedSize = 912739352

$checks = New-Object System.Collections.Generic.List[object]
function Add-Check {
    param([string]$Area, [string]$Check, [string]$Status, [string]$Detail)
    $checks.Add([pscustomobject]@{ Area = $Area; Check = $Check; Status = $Status; Detail = $Detail })
}

function Get-DeviceProps {
    param([string]$InstanceId)
    $h = @{}
    foreach ($p in (Get-PnpDeviceProperty -InstanceId $InstanceId -ErrorAction SilentlyContinue)) {
        $h[$p.KeyName] = $p.Data
    }
    return $h
}

# ---------------------------------------------------------------- Host
$os = Get-CimInstance Win32_OperatingSystem
$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
Add-Check 'Host' 'OS' 'INFO' ("{0} {1} build {2}.{3} ({4})" -f $os.Caption, $cv.DisplayVersion, $cv.CurrentBuild, $cv.UBR, $os.OSArchitecture)

$sb = $null
try { $sb = Confirm-SecureBootUEFI } catch { }
if ($null -ne $sb) { Add-Check 'Host' 'Secure Boot' 'INFO' $(if ($sb) { 'Enabled' } else { 'Disabled' }) }

$cs = Get-CimInstance Win32_ComputerSystem
Add-Check 'Host' 'Computer' 'INFO' ("{0} {1} / {2}" -f $cs.Manufacturer, $cs.Model, (Get-CimInstance Win32_ComputerSystemProduct).Version)

$bios = Get-CimInstance Win32_BIOS
$biosDate = ''
if ($bios.ReleaseDate) { $biosDate = $bios.ReleaseDate.ToString('yyyy-MM-dd') }
Add-Check 'Host' 'BIOS' 'INFO' ("{0} ({1})" -f $bios.SMBIOSBIOSVersion, $biosDate)

# ---------------------------------------------------------------- Thunderbolt host
$tb = Get-PnpDevice -Class System | Where-Object { $_.InstanceId -match '^PCI\\VEN_8086&DEV_15BF' } | Select-Object -First 1
if ($tb) {
    $tp = Get-DeviceProps $tb.InstanceId
    $tbStatus = if ($tb.Present -and $tb.Status -eq 'OK') { 'PASS' } else { 'FAIL' }
    Add-Check 'Thunderbolt' 'Host controller 8086:15BF' $tbStatus ("Present={0} Status={1} Problem={2} Driver={3} Inf={4}" -f $tb.Present, $tb.Status, $tb.Problem, $tp['DEVPKEY_Device_DriverVersion'], $tp['DEVPKEY_Device_DriverInfPath'])
}
else {
    Add-Check 'Thunderbolt' 'Host controller 8086:15BF' 'FAIL' 'Intel Thunderbolt controller not found'
}

$nvmEvt = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'nhi'; Id = 9001 } -MaxEvents 1
if ($nvmEvt -and $nvmEvt.Message -match 'Driver version:\s*([\d\.]+)\s+NVM version:\s*([\d:]+)') {
    Add-Check 'Thunderbolt' 'Host controller driver / NVM' 'INFO' ("driver {0}, host NVM {1} (last init {2})" -f $Matches[1], $Matches[2], $nvmEvt.TimeCreated)
}

foreach ($svcName in @('TbtHostControllerService', 'TbtP2pShortcutService')) {
    $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
    if ($svc) {
        Add-Check 'Thunderbolt' "Service $svcName" $(if ($svc.Status -eq 'Running') { 'PASS' } else { 'WARN' }) ("{0} / {1}" -f $svc.Status, $svc.StartType)
    }
    else {
        Add-Check 'Thunderbolt' "Service $svcName" 'WARN' 'Service not found'
    }
}

$tbApp = Get-AppxPackage -Name 'AppUp.ThunderboltControlCenter'
Add-Check 'Thunderbolt' 'Thunderbolt Control Center app' $(if ($tbApp) { 'PASS' } else { 'WARN' }) $(if ($tbApp) { $tbApp.Version.ToString() } else { 'not installed' })

$dockEvt = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'nhi'; Id = 9002 } -MaxEvents 1
if ($dockEvt) {
    Add-Check 'Thunderbolt' 'Last dock connect event' 'INFO' ("{0}: {1}" -f $dockEvt.TimeCreated, ($dockEvt.Message -replace '\s+', ' '))
}

# ---------------------------------------------------------------- Dock USB / Ethernet / audio presence
$dockUsb = @(Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match 'VID_17EF&PID_306[0-9]|VID_17EF&PID_102[0-9]' })
Add-Check 'Dock' 'Dock USB devices present' $(if ($dockUsb.Count -gt 0) { 'PASS' } else { 'INFO' }) ("{0} present Vid_17EF dock node(s)" -f $dockUsb.Count)

$dockXhci = Get-PnpDevice | Where-Object { $_.InstanceId -match '^PCI\\VEN_8086&DEV_15D4' } | Select-Object -First 1
if ($dockXhci) {
    $xp = Get-DeviceProps $dockXhci.InstanceId
    Add-Check 'Dock' 'Dock Thunderbolt USB controller 8086:15D4' $(if ($dockXhci.Present -and $dockXhci.Status -eq 'OK') { 'PASS' } elseif ($dockXhci.Present) { 'FAIL' } else { 'INFO' }) ("Present={0} Status={1} Problem={2} Driver={3} ({4})" -f $dockXhci.Present, $dockXhci.Status, $dockXhci.Problem, $xp['DEVPKEY_Device_DriverVersion'], $xp['DEVPKEY_Device_DriverInfPath'])
}

$eth = Get-PnpDevice | Where-Object { $_.InstanceId -match 'VID_17EF&PID_3065' } | Select-Object -First 1
if ($eth) {
    $ep = Get-DeviceProps $eth.InstanceId
    Add-Check 'Dock' 'Dock Ethernet (17EF:3065)' $(if ($eth.Present -and $eth.Status -eq 'OK') { 'PASS' } else { 'INFO' }) ("Present={0} Status={1} Driver={2} ({3})" -f $eth.Present, $eth.Status, $ep['DEVPKEY_Device_DriverVersion'], $ep['DEVPKEY_Device_DriverInfPath'])
}

$usbAudio = Get-PnpDevice | Where-Object { $_.InstanceId -match 'VID_17EF&PID_3064&MI_00' } | Select-Object -First 1
if ($usbAudio) {
    $ap = Get-DeviceProps $usbAudio.InstanceId
    Add-Check 'Dock' 'Dock 3.5mm USB audio (17EF:3064)' $(if ($usbAudio.Present -and $usbAudio.Status -eq 'OK') { 'PASS' } else { 'INFO' }) ("Present={0} Status={1} Driver={2} ({3})" -f $usbAudio.Present, $usbAudio.Status, $ap['DEVPKEY_Device_DriverVersion'], $ap['DEVPKEY_Device_DriverInfPath'])
}

# ---------------------------------------------------------------- NVIDIA GPU (dock) node
$gpu = Get-PnpDevice | Where-Object { $_.InstanceId -match '^PCI\\VEN_10DE&DEV_1C8D' } | Select-Object -First 1
$gpuPresent = $false
$gpuIsNvidia = $false
$gpuNvidiaProblem = $false
if ($gpu) {
    $gp = Get-DeviceProps $gpu.InstanceId
    $provider = [string]$gp['DEVPKEY_Device_DriverProvider']
    $gpuPresent = [bool]$gpu.Present
    $gpuIsNvidia = $gpuPresent -and ($provider -match 'NVIDIA') -and ($gp['DEVPKEY_Device_ProblemCode'] -eq 0)
    $gpuNvidiaProblem = $gpuPresent -and ($provider -match 'NVIDIA') -and ($gp['DEVPKEY_Device_ProblemCode'] -ne 0)
    if ($gpuPresent) {
        $status = if ($gpuIsNvidia) { 'PASS' } else { 'FAIL' }
    }
    else {
        $status = 'INFO'
    }
    Add-Check 'GPU' 'Dock GPU 10DE:1C8D (GTX 1050)' $status ("Present={0} Status={1} Problem={2} Desc='{3}' Provider='{4}' Version={5} Inf={6}" -f $gpu.Present, $gpu.Status, $gpu.Problem, $gp['DEVPKEY_Device_DriverDesc'], $provider, $gp['DEVPKEY_Device_DriverVersion'], $gp['DEVPKEY_Device_DriverInfPath'])
}
else {
    Add-Check 'GPU' 'Dock GPU 10DE:1C8D (GTX 1050)' 'INFO' 'No device node yet (dock has never been attached, or node was removed)'
}

$codec = Get-PnpDevice | Where-Object { $_.InstanceId -match '^HDAUDIO\\FUNC_01&VEN_10DE&DEV_0080' } | Select-Object -First 1
if ($codec) {
    $cp = Get-DeviceProps $codec.InstanceId
    $codecOk = $codec.Present -and ([string]$cp['DEVPKEY_Device_DriverProvider'] -match 'NVIDIA')
    $status = if (-not $codec.Present) { 'INFO' } elseif ($codecOk) { 'PASS' } else { 'WARN' }
    Add-Check 'GPU' 'Dock GPU HDMI/DP audio codec 10DE:0080' $status ("Present={0} Desc='{1}' Provider='{2}' Version={3} Inf={4}" -f $codec.Present, $cp['DEVPKEY_Device_DriverDesc'], $cp['DEVPKEY_Device_DriverProvider'], $cp['DEVPKEY_Device_DriverVersion'], $cp['DEVPKEY_Device_DriverInfPath'])
}

# ---------------------------------------------------------------- Video controllers and displays
$vc = @(Get-CimInstance Win32_VideoController)
foreach ($v in $vc) {
    $status = if ($v.Name -match 'Basic Display') { 'WARN' } else { 'INFO' }
    Add-Check 'Display' 'Video controller' $status ("{0} | driver {1} | {2}" -f $v.Name, $v.DriverVersion, $v.PNPDeviceID)
}
if ($vc.Count -ge 2) { Add-Check 'Display' 'Two display adapters enumerated' 'PASS' ("{0} adapters" -f $vc.Count) }
$screens = @(Get-CimInstance Win32_DesktopMonitor -ErrorAction SilentlyContinue)
Add-Check 'Display' 'Monitors' 'INFO' ("{0} desktop monitor node(s); {1} active video controller(s)" -f $screens.Count, $vc.Count)

# ---------------------------------------------------------------- DriverStore: NVIDIA packages
$pnpText = (& pnputil.exe /enum-drivers 2>$null) -join "`n"
$publishedBlocks = $pnpText -split "(?m)^Published Name:\s*"
$nvPkgs = @()
foreach ($b in $publishedBlocks) {
    if ($b -match '(?m)^Original Name:\s*(\S+)') {
        $orig = $Matches[1]
        if ($orig -match '^(nvlti|nv_dispi|nvami|nvaci|nvhda)\.inf$') {
            $ver = ''
            if ($b -match '(?m)^Driver Version:\s*(.+?)\s*$') { $ver = $Matches[1] }
            $nvPkgs += ("{0} ({1})" -f $orig, $ver)
        }
    }
}
$stagedDisplay = [bool]($nvPkgs | Where-Object { $_ -match '^nvlti\.inf' })
$stagedAudio = [bool]($nvPkgs | Where-Object { $_ -match '^nvhda\.inf' })
if ($stagedDisplay) {
    Add-Check 'DriverStore' 'NVIDIA display INF staged (nvlti.inf)' 'PASS' (($nvPkgs | Where-Object { $_ -match '^nvlti\.inf' }) -join '; ')
}
else {
    Add-Check 'DriverStore' 'NVIDIA display INF staged (nvlti.inf)' 'FAIL' 'Not in DriverStore - GPU will fall back to Microsoft Basic Display Adapter'
}
Add-Check 'DriverStore' 'NVIDIA HD audio INF staged (nvhda.inf)' $(if ($stagedAudio) { 'PASS' } else { 'WARN' }) ($(if ($stagedAudio) { ($nvPkgs | Where-Object { $_ -match '^nvhda\.inf' }) -join '; ' } else { 'Not staged yet' }))

$nvSvc = Get-CimInstance Win32_Service | Where-Object { $_.Name -match 'NVDisplay\.ContainerLocalSystem|NvContainerLocalSystem' }
if ($nvSvc) {
    foreach ($s in $nvSvc) { Add-Check 'DriverStore' "Service $($s.Name)" $(if ($s.State -eq 'Running') { 'PASS' } else { 'WARN' }) ("{0} / {1}" -f $s.State, $s.StartMode) }
}
else {
    Add-Check 'DriverStore' 'NVIDIA container service' 'INFO' 'Not present (expected until the NVIDIA display driver is installed)'
}
$nvhdaKey = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\NVHDA' -ErrorAction SilentlyContinue
if ($nvhdaKey) {
    Add-Check 'DriverStore' 'Driver service NVHDA (registry)' $(if ($nvhdaKey.Start -eq 4) { 'WARN' } else { 'INFO' }) ("Start={0} (4=disabled, 3=demand) ImagePath={1}" -f $nvhdaKey.Start, $nvhdaKey.ImagePath)
}

# ---------------------------------------------------------------- Staged NVIDIA installer
$installer = Join-Path $Root (Join-Path 'installers' $InstallerName)
if (Test-Path -LiteralPath $installer) {
    $fi = Get-Item -LiteralPath $installer
    $hash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash
    $sig = Get-AuthenticodeSignature -LiteralPath $installer
    $ok = ($fi.Length -eq $ExpectedSize) -and ($hash -eq $ExpectedSha256) -and ($sig.Status -eq 'Valid') -and ($sig.SignerCertificate.Subject -match 'NVIDIA Corporation')
    Add-Check 'Installer' 'NVIDIA 582.78 installer' $(if ($ok) { 'PASS' } else { 'FAIL' }) ("size={0} sha256={1} sig={2} signer={3}" -f $fi.Length, $hash.Substring(0, 16) + '...', $sig.Status, $sig.SignerCertificate.Subject)
}
else {
    Add-Check 'Installer' 'NVIDIA 582.78 installer' 'FAIL' ("Missing: {0}" -f $installer)
}

# ---------------------------------------------------------------- Lenovo dock software (informational)
$uninstall = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue
foreach ($n in @('Lenovo Thunderbolt Graphics Dock Ethernet', 'Lenovo Thunderbolt 3 Graphics Dock USB Audio Driver')) {
    $hit = $uninstall | Where-Object { $_.DisplayName -eq $n } | Select-Object -First 1
    if ($hit) {
        Add-Check 'Dock' $n 'PASS' "installed $($hit.DisplayVersion)"
    }
    elseif ($n -match 'USB Audio') {
        Add-Check 'Dock' $n 'INFO' 'not installed (expected: 2017 Realtek driver removed; jack uses inbox wdma_usb/usbaudio)'
    }
    else {
        Add-Check 'Dock' $n 'WARN' 'not found in uninstall registry'
    }
}
$old = $uninstall | Where-Object { $_.DisplayName -eq 'Lenovo Thunderbolt 3 Graphics Dock Driver' }
Add-Check 'Dock' 'Lenovo Graphics Dock V100044 package' 'INFO' ("{0} entry(ies); keep its metadata + Realtek pieces, do not re-run its bundled 2017 NVIDIA driver" -f @($old).Count)

# ---------------------------------------------------------------- Output
foreach ($c in $checks) {
    '{0,-4} [{1}] {2}: {3}' -f $c.Status, $c.Area, $c.Check, $c.Detail
}

# ---------------------------------------------------------------- Verdict
$xhciBad = $dockXhci -and $dockXhci.Present -and ($dockXhci.Status -ne 'OK')
if ($gpuPresent -and $gpuIsNvidia -and -not $xhciBad) {
    $verdict = 'READY: dock GPU is present and working on the NVIDIA driver. Run nvidia-smi and plug a monitor into the dock to confirm.'
}
elseif ($gpuPresent -and $gpuIsNvidia -and $xhciBad) {
    $verdict = 'PARTIAL: GPU is working on NVIDIA, but the dock USB controller (8086:15D4) has a problem - dock USB/Ethernet/3.5mm audio will not work. Reboot with the dock attached, or unplug/replug.'
}
elseif ($gpuNvidiaProblem) {
    $verdict = ("ACTION: GPU is bound to NVIDIA {0} but has problem code {1} ({2}). Reboot with the dock attached (recommended); if it persists, run Install-DockGpuDriver.ps1 -Force elevated." -f $gp['DEVPKEY_Device_DriverVersion'], $gp['DEVPKEY_Device_ProblemCode'], $gpu.Problem)
}
elseif ($gpuPresent) {
    $verdict = 'ACTION: dock GPU is present but not on the NVIDIA driver (Basic Display). Run Install-DockGpuDriver.ps1 elevated (dock attached).'
}
elseif ($stagedDisplay) {
    $verdict = 'STAGED: NVIDIA 582.78 is staged in DriverStore. Plug in the dock (and authorize it in Thunderbolt Control Center if prompted); Windows should bind it automatically. Re-run this check afterwards.'
}
else {
    $verdict = 'ACTION: dock not connected and NVIDIA driver not staged. Either connect the dock and run Install-DockGpuDriver.ps1 elevated, or run Install-DockGpuDriver.ps1 -StageOnly elevated to pre-stage it now.'
}
""
"VERDICT: $verdict"
exit 0
