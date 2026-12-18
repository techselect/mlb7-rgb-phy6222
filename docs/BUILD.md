# Build & flash

## Build the firmware
See [`../firmware/README.md`](../firmware/README.md) and
[`../firmware/patches/SDK_PATCHES.md`](../firmware/patches/SDK_PATCHES.md). In short: obtain the
Phyplus PHY6222 SDK, apply our patches, drop `firmware/src/*` into the project's `source/`, then:

```bash
cd projects/ble_peripheral/extBlePeripheral/gcc
make
# -> build/extBlePeripheral.hex
```

Toolchain: `arm-none-eabi-gcc` 14.x + GNU make. Verify `.jumptbl` @ `0x1FFF0000` and `.entry` @
`0x1FFF1838` in the ELF before flashing.

## Flasher
Flashing uses the PHY62x2 UART ROM bootloader. The well-known open flasher is pvvx's
**`rdwr_phy62x2.py`** (from the PHY62x2 / THB2 tooling). Its default connect window is only ~10 s, which
is awkward since entry needs a manual power-cycle. Make a copy with a longer window — set the
try-count constant (`ttcl`) to ~2500 (≈100 s) — so timing the power-on is easy. Run it from its own
directory (a stray `dis.py` elsewhere on the path can shadow the stdlib `dis` module).

## Flash (manual power-cycle required)
```
# close any serial monitor on the port first
python rdwr_phy62x2_long.py -p <PORT> -e -r wh build/extBlePeripheral.hex
```
- `-p <PORT>`: your serial port (e.g. `COM3`, `/dev/ttyUSB0`)
- `-e`: erase, `-r`: reset+run, `wh`: write-hex

**Sequence:** power the light **OFF** → start the flasher → power the light **ON** during the connect
window. The flasher catches the ROM bootloader on the fresh power-on. A good flash writes three
segments — `0x11020000` (XIP), `0x1FFF0000` (jump table), `0x1FFF1838` (hot code) — and ends with
`Send command 'reset' - ok`.

## Watch the boot log
UART log is on **P9 @ 115200**. `tools/boot_capture.ps1` (Windows) walks you through a power-cycle and
tries several baud rates so you can't miss the one-shot boot banner:

```powershell
powershell -ExecutionPolicy Bypass -File tools/boot_capture.ps1 -Port COM3 -Bauds 115200
```

A healthy boot prints the probe markers (if built in), `SDK Version ID ...`, `sysClk 1`
(= `SYS_CLK_DBL_32M`, i.e. 32 MHz), `Set scan data len=28`, `extBlePeripheral_Init Done`, and the
advertiser-enable line. (On any OS you can instead use a plain serial terminal at 115200.)

## Recovery
You cannot permanently brick the device — the ROM bootloader always re-enters on power-on. Re-flash a
known-good image (your own stock backup, or this firmware) with the same procedure. **Take a full flash
backup before you start** if you want to keep the original vendor firmware.
