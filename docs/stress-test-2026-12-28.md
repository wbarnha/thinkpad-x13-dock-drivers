# Stress test / breakage log - Lenovo TB3 Graphics Dock + GTX 1050 + ThinkPad X13 Yoga Gen 1 (2026-12-28)

Goal: deliberately try to break the working NVIDIA 582.78 eGPU setup, characterise how it fails, and
find recovery steps or workarounds. All tests were run live on `DESKTOP-OM9KPRP` with the dock's
internal GTX 1050 (10DE:1C8D / 17AA:5067) and driver 582.78 (32.0.15.8278, `oem56.inf`).

## Tools added in this repo

| File | Purpose |
| --- | --- |
| `tests\Invoke-FurMarkStress.ps1` | Launches FurMark 2 (`furmark.exe --demo <demo> --gpu-index 0 ...`), polls `nvidia-smi` + PnP state every N s into `monitor.csv`, stops at 88 C, writes `summary.txt` + events. No admin needed. |
| `tests\Invoke-LoadTamper.ps1` | Elevated single sabotage step (`restart-gpu`, `disable-enable-gpu`, `remove-scan-gpu`, `restart-xhci`, `restart-tb-down`, `restart-tb-up`, `restart-tb-host`, `stop-container`, `nvhda-disable`, `nvhda-restore`, `restart-codec`, `status`) with 0/8/20 s state snapshots, `nvidia-smi`, and events. |
| `tests\Set-TbPowerManagement.ps1` | Elevated toggle of "Allow the computer to turn off this device to save power" (`root\wmi:MSPower_DeviceEnable`) for the host TB controller `8086:15BF` and/or dock TB xHCI `8086:15D4`: `-Action Enable|Disable|Status -Target Both|Host|Xhci`. |
| `tests\Watch-DockLink.ps1` | Passive observer: samples GPU PnP state + `nvidia-smi` every N s and records every new `nhi` / `nvlddmkm` System event; prints counts of 9003/9007/9008/Event 14. No admin needed. |

FurMark 2.10.2.0 was installed via `winget install Geeks3D.FurMark.2` (Inno Setup).
`furmark.exe --vkinfo`: device 0 = `NVIDIA GeForce GTX 1050` (10DE-1C8D, driver 582.78.0.0, Vulkan 1.4.312), device 1 = Intel UHD.
`furmark.exe --gpuinfo`: GP107, 640 cores / 40 TMUs / 16 ROPs, 4096 MB Micron, VBIOS 86.07.3c.00.46, 1354/1494 MHz core, 7009 MHz memory, 75 W TDP reported.

## Summary of findings

