# Lenovo ThinkBook 15 G2 ITL — macOS Tahoe 26.7.3 (OpenCore 1.0.8)

Complete, daily-driver **OpenCore 1.0.8** EFI, custom Tiger Lake **Iris Xe** GPU/video patches, **99.7% `S0i2.0` (`SLP_S0`) Modern Standby** sleep configuration with **0 ms RJ-45 Ethernet wake**, native **GPIO trackpad** SSDTs, and a **zero-TCC CoreAudio Speaker DSP + AirPods Hi-Fi Lock** engine for the **Lenovo ThinkBook 15 G2 ITL (`20VE`)** running **macOS Tahoe 26.7.3 (`25G342`)**.

> [!IMPORTANT]
> **Before booting this EFI:** `EFI/OC/config.plist` has been sanitized. Generate your own `MacBookPro16,2` SMBIOS (`SystemSerialNumber`, `MLB`, `SystemUUID`, and `ROM`) using [GenSMBIOS](https://github.com/corpnewt/GenSMBIOS) and fill them in under `PlatformInfo -> Generic`.

---

## Hardware Specification

| Component | Specification | Driver / Solution | Status |
|---|---|---|---|
| **Model / BIOS** | Lenovo ThinkBook 15 G2 ITL (`20VE`), BIOS `F8CN54WW (V2.17)` | OpenCore `1.0.8` + `OpenCanopy` (`GoldenGate`) | Working |
| **CPU** | Intel Core i5-1135G7 (4C/8T Tiger Lake-UP3, 0.4–4.2 GHz) | Custom Tiger Lake `CPUFriend` + `CPUFriendDataProvider` (39 P-states) | Working |
| **iGPU** | Intel Iris Xe Graphics (`8086:9A49`, 80 EU, BIOS-locked 60 MB DVMT) | Custom `WhateverXe 0.8.7` + `WhateverXe-Graphics 0.4.6` + `AMFIAnchor` | **Full Metal 2 (3072 MB VRAM)** |
| **Display** | 15.6" LG `LP156WFF-SPF1` (1920×1080 @ 60.05 Hz eDP, 30-bit) | `-wex-tgl-edp-keep` + `SSDT-PNLF` | Working |
| **External Display** | HDMI & USB-C / TB4 DP Alt Mode | TGL USB-C **HBR3 (4K120)** patch (`#289`) included | Working |
| **RAM** | 16 GB DDR4 | Native | Working |
| **NVMe SSD** | WDC PC SN530 256 GB (PCIe Gen3 x4, TRIM enabled) | `NVMeFix 1.1.3` | Working |
| **Wi-Fi** | Intel AX201 (`8086:A0F0`) | Custom `ForbiddenItlwm 0.7.0` (`next-release` + BTCOEX setter ack, native Airport + AWDL + WPA3) | **Working (AirDrop + Continuity)** |
| **Bluetooth** | Intel AX201 (`8087:0026`) | `IntelBluetoothFirmware 2.5.1` + `BlueToolFixup 2.7.2` + `BTLEAdvFixup 0.9.12` (`next-release` + PR `#162` AX201 fix) | **Working (AirDrop + Instant Hotspot)** |
| **Ethernet** | Realtek `RTL8168H/8111H` (`10EC:8168`, `CFG_METHOD_29`) | Custom `RealtekRTL8111 3.0.5` (forces ExGMAC `ERI 0x1E2[2]` L1SS + Linux `r8169` LTR & `s2idle` suspend) | **Working (S0i2.0 L1.2 + 0 ms Wake)** |
| **Audio** | Realtek ALC257 (`layout-id=11`) | `SimpleHDA 1.0.3` + `WhateverXe` SimpleHDA sandbox allowlist + `ThinkBookStudio.driver` + `TBAudioEngine` | **Working (6-Band Speaker DSP + AirPods Hi-Fi)** |
| **Trackpad** | Synaptics `SYNA2BA6` (`06CB:CE2D`) over I2C0 | `VoodooI2C` + `VoodooI2CHID` + `SSDT-TPAD` (**native GPIO pin 196**, no polling) | **Working (Native Gestures + Drag-and-Drop)** |
| **Keyboard** | Internal PS/2 | `VoodooPS2Controller 2.3.7` | Working |
| **EC / Fan / Battery** | Lenovo `VPC2004` (`VPC0`) + `DYTC` Rev 5 | `YogaSMC 1.5.3` + `SMCBatteryManager` + `ECEnabler` | **Working (6 SMC sensors, Conservation, PerfMode)** |
| **Sleep** | Modern Standby (S0ix Deep Idle) | Custom `S0ixStandby 0.9.1` (`-s0ixo2pm`, `-s0ixmeipm`, `-s0ixtpmidle`, `-s0ixsramd3`, `-s0ixsmbus`, `-s0ixl12boot`, `-s0ixnortc`, `-s0ixrefclk`) + `DeepIdleInputWake 1.1.1` + `SSDT-DEEPIDLE` + `SSDT-LIDWAKE` | **99.86% S0i2.0 (`SLP_S0`), 99% PC10 / CC7, `~0.48 W` (`1.30%/hr`)** |
| **Apple Services** | iCloud, App Store, AirDrop, AirPlay to Mac, Sidecar, Continuity Camera | `ForbiddenItlwm` + `BTLEAdvFixup` + `FeatureUnlock 1.1.8` | **Working** |
| **Fingerprint** | ELAN `04F3:0C4B` | Disabled via `USBMap` (no macOS Touch ID support) | Disabled |
| **SD Card Reader** | O2 Micro `1217:8621` (`SEABIRD1`) | Driverless; initialized & quiesced before D3hot via `S0ixStandby -s0ixo2pm` + `s0ixltrignore=0x144` | Quiesced for S0ix |

---

## Live Measured Benchmarks (macOS Tahoe 26.7.3)

| Benchmark | Result | Notes |
|---|---|---|
| **Display Refresh (`CVDisplayLink`)** | **60.05 Hz** | Native 60 Hz eDP |
| **Unified VRAM (`VRAM,totalMB` / Metal)** | **3072 MB** | Raised from 1536 MB via `wexg15unimem=3072` |
| **Metal 2 Blit Throughput (33 MB copies)** | **16.16 GB/s** | `+9.0%` after Tiger Lake Media Power-Gating (`-wex-tgl-media-pg`) |
| **Metal 2 Compute Throughput** | **289.0 GFLOPS** | `+7.0%` after Media Power-Gating |
| **Metal Render-Pass Hot Path (`impostor.dylib`)** | **15.5 ns/call** | Patched `_attachment`/`_render`/`_renderPass` (`dladdr` → `dyld_image_path_containing_address`, down from ~3,850 ns) |
| **4K (`3840×2160`) H.264 HW Decode** | **299.7 fps** (`3.34 ms/frame`) | VideoToolbox hardware decode, 0 errors |
| **4K (`3840×2160`) HEVC (H.265) HW Decode** | **348.1 fps** (`2.87 ms/frame`) | VideoToolbox hardware decode, 0 errors |
| **4K (`3840×2160`) VP9 HW Decode (`XeVP9`)** | **473.4 fps** (`2.11 ms/frame`) | **5/5 frames bit-exact MD5** vs `libvpx-vp9`, works in Safari & Chrome |
| **1080p HEVC (H.265) HW Encode (`XeHEVCEncoder`)** | **78.6 fps** (`12.73 ms/frame`) | HuC-free Gen12 VDEnc + HCP |
| **4K (`3840×2160`) HEVC HW Encode (`XeHEVCEncoder`)** | **46.3 fps** (`21.59 ms/frame`) | HuC-free Gen12 VDEnc + HCP |
| **S0ix Modern Standby (39.3 h unplugged sleep)** | **99.86% `S0i2.0` (`39 h 12 m` / `39 h 16 m`)** | **99% PC10, 99% CC7, `84% → 33%` (`1.30%/hr`, `~0.48 W` on 729-cycle pack)**, **0 dark wakes**, **`0 ms` RJ-45 wake (`tries=0`)**, 0 GPU resets, 0 crashes |

---

## Custom Engineering Highlights

### 1. Custom `WhateverXe.kext` (`patches/whateverxe-thinkbook-tahoe.patch`)
Built on top of [`labrouss/WhateverXe`](https://github.com/labrouss/WhateverXe) (`tgl-s0-csb-0.8.7`, which preserves `TGLS0SleepHookRouted = Yes` for S0ix sleep) with **7 stacked, byte-verified Tiger Lake patches**:
- **Safari `WebKit.GPU` Metal + VP9 + ICL Allowlist (`#276` / `#277`):** Adds `CS`, `V9`, and `AppleIntelICLGraphicsVADriver` to `XeDataPolicy::clientForFile`, restoring full Metal 2 / WebGL 2.0 / GPU compositing and hardware 4K VP9 inside Safari.
- **Hardware VP9 Admission (`-wex-g15-vp9`, `#295`):** Publishes `IOGVAXDecode = "2"` for [`rodgod-rr/XeVP9`](https://github.com/rodgod-rr/XeVP9).
- **Hardware HEVC Encode Admission (`-wex-hevc-enc`, `#314`):** Publishes `IOGVAHEVCEncode = "2"` and `IOGVACodec = "Gen11"` for [`moliyu/XeHEVCEncoder`](https://github.com/moliyu/XeHEVCEncoder).
- **H.264 Double-`SurfacePitch` Fix (`-wex-tglva-pitch-fix`, `#235`):** Fixes blurry text and static-frame flicker in `h264.gva` hardware encoding (FaceTime, Sidecar, AirPlay, screen share).
- **Tiger Lake Media Power-Gating (`-wex-tgl-media-pg`, `#292`):** Programs `GEN9_PG_ENABLE` (`0xA210 |= 0x19e` for VCS0+VCS2, leaving render bit 0 untouched) and hysteresis (`0xA0C4 = 0x19`) under native GT ForceWake, eliminating pcode IccMax clock clipping (`+9%` Blit, `+7%` Compute, lower power).
- **Unified VRAM Unlock (`wexg15unimem=3072`):** Hooks `AppleIntelFramebufferController::getUnifiedMemorySize` to raise Iris Xe unified VRAM from `1536 MB` to `3072 MB`.
- **CCS0 ForceWake Underflow Fix (`#298`) & USB-C HBR3 4K120 (`#289`):** Prevents post-hang ForceWake refcount underflow loops and enables HBR3 (rate `30`) on Tiger Lake Type-C DisplayPort Alt Mode.
- **Sandbox Short-Circuit + `SimpleHDA` Allowlist (`kern_xe_data_access.cpp` / `kern_xe_data_policy.hpp`):** Short-circuits whitelisted read-only/RX GPU & Apple-signed `/Library/Audio/Plug-Ins/SimpleHDA/AppleHDAHALPlugIn.bundle` checks **before** calling `Sandbox.kext`'s `originalOpen`/`originalMap`, eliminating `MTLCompilerService` and audio daemon sandbox denial storms while keeping AMFI signature enforcement intact.

### 1b. Custom S0ix Modern Standby (`99.7% S0i2.0`) & Wake-Speed Patches (`patches/`)
- **`RealtekRTL8111.kext 3.0.5` (`patches/realtek-rtl8111-8168h-s0ix-l12.patch`):** Fixes both `RTL8168H` (`CFG_METHOD_29`) S0ix `SPC` blocking and post-L1.2 `DeadOnRestore` — forces ExGMAC internal L1SS enable (`ERI 0x1E2 BIT_2` `0x00 → 0x04`) and Linux `r8169` LTR registers (`0xE0A2`, `0xB6`, `0xE032/34/38`), enables ASPM L1 only (no L0s), clears `DLLPR`/`MISC_1` (`PFM_EN`/`PFM_D3COLD_EN`/`TX_10M_PS_EN`), programs MAC OCP `0xE094` + `0xE092 |= BIT_2`, and uses the clean Linux `r8169_down()` `s2idle` suspend path (skipping `rtl8168_powerdown_pll()` so `2c:00.0` wakes cleanly from `L1.2` in `0 ms`).
- **`S0ixStandby.kext 0.9.1` (`patches/s0ixstandby-thinkbook-o2-nortc.patch`):**
  - **`-s0ixl12 -s0ixl12keep -s0ixl12boot`:** Arms `PCI-PM L1.1 + L1.2` + `T_POWER_ON`/`CMRT` (`150 µs`) on `00:1d.0 -> 2c:00.0` at boot in **`D0`/`L0`** (PCIe §5.5.4 compliant; `ASPM L1.1/L1.2` stays off while awake), letting `SPC` (`SOUTHPORT_C`) power-gate cleanly for `99.7% S0i2.0` while waking `2c:00.0` in `0 ms` with zero `DeadOnRestore`.
  - **`-s0ixmeipm` + `-s0ixtpmidle` + `-s0ixsramd3` + `-s0ixsmbus`:** Releases Intel CSME (`00:16.0`) from `AppleIntelMEIDriver`'s stuck `H_RST` + RW1C `H_IS` into clean BAR0 `D0i3` + `D3hot`, idles/relinquishes Intel PTT fTPM 2.0 (`0xFED40000` `LOC_STATE 0x83 → 0x81`, leaving it untouched at sleep once closed), places unbound PCH Shared SRAM (`00:14.2`) in `D3hot`, and clears stale SMBus (`00:1f.4`) RW1C status bits (`CSME_PG_STS = 1`, `SMBUS_VNN_REQ_STS = 0`).
  - **`-s0ixo2pm` + `s0ixltrignore=0x144` + `-s0ixnortc` + `-s0ixrefclk`:** Quiesces O2 Micro `SEABIRD1` (`1217:8621`) before D3hot, ignores idle `SATA`/`ME`/`SOUTHPORT_C` LTR, blocks spurious macOS RTC dark wakes on both AC and battery, and applies Intel display `SOUTH_CHICKEN1` refclk workaround `Wa_14010685332`.
- **`ForbiddenItlwm` & `BTLEAdvFixup` (`patches/forbiddenitlwm-btleadv-ax201-tahoe.patch`):** Built from `next-release` (`66929c1`) + PR `#162` (Intel AX201 Device Privacy Mode `0x204E`, zero-IRK skip, ≤3 HCI burst cap for `-btleadvirklist`) + clean Skywalk `setBTCOEX_PROFILE`/`setBTCOEX_EXT_PROFILE`/`setBTCOEX_PROFILE_ACTIVE` setter acknowledgements to stop `airportd` `-536870201` wake storms.
- **Empty SATA `00:17.0` Exclusion & `CPUFriendDataProvider` DarkWake Cleanup:** Excludes `com.apple.driver.AppleAHCIPort` (`Kernel -> Block`, `Strategy = Exclude`) so `00:17.0` drops from `1,106 ms → 2 ms` on wake and enters `D3hot` via `-s0ixd3` (`SATA_D3 = 1`), and zeros `DarkWakeBackgroundTasks` / `SleepServices` / `NotificationWake` / `TCPKeepAliveDuringSleep` in `CPUFriendDataProvider.kext`.

### 2. 15.5 ns `impostor.dylib` Hot-Path Patcher (`patches/patch_impostor_fast_dladdr.py`)
In `WhateverXe-Graphics 0.4.6`, `impostor.dylib` calls `dladdr()` (~3,850 ns scanning the dyld symbol table) on every `_attachment`, `_render`, and `_renderPass` call in `WindowServer` and Safari. `patches/patch_impostor_fast_dladdr.py` installs a byte-verified 105-byte x86_64 trampoline at `0x09f0` calling `dyld_image_path_containing_address()` (~15.5 ns/call, with automatic `_dladdr` fallback), eliminating Metal render-pass CPU overhead.

### 3. Zero-TCC Speaker DSP + Permanent AirPods Hi-Fi Lock (`audio/`)
- **`ThinkBookStudio.driver` (`audio/ThinkBookStudio.c`):** Custom CoreAudio HAL plugin (based on BlackHole `v0.7.1`) with native macOS Volume/Mute sliders and a custom lock-free CoreAudio property bridge (`'tbRB'`). Requires **zero Microphone TCC permissions** and triggers **no orange microphone indicator dot**.
- **`TBAudioEngine` (`audio/TBAudioEngine.m`):** 34 KB native CoreAudio LaunchAgent (`0.0%` idle CPU, `4.7 MB` RAM):
  - **6-Band ThinkBook 15 G2 Acoustic EQ (`AUNBandEQ`):** 95 Hz 2nd-order Butterworth HPF, +5.5 dB @ 150 Hz, -2.5 dB @ 350 Hz, +1.5 dB @ 1.2 kHz, +3.5 dB @ 3.6 kHz, +4.0 dB HighShelf @ 9.5 kHz.
  - **Studio Loudness & Brickwall Limiter (`AUDynamicsProcessor` + `AUPeakLimiter`)** with hardware DAC volume/mute mirroring (`F1`/`F2`/`F3` work natively).
  - **S0ix Safe:** Auto-starts on audio playback and auto-stops 1.5s after silence (and on sleep) so HDA enters D3 cleanly.
  - **Permanent AirPods Pro Hi-Fi Lock & Headphone Bypass:** Automatically switches Default Input back to `Built-in Microphone` whenever Bluetooth headsets connect (keeping AirPods locked at `48 kHz` AAC stereo instead of `8 kHz` HFP), bypasses speaker DSP on AirPods/Bluetooth, and auto-bypasses EQ when 3.5mm wired headphones are plugged in.
  - Live A/B toggle: `tb-audio-dsp off` / `tb-audio-dsp on`.

### 4. Custom ACPI SSDTs (`acpi-sources/`)
- **`SSDT-DEEPIDLE.dsl`:** Enables Modern Standby (`S0ix`) deep idle (`PC10 = 99%`).
- **`SSDT-TPAD.dsl`:** Surgical `TPAD._CRS -> XCRS` override enabling native **GPIO interrupt pin 196 (`0x00C4`)** on Synaptics `SYNA2BA6` (removes `-vi2c-force-polling` jitter).
- **`SSDT-LIDWAKE.dsl`:** Adds `_PRW` (`GPE 0x6E`) to `\_SB.PC00.LPCB.LID0` for instant lid-open wake from S0ix.
- **`SSDT-NOSATA.dsl`:** Disables unused `SAT0` AHCI controller to reduce idle wakeups and power.

---

## Required Post-Install Setup (macOS Tahoe)

### 1. S0ix Power Management (Critical on Lenovo Modern Standby BIOS!)
> [!CAUTION]
> Never leave `hibernatemode 3` or `standby 1` enabled on this ThinkBook's Modern Standby BIOS—it can cause a black-screen POST loop requiring a CMOS + battery disconnect to recover. Always apply these `pmset` settings immediately after install:
```bash
sudo pmset -a hibernatemode 0 standby 0 autopoweroff 0 powernap 0 proximitywake 0 tcpkeepalive 0 womp 0
sudo pmset -b sleep 10 displaysleep 5
sudo pmset -c sleep 20 displaysleep 10
# Disable Calendar "Time to Leave" background RTC wake timers
defaults write com.apple.iCal enableTravelAdvisoriesForAutomaticBehavior -bool false
```

### 2. Disable `mediaanalysisd` / `photoanalysisd` (Upstream `WhateverXe #273`)
If you sign into iCloud Photos, macOS Tahoe's background `mediaanalysisd` compute jobs can trigger an RCS GPU hang storm while idle. Disable the two background analysis agents (Photos browsing/editing remains unaffected):
```bash
UID_CUR=$(id -u)
launchctl disable "gui/$UID_CUR/com.apple.mediaanalysisd"
launchctl disable "gui/$UID_CUR/com.apple.photoanalysisd"
```

### 3. Trackpad Drag-and-Drop & Click Fix (`VoodooI2C` on macOS Tahoe)
`VoodooI2C` emulates a non-Force-Touch Magic Trackpad 2 (`ForceSupported = false`). Leaving Force Click enabled (for example after syncing preferences from a real MacBook) or setting click thresholds to `0` breaks window resizing and drag-and-drop. Apply these defaults and reboot so `AppleMultitouchDevice` reloads `MultitouchPreferences`:
```bash
defaults write -g com.apple.trackpad.forceClick -int 0
defaults write com.apple.AppleMultitouchTrackpad FirstClickThreshold -int 1
defaults write com.apple.AppleMultitouchTrackpad SecondClickThreshold -int 1
defaults write com.apple.AppleMultitouchTrackpad ForceSuppressed -bool true
defaults write com.apple.AppleMultitouchTrackpad ActuateDetents -bool false
defaults write com.apple.AppleMultitouchTrackpad Clicking -bool true
defaults write com.apple.AppleMultitouchTrackpad Dragging -int 1
defaults write com.apple.AppleMultitouchTrackpad DragLock -int 0
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad ForceSuppressed -bool true
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad ActuateDetents -bool false
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad Clicking -bool true
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad Dragging -int 1
defaults write com.apple.driver.AppleBluetoothMultitouch.trackpad DragLock -int 0
/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u
```
Reboot once after applying so `AppleMultitouchDevice` picks up `Dragging = 1` and `FirstClickThreshold = 1` cleanly.

### 4. Install `WhateverXe-Graphics 0.4.6` + Optional Userland GPU Upgrades
1. Install official [`WhateverXe-Graphics 0.4.6`](https://github.com/b00t0x/WhateverXe-Graphics) (`AMFIAnchor.kext` + `AMFIAnchorInjector.kext` are already configured in `EFI/OC/Kexts`).
2. *(Optional — Hardware 4K VP9, Hardware HEVC Encode, 15.5 ns `impostor.dylib`, and `ThinkBookStudio.driver`)*:
   - Mint your own local 3-tier `AMFIAnchor` CA following [`b00t0x/AMFIAnchor/Docs/Signing.md`](https://github.com/b00t0x/AMFIAnchor/blob/main/Docs/Signing.md) and replace `EFI/OC/Kexts/ThinkBookAnchorInjector.kext` with your generated injector kext.
   - Sign [`XeVP9`](https://github.com/rodgod-rr/XeVP9), [`XeHEVCEncoder`](https://github.com/moliyu/XeHEVCEncoder), your patched `impostor.dylib` (`patches/patch_impostor_fast_dladdr.py`), and `audio/build-audio.sh` outputs with `rcodesign 0.29.0` using your CA chain.
   - *Note:* If you run stock `WhateverXe-Graphics 0.4.6` without `XeVP9` / `XeHEVCEncoder`, remove `-wex-g15-vp9` and `-wex-hevc-enc` from `boot-args`.

### 5. Future macOS Updates Reminder
Before running any macOS Tahoe Software Update, temporarily remove `-btleadv`, `-btleadvnodupfilter`, `-btleadvlocalkeys`, and `-btleadvirklist` from `boot-args`, then re-enable them after the update completes.

---

## Credits & Upstream Projects
- [Acidanthera](https://github.com/acidanthera) — OpenCore, Lilu, VirtualSMC, CPUFriend, NVMeFix, RestrictEvents, FeatureUnlock, OcBinaryData
- [b00t0x](https://github.com/b00t0x) — WhateverXe, WhateverXe-Graphics, AMFIAnchor
- [labrouss](https://github.com/labrouss) — S0ixStandby, DeepIdleInputWake, `WhateverXe` `tgl-s0-csb` S0ix wake hooks
- [rodgod-rr](https://github.com/rodgod-rr) — XeVP9, unified memory & `CS` WebKit policy fixes
- [moliyu](https://github.com/moliyu) — XeHEVCEncoder (`#314`) & `-wex-tglva-pitch-fix` (`#235`)
- [coolchenK](https://github.com/coolchenK), [Rulez777](https://github.com/Rulez777), [BrunoBBS](https://github.com/BrunoBBS) — `#298` ForceWake fix, `#292` TGL Media-PG research, `#289` TGL USB-C HBR3 fix
- [VoodooI2C](https://github.com/VoodooI2C), [zhen-zen/YogaSMC](https://github.com/zhen-zen/YogaSMC), [SimpleHDA](https://github.com), [ForbiddenItlwm](https://github.com), [BTLEAdvFixup](https://github.com), [ExistentialAudio/BlackHole](https://github.com/ExistentialAudio/BlackHole)
