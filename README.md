# mlb7-rgb-phy6222 — Monster Basics Multicolor Light Bar (MLB7-1097-RGB) custom firmware + Home Assistant

**`mlb7-rgb-phy6222`** is open custom firmware for the **Monster Basics Multicolor Light Bar**
(Sound-Reactive Color Flow Equalizer LED Lights), model **`MLB7-1097-RGB`** — a budget **BLE** RGB light
bar built on the **Phyplus PHY6222 / ST17H66C** SoC — plus a Windows CLI and a native **Home Assistant**
integration with **per-pixel** control of its 32 WS2812B LEDs.

🔗 **Project site:** <https://techselect.github.io/mlb7-rgb-phy6222/>

The light ships with an official app ("Monster Basics Light Control") that does basic
color/brightness/modes — but I wanted more: per-pixel control, no cloud/app dependency, and native
Home Assistant integration. This project replaces its firmware with a clean BLE peripheral that exposes
a simple GATT protocol, drives the 32 WS2812B LEDs directly (per-pixel), and shows up in Home Assistant
as an ordinary `light` entity (RGB + brightness + effects) plus a per-pixel service.

> **Status:** complete and working end-to-end — firmware boots and advertises, the CLI drives it, and
> the HA integration controls it live.

## Features
- Custom BLE peripheral firmware for PHY6222 (built from the Phyplus SDK + the patches here).
- 32× WS2812B driver over hardware SPI (P22), flicker-free.
- Effects: **Solid, Rainbow, Breathe, Chase**; global brightness; **per-pixel** and bulk pixel writes.
- Simple, documented GATT protocol (service `0xFFF0`, char `0xFFF5`).
- Legacy connectable advertising → visible to any phone/BlueZ/HA.
- Windows BLE CLI (`tools/mlb7_ctl.py`).
- Home Assistant custom integration (`homeassistant/custom_components/mlb7_rgb/`).