| ID | Trigger | Result | Recovery |
| --- | --- | --- | --- |
| F1 | FurMark **Vulkan** 1280x720 vsync 0, 100% GPU util (16:43:32) | At +16 s (16:43:48, GPU 50 C): `nvlddmkm` **Event 14** `\Device\Video7 - GPU recovery action changed from 0x0 (None) to 0x1 (GPU Reset Required)` + `nhi` 9008 exit RTD3 / 9003 dock disconnected / 9002 connected (16:43:49). GPU -> **Code 43** (`CM_PROB_FAILED_POST_START`), FurMark exits early. xHCI + audio stay OK. | elevated `pnputil /restart-device` on GPU |
| F2 | FurMark **OpenGL** 1280x720 vsync 0, 100% GPU util (16:46:18) | At +56 s (16:47:14, peak 64 C): Event 14 `\Device\Video15` + same `nhi` 9008/9003/9002. GPU -> **Code 43**. | elevated `pnputil /restart-device` on GPU (OK, 49 -> 47 C) |
| F3 | Idle (16:33:38) | Event 14 `\Device\Video7` + `nhi` 9008/9003/9002; GPU -> **Code 43**. | elevated restart-device at 16:37 |
| F4 | Idle, 16:53:49, with TB PM disabled | `nhi` 9003 + Event 14 same second, 9002 at 16:53:51, **no 9008/9007** (NHI was not in RTD3). GPU -> **Code 43**. | elevated restart-device at 17:08:14 |
| F5 | Idle link drops while GPU already Code 43 (16:57:59, 17:05:33) | `nhi` 9003/9002 again (17:05:33 also logged Event 14 while Windows retried the failed GPU). GPU stayed Code 43 until the 17:08:14 restart. | - |
| F6 | TB PM disabled for `8086:15BF` + `8086:15D4` (16:50:17) | One last 9008/9003/9002 at 16:50:17 (GPU idle, survived). FurMark Vulkan 90 s (16:50:24) **passed**: 100% util, peak 69 C, GPU OK, no RTD3 events during the run. | - |
| F7 | Host PM disabled, dock xHCI PM enabled (17:09:20) | FurMark Vulkan 90 s **passed** again: 100% util, peak 69 C, GPU OK, zero `nhi`/`nvlddmkm` events. | - |
| F8 | Host PM re-enabled too (17:11:20, original settings) | 3 s later (17:11:23) link drop: 9003 + Event 14 + 9002; another 9003/9002 at 17:11:34; GPU auto-restarted and came back **OK** at 17:11:41 (nvidia-smi OK, 53 C P8); RTD3 cycling resumed: 9007 at 17:11:51, 9008+9003+9002 at 17:11:54, 9007 at 17:12:13. | automatic (device re-enumerated OK) |
| F9 | FurMark Vulkan 60 s with PM enabled (17:12:22) | **Passed**: 100% util, peak 70 C, GPU OK, zero events during run (NHI stayed in RTD3). FurMark exit code `-1073741819` (0xC0000005) at teardown - app-level exit crash, GPU stayed OK. | - |
| F10 | Passive watch 17:14:42-17:18:48 (240 s, poll 5 s, no other activity) | **0** link disconnects (9003), 0 RTD3 events, 0 Event 14; GPU stayed OK (48 C, P8). | - |
| F11 | FurMark Vulkan 300 s soak (17:19:11, PM enabled) | **Failed at +36 s** (17:19:48, peak 64 C): Event 14 + `nhi` 9008/9003/9002 -> **Code 43** (6 samples). | elevated restart-device at 17:21 (inside matrix startup) |
| F12 | FurMark Vulkan 300 s soak (17:29:04, PM enabled, GPU OK) | **Passed**: 49 samples, 100% util, **peak 78 C**, GPU OK after (65 C, P8), **0 events during run**; elapsed 312.6 s. FurMark exit code `-1073741819` at teardown (GPU unaffected). | - |
| F13 | TamperMatrix, idle, 17:21:12-17:25:59 (`tests\Invoke-TamperMatrix.ps1`) | See "TamperMatrix findings" below. Every GPU PnP restart/disable-enable/remove caused a TB link bounce (`nhi` 9008/9003/9002); the GPU came back OK each time. `stop-container` wedged NVML ("GPU is lost") without any event; `remove-scan-gpu` re-enumerated as driverless "Video Controller (VGA Compatible)" then auto-installed NVIDIA from DriverStore and ended OK. | matrix's own `pnputil /restart-device` + PnP reinstall |
| F14 | **Under load** (FurMark 100%, 63 C): `restart-xhci` dock xHCI (17:49:29) | No effect on the GPU or FurMark: +11 s 68 C/100%/P0, +31 s 70 C/100%/P0, no events from the step. An unrelated link drop landed later at 17:51:11 (Event 14 + 9008/9003/9002; 17:51:32-34 9003/9002); GPU auto-restarted OK (arrival 17:51:36); FurMark exited 17:51:42 (exit -1073741819, elapsed 140.1 s). End OK 58 C P8. | automatic |
| F15 | **Under load** (100%, 61 C): `restart-gpu` (17:54:27) | FurMark exited by +14 s (exit -1073741819); GPU OK (53 C P3 -> P8 51 C); events 17:54:33 9008/9003/9002, 17:54:54 9007; no Event 14. End OK 50 C P8. | automatic (GPU restart) |
| F16 | **Under load** (100%, 62 C): `restart-tb-down` - dock TB downstream port `15D3 ...4DD1611098B7D00008` (17:55:39) | pnputil success; +14 s FurMark still alive but GPU util dropped to **0%** (P0, 53 C); events 17:55:46 9008/9003/9002, 17:56:13 9007; +36 s FurMark exited (exit -1073741819, elapsed 56.3 s). GPU PnP stayed OK throughout; end OK 49 C P8. | app crash only |
| F17 | **Under load** (95%, 62 C): `stop-container` (17:57:20) | Service stopped 3 s and restarted; FurMark kept running at 97% util (64 -> 67 -> 69 C, P0); no events; FurMark ended 17:58:57 (elapsed 105.1 s, exit -1073741819). End OK 56 C P8. Unlike idle F13, no "GPU is lost" this time. | none needed |
| F18 | **Under load** (99-100%, 65 C): `restart-tb-up` - dock TB upstream port `15D3 ...U4DD1611098B7D00000` (17:59:27) | pnputil success; events 17:59:36 9008/9003/9002, 18:00:33 9007. At +54 s: FurMark exited, GPU and dock xHCI **Error / CM_PROB_NORMAL_CONFLICT (Code 12)**, codec **Absent**, `nvidia-smi: Failed to initialize NVML: Not Found`. FurMark ended 18:00:43 (elapsed 83 s, exit -1073741819). Script's recovery `pnputil /restart-device GPU` started, then the machine **bugchecked**: **0x3B SYSTEM_SERVICE_EXCEPTION** (0xC0000005 at `0xfffff80730aece76`), WER 1019: "Possibly related driver: **dxgkrnl.sys**". Boot 18:02:05; dump `C:\Windows\Minidump\122826-31703-01.dmp` (4,733,094 B). After reboot the dock re-enumerated at 18:02:38 and was READY again. | reboot |
| F19 | **Second bugcheck ~7 min after the reboot** (boot 18:02:05, crash ~18:09:1x, idle) | **0x7E SYSTEM_THREAD_EXCEPTION_NOT_HANDLED** (0xFFFFFFFFC0000005 at `0xfffff80364e9a8b4`), WER 1019: "Possibly related driver: **RtUsbA64.sys**" = Realtek USB Audio **6.3.9600.97** (2017-06-14, service `RtkUsbAD`, `oem205.inf` / `rtxusbad.inf`) for the dock's 3.5 mm jack (`USB\VID_17EF&PID_3064&MI_00`). Boot 18:09:27; dump `C:\Windows\Minidump\122826-26234-01.dmp` (5,379,497 B). | reboot |

