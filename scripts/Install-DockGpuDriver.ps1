#requires -Version 5.1
<#
.SYNOPSIS
    Installs (or pre-stages) the NVIDIA 582.78 driver for the Lenovo Thunderbolt 3 Graphics Dock GPU
    (GeForce GTX 1050, PCI\VEN_10DE&DEV_1C8D&SUBSYS_506717AA) on this ThinkPad X13 Yoga Gen 1.

.DESCRIPTION
    Two modes:

    1) Default (dock connected):
       Verifies the staged official NVIDIA installer (size, SHA256, Authenticode), then runs it
       silently with a clean install ("-s -clean -noreboot"). Re-checks that the dock GPU is bound
       to the NVIDIA driver and that the NVIDIA HD audio service is not left disabled.

    2) -StageOnly (dock not connected):
       Extracts the NVIDIA package and adds only the two INFs this dock needs to the DriverStore:
           Display.Driver\nvlti.inf   (exact match for 10DE:1C8D subsys 17AA:5067 -> "NVIDIA GeForce GTX 1050")
           HDAudio\nvhda.inf          (GPU HDMI/DP audio codec 10DE:0080)
       Windows then binds the driver by Plug and Play when the dock is attached. nv_dispi.inf is
       NOT staged because it does not contain this mobile GPU's hardware ID.

    Must be run elevated. Writes a transcript to <Root>\logs\install-<timestamp>.log.
    Exit codes: 0 = success/ready, 1 = install attempted but GPU not bound, 2 = dock not connected
    (use -StageOnly or attach the dock), 5 = not elevated, other = unexpected error.

.PARAMETER StageOnly
    Do not run the NVIDIA installer; only stage nvlti.inf and nvhda.inf into the DriverStore.

.PARAMETER Force
    Run the NVIDIA installer even if the dock GPU is already bound to the NVIDIA driver.

.PARAMETER NoClean
    Omit "-clean" from the NVIDIA installer arguments (keeps existing driver profiles/settings).

.PARAMETER Root
    Folder holding installers\, extracted\, tools\, logs\. Defaults to the parent of this script's folder.

.EXAMPLE
    # Pre-stage now without the dock attached (elevated PowerShell):
    .\Install-DockGpuDriver.ps1 -StageOnly

.EXAMPLE
    # Dock attached, install/repair now (elevated PowerShell):
    .\Install-DockGpuDriver.ps1
#>
[CmdletBinding()]
param(
    [switch]$StageOnly,
    [switch]$Force,
    [switch]$NoClean,
    [string]$Root = ''
)

$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }

$InstallerName = '582.78-desktop-win10-win11-64bit-international-dch-whql.exe'
$ExpectedSha256 = 'B1E687CC29392DE4338831FAB23D66B4A331FB2EE0F4CA1E4901D38FD48E8DAE'
$ExpectedSize = 912739352
$Installer = Join-Path $Root (Join-Path 'installers' $InstallerName)
$ExtractDir = Join-Path $Root 'extracted\582.78'
$SevenZip = Join-Path $Root 'tools\7zr.exe'
$LogDir = Join-Path $Root 'logs'
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$logPath = Join-Path $LogDir ("install-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-DeviceProps {
    param([string]$InstanceId)
    $h = @{}
    foreach ($p in (Get-PnpDeviceProperty -InstanceId $InstanceId -ErrorAction SilentlyContinue)) {
        $h[$p.KeyName] = $p.Data
    }
    return $h
}

function Get-GpuNode {
    param([switch]$PresentOnly)
    if ($PresentOnly) {
        return Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match '^PCI\\VEN_10DE&DEV_1C8D' } | Select-Object -First 1
    }
    return Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match '^PCI\\VEN_10DE&DEV_1C8D' } | Select-Object -First 1
}

function Get-GpuSummary {
    param($Node)
    if (-not $Node) { return 'no GPU node' }
    $p = Get-DeviceProps $Node.InstanceId
    return ("Present={0} Status={1} Problem={2} Desc='{3}' Provider='{4}' Version={5} Inf={6}" -f $Node.Present, $Node.Status, $Node.Problem, $p['DEVPKEY_Device_DriverDesc'], $p['DEVPKEY_Device_DriverProvider'], $p['DEVPKEY_Device_DriverVersion'], $p['DEVPKEY_Device_DriverInfPath'])
}

function Test-NvidiaBound {
    param($Node)
    if (-not $Node -or -not $Node.Present) { return $false }
    $p = Get-DeviceProps $Node.InstanceId
    return (([string]$p['DEVPKEY_Device_DriverProvider']) -match 'NVIDIA') -and ($p['DEVPKEY_Device_ProblemCode'] -eq 0)
}

