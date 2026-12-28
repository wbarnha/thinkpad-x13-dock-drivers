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

No BSOD / BugCheck / minidump / LiveKernelReport was produced by any of the above; Windows stopped the
device with Code 43 (or auto-restarted it) and logged nvlddmkm Event 14 each time a drop hit an active
GPU.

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
(cosmetic; the log still shows the before/after states). An under-load tamper attempt
(`Invoke-LoadTamper.ps1 -Step restart-xhci` while a 300 s FurMark was running, 17:29:19) got its UAC
prompt cancelled, so tamper-under-load and Modern Standby tests remain open.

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

*(This table is updated as tests finish.)*

## Next tests

- Root cause of the link drops: physical checks (reseat the dock's captive TB3 cable in the X13, reseat
  the dock PSU barrel connector and outlet), watch whether drops stop. Consider a different TB3 cable
  (if the dock's captive cable can be swapped - it cannot, so a different dock/host for A/B).
- Tamper **under load** (needs UAC approvals; last prompt was cancelled): `restart-xhci`, `restart-gpu`,
  `disable-enable-gpu`, `restart-tb-down`, `restart-tb-up`, `restart-tb-host`, `stop-container` while
  FurMark is running and no link drop is in progress.
- Modern Standby (S0) suspend/resume with and without TB PM.
- Repeated FurMark runs to estimate drop probability per minute and whether workload type matters.
- The FurMark exit code -1073741819 (0xC0000005) on otherwise healthy runs: check without
  `--disable-traces` / with the GUI; it is app-level (GPU stays OK), not a driver failure.
- Check `stop-container` recovery: is a GPU `restart-device`, a container restart, or a service start
  enough to clear "GPU is lost"? (F13 showed PnP OK but NVML lost until the next GPU reset.)
