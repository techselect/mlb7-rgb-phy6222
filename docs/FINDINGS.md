# FINDINGS — everything learned reverse-engineering the MLB7-1097-RGB

A dense, enumerated catalog of every discovery made while reverse-engineering the **Monster Basics
Multicolor Light Bar (`MLB7-1097-RGB`)** and building custom firmware for it. Narrative/story is in
[`JOURNEY.md`](JOURNEY.md); this file is the raw technical record — registers, addresses,
offsets, values, quirks, and dead ends.

Conventions: addresses are hex. "XIP" = execute-in-place flash window at `0x11000000`. "Stock" =
the original vendor firmware (reverse-engineered from a dump; not redistributed). Flash offsets like
`0x7b34` are file offsets into the 256 KB image; `0x11xxxxxx` are the same bytes as seen mapped in XIP.

---

## 1. Silicon / identification
- **1.1** MCU is marked **ST17H66C** but is a rebadged **Phyplus PHY6222** (ARM Cortex-M0, BLE 5 SoC).
- **1.2** ROM bootloader `rdrev+` returns **`0x00124085 6222M005`**.
- **1.3** Flash ID (`flash_id`) = **`0x00124085`**; flash size **256 KB**.
- **1.4** Flash is XIP-mapped at **`0x11000000`** (offset 0 in the image == `0x11000000`).
- **1.5** SRAM base **`0x1FFF0000`**.
- **1.6** Vendor SDK is **`PHY+62XXPLUS0504`** / **`PHY62XX_SDK` 3.1.x** (3.1.3 used for my build).
- **1.7** PHY6222 and PHY6252 are the same family and share register layout, SDK, and flash tools.

## 2. Memory map & image structure
- **2.1** The ROM boots via a **segment table at flash `0x2000`**. Zeroing `0x2000..0x2200` prevents
  boot → **proven** the ROM uses that table. (Erasing `0x1000`/`0x2850` also killed boot.)
- **2.2** Segment table entries describe `{dest_addr, flash_src, size}`. The ROM distinguishes
  execute-in-place (XIP: `src == dest`, no copy) from load-to-RAM (`src` = flash offset, `dest` = RAM).
- **2.3** Entry is a **`[SP, PC]` vector pair** at the RAM hot-code origin. My build:
  SP/PC at `0x1FFF1838`, **entry PC `0x1FFF1841`** (thumb). Stock used the same semantics
  (SP `0x1FFFFEA0`, reset ≈ `0x1FFF193D`).
- **2.4** Stock image has **6 segments**, including **two XIP chunks** (`0x11010000` and `0x1101A000`),
  plus RAM segments at `0x1FFFB300` (a default `0x01FF` table) and `0x1FFFF400` (RAM-resident code with
  a trampoline `ldr r0,=0x1FFF1838; ldr r1,[r0,#4]; bx r1`).
- **2.5** My (from-scratch extBlePeripheral) image has **3 LOAD segments**:
  `0x11020000` (XIP code, ~`0xBF07`), `0x1FFF0000` (jump table, `0x400`), `0x1FFF1838` (hot code, ~`0x58FC`).
- **2.6** Word at flash `0x1000` in stock = **`0x082B07F6`** — not a checksum of any region I could
  reproduce (a checksum-hunt over candidate algorithms/regions found no match). Keeping/erasing it had
  no effect on boot.
- **2.7** The **ROM jump table** `jump_table_base[256]` (const function-pointer array) must live at
  **`0x1FFF0000`** (section `jump_table_mem_area`). The **global config** `global_config[]` lives at
  **`0x1FFF0400`** (section `global_config_area`). Both are referenced **only by the ROM**.

## 3. Clock (the single most important finding)
- **3.1** The **mask ROM hands the firmware a 32 MHz clock** (doubler mode, `SYS_CLK_DBL_32M`), **not**
  16 MHz and **not** the 48 MHz DLL. Firmware that inherits this boots; firmware that re-inits the
  clock to the DLL hangs (this was the original multi-day "nothing boots" blocker).