No BSOD occurred during F1-F17 (all failures were Code 43 / app crashes). **F18 and F19 each produced a
BSOD** (`0x3B` in `dxgkrnl.sys` while recovering from the under-load upstream-port restart, and `0x7E`
in the 2017 Realtek USB Audio driver `RtUsbA64.sys` minutes after the reboot). Details in "BSODs" below.

### TamperMatrix findings (F13, idle, 17:21:12-17:25:59, log `logs\stress\matrix-20261228-172112.log`)

Started from GPU Code 43 (left over from F11); the matrix's startup recovery (`pnputil /restart-device`)
restored it to OK before the first step.

| Step | What happened | Outcome |
| --- | --- | --- |
| `stop-container` | `Stop-Service NVDisplay.ContainerLocalSystem`, 3 s, `Start-Service` | PnP stayed `OK`, but 14 s later `nvidia-smi` failed: `Unable to determine the device handle for GPU0: 0000:0C:00.0: GPU is lost. Reboot the system to recover this GPU`. No `nhi`/`nvlddmkm` event at that moment. |
| `restart-xhci` | `pnputil /restart-device` dock xHCI `8086:15D4` | pnputil printed `System reboot is needed to complete configuration operations!`; 17:22:08 Event 14 + 9008/9003/9002 -> GPU **Code 43** (recovered by the matrix's restart-device; next step shows GPU OK). xHCI itself stayed OK. |
| `nvhda-disable` | `sc config NVHDA start= disabled` + restart codec | Codec `Error / CM_PROB_DISABLED_SERVICE`; GPU unaffected (50 C P8). |
| `nvhda-restore` | `sc config NVHDA start= demand` + restart codec | Codec back to `OK`, `NVHDA.Start=3`. |
| `restart-codec` | restart codec | OK. |
| `restart-gpu` | restart GPU | GPU OK (50 C P0 -> 48 C P8); link bounce at 17:24:09 (9008/9003/9002), RTD3 re-entered 17:24:29 (9007). |
| `disable-enable-gpu` | disable, 4 s, enable | Disabled -> `CM_PROB_DISABLED`, enabled -> OK (50 C P0 -> 48 C P8); link bounce at 17:24:36 (9008/9003/9002), 9007 at 17:24:56. |
| `remove-scan-gpu` | remove GPU, 3 s, `pnputil /scan-devices` | Removed -> `CM_PROB_NOT_CONFIGURED` for >14 s; link bounce at 17:25:11 (9008/9003/9002). Device re-enumerated at 17:25:45 as generic **`Video Controller (VGA Compatible)`** with empty driver properties (`nvidia-smi` unusable); Windows then installed NVIDIA 582.78 from the DriverStore again. At 17:28:05: `Status=OK Provider=NVIDIA Version=32.0.15.8278 Inf=oem56.inf`, `nvidia-smi` 47 C P8, readiness READY. Recovery took ~2 min. |

Notes: recovery messages from `Invoke-TamperMatrix.ps1`'s helper were swallowed by `[void](...)` in this run
(cosmetic; the log still shows the before/after states). The first under-load tamper attempt (17:29:19)
had its UAC prompt cancelled; the tests below were then run with one UAC prompt each via
`tests\Invoke-UnderLoadTest.ps1` (recover -> FurMark -> wait for >=80% util -> sabotage -> snapshots ->
events).

### Under-load tamper tests F14-F19 (all with FurMark Vulkan 1280x720 at 95-100% util)

Logs: `logs\stress\underload-<timestamp>-<step>\transcript.log` + `furmark-gpudata.csv`.

| # | Step (abstraction) | GPU under test | What broke | Recovered? |
| --- | --- | --- | --- | --- |
| F14 | `restart-xhci` (dock USB controller `8086:15D4`) | 100%, 63-70 C, P0 | Nothing from the step; later unrelated link drop (17:51:11) -> Event 14, auto-restart OK, FurMark crashed | automatic |
| F15 | `restart-gpu` (GPU device) | 100%, 61 C, P0 | FurMark crashed (0xC0000005); GPU back OK in <14 s; link bounce 9008/9003/9002 | automatic |
| F16 | `restart-tb-down` (dock TB downstream switch port `15D3 ...08`) | 100%, 62 C, P0 | GPU util fell to 0%, FurMark crashed ~36 s later; link bounce; GPU PnP stayed OK | GPU OK, app crashed |
| F17 | `stop-container` (NVDisplay.ContainerLocalSystem 3 s) | 95-97%, 62-69 C, P0 | Nothing; FurMark completed | - |
| F18 | `restart-tb-up` (dock TB upstream switch port `15D3 ...U4DD...`) | 99-100%, 65 C, P0 | GPU + dock xHCI -> **Code 12** (`CM_PROB_NORMAL_CONFLICT`), audio codec gone, FurMark crashed; **BSOD 0x3B in dxgkrnl.sys** during recovery | reboot (18:02:05) |
| F19 | (after reboot, idle) | - | **BSOD 0x7E in RtUsbA64.sys** (Realtek USB Audio 2017) ~7 min after boot | reboot (18:09:27) |

### BSODs produced by the stress campaign

| # | Time (crash -> boot) | Bugcheck | Parameters | WER 1019 "possibly related driver" | Dump |
| --- | --- | --- | --- | --- | --- |
| 1 | ~18:01:5x -> 18:02:05 | `0x3B SYSTEM_SERVICE_EXCEPTION` | `0xC0000005` (access violation), fault addr `0xfffff80730aece76`, `0xffff860ecb18dd60`, `0x0` | `dxgkrnl.sys` (DirectX Graphics kernel) | `C:\Windows\Minidump\122826-31703-01.dmp` (4,733,094 B, 18:02:32) |
| 2 | ~18:09:1x -> 18:09:27 | `0x7E SYSTEM_THREAD_EXCEPTION_NOT_HANDLED` | `0xFFFFFFFFC0000005`, fault addr `0xfffff80364e9a8b4`, `0xffffed81025bef98`, `0xffffed81025be7b0` | `RtUsbA64.sys` (Realtek USB Audio 6.3.9600.97, 2017-06-14) | `C:\Windows\Minidump\122826-26234-01.dmp` (5,379,497 B, 18:09:49) |

Notes on the two BSODs:

- **BSOD 1 (0x3B, dxgkrnl.sys)** was triggered by F18: restarting the dock's Thunderbolt *upstream* switch
  port while FurMark was at 100% left the GPU and the dock xHCI in Code 12 (`CM_PROB_NORMAL_CONFLICT`)
  and removed the audio codec; the recovery `pnputil /restart-device GPU` was running when the DirectX
  Graphics kernel hit an access violation. The transcript ends mid-recovery (machine died).
- **BSOD 2 (0x7E, RtUsbA64.sys)** happened ~7 minutes after the first reboot, while the machine was idle
  (no stress test running). `RtUsbA64.sys` is the 2017 Realtek USB Audio kernel driver from the old Lenovo
  V100044 bundle, bound to the dock's 3.5 mm audio (`USB\VID_17EF&PID_3064&MI_00`, `Realtek USB Audio`,
  `oem205.inf`, service `RtkUsbAD`). After the first reboot the dock had re-enumerated (TB connected
  18:02:38) and this device loaded; it is not the NVIDIA driver and was not being touched by the tests at
  that moment. This is the same class of old third-party kernel driver that the original Lenovo bundle
  brought in; the design kept it because it made the 3.5 mm jack work.
