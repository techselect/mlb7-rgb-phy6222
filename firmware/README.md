# Firmware

Custom BLE firmware for the MLB7-1097-RGB light bar (Phyplus **PHY6222** / ST17H66C, ARM Cortex-M0).
It is the Phyplus `extBlePeripheral` sample plus my WS2812 driver and a small GATT control protocol,
built from source with GCC.

## What's here
- `src/mlb7_ws2812.{c,h}` — 32×WS2812B driver on **P22 / SPI0** (6.4 MHz, GRB) + effect engine
  (solid / rainbow / breathe / chase) and the `mlb7_ws2812_handle_cmd()` command parser.
- `src/mlb7_probe.{c,h}` — optional bare-metal UART boot probe on **P9** (independent of the SDK clock
  and log), for bringing up a board. Remove once boot is trusted.
- `patches/SDK_PATCHES.md` — **every change** to make to the proprietary SDK (it is not included here).

## Why the SDK isn't included
The Phyplus/PhyPlus PHY6222 SDK is proprietary. This repo ships only my original code plus exact
patch instructions. You supply the SDK.

## Build

### Prerequisites
See [`../docs/REQUIREMENTS.md`](../docs/REQUIREMENTS.md) for the toolchain, the (not-included) Phyplus
SDK, the flasher, and the control software — with versions and download links.

### Apply the patches automatically (optional)
`./apply-patches.sh /path/to/SDK/projects/ble_peripheral/extBlePeripheral` applies most SDK_PATCHES edits in place
(idempotent; backs up to `*.mlb7.orig`, `--revert` to undo). It flags anything it can't do safely. The
grafts (clock/dma/libc) and the profile length-getter still need you — see the patch doc.

### Easy path — the build script
From the repo root, after applying the patches to your SDK:
```bash
# Linux / macOS / WSL (arm-none-eabi toolchain + make installed):
./build.sh /path/to/SDK/projects/ble_peripheral/extBlePeripheral

# Windows (PowerShell wrapper that runs build.sh inside WSL):
.\build.ps1 "C:\path\to\SDK\projects\ble_peripheral\extBlePeripheral"
```
It copies `src/*` into the project, runs preflight checks for every patch in `patches/SDK_PATCHES.md`,
builds, verifies the ELF layout, and copies `mlb7-rgb-phy6222.hex` to `dist/`. Flags: `--copy-only`
(drop sources + check, no build), `--strict` (fail on any missing patch), `--help`.

### Manual steps (what the script does)
1. Get the Phyplus PHY6222 SDK with the GCC `extBlePeripheral` project.
2. Apply everything in [`patches/SDK_PATCHES.md`](patches/SDK_PATCHES.md).
3. Copy `src/*` into the project's `source/` directory (and add `mlb7_ws2812.c` to `SRCS`).
4. Build (GCC `arm-none-eabi` 14.x + make):
   ```bash
   cd projects/ble_peripheral/extBlePeripheral/gcc
   make
   ```
   Output: `build/extBlePeripheral.hex`.
5. Verify the layout (both are load-bearing):
   ```bash
   arm-none-eabi-objdump -h build/extBlePeripheral.elf | grep -iE 'jumptbl|entry'
   # .jumptbl @ 1fff0000   and   .entry @ 1fff1838
   ```

## Flashing
See [`../docs/BUILD.md`](../docs/BUILD.md) (flasher, the power-cycle sequence, boot-log capture, and
stock recovery).

## Runtime summary
- Advertises as `MLB7-1097-RGB` (legacy connectable ADV_IND, 1M PHY, public MAC `66:55:44:33:22:11`).
  The MAC is set in the app (`ownAddr`) — change it there if you want a different address.
- GATT service `0xFFF0`, write-without-response control char `0xFFF5` — see [`../docs/PROTOCOL.md`](../docs/PROTOCOL.md).
- Runs the whole stack at **32 MHz** (`SYS_CLK_DBL_32M`); UART log on P9 @ **115200**.
- Default boot state: rainbow effect, brightness 40/255 (full-white at full brightness runs the LEDs hot).