- **3.2** `clk_init(SYS_CLK_DLL_48M)` **silently fails** on this silicon. It even writes
  `g_system_clk = 1` (`SYS_CLK_DBL_32M`) as the achieved clock, yet the UART/clock register path still
  reports 48 MHz — so the stack computes timing for 48 MHz while hardware runs 32 MHz (1.5× skew).
- **3.3** `sysclk_t` enum: `SYS_CLK_RC_32M=0`, **`SYS_CLK_DBL_32M=1`**, `SYS_CLK_XTAL_16M=2`,
  `SYS_CLK_DLL_48M=3`, `SYS_CLK_DLL_64M=4`, `SYS_CLK_DLL_96M=5`, `SYS_CLK_8M=6`, `SYS_CLK_4M=7`.
- **3.4** **Symptom that exposed 3.2:** the SDK boot log (configured for 115200) came out clean only at
  **76800 baud** = `115200 × 32/48`. That ratio is the proof the core ran 32 MHz under a 48 MHz belief.
- **3.5** **Fix:** set `g_system_clk = SYS_CLK_DBL_32M` at the top of `main()` so HW, link-layer timing,
  UART divisor, and RF calibration all agree at 32 MHz. Log is then clean at 115200. The `clk_init`
  itself is a ROM routine.
- **3.6** 16 MHz crystal is on **P16/P17** — do not drive these. In `ANALOG_EN` (`0x40003800`), bit 9
  (`0x200`) corresponds to P16.
- **3.7** 32 kHz source: `CLK_32K_RCOSC` (internal RC) is used (`g_clk32K_config`).

## 4. UART — ROM bootloader, log, and DesignWare quirks
- **4.1** Debug log UART: **TX = P9, RX = P10**, from `dbg_printf_init()`. Baud **115200** (the SDK's
  `hal_uart_init(115200, P9, P10, ...)`). UART0 base `0x40004000`.
- **4.2** UART divisor formula = `pclk / (16 × baud)`. At the real **32 MHz**: **div 17 ≈ 115200**
  (measured clean), div 9 = garbage, div 26 = 76800. (A 48 MHz assumption uses div 26 → 76800 actual.)
- **4.3** **ROM bootloader entry:** send ASCII **`UXTDWU` at 9600 baud** within ~50–100 ms of power-on;
  the chip replies **`cmd>>:`** and auto-switches to **115200**. No TM/boot strap pin on this board;
  entry is pure timing + a **manual power-cycle**.
- **4.4** Bootloader commands: `rdrev+` (revision), `rdreg`/`wrreg` (register r/w),
  `era4k`/`er64k`/`erall` (erase), `cpbin` (block write), `wh` (write hex), `reset`.
- **4.5** `cpbin` protocol: `cpbin c<blk> <off|flashsize:X> <size:X> <stage:X>` → read 12 B `by hex mode:`
  → send data → read 23 B `checksum is: 0xXXXXXXXX` → echo the 8 hex chars back → read 6 B `#OK>>:`.
- **4.6** **DesignWare-UART quirks (bare-metal):** (a) divisor writes are **ignored while the UART is
  busy**; (b) polling `LSR.TEMT` (bit 6) **hangs** — that bit never asserts here. Workaround to change
  the divisor: **pulse-reset the UART0 module** via `SW_RESET0` (`0x40000000`) **bit 8**.

## 5. GPIO / pin map (hardware-confirmed)
- **5.1** **P22** = WS2812B data (SPI0 MOSI).
- **5.2** **P9** = LED power/enable **and** UART0 TX. In stock this is a GPIO at `0x110185F4`
  (`1`=on/`0`=off). Because UART TX **idles HIGH (3.3 V)**, keeping P9 on UART also holds the LED power
  rail on — so I log on P9 and drive LEDs on P22 simultaneously, no conflict.
- **5.3** **P10** = UART0 RX.
- **5.4** **P13** = microphone ADC (stock at `0x110186B4`).
- **5.5** **P7** (pull-up) and **P12** (pull-down) = buttons (stock `0x110175CC..0x11017606`, wakeup
  config `0x110176A0`).