- Minidumps are not readable by a normal user (`C:\Windows\Minidump` needs elevation) and no debugger is
  installed; the bugcheck codes, parameters and WER driver hints above come from the System event log
  (Event 1001/1019 at 18:02:37 and 18:09:53, Event 41 at 18:02:12 and 18:09:33). The `minidump` Python
  package is installed and a parser is ready once the dumps can be copied to a readable folder (one UAC
  prompt) or the machine is rebooted with the dumps read by an elevated helper.
- State after reboot 2 (18:09:27): GPU `OK` (NVIDIA 32.0.15.8278, `nvidia-smi` 38-39 C P8), dock xHCI
  `OK`, `NVIDIA High Definition Audio` `OK`, `Realtek USB Audio` `OK` (still the 2017 driver). No further
  bugcheck as of 18:25.

### Immediate recommendations from F18/F19

1. **Do not repeat `restart-tb-up` / `restart-tb-host` under GPU load** (it produced Code 12 + BSOD 0x3B).
   `restart-tb-down`, `restart-gpu`, `restart-xhci`, `stop-container` were survived under load (app crash
   at worst).
2. **Get rid of the 2017 Realtek USB Audio driver** for the dock (`oem205.inf`/`RtkUsbAD`, driver
   `RtUsbA64.sys` 6.3.9600.97) or disable the device: either uninstall the Realtek USB Audio driver
   package and let the inbox `usbaudio2.sys` class driver handle `USB\VID_17EF&PID_3064&MI_00` (the jack
   should still work as a generic USB audio device), or disable the device if the jack is not needed.
   This is now the most likely BSOD source left in the stack.
3. Once the dumps are readable, run `!analyze -v` (or the Python minidump parser) on `122826-31703-01.dmp`
   and `122826-26234-01.dmp` to confirm the faulting stack (`dxgkrnl.sys` / `RtUsbA64.sys`).

### BSOD follow-up: crashes 3 and 4, WinDbg dump analysis (18:26-18:40)

The machine kept crashing while idle. Crash log after copying the dumps (files now readable in
`logs\crash\`, WinDbg installed via `winget install Microsoft.WinDbg`, `kd.exe -z <dump> -y srv*<cache>*https://msdl.microsoft.com/download/symbols -c "!analyze -v; q"`; outputs `analysis-31703.txt`,
`analysis-26234.txt`, `analysis-27546.txt`, `analysis-19750.txt`, `blackbox-27546.txt`, `blackbox-19750.txt`):

