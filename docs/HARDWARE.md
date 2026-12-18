# Hardware

## The device
Monster Basics Multicolor Light Bar (sound-reactive equalizer), marked **`MLB7-1097-RGB`** — a budget
BLE RGB light bar. It has an official app ("Monster Basics Light Control") for basic
color/brightness/modes, but no open, per-pixel, or Home Assistant control — which is what this project adds.

| Item | Value |
|---|---|
| MCU | **ST17H66C** = rebadged **Phyplus PHY6222**, ARM Cortex-M0 BLE 5 SoC (`rdrev+` → `0x00124085 6222M005`) |
| Flash | 256 KB, XIP-mapped at `0x11000000`, `flash_id 0x00124085` |
| SRAM | base `0x1FFF0000`; app hot-code / vectors at `0x1FFF1838`; ROM jump table at `0x1FFF0000` |
| Clock | 16 MHz XTAL (P16/P17), but the **mask ROM hands the app a 32 MHz clock** (doubler, `SYS_CLK_DBL_32M`) |
| LEDs | **32× WS2812B**, data on **P22**, driven by hardware **SPI0** (`0x40006000`, MOSI = P22) |
| P9 | UART0 TX (debug log) **and** the LED-power/enable rail; TX idles high, which keeps the LEDs powered |
| P13 | microphone ADC |
| P7 / P12 | buttons (pull-up / pull-down) |
| P10 | UART0 RX |

## The 32 MHz fact (read this)
The ROM hands control to the firmware at **32 MHz**, and `clk_init(SYS_CLK_DLL_48M)` **silently fails**
on this silicon — forcing the 48 MHz DLL was also the original "nothing boots" blocker. Consequences:
- Run the stack at `SYS_CLK_DBL_32M` so hardware, BLE link-layer timing, UART, and RF calibration agree.
- **UART divisor for 115200 = 17.** (A build that still believes 48 MHz prints its log at 76800.)
- **WS2812 SPI uses `BAUDR = 5`** (32 MHz / 5 = 6.4 MHz SCLK, i.e. ~1.25 µs per encoded byte).

## WS2812 over SPI
Each WS2812 bit is sent as one SPI byte at 6.4 MHz: `0xF8` = a '1' bit, `0xC0` = a '0' bit. Order on the
wire is **GRB**. A latch is a run of zero bytes plus a >60 µs idle. The SPI blast is wrapped in an
interrupt-disable window so BLE interrupts can't tear the timing (otherwise the strip flickers).

## UART ROM bootloader (recovery is always possible)
- Entry: send ASCII `UXTDWU` at 9600 baud within ~50–100 ms of power-on → the chip replies `cmd>>:` and
  switches to 115200. No TM/boot pin on this board; entry is pure timing + a manual power-cycle.
- Commands: `rdrev+`, `rdreg`/`wrreg`, `era4k`/`er64k`/`erall`, `cpbin` (block write), `reset`, `wh` (write hex).
- Because the ROM bootloader always re-enters on power-on, **you cannot permanently brick the device** —
  re-flashing a known-good image recovers it.

## Programmer
Any 3.3 V USB-UART adapter on the chip's UART pins (TX↔P10 RX, RX↔P9 TX, GND). There is no reset line,
so bootloader entry is done by power-cycling the light during the flasher's connect window. The board breaks out **`P9`** and **`P10`** as labeled silkscreen test pads just above the MCU (with `3V3`/`GND` nearby) — the easiest solder points for the adapter. See the teardown photos in the project README.