- **5.6** **P16/P17** = 16 MHz crystal (do not touch).
- **5.7** Stock init states: P2 init `0`; P3/P4/P8 inputs.
- **5.8** Pins that are **unbonded/internal** — do NOT set their GPIO direction (`GPIO_DDR`):
  P4..P6, P8, P12..P13, P19, P21. A safe bonded mask tested for UART+GPIO use was **`0x0014C883`**
  (P0,1,7,11,14,15,18,20) plus **P22** (`0x00400000`).
- **5.9** Peripheral module clock/enable bits (PCR): `MOD_IOMUX`=7, `MOD_SPI0`=11, `MOD_GPIO`=13,
  `MOD_UART0` and friends. `AP_PCR->SW_CLK` = `0x40000008`; enabling IOMUX+UART0+GPIO = `|= 0x2180`.

## 6. WS2812B over hardware SPI0
- **6.1** **32 LEDs**, type **WS2812B**, wire order **GRB**.
- **6.2** SPI0 register block at **`0x40006000`**: `CR0` `+0x00`, `SSIEN` `+0x08`, `SER` `+0x10`,
  `BAUDR` `+0x14`, `TXFTLR` `+0x18`, `SR` `+0x28` (bit0 BUSY, bit1 TFNF), `IMR` `+0x2C`, `DR` `+0x60`.
- **6.3** Config: `CR0 = 0x0107` (8-bit data frame, mode 0, TX-only), `IMR=0`, `SER=1`, `SSIEN` toggled.
- **6.4** **Bit timing:** encode each WS2812 bit as **one 8-bit SPI byte** — `0xF8` = a '1' bit,
  `0xC0` = a '0' bit. At 6.4 MHz SCLK one byte ≈ **1.25 µs** (the WS2812 bit period).
- **6.5** **BAUDR depends on the clock:** at the real 32 MHz pclk, **`BAUDR = 5`** → 6.4 MHz SCLK.
  (The stock-patch experiments at 16 MHz used `BAUDR = 2`.) This is why the 32 MHz clock finding matters
  for LEDs, not just BLE.
- **6.6** **Latch/reset:** send a run of zero bytes (I use 8× `0x00`) then idle **> 60 µs**.
- **6.7** **IOMUX routing of P22 → SPI0 TX:** `FMUX_SPI_0_TX = 18`. Route via `gpio_sel[5]`
  (`0x40003800 + 0x18 + 5×4 = 0x4000382C`), bits [21:16] = 18; enable in `FULL_MUX0_EN`
  (`0x4000380C`) bit 22. Select SPI0 as APB master: `COM_PERI_MSEL` (`0x4000302C`) `|= 0x11`.
- **6.8** **Flicker cause & fix:** BLE interrupts tearing the SPI byte stream cause visible flicker.
  Wrap the whole strip blast in an interrupt-disable window (`PRIMASK` save/`cpsid i` … restore) and
  keep the GATT write path silent (no `LOG()` mid-frame).
- **6.9** Stock drove the same strip: stock `hal_spi_Cfg_t` at flash `0x18B5C`, SPI0 @ **3,000,000 baud**,
  `sclk=255, ssn=255, miso=255` (MOSI-only). Confirmed WS2812 (not discrete R/G/B PWM — an early wrong guess).
- **6.10** **Full white `0xFFFFFF` at full brightness runs the LEDs/supply hot** — firmware boots at a
  conservative default brightness (40/255 ≈ 16 %).

## 7. Stock firmware reverse-engineering
- **7.1** Stock is a Phyplus-SDK BLE RGB light; advertises name **`MLB7-1097-RGB`**, adv service `0x2022`.
- **7.2** **GATT:** custom 16-bit service **`0x2022`** with a writable char **"Commond"** (descriptor
  string @ `0x18CB7`) and a notify char **"Response"** (@ `0x18CC2`). 23 scene/mode values (0–22).