| # | Crash time -> boot | Bugcheck | Dump | `!analyze -v` result |
| --- | --- | --- | --- | --- |
| 1 | 18:00:50 -> 18:02:05 | `0x3B` | `122826-31703-01.dmp` | AV at `dxgkrnl!DXGAUTOPUSHLOCKSHARED::DXGAUTOPUSHLOCKSHARED+0x16`; stack `DXGK_VIRTUAL_GPU_PARAV::VirtualGpuDriverEscape` <- `DxgkDdiVirtualGpuDriverEscape` <- `DpiDispatchIoctl` <- `NtDeviceIoControlFile`; **PROCESS_NAME: vmwp.exe** (Hyper-V / WSL VM worker doing a vGPU escape ioctl). Followed F18 (GPU in Code 12). `FAILURE_BUCKET_ID: AV_dxgkrnl!DXGAUTOPUSHLOCKSHARED::DXGAUTOPUSHLOCKSHARED`. |
| 2 | 18:08:56 -> 18:09:27 | `0x7E` | `122826-26234-01.dmp` | AV at **`RtUsbA64+0x1a8b4`** (stack `RtUsbA64+0x1dff`, `ks!WPP_...`); PROCESS_NAME: System. `FAILURE_BUCKET_ID: AV_RtUsbA64!unknown_function`. Confirms the 2017 Realtek USB Audio 6.3.9600.97 driver for the dock's 3.5 mm jack. |
| 3 | 18:26:46 -> 18:27:17 | `0x18` REFERENCE_BY_POINTER | `122826-27546-01.dmp` | `nt!ObfDereferenceObjectWithTag+0x7a` <- `nt!PnpCompleteDeviceEvent+0x94` <- `nt!PnpDeviceEventWorker+0x142` (kernel PnP device-event worker over-dereferenced an object). `FAILURE_BUCKET_ID: 0x18_OVER_DEREFERENCE_nt!ObfDereferenceObjectWithTag`. `!blackboxpnp`: **DeviceId = the dock GPU** `PCI\VEN_10DE&DEV_1C8D&SUBSYS_506717AA&REV_A1\8&274c91ce&1&0008000800E4`, PnpEventInformation 3, PnpProblemCode **43** (CM_PROB_FAILED_POST_START), event completed (`PnpEventInProgress 0`). Followed the 18:19:40 link drop that put the GPU into Code 43. |
| 4 | 18:31:22 -> 18:32:27 | `0x7E` (`0xC0000005` at `0xfffff8059c533746`) | `122826-19750-01.dmp` | AV at **`nt!PnpRecordBlackboxPnpEventInformation+0x42`** <- `nt!PnpProcessQueryRemoveAndEject+0x254` <- `nt!PnpProcessTargetDeviceEvent+0xe7` <- `nt!PnpDeviceEventWorker+0x28e`; PROCESS_NAME: System. `FAILURE_BUCKET_ID: AV_nt!PnpRecordBlackboxPnpEventInformation`. `!blackboxpnp`: **DeviceId = the dock GPU** `PCI\VEN_10DE&DEV_1C8D...`, PnpEventInformation 2, PnpEventInProgress 1, PnpProblemCode **24** (CM_PROB_DEVICE_NOT_THERE). Crash was 6 s after the 18:31:16 link drop - the GPU had vanished and the kernel PnP worker faulted while recording the query-remove/eject event. **Not RtUsbA64.** |

Additional observations:

- **WHEA-Logger Event 1** "A fatal hardware error has occurred" was logged at 18:02:40 (after crash 1) and
  18:32:51 (after crash 4). CPER decode (`whea-180240-501974.hex`, `whea-183251-502747.hex`): signature
  `CPER`, revision 0x0210, severity 1, 1 section at offset 0xC8 length 0xC20, section type
  `81212a96-09ed-4996-9471-8d729c8e69ed` = **Firmware Error Record Reference** (3104-byte opaque firmware
  blob; the two records differ in only 2 fields). Cannot be decoded further without the vendor record
  format; they are logged right after crashes 1 and 4.
- The WER ReportQueue contained ~50 **old LiveKernelEvent reports** (`Kernel_141_*`, `Kernel_1b0_*`,
  `Kernel_144_*`, `Kernel_124_*`, parameters `aaaaaaaaaaaaaaaa`, dumps named `WATCHDOG-20261126-*.dmp` from
  2026-11-26) that WER archived during 18:28-18:30; they are not from today's tests.
- After boot 4 (18:32:27): the **dock is not enumerated** - no `nhi` 9002 connect event, 0 `VID_17EF` nodes,
  GPU and Realtek USB Audio non-present; host TB controller `8086:15BF` is OK. (Dock unplugged or off;
  earlier boots re-enumerated it ~20 s after boot.) No further bugcheck as of 18:45.

Current risk picture for the BSOD problem (the original question):

- Four crashes, four distinct mechanisms, **none in nvlddmkm / NVIDIA 582.78**:
  1. `dxgkrnl.sys` vGPU-escape AV (`DXGAUTOPUSHLOCKSHARED`) from `vmwp.exe` after F18 forced the GPU into
     Code 12 (Hyper-V/WSL VM was running).
  2. `RtUsbA64.sys` (2017 Realtek USB Audio 6.3.9600.97) AV during idle.
  3. `nt` PnP device-event worker over-deref (`PnpCompleteDeviceEvent`, `0x18`) while processing the dock
     GPU's Code 43 state after a link drop.
  4. `nt` PnP device-event worker AV (`PnpRecordBlackboxPnpEventInformation`) while processing the dock
     GPU's disappearance (problem 24, CM_PROB_DEVICE_NOT_THERE) 6 s after a link drop.
- Crashes 3 and 4 are Windows kernel PnP-worker bugs triggered by the dock GPU dropping out (the sporadic
  link drops from F4-F12); crash 2 is the obsolete Realtek driver; crash 1 needs the GPU in Code 12 plus
  Hyper-V vGPU activity.
