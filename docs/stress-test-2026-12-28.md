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

FurMark 2.10.2.0 was installed via `winget install Geeks3D.FurMark.2` (Inno Setup).
`furmark.exe --vkinfo`: device 0 = `NVIDIA GeForce GTX 1050` (10DE-1C8D, driver 582.78.0.0, Vulkan 1.4.312), device 1 = Intel UHD.
`furmark.exe --gpuinfo`: GP107, 640 cores / 40 TMUs / 16 ROPs, 4096 MB Micron, VBIOS 86.07.3c.00.46, 1354/1494 MHz core, 7009 MHz memory, 75 W TDP reported.

## Summary of findings

| ID | Trigger | Result | Recovered by |
| --- | --- | --- | --- |
| F1 | FurMark **Vulkan** `furmark-vk` 1280x720, vsync 0, 100% GPU util (16:43:32) | After ~16 s (16:43:48, GPU 50 C): `nvlddmkm` **Event 14** `\Device\Video7 - GPU recovery action changed from 0x0 (None) to 0x1 (GPU Reset Required)` + `nhi` 9008 exit RTD3 / 9003 dock disconnected / 9002 connected (16:43:49). GPU returns as **Code 43** (`CM_PROB_FAILED_POST_START`); FurMark ends prematurely. Dock xHCI + audio stay OK. | elevated `pnputil /restart-device` on GPU (OK, 39-41 C) |
| F2 | FurMark **OpenGL** `furmark-gl` 1280x720, vsync 0, 100% GPU util (16:46:18) | After ~54 s (16:47:14, peak 64 C): `nvlddmkm` Event 14 `\Device\Video15` + the same `nhi` 9008/9003/9002 sequence. GPU -> **Code 43**. FurMark completes its elapsed window but the GPU is dead afterwards. | elevated `pnputil /restart-device` on GPU (OK, 49 -> 47 C) |
| F3 | Idle (no workload; 16:33:38) | Same **Event 14** (`\Device\Video7`) + `nhi` 9008/9003/9002 link bounce; GPU -> **Code 43**. xHCI/audio OK. | elevated `pnputil /restart-device` on GPU (OK) |
| F4 | TB power management disabled (F6) | One final `nhi` 9008/9003/9002 at 16:50:17 while the GPU was idle (it survived). Then **FurMark Vulkan 90 s ran to completion at 100% util, peak 69 C, GPU stayed OK, and no RTD3 events occurred during the run**. | - |
| F5 | Pattern across F1-F3 and the hot-plug events earlier today | The host TB controller (`nhi`) enters **RTD3** (`9007`) 16-30 s after the last exit and stays there; every exit (`9008`) is immediately followed by `9003`+`9002` (dock disconnect/reconnect). Every GPU Event 14 so far happened in the **same second** as a `9008`/`9003` exit, for both Vulkan, OpenGL and idle. | `9007`/`9008` stop once both TB devices have MSPower_DeviceEnable=False |
| F6 | `MSPower_DeviceEnable` `Enable=False` for `8086:15BF` (host TB controller) + `8086:15D4` (dock TB xHCI) at 16:50:17 | NHI stayed out of RTD3 (no `9007` after 16:50:18); Vulkan stress survived 90 s; GPU stayed `Status=OK`. | - |
| F7 | Idle, 16:53:49, **with TB PM still disabled** | Dock dropped again **without** any `9008`/`9007` RTD3 event: `nhi` 9003 disconnected + `nvlddmkm` Event 14 in the same second, `nhi` 9002 connected at 16:53:51. GPU came back **Code 43** (arrival 16:53:53). A UAC prompt for the PM-enable test was pending/cancelled around this time; cause of the link drop is not identified (no other System events in 16:50:10-16:55:53). | **not yet recovered** - UAC prompts were cancelled by the user; needs `pnputil /restart-device` (elevated), Device Manager restart, unplug/replug, or reboot |

No BSOD / BugCheck / minidump / LiveKernelReport was produced by any of the above; Windows stopped the
device with Code 43 and logged nvlddmkm Event 14 each time.

### Status at end of this test pass

- The 300 s Vulkan soak attempt at 16:54:49 aborted after 7.9 s (`exit -1073741819` / 0xC0000005) because
  the GPU was already Code 43 from F7; sample count 0. Artifacts: `furmark-20261228-165449\summary.txt`.
- The GPU is **Error / Code 43 (`CM_PROB_FAILED_POST_START`)** right now. Elevated prompts for
  `restart-gpu` and for PM-enable were cancelled, so the remaining tests (A/B/A PM re-enable, host-vs-xHCI
  isolation, tamper-under-load, suspend/resume) are blocked on UAC approval or a manual replug/reboot.
- TB power management is still **disabled** for both `8086:15BF` and `8086:15D4`
  (`MSPower_DeviceEnable Enable=False`), the state that let the 90 s Vulkan run pass.
- No leftover FurMark/cpuburner/nvidia-smi processes (a `cpuburner.exe --help` invocation was killed).

## Evidence