- **7.3** **OTA:** separate `PPlusOTA` service (`5833FF01-...`), `FF02` write / `FF03` notify (dual-bank).
- **7.4** **Command handler chain:** generic GAP writeCB is XIP `0xE204` (subtracts `0x2A00` from the
  UUID — not my profile). **My profile's writeCB = RAM `0x7D3C` (`0x1FFF4160`)**: checks the writable
  permission bit, matches the char UUID, calls GATT write helper **`0x1FFF1E6C`** to copy bytes into
  the value buffer, then invokes a **runtime-registered app change-callback** via a RAM function pointer
  (`blx`). The Response CCCD (notify enable, value `0x0001`) is handled in the same function.
  Flow: `BLE write → writeCB 0x7D3C → copy to value buf → appCB → opcode switch`.
- **7.5** The **opcode switch** itself lives in the appCB (reached through a RAM pointer set at init,
  RegisterAppCBs-style). It was not fully extracted statically because the WS2812 SPI encoding LUTs
  (flash ~`0x8F00+`, full of `0xCC`/`0xF8`/`0xF0`/`0x31` bytes) pollute any byte-scan for the parser.
  The official app ("Monster Basics Light Control") does color/brightness/modes/on-off, so the stock
  `0x2022` protocol supports real RGB + brightness + power, not just the 23 scenes. (Fastest way to get
  the exact wire bytes is an HCI snoop of the app — I went custom-FW instead.)
- **7.6** **App-entry hook (how in-place patching worked):** stock `main()` at `0x1FFF3D18`
  (flash `0x78F4`) calls the pointer at `0x1FFF3F58` (flash `0x7B34`), which jumps via `0x1FFFF47C`
  into the `0x3000`/`0x20000` app region (`0x10A88..0x1A000`). `0x1FFF3D5E` is never reached.
  **Overwriting `0x7B34` with ≤ 92 bytes** (must stay strictly before the next function at `0x7B90` /
  `0x1FFF3FB4`) runs custom code on boot while the rest of stock is intact. This hook runs **bare-metal
  and bypasses stock's BLE stack** (so it can't present a BLE light — which is why I needed custom FW).
- **7.7** Flash `0x2000` region (`0x05000..0x10A88`) is a 2nd-stage / OTA bootloader.

## 8. Flashing
- **8.1** Flasher = pvvx's `rdwr_phy62x2.py` / `rdwr_phy6222.py` ("PHY6222 Utility"). It **parses the
  .hex into segments and writes both the data and the segment descriptor table at flash `0x2000`** for
  the ROM loader. My table: `Segment Table[03] @ flash 0x2000, size 0x130`.
- **8.2** Stock flasher connect window ≈ **10 s** (250 tries × 0.04 s) — too short for a manual
  power-cycle. Raising the try-count constant (`ttcl`) to ~2500 gives a ~**100 s** window.
- **8.3** Working sequence: light **OFF** → start flasher → power **ON** during the window (the ROM
  bootloader is caught on the fresh power-on). Three segments write; ends `Send command 'reset' - ok`.
- **8.4** A copy of `rdwr` must be run from its own directory — a stray `dis.py` on the path shadows the
  stdlib `dis` module and pulls in capstone, breaking it.
- **8.5** **Recovery is always possible:** the ROM bootloader re-enters on every power-on, so a bad
  image is never permanent — reflash a known-good full image. (Restoring the full stock dump boots the
  light perfectly; this also proved the flasher's write path is sound.)
- **8.6** The flasher's `-r` (reset) does run the app after writing (confirmed by UART coming alive).

## 9. Building the vendor SDK from source (GCC)
- **9.1** The SDK's GCC tree was incomplete and GCC-14-hostile. Needed:
  - **Graft** `components/driver/clock/clock.{c,h}` and `components/driver/dma/dma.h` from the open
    pvvx/THB2 SDK (`clk_init` itself is in ROM; these are register/RTC helpers).
  - `g_system_clk` must be declared **`volatile sysclk_t`** (match `rf_phy_driver.h`), or you get a
    conflicting-qualifiers error.
  - Add `libc/{strcpy,strncpy,memmove}.c` (the image links `-nostdlib` with `CONFIG_LIBC`).
  - **`-fpermissive`** — GCC 14 treats implicit function declarations / implicit int as hard errors.
  - `main.c`: this SDK's `LOG_INIT()` macro takes **no** argument; and a stray `LOG("%08x", *rom_putc)`
    must be removed (`rom_putc` undeclared in this tree).
- **9.2** **RF driver:** do **not** compile `rf_phy_driver.c` from source (builds, but boots unreliably),
  and do **not** link the whole `libphy6222_rf.a` (its `patch.o` double-defines the source `patch*.c`
  that are needed for advertising). Instead **extract just `rf_phy_driver.o`** from the `.a`
  (`arm-none-eabi-ar x`) and link that single object; keep `patch*.c` from source.
- **9.3** **`--gc-sections` drops ROM-only sections.** `jump_table_mem_area` (the `0x1FFF0000` jump
  table) and `global_config_area` are referenced only by ROM, so they get garbage-collected → no
  segment at `0x1FFF0000` → the ROM's `drv_irq_init` reads garbage and **hangs** (observed: the first
  boot probe `#A` prints, then silence). **Fix:** `KEEP(*(jump_table_mem_area))` and
  `KEEP(*(global_config_area))` in the linker script.