- Mitigations: remove/disable the 2017 Realtek USB Audio driver (or leave the dock unplugged), avoid
  triggering more GPU-drop events until then, and never re-run TB-port resets under load. Switching the
  NVIDIA kernel driver to `nvdriver-windows` would not address any of these four stacks.

### Cleanup applied 2026-12-28 18:45: 2017 Realtek USB Audio driver removed

Elevated cleanup (log `logs\crash\remove-rtusb-20261228-184532.log`; dock was not connected at the time):

- `pnputil /delete-driver <oem> /uninstall /force` succeeded for all five Realtek packages:
  `oem184.inf` (rtxusbad.inf), `oem205.inf` (rtxusbad2.inf - the bound one), `oem206.inf` (rtxusbad3.inf),
  `oem207.inf` (rtxusbsf.inf), `oem208.inf` (rtxusbwc.inf) - all 6.3.9600.97 / 2017-06-07.
- Deleted service `RtkUsbAD`, leftover `C:\Windows\System32\drivers\RtUsbA64.sys`,
  `C:\Program Files (x86)\Realtek\Audio` (+ empty `Realtek`), the InstallShield record
  `InstallShield Installation Information\{0A46A65D-89AC-464C-8026-3CD44960BD04}`, and the
  "Lenovo Thunderbolt 3 Graphics Dock USB Audio Driver" uninstall registry key.
- Verification: 0 `rtxusb*` packages in `pnputil /enum-drivers`, 0 `rtxusb*` folders in the DriverStore,
  service key absent, driver file absent, app entry absent.
- Pending: reconnect the dock and confirm `USB\VID_17EF&PID_3064&MI_00` binds to the inbox USB audio class
  driver (`usbaudio2.inf` / `usbaudio.inf` / `wdma_usb.inf`) instead of `RtUsbA64.sys`, then repeat the
  idle/FurMark soak to confirm the 0x7E source is gone. Do NOT reinstall the Lenovo V100044 package.

### Verification after Realtek removal (19:01-19:10)

- **Reconnect #1 (18:47:21):** the link dropped 13 s later (18:47:34 `nhi` 9003 + `nvlddmkm` Event 14; 9002 at
  18:47:36; RTD3 at 18:47:51). GPU was left **Code 47 `CM_PROB_HELD_FOR_EJECT`**, dock xHCI **Code 10
  `CM_PROB_FAILED_START`**, 0 `VID_17EF` nodes. Elevated recovery (`logs\stress\fix-enum-20261228-185342.log`):
  xHCI restart -> still Code 10; GPU restart -> `System reboot is needed...`, Code 14 `CM_PROB_NEED_RESTART`;
  GPU remove + scan -> came back **Code 43** (`CM_PROB_FAILED_POST_START`), xHCI still Code 10. No BSOD.
- **Physical unplug/replug (19:01:01-04, `nhi` 9008/9003 at 19:01:01, 9002 at 19:01:04, RTD3 at 19:01:20):**
  everything enumerated OK - GPU `Status=OK` NVIDIA 32.0.15.8278 `oem56.inf` (arrival 19:01:05), `nvidia-smi`
  works, xHCI OK, 10 `VID_17EF` nodes OK.
- **3.5 mm audio binding (inbox driver confirmed):** `USB\VID_17EF&PID_3064&MI_00` = **"Lenovo Thunderbolt3
  Graphics Dock Audio"**, `Status=OK`; DriverDesc `USB Audio Device`, Provider **Microsoft**, Version
  **10.0.26100.10248**, INF **`wdma_usb.inf`**, service **`usbaudio`**. Audio endpoints present and OK:
  `Headphones (Lenovo Thunderbolt3 Graphics Dock Audio)` and `Microphone (Lenovo Thunderbolt3 Graphics Dock
  Audio)`. `RtkUsbAD`/`RtUsbA64.sys` is gone and never loaded.
- **Idle watch 19:02:44-19:04:46 (120 s):** 0 link disconnects, 0 RTD3 events, 0 Event 14, GPU OK.
- **FurMark Vulkan 1280x720 180 s (19:04:53-19:07:4x):** 23 samples, 100% util, peak 71 C. At **19:07:22**
  (~149 s in) a link drop landed: `nhi` 9008/9003 + `nvlddmkm` Event 14, 9002 at 19:07:24, RTD3 at 19:07:50.
  GPU -> **Code 43** (`CM_PROB_FAILED_POST_START`, arrival 19:07:26); nvidia-smi unusable. Dock xHCI and the
  inbox audio device/endpoints **stayed OK** through the drop. No BSOD.
- **Recovery 19:09:00:** elevated `pnputil /restart-device` GPU -> `Status=OK`, `nvidia-smi` 53-56 C P8;
  readiness READY. No bugchecks since boot 18:32:27 (as of 19:10).
- Conclusion: the Realtek `0x7E` source is removed and the jack works on the Microsoft inbox driver; the
  remaining failure is the still-unexplained sporadic Thunderbolt link drop -> `nvlddmkm` Event 14 -> GPU
  Code 43. No BSOD occurred during this reconnect/soak cycle.

## Revised working hypothesis (after F4-F10)

