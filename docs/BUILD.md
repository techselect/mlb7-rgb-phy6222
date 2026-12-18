# Build & flash

## Build the firmware
See [`../firmware/README.md`](../firmware/README.md) and
[`../firmware/patches/SDK_PATCHES.md`](../firmware/patches/SDK_PATCHES.md). In short: obtain the
Phyplus PHY6222 SDK, apply my patches, drop `firmware/src/*` into the project's `source/`, then:

```bash
cd projects/ble_peripheral/extBlePeripheral/gcc
make
# -> build/extBlePeripheral.hex
```

Toolchain: `arm-none-eabi-gcc` 14.x + GNU make. Verify `.jumptbl` @ `0x1FFF0000` and `.entry` @
`0x1FFF1838` in the ELF before flashing.

## Wiring — where to solder
Open the bar and find the controller PCB (`QSD-MB-06-3528`). The UART is broken out as **labeled
silkscreen test pads just above the main IC** — see the teardown photos in the
[README](../README.md#teardown) (`docs/img/teardown-3-*` / `teardown-4-*`). Solder three wires from a
**3.3 V** USB-UART adapter:

![Controller board — micro-USB (power), the MCU, and the P10/P9/3V3/GND UART pads](img/wiring-uart-pads.jpg)

*Left: micro-USB (power). Center: the PHY6222 MCU and 16 MHz crystal. Right of the MCU: the labeled
`P10`, `P9`, `3V3`, and `GND` pads — solder TX→`P10`, RX→`P9`, GND→`GND`.*

| Adapter pin | Solder to board pad | Notes |
|---|---|---|
| **TX** | **`P10`** (chip RX) | adapter transmit → chip receive |
| **RX** | **`P9`** (chip TX) | chip transmit → adapter receive; this is also the debug-log line |
| **GND** | **`GND`** | shared ground (a `GND` pad is next to `3V3`, right of the MCU) |

Notes:
- **Use a 3.3 V adapter.** 5 V logic can damage the PHY6222. Do **not** also connect the adapter's
  3V3/5V — the light is powered from its own **micro-USB** port (that's how you power-cycle it).
- There is **no reset line**; bootloader entry is by timing + a power-cycle (below).
- `P9`/`P10` are the pads labeled right above the MCU; `R9` is to their left and `R13`/`R10` to the right.

## Powering the light during flashing
Power the light from **its own micro-USB port** (the `USB1` connector — 5 V in; an on-board regulator
makes the 3.3 V the chip runs on). The USB-UART adapter supplies **only TX / RX / GND** — do **not** feed
5 V or 3.3 V from the adapter into the board.

Entering the ROM bootloader requires a **power-cycle at the right moment** (there's no reset pin), so make
the 5 V easy to interrupt:
- a USB cable with an **inline on/off switch**, or a **switched USB hub** port, or simply
  **unplug/replug the micro-USB**. Any of these works — the long connect window (~100 s) gives you time.
- **Common ground:** if you power the micro-USB from the **same computer** your UART adapter is on, the
  grounds are already shared. Either way the adapter's `GND` wire to the board ties the UART ground to
  the board, so you're fine; just don't float the grounds between two separate supplies.

**Full sequence:** wire TX/RX/GND → light **OFF** (USB unplugged) → start the flasher (or backup) command
→ plug the **micro-USB in** during the connect window → let it finish (`reset - ok`).

## Flasher
Flashing uses the PHY62x2 UART ROM bootloader. The flasher is pvvx's **`rdwr_phy62x2.py`** (from the
PHY62x2 / THB2 tooling — <https://github.com/pvvx/THB2>). It isn't bundled here (no explicit license on
the file); download it from pvvx.

Its default connect window is only ~10 s, which is awkward with a manual power-cycle. **Make one edit**
to widen it — in `rdwr_phy62x2.py`, inside `def Connect(...)`, change:

```python
ttcl = 250      # -> change to:
ttcl = 2500     # ~100 s window
```

Save it as e.g. `rdwr_phy62x2_long.py`. Run the flasher **from its own directory** (a stray `dis.py`
elsewhere on the path shadows the stdlib `dis` module and breaks it).

Stuck? See [`TROUBLESHOOTING.md`](TROUBLESHOOTING.md#flashing).

## Back up the stock firmware FIRST (strongly recommended)
Before you flash anything, dump the original 256 KB so you can always return the light to factory. This
uses the **same flasher, wiring, and power-cycle** as flashing — it just **reads** instead of writing:

```
# read the full 256 KB flash (XIP base 0x11000000, size 0x40000) to a file
python rdwr_phy62x2_long.py -p <PORT> -r rc 0x11000000 0x40000 mlb7-stock-backup.bin
```
- Same sequence: power the light **OFF** → start the command → power **ON** during the connect window.
- **Verify the dump:** the file must be exactly **262144 bytes** (256 KB). Record its checksum and keep
  the file somewhere safe: `sha256sum mlb7-stock-backup.bin`.
- **Restore later** (undo everything): write the backup back at the XIP base with the flasher's
  write-bin command, e.g. `python rdwr_phy62x2_long.py -p <PORT> -e -r wb 0x11000000 mlb7-stock-backup.bin`
  (confirm the exact bin-write flag with the flasher's `-h`). Restoring the full stock image boots the
  light exactly as it came from the factory.
- Do **not** commit or publish your dump — it is vendor firmware (and the repo's `.gitignore` already
  excludes `*.bin` and `dump/` to help avoid that).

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
known-good image (your **stock backup** from the section above, or this firmware) with the same
procedure. If you want the option of returning to factory, make that backup **before** your first flash.