- **9.4** **KEEP side-effect → undefined `_symrom_*`.** Keeping the jump table retains the host lib's
  extended-advertising paths, which call `_symrom_*` ROM aliases of the ext-adv HCI/LL commands. Those
  ROM entries are **commented out** in `misc/bb_rom_sym_m0.gdbsym` because `patch_ext_adv.c` provides
  the patched implementations. **Fix:** alias each with `-Wl,--defsym=_symrom_X=X` (11 symbols: the
  `HCI_LE_SetExt{AdvData,AdvEnable,AdvParam,AdvSetRandomAddress,ScanRspData}Cmd` and
  `LL_{ClearAdvSets,SetExtAdvData,SetExtAdvEnable,SetExtAdvParam,SetExtAdvSetRandomAddress,SetExtScanRspData}`).
- **9.5** **Vector-table alignment bug.** `KEEP(*(*.isr_vector))` also retains `phy6222_start.o`'s
  **16-byte-aligned** `.isr_vector`, which forces the `.entry` output section to 16-align and bumps it
  from the SRAM origin `0x1FFF1838` to **`0x1FFF1840`**. The ROM reads the initial SP/PC from
  `0x1FFF1838`, so it reads the 8-byte garbage gap and jumps to a random address → **hard fault before
  `main`**. Observed fault: `[Hard fault handler]`, PC = garbage like `0x5F4ED32E`/`0x5F4CD37E`
  (different each boot = uninitialized RAM read as a pointer), no `#A` probe. **Fix:** do NOT KEEP
  `isr_vector`; the real table (`phy6222_vectors.o`) is already rooted by `EXTERN(_vectors)`. Keep
  `.entry : { *(*.isr_vector) *phy6222_start.o(.text) }`.
- **9.6** **Correct layout to verify:** `.jumptbl` VMA = `0x1FFF0000`, `.entry` VMA = `0x1FFF1838`.
- **9.7** `USE_ROMSYM_ALIAS` maps SDK function names to `_symrom_*` ROM addresses (from
  `bb_rom_sym_m0.gdbsym`, loaded via `--just-symbols`); `drv_irq_init` → `_symrom_drv_irq_init`, etc.
- **9.8** GCC 14 emits benign `ld` warnings: "Forcing branch to absolute symbol in Thumb mode" for
  various `_symrom_*` — expected on this Cortex-M0 + ROM-alias setup; not errors.
- **9.9** The SDK `Makefile`'s `clean:` used an undefined var (`-rm $(OBJ)`); fix to `-rm -f $(OBJS) ...`.

## 10. BLE bring-up & advertising
- **10.1** The init chain in `main()` (order matters): set `g_system_clk`/`g_clk32K_config` →
  `drv_irq_init()` → `init_config()` → `init_extadv_config()` → `ll_patch_slave_extadv()` →
  `hal_rfphy_init()` → `hal_init()` (which runs `clk_init`, RTC config, pwrmgr, SPIF cache, `LOG_INIT`,
  gpio) → banner → `app_main()`. RF calibration in `hal_rfphy_init` happens **before** `hal_init`, i.e.
  at 32 MHz — another reason to keep the clock 32 MHz.