The primary fault is **sporadic Thunderbolt link drops**: the dock disconnects for ~1-2 s and reconnects
(`nhi` 9003 -> 9002). They are not continuous while quiet (F10: none in 4 min) but show up repeatedly
during active periods (16:33, 16:43, 16:47, 16:53, 16:57, 17:05, 17:11; gaps 3-10 min).

- With TB power management **enabled**, the NHI sits in runtime D3 most of the time, so a link drop /
  RTD3 cycle is logged as 9008 (exit RTD3) -> 9003 -> 9002, then 9007 (enter RTD3) ~16-30 s later.
- With TB PM **disabled**, the NHI stays in D0; drops still happen (16:53:49, 16:57:59, 17:05:33) and
  show only 9003 -> 9002. Disabling PM therefore removes the 9007/9008 RTD3 churn but does **not** stop
  the link drops. The passing FurMark runs (F6, F7, F9) were runs during which no link drop happened;
  the failing runs (F1, F2) were runs where a drop landed mid-workload.
- When a drop lands while `nvlddmkm` is active/starting, the GPU is reset by the driver (Event 14).
  Outcome is either Code 43 (needs `pnputil /restart-device` / replug) or automatic re-enumeration to OK
  (observed at 17:11:41 when idle). Load raises the chance a drop lands during a live GPU session.
- The cause of the link drops themselves is still open: candidates are the dock's captive cable /
  connector seating, the dock PSU, dock firmware 26.0, host TB NVM 21:3 / BIOS, or a software/session
  event that toggles the tunnel. Not yet correlated with temperature (failures at 50 C and 64 C; passes
  at 69-70 C) or with TB PM state.

## Evidence

