# The journey — findings & struggles

How this went from "a BLE light with only a basic vendor app" to custom firmware with per-pixel control
and native Home Assistant integration. The light's official app ("Monster Basics Light Control") did
color/brightness/modes, but I wanted further capability — per-pixel, no app/cloud dependency, and HA.
Written up because most of the time was spent on dead ends that are worth not repeating. For the raw,
enumerated technical catalog (every register, address, and value), see [`FINDINGS.md`](FINDINGS.md).

## Phase 0 — Dump & reverse-engineer
Entered the UART ROM bootloader (`UXTDWU` at 9600 → `cmd>>:`), dumped all 256 KB, and decompiled it.
Stock is a Phyplus-SDK BLE RGB light (GATT service `0x2022`, a writable command char + a notify char,
23 scene modes, an OTA service). Confirmed the LEDs are **32× WS2812B on P22 via SPI0**, not discrete
R/G/B PWM as first assumed.

## Phase 1 — In-place stock patching (worked, but bare-metal)
Found stock's app-entry function pointer and overwrote it (≤92 bytes) to run my own code on boot.
This proved UART on P9 and lit the strip — but it runs bare-metal and **bypasses stock's BLE stack**, so
it couldn't present a BLE light to Home Assistant. Useful for hardware bring-up, not for the end goal.

## Phase 2 — The multi-day "nothing boots" blocker
Every rebuilt/overlaid image was dead — no UART, no BLE, no LEDs — **including a known-good third-party
build**. Restoring the full stock dump always booted, so it wasn't the flasher, the chip, my code, or
the UART pin. I ruled out (offline): XIP `src==dest`, valid `[SP,PC]` entry vectors, self-contained
segments, and the segment table (zeroing it killed stock boot → the ROM *does* boot via that table).

**The finding:** it was a **hardware-init / ROM hand-off incompatibility** — the firmware's own early
**clock/flash re-init hangs this silicon**. The fix was to do the *absolute minimum* init and
**inherit the ROM's clock/flash state**. The first from-scratch image then booted, and a follow-up lit
all 32 LEDs. Facts learned here:
- **The ROM hands off at 32 MHz** (doubler, `SYS_CLK_DBL_32M`), not 16 MHz → UART 115200 divisor = 17.
- DesignWare-UART quirks: divisor writes are ignored while the UART is busy, and polling `LSR.TEMT`
  hangs → change the divisor by pulse-resetting the UART0 module.

## Phase 3 — A real BLE stack: use the original SDK's `extBlePeripheral`
A third-party from-scratch stack could light LEDs but its **BLE hung** on this chip. So I switched to
the **original SDK's `extBlePeripheral`** — the exact stack the stock firmware uses, hence
clock/flash-compatible. Getting that incomplete, GCC-14-hostile SDK to build from source needed grafted
`clock`/`dma` drivers, a tiny `libc`, an extracted precompiled RF object (compiling it from source was
unreliable; linking the whole archive double-defined the advertising patches), and `-fpermissive`.
(All detailed in `firmware/patches/SDK_PATCHES.md`.)

## Phase 4 — Two linker boot bugs (found with bare-metal UART probes)
I sprinkled `main()` with a self-contained UART probe (markers `#A`…`#H`) that doesn't depend on the
SDK clock or log, and watched where boot stopped.
- **Bug #1 — jump table garbage-collected → hang in `drv_irq_init`.** The ROM-only-referenced
  `jump_table_base` was dropped by `--gc-sections`; nothing at `0x1FFF0000` → ROM hangs (`#A` prints,
  then silence). Fix: `KEEP()` it (plus the global-config table). That pulled the advertising host code
  back in, whose `_symrom_*` ROM-alias calls then needed resolving via `--defsym` to the patched impls.
- **Bug #2 — vector table shoved off `0x1FFF1838` → hard fault before `main`.** A `KEEP(*(*.isr_vector))`
  also kept a 16-byte-aligned copy that forced `.entry` to `0x1FFF1840`; the ROM reads the initial
  SP/PC from `0x1FFF1838`, so it jumped to garbage (`[Hard fault handler]`, PC different each boot, no
  `#A`). Fix: don't KEEP isr_vector — the real table is already rooted by `EXTERN(_vectors)`.

## Phase 5 — The clock mystery (the 76800-baud clue)
It booted and advertised, but the log was only clean at **76800** baud. `76800 = 115200 × 32/48`: the
chip ran at **32 MHz while the stack believed 48 MHz** (the failing DLL switch again). Fix: set
`g_system_clk = SYS_CLK_DBL_32M` from the start so everything agrees at 32 MHz, the DLL switch is never
attempted, and the log is clean at 115200. This also fixes BLE link-layer timing (needed for stable
connections) and matches the WS2812 SPI divider (`BAUDR = 5`).

## Phase 6 — Visible, then lit & controllable
Advertising was invisible because the sample defaults to **CODED-PHY extended advertising** — phones and
BlueZ can't see that. Switching to **legacy connectable `ADV_IND` on 1M PHY** (`-DLEGACY`) made it show
up everywhere. Then I added the WS2812 driver + a small GATT command protocol on characteristic
`0xFFF5`, made the animation flicker-free (interrupt-guarded SPI blast, no logging mid-frame), and built
a Windows CLI and a Home Assistant integration on top. Done.

## Lessons
- On this silicon, **inherit the ROM's 32 MHz clock**; don't switch the DLL.
- ROM-referenced linker sections must be `KEEP()`'d, and the vector table must stay at `0x1FFF1838`.
- For discoverability, advertise **legacy**, not extended.
- A tiny clock-independent UART probe beats guessing when boot dies early.
