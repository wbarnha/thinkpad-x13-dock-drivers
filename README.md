# Lenovo Thunderbolt 3 Graphics Dock - driver design for ThinkPad X13 Yoga Gen 1

Prepared 2026-12-28 for this machine (`DESKTOP-OM9KPRP`, ThinkPad X13 Yoga Gen 1 `20SYS2YP00`).
This folder (`C:\Users\willi\dock-drivers`) is the git repository; third-party binaries are not
committed and are fetched/verified by `scripts\Get-DockDrivers.ps1`.

## Quick start (fresh clone)

```powershell
git clone <this repo> dock-drivers; cd dock-drivers
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Get-DockDrivers.ps1     # downloads + verifies vendor packages (git-ignored)
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Test-DockReadiness.ps1  # read-only check, no elevation
# elevated, only when staging/installing is needed:
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Install-DockGpuDriver.ps1 -StageOnly   # or without -StageOnly with the dock attached
```

What is committed: this README, `.gitignore`, and the four PowerShell scripts in `scripts\`.
What is not committed: the 912 MB NVIDIA installer, Lenovo/Microsoft-style firmware reference packages, `tools\7zr.exe`, extracted files, and run logs - all fetched or regenerated locally.

Stress testing: see `docs\stress-test-2026-12-28.md` and the `tests\` scripts (FurMark 2 Vulkan/OpenGL load, device lifecycle/sabotage steps, Thunderbolt runtime-D3 toggle, under-load tamper runner, passive link watcher, link monitor). Headline findings: (1) sporadic Thunderbolt link drops (`nhi` 9003 -> 9002) cause `nvlddmkm` Event 14 -> GPU Code 43 when they land during GPU activity; FurMark runs pass (up to 300 s, 78 C) when no drop lands. (2) Under-load device sabotage mostly caused app crashes or nothing, but restarting the dock's Thunderbolt *upstream switch port* under 100% GPU load produced Code 12 and a **BSOD 0x3B in dxgkrnl.sys** (vGPU-escape AV, process vmwp.exe). (3) Analysis of four BSODs (WinDbg `!analyze -v` + `!blackboxpnp`) found no NVIDIA driver in any crash stack: 0x3B dxgkrnl (sabotage + Hyper-V vGPU), 0x7E in `RtUsbA64.sys` (2017 Realtek USB Audio driver from Lenovo V100044 for the dock's 3.5 mm jack), and two kernel PnP worker bugs (`0x18` in `PnpCompleteDeviceEvent`, `0x7E` in `PnpRecordBlackboxPnpEventInformation`) while handling the dock GPU after link drops. The 2017 Realtek USB Audio driver packages (`oem184/205/206/207/208`) and `RtkUsbAD` were removed on 2026-12-28 18:45; after reconnecting the dock at 19:01 the 3.5 mm jack (`17EF:3064 MI_00`, "Lenovo Thunderbolt3 Graphics Dock Audio") bound to the Microsoft inbox driver `wdma_usb.inf` (USB Audio Device, service `usbaudio`) with working Headphones/Microphone endpoints. A 180 s FurMark run at 19:04 still hit a sporadic link drop at +149 s (nvlddmkm Event 14 -> GPU Code 43, recovered by `restart-device`; xHCI and the inbox audio stayed OK, no BSOD) - the link-drop problem itself remains open.

---

## 1. Bottom line

The dock, the Thunderbolt link, and the host-side platform drivers are already healthy.
The one missing piece is the **GPU driver package** for the dock's GeForce GTX 1050:

- The NVIDIA 582.78 entry in *Installed apps* is a leftover: **no NVIDIA driver package exists in the DriverStore** (`pnputil /enum-drivers` has zero NVIDIA entries; no `nvlti.inf`/`nv_dispi.inf`/`nvhda.inf`; no `nvlddmkm.sys`). NVIDIA services were disabled on 2026-11-26 16:04-16:05 and the driver files are gone.
- When the dock was attached on 2026-11-29 16:15:14-16:27:23, the GPU enumerated as **Microsoft Basic Display Adapter** (`display.inf`, 10.0.26100.1) and its audio codec as generic *High Definition Audio Device* (`hdaudio.inf`).
- Lenovo's 2017 `V100044` package (installed 2026-11-29) only delivered device metadata, Realtek USB audio, and Ethernet software. It did **not** leave an NVIDIA driver package behind (and its bundled 2017-era NVIDIA driver should not be used on Windows 11 26H2 anyway).

**Fix:** install **NVIDIA GeForce Security Update Driver 582.78** (DCH, Win10/11 x64, WHQL, 2026-09-30) while the dock is attached, or pre-stage its `nvlti.inf` + `nvhda.inf` into the DriverStore now so Windows binds it automatically on plug-in.
The official installer is already downloaded and verified here. Two scripts do the work:

| Script | Elevation | Purpose |
| --- | --- | --- |
| `scripts\Get-DockDrivers.ps1` | none (network) | Downloads the vendor packages into `installers\` + `tools\` and verifies size, SHA256, and signatures. Skips files that already match. |
| `scripts\Test-DockReadiness.ps1` | none | Read-only check; prints PASS/WARN/FAIL/INFO lines and a verdict. |
| `scripts\Install-DockGpuDriver.ps1` | Administrator | With dock attached: runs the official NVIDIA installer silently (`-s -clean -noreboot`) and verifies. With `-StageOnly`: adds `nvlti.inf` + `nvhda.inf` to the DriverStore so plug-in is automatic. |

### Status: pre-staging done 2026-12-28 13:37 local

`Install-DockGpuDriver.ps1 -StageOnly` ran elevated (dock not attached, so no device is bound yet):

| INF | Published as | DriverStore folder | Device node affected |
| --- | --- | --- | --- |
| `nvlti.inf` (NVIDIA, Display, 32.0.15.8278) | `oem56.inf` | `nvlti.inf_amd64_fc2271e4849237c2` (200 files, 2.53 GB) | `PCI\VEN_10DE&DEV_1C8D&SUBSYS_506717AA` - marked for reinstall; binds on next arrival |
| `nvhda.inf` (NVIDIA Corporation, MEDIA, 1.4.5.7) | `oem112.inf` | `nvhda.inf_amd64_9074816b745183b4` | `HDAUDIO\FUNC_01&VEN_10DE&DEV_0080&SUBSYS_17AA5067` - marked for reinstall |

`Test-DockReadiness.ps1` now reports `PASS nvlti.inf`, `PASS nvhda.inf` and verdict **STAGED**.
**Next:** plug in / power the dock (authorize it if Thunderbolt Control Center asks), wait ~20 s, then run
`powershell -NoProfile -ExecutionPolicy Bypass -File C:\Users\willi\dock-drivers\scripts\Test-DockReadiness.ps1`.
Expected verdict: **READY** (`Provider='NVIDIA'`, `Version=32.0.15.8278`). If the GPU still shows *Microsoft Basic Display Adapter* after plug-in, run `Install-DockGpuDriver.ps1` elevated with the dock attached (Option B).

> Note: the transcript `logs\install-20261228-133026.log` ends with a false `ERROR: nvlti.inf was not found in DriverStore after staging` from a parser bug in the wrapper's own post-check; the `pnputil` output above it shows both packages added and published (`oem56.inf`, `oem112.inf`). The bug was fixed in the script and the staged state is verified by `Test-DockReadiness.ps1` and `pnputil /enum-drivers`.

### Final result: READY (2026-12-28 16:17-16:20 local)

The dock was connected at 16:05. Windows Plug and Play bound the GPU to `oem56.inf` / `nvlti.inf` automatically and the codec to `oem112.inf` / `nvhda.inf`; `nvidia-smi` and the readiness script now report **READY**. No manual run of the NVIDIA installer was needed.

What happened during the hot-plug (worth knowing if it recurs):

| Time | Event |
| --- | --- |
| 16:05:46-50 | Dock plugged in (power source change, `nhi` 9002 connected, dock NVM 26:0) |
| 16:05:51-16:08:55 | PnP installed the NVIDIA display driver (`oem56.inf`) and audio (`oem112.inf`): `nvlddmkm`, `NVDisplay.ContainerLocalSystem` services created, `NVHDA` re-enabled to demand start (Start=3) |
| 16:08:49-55 | During the TB controller RTD3 exit/re-enumeration the GPU restart failed: Code 31 (`CM_PROB_FAILED_ADD`, status `0xC0000010`); dock xHCI `8086:15D4` came up Code 10 (`0xC000000D`), so dock USB/Ethernet/3.5 mm dropped |
| 16:14:55-16:15:25 | Elevated `pnputil /restart-device` on xHCI then GPU: GPU briefly OK, then Code 43 (`CM_PROB_FAILED_POST_START`); xHCI stayed Code 10 |
| 16:17:50-52 | **Unplug/replug the Thunderbolt cable** (`nhi` 9003 then 9002 connected) - everything enumerated cleanly |
| 16:19-16:20 | `Test-DockReadiness.ps1` verdict **READY**; GPU `Status=OK Problem=CM_PROB_NONE Provider=NVIDIA Version=32.0.15.8278 Inf=oem56.inf`; dock xHCI OK; Ethernet and 3.5 mm audio nodes OK; `nvidia-smi` exit 0 |

Verified after the replug:

- `nvidia-smi`: `NVIDIA GeForce GTX 1050`, WDDM, `Driver Version: 582.78`, `CUDA Version: 13.0`, `0MiB / 4096MiB`, 35 C, P8, bus `00000000:0C:00.0`.
- `Win32_VideoController`: `NVIDIA GeForce GTX 1050` OK (32.0.15.8278) + `Intel(R) UHD Graphics` OK (31.0.101.2135).
- `NVDisplay.ContainerLocalSystem` running (Auto); `NVHDA` Start=3 demand.
- Dock present and OK: xHCI `8086:15D4`, `NVIDIA High Definition Audio` codec `10DE:0080`, `Realtek USB Audio` `17EF:3064`, `Lenovo Thunderbolt 3 Graphics Dock Ethernet` `17EF:3065` -> network adapter **Ethernet 4** (Disconnected, no cable plugged), 10 `VID_17EF` nodes.
- No errors/warnings in System log since 16:17. No external monitor or 3.5 mm device was attached during verification, so the dock's DP/HDMI outputs and monitor/jack audio endpoints were not exercised yet.

Lesson for next time: attach the dock **before** installing the driver, or after a hot-plug install finishes and the GPU/xHCI show errors, **unplug/replug the TB cable once** (or reboot with the dock attached). The intermediate Code 31/43/10 were hot-plug enumeration problems, not a driver or hardware fault.

### Follow-up 16:33:38: TB link bounce -> nvlddmkm Event 14 -> GPU Code 43, recovered by device restart (no BSOD)

- 16:33:38: the Thunderbolt link bounced (`nhi` 9003 disconnected -> 9002 connected 2 s later); in the same second `nvlddmkm` logged **Event ID 14**: `\Device\Video7 | GPU recovery action changed from 0x0 (None) to 0x1 (GPU Reset Required)`. The GPU came back as **Code 43** (`CM_PROB_FAILED_POST_START`) while the dock xHCI and audio stayed OK. No BugCheck, no minidump, no LiveKernelReport - this was a GPU reset request, not a BSOD.
- 16:37: elevated `pnputil /restart-device "PCI\VEN_10DE&DEV_1C8D&SUBSYS_506717AA&REV_A1\8&274C91CE&1&0008000800E4"` restored it: GPU `Status=OK`, `nvidia-smi` exit 0 (36-38 C, 4096 MiB). Log: `logs\restart-gpu-20261228-1638.log`.
- Recovery recipe if the GPU shows Code 43 after a link bounce: restart the GPU device (Device Manager > Display adapters > NVIDIA GeForce GTX 1050 > Restart, or the `pnputil /restart-device` command above, elevated) or unplug/replug the Thunderbolt cable. If it recurs often, check the dock's captive cable and PSU seating first.
- Note: this event happened while the dock was idle (no game process, no 7 Days to Die logs) and no external monitor was attached; it is a link/power/reset glitch rather than a workload crash.

### Cleanup done at user request: VB-Audio Virtual Cable uninstalled (2026-12-28 16:21-16:22)

- Official uninstaller `VBCABLE_Setup_x64.exe -u -h` (exit 0) removed the working cable device `ROOT\MEDIA\0000`, its CABLE endpoints, and the uninstall entry.
- Leftover duplicate device `ROOT\MEDIA\0001` (the long-standing Code 10 one) removed with `pnputil /remove-device`; driver package `oem43.inf` (`vbmmecable64_win10.inf`) deleted with `pnputil /delete-driver`; leftover service keys `VBAudioVACMME`/`VB-Cable`, `C:\Program Files\VB`, and `HKLM\SOFTWARE\VB-Audio` removed; Windows Audio service restarted. Log: `logs\uninstall-vbcable-20261228.log`.
- Active audio devices are now only `Speakers (Realtek(R) Audio)` and `Microphone Array (Intel(R) Smart Sound Technology)`. No VB-Audio devices or driver packages remain.
- Inert leftovers not cleaned (cosmetic only): three phantom `SWD\MMDEVAPI` endpoint nodes ("Speakers (2- VB-Audio Virtual Cable)", "CABLE In 16 Ch (2-...)", "CABLE Output (2-...)") and their three `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\...` keys with `DeviceState=4`; the UAC prompt for removing those keys was cancelled. They do not appear in Settings > Sound. The downloaded installer pack was also deleted at user request: `C:\Users\willi\Downloads\VBCABLE_Driver_Pack45` and `C:\Users\willi\Downloads\Archives\VBCABLE_Driver_Pack45.zip` (no VB-CABLE/VB-Audio files remain under Downloads, Desktop, Documents, Music or Videos).

---

## 2. Current state (evidence, 2026-12-28)

| Item | Value |
| --- | --- |
| Host | LENOVO 20SYS2YP00 / ThinkPad X13 Yoga Gen 1, i5-10310U, 16 GB, Windows 11 Pro 26H2 build 26300.10251 (C: is `D:\om9\om9.vhdx`), Secure Boot on |
| BIOS / EC | N2UET81W (1.61, 2026-09-06); Lenovo's current package is `n2uuj41w` 1.61 (Oct 2026) - already current |
| iGPU | Intel UHD Graphics, driver 31.0.101.2135 (Lenovo `n2udl23w`, 2025-11-18), working |
| TB controller | Intel `8086:15BF`, driver **1.41.1379.0** (`oem60.inf`, `TbtBusDrv.sys`), service `nhi`; host NVM **21:3**; HSA/Toast components 1.41.1353.0; working |
| TB software | `TbtHostControllerService`, `TbtP2pShortcutService` running; Thunderbolt Control Center app 1.0.37.0 |
| Dock identity (from TB driver event 9002) | "Thunderbolt3 Graphic Dock", vendor Lenovo, **dock NVM 26:0**; last connected 2026-11-29 16:15:14, disconnected 16:27:23 |
| Dock GPU | `PCI\VEN_10DE&DEV_1C8D&SUBSYS_506717AA&REV_A1` = NVIDIA GP107M **GeForce GTX 1050 (Mobile) 4 GB**; parent bridge `8086:15D3` (Titan Ridge). Currently phantom, last bound to `display.inf` = Microsoft Basic Display Adapter, problem 45 (not connected) |
| Dock GPU audio | PCI `10DE:0FB9` (controller, `hdaudbus.inf`) -> codec `HDAUDIO\FUNC_01&VEN_10DE&DEV_0080&SUBSYS_17AA5067&REV_1001`, phantom, last bound to Microsoft `hdaudio.inf` 10.0.26100.9818 |
| Dock USB / Ethernet / audio | Ethernet `17EF:3065` (present driver in store: Realtek `rtu53cx22x64.inf` / `oem203.inf`, 1153.21.1009.2025); 3.5 mm USB audio `17EF:3064` MI_00: Realtek `rtxusbad*.inf` 6.3.9600.97 (`oem205.inf`); hubs `17EF:1022/1023`, HID `17EF:3064` MI_03, all with inbox drivers |
| Lenovo dock software | `Lenovo Thunderbolt 3 Graphics Dock Driver 1.00.044` (only device metadata `58ec6c5b-...devicemetadata-ms`), `Lenovo Thunderbolt Graphics Dock Ethernet 10.20.824.2017`, `Lenovo Thunderbolt 3 Graphics Dock USB Audio Driver 6.3.9600.97` |
| NVIDIA state | App entry "NVIDIA Graphics Driver 582.78" (installed 2026-10-05, `Installer2` cache present), PhysX 9.23.1019; **no DriverStore package, no `nvlddmkm.sys`, no NVIDIA services**; leftover `NVHDA` service key is Disabled (Start=4) and an empty `nvlddmkm` key remains |
| Dock currently attached? | No (all `VID_17EF` dock nodes are phantom / not present); only internal 1920x1080 panel is active |

Diagnostic log sources used: `Get-PnpDevice` / `Get-PnpDeviceProperty`, `pnputil /enum-drivers`, `C:\Windows\INF\setupapi.dev.log`, System event log (`nhi` 9001/9002/9003, Service Control Manager 7040, UserPnp 20003), `C:\ProgramData\NVIDIA Corporation\nvtopps\nvtopps.log`.

---

## 3. Target driver stack

```
ThinkPad X13 Yoga Gen 1 (20SY) - Windows 11 26H2 26300.10251
|
+- Intel UHD Graphics (iGPU, internal panel + laptop HDMI) ....... 31.0.101.2135 (Lenovo n2udl23w)        KEEP
|
+- Intel Thunderbolt 3 controller 8086:15BF ..................... 1.41.1379.0 (nhi / oem60.inf), NVM 21:3  KEEP
|   |
|   +- Thunderbolt3 Graphic Dock (Lenovo, dock NVM 26:0)
|       |
|       +- NVIDIA GP107M GeForce GTX 1050 4GB (10DE:1C8D/17AA:5067) .. NVIDIA 582.78 / 32.0.15.8278, nvlti.inf     INSTALL
|       |   +- HDMI/DP audio 10DE:0FB9 -> codec 10DE:0080 ............. nvhda.inf 1.4.5.7                            INSTALL
|       |
|       +- Realtek USB GbE 17EF:3065 ............................. rtu53cx22x64.inf 1153.21.1009.2025 (oem203)      KEEP
|       +- Realtek USB Audio 17EF:3064 MI_00 ..................... rtxusbad*.inf 6.3.9600.97 (oem205)               KEEP
|       +- USB hubs 17EF:1022/1023, HID, card reader ............ Microsoft inbox                                   KEEP
|       +- Device metadata 58ec6c5b-....devicemetadata-ms ........ Lenovo V100044                                    KEEP
```

### Why each choice

1. **GPU driver = NVIDIA 582.78 (GeForce Security Update Driver, Release 580 branch).**
   - Pascal (GP107) left the Game Ready branch after 581.80; NVIDIA now ships security-only updates. 582.78 (2026-09-30, WHQL, Windows 10/11 x64 DCH) is the newest driver NVIDIA offers for GTX 10-series as of 2026-12-28 (security support through ~Oct 2028). Newer R6xx drivers (e.g. 617.x) do not support Pascal and will refuse to install.
   - The downloaded package is `GeforceWebMaxwellVoltaPascalOnlyNoGFE` (security branch, maxwell/volta/pascal only, no GeForce Experience/NVIDIA App). Fine for an eGPU.
   - Windows driver version **32.0.15.8278** (INF `DriverVer = 06/25/2026, 32.0.15.8278`).
   - **Important INF detail:** the dock's exact hardware ID `PCI\VEN_10DE&DEV_1C8D&SUBSYS_506717AA` appears in exactly one INF of the package: **`Display.Driver\nvlti.inf`** (line 417, `%NVIDIA_DEV.1C8D.5067.17AA% = Section074` -> "NVIDIA GeForce GTX 1050"). The generic `nv_dispi.inf` does **not** contain `DEV_1C8D` (desktop-only IDs). Pre-staging therefore stages `nvlti.inf`, not `nv_dispi.inf`.
   - GPU audio codec `10DE:0080` is handled by `HDAudio\nvhda.inf` (generic entry `HDAUDIO\FUNC_01&VEN_10DE&DEV_0080`, driver 1.4.5.7 / 12/01/2025).
2. **Do not use Lenovo V100044's bundled NVIDIA driver.** V100044 is a 453 MB Jan-2018 package for the IdeaPad 720S-13IKBR (NVIDIA ~380/383-era, Windows 10 era). Its installer already ran on 2026-11-29 and left only device metadata + Realtek audio; on Windows 11 26H2 it is the wrong driver. Keep the parts it installed (metadata, USB audio, Ethernet) and do not re-run it.
3. **Do not flash dock firmware.** The dock already reports **NVM 26:0**, which is exactly what Lenovo's `thunderbolt_firmware_201712.zip` (V003) flashes ("File NVM version=26.00" per its `Readme.txt`). Its `UpdateTBTFW.CMD` is hard-coded for the 720S host (checks `*VEN_8086&DEV_15D9*`, disables UAC, writes a Startup script) - avoid it. The zip is kept under `dock-firmware-V003\` for reference only.
4. **No host Thunderbolt firmware or BIOS update needed.** Host NVM 21:3 corresponds to Lenovo's `n2uth02w.exe` ("N2UTF07W (NVM21)"); BIOS 1.61 (N2UET81W) is the current release line. (Lenovo's 1.61 package lists BIOS ID N2UET80W while this unit reports N2UET81W; both are 1.61 - no action.)
5. **UEFI settings:** the dock already enumerated its PCIe GPU and USB devices on 2026-11-29 with the current settings, so Thunderbolt is properly enabled. If you ever need to check: F1 -> Config -> Thunderbolt. Keep *Thunderbolt BIOS Assist Mode* **Disabled** on Windows 11 (the native `nhi` driver handles hot-plug/RTD3 - visible in the event log) and Security Level at *User Authorization* or *No Security*. Do not change settings that are already working.
6. **Intel UHD Graphics stays on Lenovo 31.0.101.2135.** It is the boot/internal-panel adapter. Do not replace it with a generic Intel driver; the dock GPU is a second, hot-pluggable WDDM adapter.
7. **No registry hacks, no DDU** unless the official installer fails (then see Troubleshooting).

---

## 4. Procedure

Run PowerShell commands from an **Administrator** prompt when elevation is needed (a UAC prompt appears). `Test-DockReadiness.ps1` needs no elevation.

### Option A - pre-stage now, plug the dock in later (no dock required) - already done 2026-12-28 13:37

```powershell
Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','C:\Users\willi\dock-drivers\scripts\Install-DockGpuDriver.ps1','-StageOnly'
```

What it does: verifies the installer (size 912,739,352 bytes, SHA256, Authenticode = NVIDIA Corporation); extracts to `extracted\582.78` if needed (3.4 GB, 7-Zip `tools\7zr.exe`); runs `pnputil /add-driver ...\Display.Driver\nvlti.inf /install` and `...\HDAudio\nvhda.inf /install`; confirms both are in the DriverStore. It does not require the dock, and on this run took ~7 minutes (2.5 GB copied/validated into the DriverStore). The staging was already applied: `nvlti.inf` -> `oem56.inf`, `nvhda.inf` -> `oem112.inf`; the phantom GPU/codec nodes were marked for reinstall so they bind on next arrival. Running it again is harmless (already-staged packages are detected).

Then plug in the dock:
1. Connect the dock's 170 W power supply; connect the dock's captive Thunderbolt 3 cable to the X13's **Thunderbolt 3 (USB-C) port** (the one next to the side-docking connector; the other USB-C port is USB 3.2 Gen 1 only).
2. If Thunderbolt Control Center prompts to authorize the device, choose **Always connect / Approve**.
3. Wait ~15-30 s for PCIe enumeration; the dock LED goes amber (link) then green (GPU active).
4. Run `powershell -NoProfile -ExecutionPolicy Bypass -File C:\Users\willi\dock-drivers\scripts\Test-DockReadiness.ps1`. Expected: GPU node `Present=True Provider='NVIDIA' Version=32.0.15.8278 Inf=oemNN.inf`, verdict **READY**. If it still shows *Microsoft Basic Display Adapter*, unplug/replug the dock or run Option B (the official installer completes anything PnP did not).

### Option B - dock attached, official silent install (recommended for a full, clean install)

```powershell
# 1. Plug in and power the dock, authorize if prompted. Check the GPU node is visible:
powershell -NoProfile -ExecutionPolicy Bypass -File C:\Users\willi\dock-drivers\scripts\Test-DockReadiness.ps1