## Hardware at a glance
- **MCU:** ST17H66C = Phyplus PHY6222 (ARM Cortex-M0, BLE 5), 256 KB flash, XIP @ `0x11000000`.
- **LEDs:** 32× WS2812B on **P22** via **SPI0** (6.4 MHz, GRB).
- **Debug/log:** UART TX on **P9 @ 115200** (also the LED power rail — it idles high).
- Runs at **32 MHz** (the ROM's doubler clock — do not force the 48 MHz DLL; it fails on this silicon).

Full detail in [`docs/HARDWARE.md`](docs/HARDWARE.md).

## Teardown
| | |
|---|---|
| ![LED bar in housing](docs/img/teardown-1-led-bar-in-housing.jpg) | ![LED PCB, LED1–LED32](docs/img/teardown-2-led-pcb-32-leds.jpg) |
| The light bar: the LED strip seated in its housing, with the segmented diffuser below. | The LED PCB — silkscreen **LED1…LED32** confirms **32 addressable WS2812B** LEDs, with the four egg-crate diffuser segments. |
| ![Controller and buttons](docs/img/teardown-3-controller-and-buttons.jpg) | ![Controller close-up](docs/img/teardown-4-controller-closeup.jpg) |
| The controller end — board **`QSD-MB-06-3528`** (date `20210916`) with three buttons: **POWER**, **COLOR-BRIGHT**, **MODE-SPEED**. | Close-up: the PHY6222 MCU (U4), the **16 MHz crystal**, micro-USB power, and the microphone (sound-reactive mode). |

## Requirements
Toolchain, the (not-included) Phyplus SDK, the flasher, and the control-side software — **with exact
versions and where to download each** — are in **[`docs/REQUIREMENTS.md`](docs/REQUIREMENTS.md)**. Read
that first.

## Quick start

### Option A — flash the prebuilt firmware (no SDK, no build) ⚡
The fastest path: grab the ready-to-flash image from **[Releases](../../releases)** and flash it.
1. Download **`mlb7-rgb-phy6222-vX.Y.Z.hex`** (and `SHA256SUMS.txt`) from the latest release.
2. *(optional)* verify it: `sha256sum -c SHA256SUMS.txt`. The build is **reproducible** — a
   `make clean && make` yields the identical SHA-256, so the release is byte-for-byte the firmware I run
   on my own unit. ⚠️ Reproducibility holds **when built against the same SDK tree documented in
   [`docs/REQUIREMENTS.md`](docs/REQUIREMENTS.md) (§3)**; a different SDK copy/version may produce a
   different binary.
3. Flash it over the UART ROM bootloader (manual power-cycle) — see [`docs/BUILD.md`](docs/BUILD.md).
4. Control it (see Option B step 3).

### Option B — build from source
1. **Build the firmware** — get the Phyplus PHY6222 SDK (see Requirements) and apply
   [`firmware/patches/SDK_PATCHES.md`](firmware/patches/SDK_PATCHES.md). Then run the build script,
   pointing it at your SDK project:
   ```bash
   # Linux / macOS / WSL (needs the arm-none-eabi toolchain + make):
   ./build.sh /path/to/SDK/projects/ble_peripheral/extBlePeripheral

   # Windows (wrapper that runs the above inside WSL):
   .\build.ps1 "C:\path\to\SDK\projects\ble_peripheral\extBlePeripheral"
   ```
   It copies my sources in, checks the patches are applied, builds, verifies the layout, and drops
   `mlb7-rgb-phy6222.hex` in `dist/`. See [`firmware/README.md`](firmware/README.md) for the manual steps.
   > The built `dist/mlb7-rgb-phy6222.hex` is **byte-identical** to the released
   > `mlb7-rgb-phy6222-vX.Y.Z.hex` (same SHA-256 — the release just adds the version to the filename).
2. **Flash it** over the UART ROM bootloader (manual power-cycle). See [`docs/BUILD.md`](docs/BUILD.md).
3. **Control it:**
   - CLI: `python tools/mlb7_ctl.py scan` then `python tools/mlb7_ctl.py rainbow` (needs `pip install bleak`).
   - Home Assistant: copy `homeassistant/custom_components/mlb7_rgb/` into `config/custom_components/`,
     restart, and add the auto-discovered device. See [`homeassistant/README.md`](homeassistant/README.md).

## Repository layout
```
apply-patches.sh       apply the SDK_PATCHES edits to your SDK tree (idempotent; backups + --revert)
build.sh / build.ps1   one-command build (bash; PowerShell wrapper runs it in WSL)
firmware/
  src/            my own code: WS2812 driver (+effects/commands) and a bare-metal UART boot probe
  patches/        exact edits to make to the (not-included) Phyplus SDK
tools/
  mlb7_ctl.py     Windows BLE CLI (bleak)
  boot_capture.ps1  self-paced multi-baud serial boot-log capture
homeassistant/
  custom_components/mlb7_rgb/   HA custom integration (light entity + set_pixel service)
docs/
  REQUIREMENTS.md tools, SDK, flasher, control software — versions + where to get them
  HARDWARE.md     chip, pins, clock, WS2812-over-SPI, ROM bootloader
  BUILD.md        build + flash + boot-log capture + recovery
  PROTOCOL.md     the GATT command protocol (opcode table)
  JOURNEY.md      the reverse-engineering story: findings, dead ends, and fixes
  FINDINGS.md     exhaustive technical discovery log — every register, offset, quirk, dead end
  TROUBLESHOOTING.md  common problems and fixes (flashing, boot log, BLE, LEDs, build)
  img/            teardown photos
CHANGELOG.md
```

## What's NOT here (and why)
- **The Phyplus PHY6222 SDK** — proprietary; obtain it from the vendor. This repo ships only my
  original code and patch instructions.
- **Any stock/vendor firmware, flash dump, or decompilation** of the original product — not
  redistributed. Take your own backup before flashing if you want to keep the original firmware.

## Safety / disclaimer
- This is unofficial, third-party work with no affiliation to the product's maker or to Phyplus.
- Reflashing replaces the vendor firmware. You do so at your own risk — but the chip's ROM bootloader
  always re-enters on power-on, so a bad image is recoverable by reflashing (you cannot permanently
  brick it). **Back up the original flash first** if you care about it.
- Full white at full brightness runs the LEDs/supply hot; the firmware boots at a conservative brightness.

## License
**MIT** — free to use, modify, and redistribute (commercial use included), **as long as you credit
`techselect`** by keeping the copyright/attribution notice. See [`LICENSE`](LICENSE). Covers my
original work only; the excluded Phyplus SDK and any vendor firmware are not covered or distributed here.

## Acknowledgements
- Phyplus PHY6222 SDK (`extBlePeripheral` sample) — the BLE stack base.
- The open PHY62x2 / THB2 tooling and SDK (pvvx) — flasher, and the clock/dma sources used to complete
  the GCC build.
