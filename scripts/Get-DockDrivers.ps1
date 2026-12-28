#requires -Version 5.1
<#
.SYNOPSIS
    Downloads and verifies the third-party packages this repo's scripts rely on.

.DESCRIPTION
    Third-party binaries are intentionally NOT committed to git (they are 900+ MB and belong to
    NVIDIA / Lenovo / 7-Zip). This script fetches them from the vendor URLs into <Root>\installers
    and <Root>\tools and verifies size, SHA256 (and Authenticode for executables) before reporting
    success. Existing files that already match are skipped unless -Force is given.

    No administrator rights are needed (network access only).

.PARAMETER Root
    Repo root (folder containing scripts\). Defaults to the parent of this script's folder.

.PARAMETER Force
    Re-download even if a local file already matches the expected hash.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Get-DockDrivers.ps1
#>
[CmdletBinding()]
param(
    [string]$Root = '',
    [switch]$Force
)

if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$files = @(
    [pscustomobject]@{
        Name   = 'NVIDIA GeForce Security Update Driver 582.78 (DCH, Win10/11 x64)'
        Url    = 'https://us.download.nvidia.com/Windows/582.78/582.78-desktop-win10-win11-64bit-international-dch-whql.exe'
        Path   = Join-Path $Root 'installers\582.78-desktop-win10-win11-64bit-international-dch-whql.exe'
        Size   = 912739352
        Sha256 = 'B1E687CC29392DE4338831FAB23D66B4A331FB2EE0F4CA1E4901D38FD48E8DAE'
        Signer = 'NVIDIA Corporation'
        Note   = 'Installed / staged by Install-DockGpuDriver.ps1'
    },
    [pscustomobject]@{
        Name   = 'Lenovo Graphics Dock firmware V003 (NVM 26.00) - reference only'
        Url    = 'https://download.lenovo.com/consumer/options/thunderbolt_firmware_201712.zip'
        Path   = Join-Path $Root 'installers\thunderbolt_firmware_201712.zip'
        Size   = 696491
        Sha256 = '51FEFC6978D38AD83D84477A08952485600B7C8BA1706032D34E3DB9C6C2F182'
        Signer = $null
        Note   = 'Do NOT run its UpdateTBTFW.CMD; the dock already runs NVM 26:0'
    },
    [pscustomobject]@{
        Name   = 'Lenovo X13 Yoga Gen 1 Thunderbolt firmware N2UTF07W (NVM21) - reference only'
        Url    = 'https://download.lenovo.com/pccbbs/mobiles/n2uth02w.exe'
        Path   = Join-Path $Root 'installers\n2uth02w.exe'
        Size   = 1490024
        Sha256 = 'A3E258C3A0F2D1D9A4C1CD71C2B9F20C68495A5390CA56EB4DC8AF269360C12B'
        Signer = 'Lenovo'
        Note   = 'Host controller already reports NVM 21:3'
    },
    [pscustomobject]@{
        Name   = '7-Zip standalone 26.04 (7zr.exe)'
        Url    = 'https://www.7-zip.org/a/7zr.exe'
        Path   = Join-Path $Root 'tools\7zr.exe'
        Size   = 602624
        Sha256 = '256FECA8E274E5DA655E2A284FABAFD9F554365EB164862089DACD4E8276D282'
        Signer = $null
        Note   = 'Used to extract the NVIDIA installer'
    }
)

function Test-LocalFile {
    param([pscustomobject]$File)
    if (-not (Test-Path -LiteralPath $File.Path)) { return @{ Ok = $false; Reason = 'missing' } }
    $fi = Get-Item -LiteralPath $File.Path
    if ($fi.Length -ne $File.Size) { return @{ Ok = $false; Reason = "size $($fi.Length) != $($File.Size)" } }
    $hash = (Get-FileHash -LiteralPath $File.Path -Algorithm SHA256).Hash
    if ($hash -ne $File.Sha256) { return @{ Ok = $false; Reason = 'sha256 mismatch' } }
    if ($File.Signer) {
        $sig = Get-AuthenticodeSignature -LiteralPath $File.Path
        if ($sig.Status -ne 'Valid' -or [string]$sig.SignerCertificate.Subject -notmatch [regex]::Escape($File.Signer)) {
            return @{ Ok = $false; Reason = "signature check failed ($($sig.Status))" }
        }
    }
    return @{ Ok = $true; Reason = 'ok' }
}

function Get-RemoteFile {
    param([string]$Url, [string]$OutFile)
    $dir = Split-Path -Parent $OutFile
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $tmp = "$OutFile.part"
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curl) {
        & $curl.Source -L --fail --retry 5 --retry-delay 5 -o $tmp $Url
        if ($LASTEXITCODE -ne 0) { throw "curl.exe failed with exit code $LASTEXITCODE for $Url" }
    }
    else {
        Invoke-WebRequest -Uri $Url -OutFile $tmp -UseBasicParsing
    }
    Move-Item -LiteralPath $tmp -Destination $OutFile -Force
}

Write-Host "Repo root: $Root"
$results = @()
foreach ($f in $files) {
    Write-Host ""
    Write-Host "[$($f.Name)]"
    $check = Test-LocalFile $f
    if ($check.Ok -and -not $Force) {
        Write-Host "  already present and verified: $($f.Path)" -ForegroundColor Green
        $results += [pscustomobject]@{ File = Split-Path $f.Path -Leaf; Result = 'SKIPPED (already valid)'; Sha256 = $f.Sha256.Substring(0, 16) + '...' }
        continue
    }
    if (-not $check.Ok -and $check.Reason -ne 'missing') {
        Write-Host "  existing file does not match ($($check.Reason)); re-downloading" -ForegroundColor Yellow
    }
    Write-Host "  downloading: $($f.Url)"
    try {
        Get-RemoteFile -Url $f.Url -OutFile $f.Path
    }
    catch {
        Write-Host "  DOWNLOAD FAILED: $($_.Exception.Message)" -ForegroundColor Red
        $results += [pscustomobject]@{ File = Split-Path $f.Path -Leaf; Result = 'FAILED (download)'; Sha256 = '' }
        continue
    }
    $after = Test-LocalFile $f
    if ($after.Ok) {
        Write-Host "  verified: size + sha256 + signature OK" -ForegroundColor Green
        $results += [pscustomobject]@{ File = Split-Path $f.Path -Leaf; Result = 'DOWNLOADED + VERIFIED'; Sha256 = $f.Sha256.Substring(0, 16) + '...' }
    }
    else {
        Write-Host "  VERIFICATION FAILED after download: $($after.Reason)" -ForegroundColor Red
        $results += [pscustomobject]@{ File = Split-Path $f.Path -Leaf; Result = "FAILED ($($after.Reason))"; Sha256 = '' }
    }
}

Write-Host ""
$results | Format-Table -AutoSize
if (@($results | Where-Object { $_.Result -like 'FAILED*' }).Count -gt 0) {
    Write-Host 'One or more files could not be fetched/verified.' -ForegroundColor Red
    exit 1
}
Write-Host 'All driver packages are present and verified. Next: scripts\Test-DockReadiness.ps1 (read-only) or an elevated scripts\Install-DockGpuDriver.ps1.' -ForegroundColor Cyan
exit 0