# 2. From an elevated prompt, run the installer wrapper:
powershell -NoProfile -ExecutionPolicy Bypass -File C:\Users\willi\dock-drivers\scripts\Install-DockGpuDriver.ps1
```

What it does: verifies the installer; confirms a present `PCI\VEN_10DE&DEV_1C8D` node (exits 2 with instructions if the dock is not attached); runs

```
582.78-desktop-win10-win11-64bit-international-dch-whql.exe -s -clean -noreboot
```

(use `-NoClean` to drop `-clean`; `-clean` removes old driver profiles/settings, of which there are none usable here); re-checks the GPU node; re-enables a leftover disabled `NVHDA` service if needed; prints `nvidia-smi` output; writes a transcript to `logs\install-<timestamp>.log`. Reboot if Windows asks. Exit codes: 0 success, 1 not bound after install, 2 dock absent, 5 not elevated.

### Manual equivalent (if you prefer no scripts)

```powershell
# elevated
& 'C:\Users\willi\dock-drivers\installers\582.78-desktop-win10-win11-64bit-international-dch-whql.exe' -s -clean -noreboot
# or, to pre-stage without the dock:
& 'C:\Users\willi\dock-drivers\tools\7zr.exe' x 'C:\Users\willi\dock-drivers\installers\582.78-desktop-win10-win11-64bit-international-dch-whql.exe' '-oC:\Users\willi\dock-drivers\extracted\582.78' -y
pnputil /add-driver 'C:\Users\willi\dock-drivers\extracted\582.78\Display.Driver\nvlti.inf' /install
pnputil /add-driver 'C:\Users\willi\dock-drivers\extracted\582.78\HDAudio\nvhda.inf' /install
```

---

## 5. Verification checklist

Run `Test-DockReadiness.ps1`, then these direct checks:

```powershell
Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match '^(PCI\\VEN_10DE|HDAUDIO\\FUNC_01&VEN_10DE)' } |
    Format-Table Status,Class,FriendlyName,InstanceId -AutoSize -Wrap