Artifacts are in `logs\stress\` (git-ignored):

- `furmark-20261228-164330\` (F1): `monitor.csv` 35 C P8 -> 37 -> 47 -> 50 C at 100% util (1417-1430 MHz) until 16:43:48, then empty telemetry; `summary.txt` lists 16:43:48 Event 14 + `nhi` 9008/9003/9002.
- `furmark-20261228-164618\` (F2): `monitor.csv` 39 -> 64 C at 88-100% util (1468-1480 MHz) until 16:47:16; `summary.txt` lists 16:47:14 Event 14 + `nhi` 9008/9003/9002.
- `furmark-20261228-165024\` (F6): 24 samples, peak 69 C, 100% util, GPU OK throughout, 0 events during run; `nhi` only 16:50:17/18.
- `furmark-20261228-170927\` (F7): 16 samples, peak 69 C, 100% util, GPU OK after (59 C, P3 -> later P8), 0 events; exit code -1073741819 at teardown.
- `furmark-20261228-171221\` (F9): 11 samples, peak 70 C, 100% util, GPU OK before/after, only event since 17:12:05 was 17:12:13 9007.
- `watch-20261228-171442\` (F10): `watch.log`: `WATCH end 17:18:48 link_disconnects(9003)=0 rtd3_enter(9007)=0 rtd3_exit(9008)=0 event14=0 gpu_end=OK/CM_PROB_NONE`; `samples.csv` 48 rows.
- `tamper-20261228-164452-restart-gpu.log`, `tamper-20261228-164809-restart-gpu.log`, `tamper-20261228-170814-restart-gpu.log`: Code 43 -> OK each time, `nvidia-smi` OK.
- `pm-20261228-165016-disable-both.log`, `pm-20261228-170920-enable-xhci.log`, `pm-20261228-171120-enable-host.log`.
- `underload-20261228-174918-restart-xhci\`, `underload-20261228-175416-restart-gpu\`, `underload-20261228-175527-restart-tb-down\`, `underload-20261228-175704-stop-container\`, `underload-20261228-175915-restart-tb-up\` (F14-F18): `transcript.log` + `furmark-gpudata.csv` per step.
- `C:\Windows\Minidump\122826-31703-01.dmp` (BSOD 1), `C:\Windows\Minidump\122826-26234-01.dmp` (BSOD 2) - local only, not committed.

Representative `nvlddmkm` Event 14 (same shape each time; `\Device\VideoNN` increments):
`\Device\Video11 | GPU recovery action changed from 0x0 (None) to 0x1 (GPU Reset Required) | 0 | 0 | 0 | 0 | 2 | 0 | 48 | 0 | 0 | 0 | 0 | 0 | 14 | 0 | 170 | 192 | 0 ...`

## Test log (chronological, 2026-12-28)

| Time | Test | Outcome |
| --- | --- | --- |
| 16:33:38 | idle | Event 14 + 9008/9003/9002 -> Code 43; recovered 16:37 (restart-device) |
| 16:43:32 | FurMark Vulkan 1280x720 60 s | fail at +16 s, 50 C, Event 14 + 9008/9003/9002 -> Code 43; recovered 16:44-45 |
| 16:46:18 | FurMark OpenGL 1280x720 60 s | fail at +56 s, 64 C, Event 14 + 9008/9003/9002 -> Code 43; recovered 16:48 |
| 16:50:17 | disable TB PM (15BF+15D4) | 9008/9003/9002, GPU idle survived |
| 16:50:24 | FurMark Vulkan 1280x720 90 s | pass: 100% util, peak 69 C, GPU OK, 0 events during run (exit code not captured - wrapper bug, fixed) |
| 16:53:49 | idle, TB PM disabled | 9003 + Event 14 + 9002 (no 9008) -> Code 43; unresolved until 17:08 |
| 16:54:49 | FurMark Vulkan 300 s attempt | aborted after 7.9 s (0xC0000005) because GPU already Code 43 |
| 16:57:59 | idle, GPU Code 43 | 9003/9002 only |
| 17:05:33 | idle, GPU Code 43 | 9003 + Event 14 + 9002 (Windows retry) |
| 17:08:14 | elevated restart-gpu | Code 43 -> OK (44 -> 43 C) |
| 17:09:20 | enable xHCI PM only (host PM disabled) | state: Host=False, Xhci=True |
| 17:09:27 | FurMark Vulkan 1280x720 90 s | pass: 100% util, peak 69 C, GPU OK, 0 events (exit -1073741819 at teardown) |
| 17:11:20 | enable host PM (both enabled again) | 17:11:23 9003 + Event 14 + 9002; 17:11:34 9003/9002; GPU auto-restarted OK at 17:11:41; 17:11:51 9007; 17:11:54 9008/9003/9002; 17:12:13 9007 |
| 17:12:22 | FurMark Vulkan 1280x720 60 s (PM enabled) | pass: 100% util, peak 70 C, GPU OK, 0 events during run (exit -1073741819 at teardown) |
| 17:14:42-17:18:48 | passive watch, no activity | 0 link drops, 0 RTD3 events, GPU OK throughout |
| 17:19:11 | FurMark Vulkan 300 s soak (PM enabled) | **fail at +36 s** (17:19:48, 64 C, Event 14 + 9008/9003/9002) -> Code 43 |
| 17:21:12-17:25:59 | TamperMatrix idle (F13) | recovery at start; stop-container wedged NVML ("GPU is lost"); restart-xhci hit Event 14 + link bounce -> Code 43 (recovered); nvhda disable/restore OK; restart-gpu / disable-enable OK with link bounces; remove-scan re-enumerated as generic VGA then auto-reinstalled NVIDIA -> OK by 17:28 |
| 17:29:04 | FurMark Vulkan 300 s soak (PM enabled) | **pass**: 49 samples, 100% util, peak 78 C, 0 events, GPU OK after; exit -1073741819 at teardown |
| 17:29:19 | UAC prompt for `restart-xhci` tamper during FurMark | cancelled by user - not executed |
| 17:38:17 | idle | link drop (9008/9003/9002) + Event 14 -> Code 43 (idle, ~3 min after the soak; NHI had been in RTD3 since 17:20:16) |
| 17:46:43 | `restart-xhci` tamper (no FurMark) | ran on an already-Code-43 GPU (from 17:38:17); no change; GPU stayed Code 43 |
| 17:49:18-17:51:42 | Under-load `restart-xhci` (F14) | step had no effect; later link drop 17:51:11 -> Event 14, GPU auto-restarted OK 17:51:36; FurMark crashed 17:51:42 |
| 17:54:16-17:55:04 | Under-load `restart-gpu` (F15) | FurMark crashed; GPU OK; link bounce 17:54:33 |
| 17:55:27-17:56:28 | Under-load `restart-tb-down` (F16) | GPU util 0% after step; FurMark crashed; GPU PnP OK; link bounce 17:55:46 |
| 17:57:05-17:58:57 | Under-load `stop-container` (F17) | no effect; FurMark completed at 97% util; 0 events |
| 17:59:15-18:01:5x | Under-load `restart-tb-up` (F18) | Code 12 for GPU + xHCI, codec gone, FurMark crashed 18:00:43, recovery started -> **BSOD 0x3B dxgkrnl.sys**, boot 18:02:05 |
| 18:02:05-18:09:1x | after reboot 1 (idle) | dock re-enumerated at 18:02:38; **BSOD 0x7E RtUsbA64.sys** ~7 min later, boot 18:09:27 |
| 18:09:27-18:25 | after reboot 2 | READY: GPU OK (38-39 C P8), xHCI OK, audio OK, Realtek USB Audio still on the 2017 driver; no further bugcheck |

*(This table is updated as tests finish.)*

## Next tests

- **Replace/remove the 2017 Realtek USB Audio driver** (`RtUsbA64.sys` 6.3.9600.97, `oem205.inf`,
  `RtkUsbAD`) for the dock jack: uninstall the driver package (let inbox `usbaudio2.sys` bind
  `USB\VID_17EF&PID_3064&MI_00`) or disable the device; then re-run idle + FurMark soak to confirm no
  more 0x7E.
- Copy `C:\Windows\Minidump\122826-31703-01.dmp` and `122826-26234-01.dmp` to a readable folder (one UAC)
  or reboot with an elevated helper and parse them (`!analyze -v` / `minidump` Python package) to confirm
  the stacks behind `dxgkrnl.sys` and `RtUsbA64.sys`.
- Still untested under load: `disable-enable-gpu`, `remove-scan-gpu`, `restart-tb-host` (the last one is
  expected to be as destructive as F18 - do it only deliberately, not with unsaved work).
- Modern Standby (S0) suspend/resume with and without TB PM.
- Root cause of the link drops: physical checks (reseat the dock's captive TB3 cable in the X13, reseat
  the dock PSU barrel connector and outlet), watch whether drops stop.
- Repeated FurMark runs to estimate drop probability per minute; the FurMark exit code -1073741819
  (0xC0000005) on otherwise healthy runs (app-level, GPU stays OK).