- **10.2** Boot banner (healthy): `SDK Version ID 00030103`, `rfClk 0 rcClk 1 sysClk 1`
  (`sysClk 1` = `SYS_CLK_DBL_32M` → confirms 32 MHz), `[2Mbps | DLE | MTU 247]`,
  `extBlePeripheral_Init Done`, `enable Extended Advertiser`, `[GAP ROLE 2]`.
- **10.3** **Invisible-advertising finding:** the `extBlePeripheral` sample defaults to
  `GAP_EXTADV_PROP_CONNECTABLE_NONSCAN` on **CODED PHY** (`GAP_ADV_PHY_CODED`) — i.e. BLE5 **extended
  advertising on the long-range coded PHY**, which ordinary scanners (phones, BlueZ, bluetoothctl)
  **cannot see**. This is why earlier scans found nothing even though it was transmitting.
- **10.4** **Fix:** build with **`-DLEGACY`** → `adv_prop = GAP_EXTADV_PROP_LEGACY_ADV_IND`,
  `priPHY = secPHY = GAP_ADV_PHY_1MBPS` → **legacy connectable `ADV_IND` on 1M PHY**, visible to
  everything. The sample's `#ifdef LEGACY` branches also trim the advert/scan data under the 31-byte
  legacy cap.
- **10.5** Legacy data sizes (with `-DLEGACY`): **advertData = 30 bytes** (flags + iBeacon mfg data),
  **scanRspData = 28 bytes** (complete local name + conn-interval range + TX power). The sample's
  non-legacy build pads these to 600 bytes for extended adv.
- **10.6** Advertised **name = `MLB7-1097-RGB`**; **public MAC = `66:55:44:33:22:11`** (set in app
  `ownAddr = {0x11,0x22,0x33,0x44,0x55,0x66}`, little-endian on the wire).
- **10.7** `init_extadv_config`, `LL_InitialExtendedAdv`, and the `LL_SetExt*`/`HCI_LE_SetExt*Cmd`
  functions are defined in `patch_ext_adv.c` via `__ATTR_FUNC_XIP__(fn)` (section `_func_xip_code_.fn`);
  these are the implementations the `--defsym` aliases (9.4) point the host lib at.
- **10.8** Animation is driven by an OSAL periodic reload timer `SBP_PEROID_EVT` at **40 ms** (≈25 fps).

## 11. Boot bring-up instrumentation
- **11.1** A clock-independent **bare-metal UART probe** (`mlb7_probe.c`) on P9 was essential:
  it reinitializes UART0 itself with an explicit divisor and prints a marker, so it works even when the
  SDK clock/log are wrong or interrupts aren't up. Markers `#A main` … `#H preappmain` bracket the init
  chain; watching which marker is the last to print localizes a hang/fault to one call.
- **11.2** Probe divisor = **17** everywhere once the clock is fixed at 32 MHz (earlier, before the fix,
  `#G`/`#H` after `hal_init` needed div 26 because the core had shifted toward a 48 MHz belief).
- **11.3** The one-shot boot log is easy to miss over a manual power-cycle; a multi-baud capture helper
  that prompts the power-cycle and tries several bauds (115200/172800/76800/230400/500000) reliably
  catches it — and the baud that comes out clean *is itself a measurement of the real clock* (see 3.4).
- **11.4** Custom from-scratch images were also validated in a **Unicorn Cortex-M0 emulator** (decoding
  the SPI stream back into colors) before flashing, to de-risk the scarce power-cycle flash cycles.

## 12. My custom GATT control protocol
- **12.1** Service **`0xFFF0`**, control characteristic **`0xFFF5`** (SimpleProfile CHAR5),
  **Write Without Response**.
- **12.2** Opcodes (first byte): `01 00/01` power; `02 RR GG BB` solid; `03 BB` brightness(0–255);
  `04 00/01/02/03` effect Solid/Rainbow/Breathe/Chase; `05 IDX RR GG BB` single LED (`0xFF`=all);
  `06 START RR GG BB …` bulk per-LED.
