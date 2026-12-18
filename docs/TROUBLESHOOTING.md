# Troubleshooting / FAQ

## Flashing

**The flasher never connects / `Chip Reset error! Response: b''`.**
The power-cycle missed the bootloader window. Fixes, in order:
- Power the light **ON during** the flasher's "turn on power" spam, not before you start it.
- Use the **long connect window** (`ttcl` bumped to ~2500 ≈ 100 s — see [`BUILD.md`](BUILD.md#flasher)).
- **Close any serial monitor** on the port first (only one program can own `COM3` / `/dev/ttyUSB0`).
- Double-check wiring: adapter **TX→P10**, **RX→P9**, **GND→GND**, and a **3.3 V** adapter.
- Run the flasher **from its own directory** (a stray `dis.py` on the path shadows the stdlib and breaks it).

**Which USB-UART adapters work?**
Any **3.3 V** adapter: CP2102, CH340, FT232 (set to 3.3 V), or a Flipper Zero used as a bridge. **Not 5 V** —
5 V logic can damage the PHY6222. Don't feed VCC from the adapter; power the board from its micro-USB.

**How do I power it / power-cycle it?** See [`BUILD.md`](BUILD.md#powering-the-light-during-flashing):
power via the board's micro-USB, and use an inline switch / switched hub / unplug to cycle it on cue.

## Boot log

**The boot log is garbage at 115200 but readable at 76800.**
That build still sets the 48 MHz DLL (`SYS_CLK_DLL_48M`), which silently fails on this silicon — the core
runs 32 MHz while the stack thinks 48 (76800 = 115200 × 32/48). Rebuild from the current sources
(`main.c` uses `SYS_CLK_DBL_32M`); the log is then clean at **115200**. (Details: [`FINDINGS.md`](FINDINGS.md) §3.)

**Nothing appears on the UART at all.** Check TX/RX aren't swapped (RX↔P9), common ground, 115200 baud,
and that the board is actually powered (micro-USB). The one-shot banner only prints at boot — capture
across a power-cycle (`tools/boot_capture.ps1`).

## BLE / control

**No device shows up in a scanner (phone / `bluetoothctl` / Home Assistant).**
The build was made **without `-DLEGACY`**, so it uses CODED-PHY *extended* advertising that ordinary
scanners can't see. Rebuild with `-DLEGACY` (the default in this repo's Makefile edits). It should
advertise as **`MLB7-1097-RGB`**. (Details: [`FINDINGS.md`](FINDINGS.md) §10.)

**It advertises but won't hold a connection.** Almost always the clock mismatch above — make sure it's
built at 32 MHz. Also confirm your HA Bluetooth adapter / ESPHome proxy is in range.

**CLI can't find it.** `python tools/mlb7_ctl.py scan` and look for `MLB7-1097-RGB` / the MAC; make sure
no other app holds the BLE adapter, and that you installed `bleak` (`pip install bleak`).

## LEDs

**LEDs flicker during animation.** An old build without the interrupt guard around the SPI blast. The
current driver wraps `ws_show()` in `irq_save()`/`irq_restore()` and keeps GATT writes silent — rebuild.

**LEDs run hot / draw a lot.** Full white at full brightness is the worst case; the firmware boots at a
conservative brightness (40/255). Keep brightness moderate for sustained use.

## Build

**`#A main#` prints, then silence (hang).** The jump table was garbage-collected — it must be `KEEP()`'d
at `0x1FFF0000`. See [`../firmware/patches/SDK_PATCHES.md`](../firmware/patches/SDK_PATCHES.md) §B.

**`[Hard fault handler]` with a PC that changes every boot.** The vector table was pushed off
`0x1FFF1838` (don't `KEEP(*(*.isr_vector))`). See SDK_PATCHES §B and [`FINDINGS.md`](FINDINGS.md) §9.5.

**Undefined `_symrom_*` ext-adv symbols at link time.** Add the `--defsym` aliases (SDK_PATCHES §C).

## Recovery

**Did I brick it?** No — the ROM bootloader always re-enters on power-on. Reflash a known-good image:
your **stock backup** (if you made one — see [`BUILD.md`](BUILD.md#back-up-the-stock-firmware-first-strongly-recommended))
or this firmware.