function Get-StagedNvidiaInfs {
    $text = (& pnputil.exe /enum-drivers 2>$null) -join "`n"
    $result = @()
    foreach ($b in ($text -split "(?m)^Published Name:\s*")) {
        if ($b -match '(?m)^Original Name:\s*(\S+)') {
            $orig = $Matches[1].ToLowerInvariant()
            if ($orig -match '^(nvlti|nvhda)\.inf$') { $result += $orig }
        }
    }
    return $result
}

try {
    Start-Transcript -Path $logPath -Force | Out-Null
    "=== Install-DockGpuDriver.ps1 $(Get-Date -Format o) ==="
    "Root: $Root"
    "Mode: $(if ($StageOnly) { 'StageOnly' } else { 'Install' })  Force=$Force  NoClean=$NoClean"

    if (-not (Test-Admin)) {
        Write-Host 'ERROR: This script must run elevated (Administrator). Right-click PowerShell -> Run as administrator and retry.' -ForegroundColor Red
        exit 5
    }

    # ---- 1. Verify the official installer ------------------------------------------------------
    if (-not (Test-Path -LiteralPath $Installer)) { throw "Installer not found: $Installer" }
    $fi = Get-Item -LiteralPath $Installer
    if ($fi.Length -ne $ExpectedSize) { throw "Installer size mismatch: $($fi.Length) bytes, expected $ExpectedSize" }
    $hash = (Get-FileHash -LiteralPath $Installer -Algorithm SHA256).Hash
    if ($hash -ne $ExpectedSha256) { throw "Installer SHA256 mismatch: $hash" }
    $sig = Get-AuthenticodeSignature -LiteralPath $Installer
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'NVIDIA Corporation') {
        throw "Installer signature check failed: $($sig.Status) / $($sig.SignerCertificate.Subject)"
    }
    Write-Host "Installer verified: NVIDIA 582.78, $($fi.Length) bytes, SHA256 OK, signature valid." -ForegroundColor Green

    $gpuPresentNode = Get-GpuNode -PresentOnly
    $gpuPresent = [bool]$gpuPresentNode

    # ---- 2. StageOnly path (dock not required) -------------------------------------------------
    if ($StageOnly) {
        $nvlti = Join-Path $ExtractDir 'Display.Driver\nvlti.inf'
        $nvhda = Join-Path $ExtractDir 'HDAudio\nvhda.inf'
        if (-not (Test-Path -LiteralPath $nvlti) -or -not (Test-Path -LiteralPath $nvhda)) {
            if (-not (Test-Path -LiteralPath $SevenZip)) { throw "7zr.exe not found: $SevenZip (needed to extract the installer)" }
            Write-Host "Extracting NVIDIA package to $ExtractDir ..."
            & $SevenZip x $Installer "-o$ExtractDir" -y | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "7-Zip extraction failed with exit code $LASTEXITCODE" }
        }
        if (-not (Test-Path -LiteralPath $nvlti)) { throw "nvlti.inf missing after extraction: $nvlti" }
        if (-not (Test-Path -LiteralPath $nvhda)) { throw "nvhda.inf missing after extraction: $nvhda" }

        foreach ($inf in @($nvlti, $nvhda)) {
            Write-Host ""
            Write-Host "pnputil /add-driver `"$inf`" /install"
            $out = & pnputil.exe /add-driver $inf /install 2>&1
            $code = $LASTEXITCODE
            $out | ForEach-Object { "  $_" }
            # 0 = added; 259 = no matching present device (normal when dock is unplugged); some builds
            # return a non-zero code when the identical package is already staged.
            if ($code -ne 0 -and $code -ne 259) {
                $already = (Get-StagedNvidiaInfs) -contains (Split-Path $inf -Leaf).ToLowerInvariant()
                if ($already) {
                    Write-Host "  (exit $code, but package is already present in DriverStore - continuing)" -ForegroundColor Yellow
                }
                else {
                    throw "pnputil /add-driver failed for $inf (exit $code)"
                }
            }
        }

        $staged = Get-StagedNvidiaInfs
        Write-Host ""
        if ($staged -contains 'nvlti.inf') {
            Write-Host "STAGED: nvlti.inf is in the DriverStore (NVIDIA 582.78 / 32.0.15.8278, GeForce GTX 1050)." -ForegroundColor Green
        }
        else {
            throw 'nvlti.inf was not found in DriverStore after staging'
        }
        if ($staged -contains 'nvhda.inf') {
            Write-Host "STAGED: nvhda.inf is in the DriverStore (NVIDIA HD Audio 1.4.5.7)." -ForegroundColor Green
        }
        else {
            Write-Host 'WARN: nvhda.inf is not staged; HDMI/DP audio on the dock will use the Microsoft HD Audio driver.' -ForegroundColor Yellow
        }
        if ($gpuPresent) {
            "Dock GPU is attached: $(Get-GpuSummary $gpuPresentNode)"
            Write-Host 'Dock GPU is attached. If it is still on Microsoft Basic Display Adapter, unplug/replug the dock or run this script without -StageOnly.' -ForegroundColor Yellow
        }
        else {
            Write-Host 'Next: plug the dock into the Thunderbolt 3 port (authorize it in Thunderbolt Control Center if prompted), then run Test-DockReadiness.ps1.' -ForegroundColor Cyan
        }
        exit 0
    }

    # ---- 3. Install path (dock must be attached) ------------------------------------------------
    if (-not $gpuPresent) {
        Write-Host 'Dock is NOT connected: no present PCI\VEN_10DE&DEV_1C8D node found.' -ForegroundColor Yellow
        Write-Host 'Either attach the dock (powered, Thunderbolt 3 cable) and re-run this script, or run with -StageOnly to pre-stage the driver now.' -ForegroundColor Yellow
        exit 2
    }

    if ((Test-NvidiaBound $gpuPresentNode) -and (-not $Force)) {
        Write-Host "Dock GPU is already bound to NVIDIA: $(Get-GpuSummary $gpuPresentNode)" -ForegroundColor Green
        if (Test-Path 'C:\Windows\System32\nvidia-smi.exe') { & 'C:\Windows\System32\nvidia-smi.exe' }
        exit 0
    }

    Write-Host "Dock GPU before install: $(Get-GpuSummary $gpuPresentNode)"
    $argList = @('-s', '-noreboot')
    if (-not $NoClean) { $argList = @('-s', '-clean', '-noreboot') }
    Write-Host ("Running official NVIDIA installer silently: `"{0}`" {1}" -f $Installer, ($argList -join ' '))
    $proc = Start-Process -FilePath $Installer -ArgumentList $argList -Wait -PassThru
    Write-Host "NVIDIA installer exit code: $($proc.ExitCode)"

    Start-Sleep -Seconds 5
    $after = Get-GpuNode -PresentOnly
    $bound = Test-NvidiaBound $after
    Write-Host "Dock GPU after install:  $(Get-GpuSummary $after)"

    # Clear a disabled NVHDA leftover if the audio INF did not re-enable the driver service.
    $nvhdaKey = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\NVHDA' -ErrorAction SilentlyContinue
    if ($nvhdaKey -and $nvhdaKey.Start -eq 4) {
        Write-Host 'NVHDA driver service is still Disabled (Start=4); setting it to demand start...'
        & sc.exe config NVHDA start= demand | Out-Null
    }

    $codec = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match '^HDAUDIO\\FUNC_01&VEN_10DE' } | Select-Object -First 1
    if ($codec) {
        $cp = Get-DeviceProps $codec.InstanceId
        Write-Host ("Dock GPU audio codec: Present={0} Desc='{1}' Provider='{2}' Version={3}" -f $codec.Present, $cp['DEVPKEY_Device_DriverDesc'], $cp['DEVPKEY_Device_DriverProvider'], $cp['DEVPKEY_Device_DriverVersion'])
    }

    if ($bound) {
        Write-Host ''
        Write-Host 'SUCCESS: GeForce GTX 1050 is bound to the NVIDIA driver.' -ForegroundColor Green
        $smi = 'C:\Windows\System32\nvidia-smi.exe'
        if (Test-Path -LiteralPath $smi) { & $smi }
        Write-Host 'If the installer/Windows asked for a restart, reboot now. Otherwise run Test-DockReadiness.ps1.' -ForegroundColor Cyan
        $pending = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
        if ($pending) { Write-Host 'A reboot is pending.' -ForegroundColor Yellow }
        exit 0
    }
    else {
        Write-Host ''
        Write-Host 'Install ran, but the GPU is not bound to NVIDIA yet. Reboot with the dock attached, then run Test-DockReadiness.ps1.' -ForegroundColor Yellow
        if ($proc.ExitCode -ne 0) { Write-Host "Installer exit code was $($proc.ExitCode); check the log at $logPath and %TEMP%\NVIDIA* / C:\ProgramData\NVIDIA Corporation." -ForegroundColor Yellow }
        exit 1
    }
}
catch {
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
finally {
    try { Stop-Transcript | Out-Null } catch { }
}
