# Requirements & how to acquire them

Everything you need to build the firmware, flash it, and control the light. Versions in parentheses are
what this project was developed/tested with — newer usually works.

---

## 1. Hardware

| Need | Details / how to get it |
|---|---|
| The light | **Monster Basics Multicolor Light Bar** (`MLB7-1097-RGB`), or any PHY6222/ST17H66C board you want this firmware on. |
| 3.3 V USB-UART adapter | Any CP2102 / CH340 / FT232 **3.3 V** adapter, or a Flipper Zero used as a USB-UART bridge. **Must be 3.3 V logic** — 5 V can damage the chip. |
| Wiring | Adapter **TX → chip P10 (RX)**, adapter **RX → chip P9 (TX)**, **GND → GND**. P9 is also the UART debug log out. No reset line is needed; bootloader entry is by power-cycle timing (see `BUILD.md`). |
| Power | The light's normal power input (you power-cycle it to enter the bootloader). |

No JTAG/SWD is required — flashing and logging are over UART only.

---

## 2. Build toolchain

| Need | Version | How to acquire |
|---|---|---|
| `arm-none-eabi-gcc` (+ binutils) | **14.2.1** (14.x) | **Arm GNU Toolchain** official downloads: <https://developer.arm.com/downloads/-/arm-gnu-toolchain-downloads> (pick "AArch32 bare-metal target (arm-none-eabi)"). Or a distro/package: Ubuntu/Debian `sudo apt install gcc-arm-none-eabi binutils-arm-none-eabi` (note: distro versions are often older than 14 — if the build complains, use the Arm download or the [xPack arm-none-eabi-gcc](https://github.com/xpack-dev-tools/arm-none-eabi-gcc-xpack/releases)). macOS: `brew install --cask gcc-arm-embedded`. |
| GNU `make` | any | Ubuntu/Debian `sudo apt install make`; macOS `xcode-select --install`; already present in most Linux/WSL. |
| A POSIX shell | bash | Linux/macOS native. **Windows: use WSL** (`wsl --install`, then an Ubuntu distro) — the `build.ps1` wrapper calls into it. |

Confirm the toolchain: `arm-none-eabi-gcc --version` and `make --version`.

---

## 3. The Phyplus PHY6222 SDK  (REQUIRED, not included here)

This repo contains **only my own code + patch instructions**; the vendor SDK is proprietary and is not
redistributed. You supply it, then apply [`../firmware/patches/SDK_PATCHES.md`](../firmware/patches/SDK_PATCHES.md).

What you need: the **PhyPlus / Phyplus `PHY62XX_SDK` (3.1.x)** with a GCC-buildable
`projects/ble_peripheral/extBlePeripheral` project (the base my firmware extends).

How to acquire it:
- **From the vendor / distributor:** Phyplus Microelectronics (now part of Zhuhai Jieli / sold via
  their FAEs and chip distributors) ships `PHY62XX_SDK_3.x`. This is the authoritative source; respect
  its license — do not redistribute it in your fork.
- **Community copies / mirrors** (the chip is widely used in Tuya/BLE trinkets, so the SDK circulates):
  search GitHub/Gitee for `PHY62XX_SDK` / `phy62x2-SDK` / `phy6222`. Known starting points:
  - **pvvx/THB2** — <https://github.com/pvvx/THB2> — open-source PHY6222 firmware that **includes a
    complete, GCC-buildable subset of the SDK**, plus the flasher and the `clock.c/.h` + `dma.h` sources
    this project grafts in (patch A in SDK_PATCHES). Clone this even if you get the full SDK elsewhere.
  - **SoCXin/phy6222** — <https://github.com/SoCXin/phy6222> — community mirror of the PHY6222 SDK.
  - **gitee.com/binbin3944_admin/PHY6222** — <https://gitee.com/binbin3944_admin/PHY6222> — another mirror.

If your SDK copy is missing the `clock` driver, `dma.h`, or a `libc`, take them from **pvvx/THB2** (the
patch instructions explain exactly which files).

### Build provenance & reproducibility (the published binary)
The released `.hex` was built against this exact base:
- **`PHY62XX_SDK` 3.1.3** — the firmware reports `SDK Version ID 00030103` in its boot banner.
- GCC project tree `phy62x2-SDK-main` → `projects/ble_peripheral/extBlePeripheral`.
- Grafted from **pvvx/THB2**: `components/driver/clock/clock.{c,h}`, `components/driver/dma/dma.h`
  (the `libc/*.c` shims are my own, in this repo).
- Toolchain `arm-none-eabi-gcc` **14.2.1**.

**Reproducibility caveat:** `make clean && make` against *this* SDK tree yields the byte-identical
SHA-256 (`bdce4a2b…`). A **different SDK copy or version may produce a different binary** — the ROM-symbol
tables, precompiled libs, and patch sources vary between mirrors. If you want third-party-verifiable
reproducibility, **pin the exact SDK tree you used** (e.g. a private mirror/fork at a fixed commit) and
record its commit hash here.

---

## 4. Flasher

| Need | How to acquire |
|---|---|
| PHY62x2 UART flasher | pvvx's **`rdwr_phy62x2.py`** / **`rdwr_phy6222.py`** ("PHY6222 Utility") — a Python serial flasher shipped in pvvx's PHY6222 tooling and the SDK's `tools`/`Utils` folder. Get it from **pvvx/THB2** (<https://github.com/pvvx/THB2>). |
| Longer connect window (recommended) | The stock flasher's connect window is ~10 s, awkward with a manual power-cycle. Make a copy and raise the try-count constant (`ttcl`) to ~2500 (≈100 s). See `docs/BUILD.md`. |
| Python for the flasher | **Python 3.9+** with **pyserial** (`pip install pyserial`). |

---

## 5. Control-side software

### Windows / desktop CLI (`tools/mlb7_ctl.py`)
- **Python 3.9+** and **bleak** (`pip install bleak`, tested with bleak 3.1.0).
- A BLE 4.0+ adapter on the PC (built-in Bluetooth is fine).

### Home Assistant integration (`homeassistant/custom_components/mlb7_rgb/`)
- **Home Assistant** (2024.x or newer) with the **Bluetooth** integration working — either:
  - a local Bluetooth adapter on the HA host, **or**
  - an **ESPHome Bluetooth Proxy** (any ESP32 running ESPHome `bluetooth_proxy`) within RF range of the light.
- Python deps (`bleak`, `bleak-retry-connector`) are declared in `manifest.json` and installed by HA
  automatically — you don't install them by hand.

---

## 6. Quick checklist

```
[ ] 3.3 V USB-UART adapter wired to P9/P10/GND
[ ] arm-none-eabi-gcc 14.x + make           (arm-none-eabi-gcc --version)
[ ] bash (WSL on Windows)
[ ] Phyplus PHY62XX_SDK 3.1.x with extBlePeripheral   (+ pvvx/THB2 for grafted sources)
[ ] patches applied per firmware/patches/SDK_PATCHES.md
[ ] rdwr_phy62x2.py flasher + Python 3.9+ + pyserial
[ ] (control) bleak for the CLI; HA + Bluetooth/ESPHome proxy for Home Assistant
```

Then: `./build.sh /path/to/SDK/.../extBlePeripheral` (or `.\build.ps1` on Windows) → flash → control.