Artifacts are in `logs\stress\` (git-ignored):

- `furmark-20261228-164330\` (F1): `monitor.csv` shows 35 C P8 -> 37 -> 47 -> 50 C at 100% util (1417-1430 MHz) until 16:43:48, then empty telemetry; `summary.txt` lists the 16:43:48 Event 14 + `nhi` 9008/9003/9002.
- `furmark-20261228-164618\` (F2): `monitor.csv` shows 39 C -> 64 C at 88-100% util (1468-1480 MHz) until 16:47:16; `summary.txt` lists 16:47:14 Event 14 + `nhi` 9008/9003/9002.
- `furmark-20261228-165024\` (F6/F4): `monitor.csv` 24 samples, peak 69 C, 100% util, GPU `Status=OK` throughout; `summary.txt` reports 0 non-info events during the run, `gpu after: Status=OK ... 56 C P8`; `nhi` events since 16:50:15 are only 16:50:17 9008/9003, 16:50:18 9002.
- `tamper-20261228-164452-restart-gpu.log`, `tamper-20261228-16480x-restart-gpu.log`: GPU `Error code=43` -> `OK code=0`, `nvidia-smi: NVIDIA GeForce GTX 1050, 39-49 C, 0 %, 0 MiB, P8`.
- `logs\restart-gpu-20261228-1638.log`: first idle Code 43 (F3) recovery.
- `pm-20261228-165016-disable.log`: `Enable=True -> False` for `PCI\VEN_8086&DEV_15BF...` and `PCI\VEN_8086&DEV_15D4...`.

Representative `nvlddmkm` Event 14 (same shape each time; `\Device\VideoNN` increments):
`\Device\Video11 | GPU recovery action changed from 0x0 (None) to 0x1 (GPU Reset Required) | 0 | 0 | 0 | 0 | 2 | 0 | 48 | 0 | 0 | 0 | 0 | 0 | 14 | 0 | 170 | 192 | 0 ...`

`nhi` sequence per event:
```
16:43:48  nvlddmkm 14  (System log, Error)
16:43:48  nhi 9008  Driver exit RTD3. All the connected devices will now cause DeviceConnected events.
16:43:48  nhi 9003  Thunderbolt device is disconnected. ... Thunderbolt3 Graphic Dock ... NVM 26:0
16:43:49  nhi 9002  Thunderbolt device is connected. ... Thunderbolt3 Graphic Dock ... NVM 26:0
16:44:16  nhi 9007  The driver entered RTD3. ...
```

## Working hypothesis

The host Thunderbolt controller's runtime D3 (RTD3) power management (`nhi` 9007/9008) is the trigger.
Each RTD3 exit re-enumerates the dock's tunnel (9003/9002); when the dock GPU is active (Vulkan,
OpenGL, or anything that has it in P0) the PCIe function drops out from under `nvlddmkm`, which marks
`GPU Reset Required` (Event 14) and Windows re-enumerates the GPU as Code 43. Keeping the host TB
controller out of RTD3 (`MSPower_DeviceEnable Enable=False`, i.e. Device Manager -> Thunderbolt
controller -> Power Management -> uncheck "Allow the computer to turn off this device to save power")
prevented RTD3 entries and the 90 s Vulkan stress passed. Temperature is not the cause (failures at
50 C and 64 C; the passing run reached 69 C).

## Test log (chronological, 2026-12-28)

| Time | Test | Outcome |
| --- | --- | --- |
| 16:33:38 | idle | Event 14 + link bounce -> Code 43; recovered 16:37 (restart-device) |
| 16:43:32 | FurMark Vulkan 1280x720 60 s | fail at ~16 s, 50 C, Event 14 + link bounce -> Code 43; recovered 16:44-45 |
| 16:46:18 | FurMark OpenGL 1280x720 60 s | fail at ~54 s, 64 C, Event 14 + link bounce -> Code 43; recovered 16:48 |
| 16:50:17 | disable TB PM (15BF+15D4) | one idle link bounce, GPU survived |
| 16:50:24 | FurMark Vulkan 1280x720 90 s | **pass**: 100% util, peak 69 C, GPU OK, 0 RTD3 events during run |
| 16:53:49 | idle, TB PM still disabled | link drop without RTD3 (nhi 9003 + Event 14 + 9002 at 16:53:51) -> Code 43; unresolved (UAC cancelled) |
| 16:54:49 | FurMark Vulkan 1280x720 300 s attempt | aborted after 7.9 s (0xC0000005) because GPU already Code 43 |

## Next tests

- A/B/A repeat: re-enable TB PM (both) and re-run FurMark Vulkan 60 s to confirm the failure returns.
- Isolate which device matters: PM disabled on host TB controller `15BF` only (xHCI `15D4` PM enabled) and vice versa.
- Longer soak with PM disabled (5-10 min Vulkan, repeated runs).
- Sabotage under load with PM disabled: restart GPU, disable/enable GPU, remove/scan GPU, restart downstream/upstream TB ports, restart xHCI, stop NVDisplay container, disable NVHDA + restore.
- Modern Standby (S0) suspend/resume with and without TB PM.