Get-CimInstance Win32_VideoController | Select-Object Name,DriverVersion,DriverDate,PNPDeviceID | Format-List
pnputil /enum-drivers | Select-String -Pattern 'nvlti.inf|nvhda.inf' -Context 5,3
nvidia-smi
Get-Service NVDisplay.ContainerLocalSystem, NVHDA | Format-Table Name,Status,StartType
Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='nvlddmkm'; StartTime=(Get-Date).AddDays(-1)} -ErrorAction SilentlyContinue
```

Expected when READY:

| Check | Expected |
| --- | --- |
| Dock GPU | `Status=OK`, `FriendlyName=NVIDIA GeForce GTX 1050`, `PCI\VEN_10DE&DEV_1C8D&SUBSYS_506717AA&REV_A1\...` |
| GPU audio | `High Definition Audio Controller` `10DE:0FB9` (System, OK) and codec `NVIDIA High Definition Audio` (`HDAUDIO\FUNC_01&VEN_10DE&DEV_0080&SUBSYS_17AA5067`, MEDIA, NVIDIA) |
| `Win32_VideoController` | `Intel(R) UHD Graphics` (31.0.101.2135) **and** `NVIDIA GeForce GTX 1050` (32.0.15.8278) |
| DriverStore | `nvlti.inf` (NVIDIA, Display, 06/25/2026, 32.0.15.8278) and `nvhda.inf` (NVIDIA, MEDIA, 12/01/2025, 1.4.5.7) |
| `nvidia-smi` | `NVIDIA GeForce GTX 1050`, 4096 MiB, Driver Version `582.78`, CUDA version shown |
| Services | `NVDisplay.ContainerLocalSystem` Running; `NVHDA` not Disabled |
| Displays | A monitor plugged into the dock's DisplayPort or HDMI appears in Settings > Display; internal panel stays on Intel UHD |
| Event log | No `nvlddmkm` errors / Code 43 / Code 12 in the last day |

Optional functional test: Task Manager -> Performance shows `GPU 1: NVIDIA GeForce GTX 1050`; drag a window onto the dock-attached monitor and open a 3D app; Windows Settings > System > Display > Graphics lets you pin apps to **High performance (NVIDIA GeForce GTX 1050)**.

---

## 6. Using the dock

- **Outputs:** the dock's 2x DisplayPort and 1x HDMI are wired to the dock's GTX 1050; the laptop's internal panel and its own HDMI 1.4b stay on Intel UHD. Up to three external 4K displays on the dock (HDMI 2.0 + 2x DP 1.2); the laptop panel can be used at the same time. Displays plugged into the dock only light up after the NVIDIA driver is bound.
- **Rendering preference:** eGPU is not Optimus. Windows Settings > System > Display > Graphics -> select app -> Options -> **High performance (NVIDIA GeForce GTX 1050)**; or NVIDIA Control Panel > Manage 3D Settings > Program Settings. Leave Windows' "Auto HDR"/variable refresh and per-monitor scaling in Windows Settings (the classic NVIDIA Control Panel owns 3D settings; DCH display settings live in Windows Settings).
- **Power:** use the dock's 170 W PSU; it powers the dock and delivers up to ~60-65 W PD to the X13. The laptop's own USB-C charger does not power the dock.
- **Hot-plug vs boot:** plugging in after boot normally works. Known X13 Yoga eGPU quirk: if the GPU appears with **Code 12** ("This device cannot find enough free resources"), reboot with the dock attached. Avoid unplugging/replugging during Modern Standby sleep (Microsoft-documented dock issue).
- **Audio:** dock 3.5 mm jack = "Realtek USB Audio" (already installed); monitor speakers over dock DP/HDMI = NVIDIA High Definition Audio (installed by 582.78).
- **Ethernet:** dock GbE `17EF:3065` binds to the Realtek 1153.21.1009.2025 driver already in the DriverStore.
- **Driver updates going forward:** NVIDIA App / Game Ready R6xx will not update Pascal. Only take further `582.xx` security releases from NVIDIA's driver page when they appear (next expected after 582.78), and skip Windows Update "optional" older NVIDIA drivers.

---

## 7. Troubleshooting

| Symptom | Meaning | Action |
| --- | --- | --- |
| Dock plugged in, no `VEN_10DE` node, no `17EF` devices | No Thunderbolt link | Check dock PSU/LED, reseat the captive TB3 cable in the X13's TB3 port (not the USB-C-only port), look for event 9002 from `nhi`, approve in Thunderbolt Control Center; try cold boot with dock attached |
| GPU node present as *Microsoft Basic Display Adapter*, no error | NVIDIA driver not staged or installer did not run | Run Option B; confirm `nvlti.inf` in DriverStore |
| GPU node present with yellow bang, Code 28/31 | Driver not installed | Same as above; if installer exits non-zero, check `logs\install-*.log` and `%TEMP%\NVIDIA*` |
| GPU Code 12 (resource conflict) | PCIe resource allocation on hot-plug | Reboot with the dock attached; if persistent, disable unused BIOS devices (WWAN) or leave dock attached at boot |
| GPU Code 43 or nvlddmkm crashes in Event Log | Driver/hardware fault | Reboot; re-run `Install-DockGpuDriver.ps1 -Force`; check stale services (`NVHDA`, `nvlddmkm`) are recreated; DDU as last resort, then reinstall 582.78 |
| Installer says "not supported on the current graphics hardware" | GPU not enumerated when installer ran | Attach dock, verify `Get-PnpDevice -PresentOnly | ? InstanceId -match 'VEN_10DE'`, then re-run; or use `-StageOnly` and let PnP bind it |
| Install app still lists old 582.78 after success | Normal: entry is refreshed in place | Verify by DriverStore/`nvidia-smi`, not by the app list |
| Dock HDMI/DP monitor dark but GPU installed | Monitor plugged before driver / output asleep | Win+P, re-plug monitor, check Settings > Display; verify monitor is on dock DP/HDMI, not laptop HDMI |
| No sound on monitor speakers | NVIDIA HD Audio not bound | Check `NVHDA` service not Disabled; codec device provider should be NVIDIA; select "NVIDIA High Definition Audio" as playback device |
| Locked/black screen at boot with dock attached | Firmware/BIOS boot display conflict (rare) | Boot without dock, then attach after login; report with `nhi` events |

---

## 8. Rollback

- Normal: Settings > Apps > Installed apps > **NVIDIA Graphics Driver 582.78** > Uninstall. The dock falls back to Basic Display; Lenovo dock metadata/audio/Ethernet remain.
- Or (elevated) `pnputil /enum-drivers` to find the `oemNN.inf` published names for `nvlti.inf` / `nvhda.inf`, then `pnputil /delete-driver oemNN.inf /uninstall /force`.
- Do **not** uninstall the Lenovo V100044 entries or the Realtek USB audio/Ethernet drivers - they are what makes the dock's USB ports, 3.5 mm jack and GbE work.

---

## 9. Files in this repo / on disk

### Committed to git

| Path | Notes |
| --- | --- |
| `README.md` | This design and runbook |
| `.gitignore` | Ignores `installers/`, `extracted/`, `dock-firmware-V003/`, `tools/`, `logs/`, `*.exe`, `*.zip`, `lenovo-v100044-listing.txt` |
| `scripts\Get-DockDrivers.ps1` | Downloads + verifies the vendor packages listed below (size, SHA256, Authenticode) |
| `scripts\Install-DockGpuDriver.ps1` | Elevated install / `-StageOnly` staging wrapper |
| `scripts\Test-DockReadiness.ps1` | Read-only readiness report |

### Fetched into the working copy by `scripts\Get-DockDrivers.ps1` (git-ignored)

| Path | Size | SHA256 | Notes |
| --- | --- | --- | --- |
| `installers\582.78-desktop-win10-win11-64bit-international-dch-whql.exe` | 912,739,352 | `B1E687CC29392DE4338831FAB23D66B4A331FB2EE0F4CA1E4901D38FD48E8DAE` | NVIDIA 582.78 security driver, Authenticode valid (NVIDIA Corporation). `us.download.nvidia.com/Windows/582.78/...` (the notebook URL returns the same file/length) |
| `installers\n2uth02w.exe` | 1,490,024 | `A3E258C3A0F2D1D9A4C1CD71C2B9F20C68495A5390CA56EB4DC8AF269360C12B` | Lenovo host TB firmware N2UTF07W (NVM21) - reference only; host already at NVM 21:3 |
| `installers\thunderbolt_firmware_201712.zip` | 696,491 | `51FEFC6978D38AD83D84477A08952485600B7C8BA1706032D34E3DB9C6C2F182` | Lenovo dock firmware V003 (NVM 26.00) - reference only; dock already at NVM 26:0. Do not run its `UpdateTBTFW.CMD` |
| `tools\7zr.exe` | 602,624 | `256FECA8E274E5DA655E2A284FABAFD9F554365EB164862089DACD4E8276D282` | Official 7-Zip standalone (26.04) used for extraction |

### Local-only artifacts (git-ignored, not needed to use the repo)

| Path | Notes |
| --- | --- |
| `extracted\582.78\` (~3.4 GB) | 7-Zip extraction of the NVIDIA installer (`Display.Driver\nvlti.inf`, `HDAudio\nvhda.inf`, ...). Safe to delete; `Install-DockGpuDriver.ps1 -StageOnly` / `Get-DockDrivers.ps1` re-extract on demand |
| `dock-firmware-V003\` | Extracted copy of the Lenovo dock firmware zip (reference only; never run `UpdateTBTFW.CMD`) |
| `logs\` | Transcripts: `install-20261228-133026.log` (pre-stage; trailing false "not found" error is the fixed post-check parser bug), `restart-devices-20261228-1614.log` (hot-plug restart attempts), `restart-gpu-20261228-1638.log` (GPU-only restart after the 16:33:38 link bounce), `uninstall-vbcable-20261228.log` (VB-Audio removal) |
| `lenovo-v100044-listing.txt` | Archive listing of the local `Downloads\lenovo_thunderbolt_3_graphics_dock_driver_v100044.exe` for reference |

Source references: NVIDIA 582.78 release notes / driver page (Release 580, security update for Maxwell/Volta/Pascal, 2026-09-30); Lenovo DS500314 (Graphics Dock driver V100044, firmware V003; IdeaPad 720S-13IKBR); Lenovo X13 Yoga Gen 1 BIOS `n2uuj41w` (1.61) and TB firmware `n2uth02w` (N2UTF07W/NVM21); Intel Thunderbolt driver 1.41.1379.0; eGPU.io / ThinkPad forum reports on 10DE:1C8D / 1C8C docks and Code 12 on X13-class ThinkPads.
