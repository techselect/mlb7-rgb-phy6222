# Changelog

All notable changes to this project are documented here. Format loosely follows
[Keep a Changelog](https://keepachangelog.com/); this project uses [SemVer](https://semver.org/).

## [1.0.0] — 2026-12-17
First public release. Custom firmware that boots and advertises on the real hardware, drives the LEDs,
and is controllable from a CLI and Home Assistant.

### Firmware
- Custom BLE peripheral on Phyplus PHY6222 / ST17H66C, built from the SDK's `extBlePeripheral` sample.
- 32× WS2812B driver on **P22** via hardware **SPI0** (6.4 MHz, GRB), flicker-free (interrupt-guarded
  SPI blast; silent GATT writes).
- Effects: Solid, Rainbow, Breathe, Chase; global brightness; single-pixel and bulk per-pixel writes.
- GATT control protocol — service `0xFFF0`, write characteristic `0xFFF5` (see `docs/PROTOCOL.md`).
- **Legacy connectable `ADV_IND`** advertising (`-DLEGACY`) so any phone / BlueZ / Home Assistant can
  see and connect; advertises as `MLB7-1097-RGB`.
- Runs the whole stack at **32 MHz** (`SYS_CLK_DBL_32M`) to match the ROM clock; UART log clean at 115200.
- Fixed two from-source boot bugs: jump table garbage-collected (ROM hang) and the vector table pushed
  off `0x1FFF1838` (hard fault). See `docs/FINDINGS.md` §9.

### Tooling
- `build.sh` — one-command build (copy sources, preflight-check the SDK patches, build, verify the ELF
  layout, emit `dist/mlb7-rgb-phy6222.hex`); `build.ps1` wrapper runs it in WSL on Windows.
- `tools/mlb7_ctl.py` — Windows/desktop BLE CLI (bleak).
- `tools/boot_capture.ps1` — self-paced multi-baud serial boot-log capture.

### Home Assistant
- Custom integration `mlb7_rgb`: Bluetooth auto-discovery + config flow, a `light` entity
  (RGB / brightness / effects), and a `mlb7_rgb.set_pixel` service. Persistent BleakClient with
  auto-reconnect; works via a local adapter or an ESPHome Bluetooth proxy.

### Docs
- README, `docs/REQUIREMENTS.md`, `docs/HARDWARE.md`, `docs/BUILD.md`, `docs/PROTOCOL.md`,
  `docs/JOURNEY.md`, `docs/FINDINGS.md`, plus `firmware/patches/SDK_PATCHES.md` and teardown photos.

### Release artifact
- `mlb7-rgb-phy6222-v1.0.0.hex` — SHA-256 `bdce4a2b4f5f71e41a3733febb9b26b455cfdcda62d38f613ef99ad80caf8614`.
  Reproducible: `make clean && make` yields the identical hash, i.e. byte-for-byte the flashed firmware —
  **when built against the SDK tree documented in `docs/REQUIREMENTS.md` §3** (a different SDK copy may differ).
  The built `dist/mlb7-rgb-phy6222.hex` is byte-identical to this release asset (the release adds the version to the name).

[1.0.0]: ../../releases/tag/v1.0.0