- **12.3** Colors are sent R,G,B and reordered to **GRB** on the wire. Brightness is a software scale
  over the framebuffer (`(c × bri) >> 8`).
- **12.4** Variable-length `06` needs the written length — exposed by adding `simpleProfileChar5Len`
  + `SimpleProfile_GetChar5Len()` to the profile (set in the CHAR5 write handler). CHAR5 is enabled for
  long writes via `IBEACON_ATT_LONG_PKT`.
- **12.5** Opcode `0` is left to the sample's notify-test timer (not used for LEDs).

## 13. Home Assistant / transport
- **13.1** The chip is **BLE-only** (no WiFi/Zigbee), and there is **no ESPHome/Tasmota/OpenBeken** port
  for PHY6222 — so HA must reach it over Bluetooth (a local adapter or an ESPHome BT proxy).
- **13.2** A **persistent `BleakClient`** connection (via `bleak-retry-connector`) gives instant response
  and survives the light being power-cycled (auto-reconnect). Serialize writes with a lock; one retry on
  a dropped link.
- **13.3** Because the firmware advertises **legacy connectable** (10.4), it is discoverable and
  connectable by HA's standard Bluetooth stack / any ESP32 proxy — no special scanner needed.

## 14. Dead ends / ruled out (so you don't repeat them)
- **14.1** A known-good third-party build (pvvx THB2) **boots and lights LEDs** from scratch but its
  **BLE stack hangs** on this silicon (pvvx documents incompatibility with original-SDK devices). Hence
  the pivot to the original SDK's `extBlePeripheral`.
- **14.2** The "nothing boots" failure was **not** the flasher, the chip, the UART pin, the segment
  table, XIP `src==dest`, or the entry vectors (all verified good offline). It was firmware-side
  **clock/flash re-init** hanging the chip (§3).
- **14.3** Extending the proven stock-patch (`0x7B34` hook) to get BLE is a dead end: it runs bare-metal
  and bypasses stock's BLE; injecting a new GATT service into a running stock is impractical.
- **14.4** Forcing 48 MHz for "correctness" is wrong here — it reintroduces the boot hang. Embrace 32 MHz.
- **14.5** Static extraction of the stock opcode table is impractical (LED LUTs pollute byte scans §7.5);
  sniff the app or just go custom.

## 15. Teardown / PCB (visual confirmation)
Photos: `docs/img/teardown-*.jpg` (in the README gallery). The teardown corroborates several findings
and adds board-level detail:
- **15.1** LED PCB silkscreen is numbered **`LED1` … `LED32`** — visual confirmation of **32** addressable
  WS2812B LEDs in one strip, split across four egg-crate diffuser segments.
- **15.2** Controller board silkscreen part number: **`QSD-MB-06-3528`**, date code **`20210916`**
  (the `3528` likely refers to the LED package size).
- **15.3** A **16.000 MHz** crystal (`Y1`/`XC7`) sits next to the MCU — confirms the 16 MHz XTAL (§3.6)
  that the ROM doubles to the 32 MHz the firmware runs at.
- **15.4** **`P9` and `P10` are labeled silkscreen test pads just above the MCU** (with `R9` to the left,
  `R13`/`R10` to the right, and `3V3` / `GND` pads nearby). These are the UART break-out and the easiest
  solder points: **P9 = UART TX / debug log / LED-power rail, P10 = UART RX** (§4.1, §5.2–5.3).
- **15.5** Power is a **micro-USB** connector (`USB1`, with `B+`/`B-` pads); it is used only for 5 V power —
  flashing/logging is done on the P9/P10 UART pads, not USB data.
- **15.6** An electret **microphone** (`MIC`) is populated — the hardware for the stock sound-reactive mode.
- **15.7** Three tactile buttons are silkscreened **`POWER`**, **`COLOR-BRIGHT`**, **`MODE-SPEED`** (the
  physical controls mapped to the button GPIOs in §5.5).

---

*Reverse-engineering and custom firmware by **techselect**. Hardware is a generic Phyplus PHY6222
whitelabel; "Monster Basics" is a budget house brand. No vendor firmware or SDK is redistributed here.*
