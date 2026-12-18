# SDK patch instructions

The firmware is the Phyplus **`extBlePeripheral`** sample from the original PHY6222 SDK, with my
driver and GATT hooks added, built with GCC. The Phyplus SDK is **proprietary and not included** in
this repository — obtain it from the vendor, then apply the changes below. My own files live in
`firmware/src/`; drop them into the project's `source/` directory.

Paths below are relative to the SDK's `projects/ble_peripheral/extBlePeripheral/` unless noted.

> **Tip:** `apply-patches.sh` (repo root) performs most of these edits automatically and idempotently
> (with backups and `--revert`); it reports any step it can't do safely as MANUAL, pointing back here.
> The grafts in §A and the length-getter in §F still need you.
Tested with `arm-none-eabi-gcc 14.2.1` + GNU make (in WSL on Windows).

---

## A. Make the incomplete SDK build at all (GCC)

The GCC tree of this SDK ships with gaps and is hostile to GCC 14. Fixes:

1. **Missing clock driver** — add `components/driver/clock/clock.c` and `clock.h`. These exist in
   pvvx's open **THB2** PHY6222 SDK (chip-generic PCR/RTC helpers; `clk_init` itself is in ROM).
   Ensure `g_system_clk` is declared `volatile sysclk_t` to match `rf_phy_driver.h`.
2. **Missing `components/driver/dma/dma.h`** — also available from THB2.
3. **Missing libc** — `CONFIG_LIBC` + `-nostdlib` need `libc/strcpy.c`, `strncpy.c`, `memmove.c` at
   the SDK root. Standard minimal C implementations suffice.
4. **Precompiled RF object** — extract `rf_phy_driver.o` from `lib/libphy6222_rf.a`
   (`arm-none-eabi-ar x libphy6222_rf.a rf_phy_driver.o`) and reference that single object. Do **not**
   compile `rf_phy_driver.c` from source (unreliable here), and do **not** link the whole `.a` (its
   `patch.o` double-defines the source `patch*.c`, which are required for advertising).
5. **GCC 14 strictness** — add `-fpermissive` to `CFLAGS` (implicit declarations are hard errors
   otherwise in this legacy code).
6. In `main.c`, the SDK's `log.h` macro is `LOG_INIT()` (no baud arg) — use `LOG_INIT();`. Remove any
   stray `LOG("%08x", *rom_putc)` in the app (`rom_putc` isn't declared in this tree).

## B. Linker script — keep ROM-referenced sections (`components/gcc/phy62x2.ld`)

The jump table and global-config table are referenced **only by ROM**, so `--gc-sections` drops them.
Wrap them in `KEEP()`:

```ld
.jumptbl : { KEEP(*(jump_table_mem_area)) }        /* must land at 0x1FFF0000 */
.gcfgtbl (NOLOAD) : { KEEP(*(global_config_area)) }
```

**Do NOT** `KEEP(*(*.isr_vector))` in the `.entry` output section. The real vector table
(`phy6222_vectors.o`) is already rooted by `EXTERN(_vectors)`. Keeping all `*.isr_vector` also pulls in
`phy6222_start.o`'s 16-byte-aligned copy, which forces `.entry` off the SRAM origin `0x1FFF1838`
(where the ROM reads the initial SP/PC) to `0x1FFF1840` → hard fault before `main`. Keep it as:

```ld
.entry : { *(*.isr_vector) *phy6222_start.o(.text) } > sram
```

**Verify after every build:** `.jumptbl` @ `0x1FFF0000`, `.entry` @ `0x1FFF1838`.
(`arm-none-eabi-objdump -h build/extBlePeripheral.elf | grep -iE 'jumptbl|entry'`)

## C. Project Makefile (`gcc/Makefile`)

- Add my driver to the sources: `SRCS += mlb7_ws2812.c` (and `mlb7_probe.c` while debugging boot).
- `CFLAGS += -fpermissive`
- Reference the extracted RF object (see A.4), e.g. `LIBS += $(ROOT)/lib/rf/rf_phy_driver.sdk.o`
  (set in `components/gcc/components.mk` under the `CONFIG_SDK_SRC` branch; keep `patch*.c` from source).
- **Legacy advertising:** `DEF += -DLEGACY` (see section E).
- **Resolve the ext-adv ROM aliases.** Once the jump table is `KEEP()`'d, the precompiled host lib's
  extended-advertising paths are retained and call `_symrom_*` aliases whose ROM entries are commented
  out in `misc/bb_rom_sym_m0.gdbsym` (because `patch_ext_adv.c` provides the real impls). Alias each to
  the patched symbol:
  ```
  LFLAGS += -Wl,--defsym=_symrom_HCI_LE_SetExtAdvDataCmd=HCI_LE_SetExtAdvDataCmd
  LFLAGS += -Wl,--defsym=_symrom_HCI_LE_SetExtAdvEnableCmd=HCI_LE_SetExtAdvEnableCmd
  LFLAGS += -Wl,--defsym=_symrom_HCI_LE_SetExtAdvParamCmd=HCI_LE_SetExtAdvParamCmd
  LFLAGS += -Wl,--defsym=_symrom_HCI_LE_SetExtAdvSetRandomAddressCmd=HCI_LE_SetExtAdvSetRandomAddressCmd
  LFLAGS += -Wl,--defsym=_symrom_HCI_LE_SetExtScanRspDataCmd=HCI_LE_SetExtScanRspDataCmd
  LFLAGS += -Wl,--defsym=_symrom_LL_ClearAdvSets=LL_ClearAdvSets
  LFLAGS += -Wl,--defsym=_symrom_LL_SetExtAdvData=LL_SetExtAdvData
  LFLAGS += -Wl,--defsym=_symrom_LL_SetExtAdvEnable=LL_SetExtAdvEnable
  LFLAGS += -Wl,--defsym=_symrom_LL_SetExtAdvParam=LL_SetExtAdvParam
  LFLAGS += -Wl,--defsym=_symrom_LL_SetExtAdvSetRandomAddress=LL_SetExtAdvSetRandomAddress
  LFLAGS += -Wl,--defsym=_symrom_LL_SetExtScanRspData=LL_SetExtScanRspData
  ```
- Fix the `clean:` rule if it uses an undefined var: `clean:` → `-rm -f $(OBJS) $(BDIR)/* ...`.
- Disable any vendor `scp`/upload step baked into the `all:` target.

## D. `main.c` — run the stack at 32 MHz (critical)

The chip runs at **32 MHz**; `clk_init(SYS_CLK_DLL_48M)` silently fails on this silicon and leaves the
stack believing it's 48 MHz (LL timing and the UART divisor come out 1.5× off — the log appears at
76800 instead of 115200, and connections are unstable). Set the doubler-32M clock from the start:

```c
int main(void)
{
    g_system_clk   = SYS_CLK_DBL_32M;   /* was SYS_CLK_DLL_48M */
    g_clk32K_config = CLK_32K_RCOSC;
    ...
}
```

(Optional while bringing up a board: `#include "mlb7_probe.h"` and sprinkle `MLB7_PROBE("#x#", 17)`
through the init chain — a bare-metal UART marker on P9 at div 17 = 115200, independent of the SDK log.
Remove once boot is trusted.)

## E. App — advertising, driver init, animation tick, command dispatch (`source/extBlePeripheral.c`)

1. **Legacy connectable advertising.** The sample defaults to CODED-PHY *extended* advertising, which
   ordinary scanners (phones, BlueZ) cannot see. The file already has an `#ifdef LEGACY` block that
   selects `GAP_EXTADV_PROP_LEGACY_ADV_IND` on `GAP_ADV_PHY_1MBPS` and trims the advert/scan-response
   arrays under the 31-byte legacy limit — just build with `-DLEGACY` (section C). If your SDK copy
   lacks that block, set `adv_prop = GAP_EXTADV_PROP_LEGACY_ADV_IND`, `priPHY = secPHY = GAP_ADV_PHY_1MBPS`,
   and keep advert data ≤31 B and scan-response data ≤31 B.
2. **Include + driver init.** Near the top: `#include "mlb7_ws2812.h"`. In `extBlePeripheral_Init()`,
   after the delayed-start event is set:
   ```c
   osal_set_event( extBlePeripheral_TaskID, SBP_START_DEVICE_EVT );
   mlb7_ws2812_init();
   ```
3. **Animation tick.** The sample starts a periodic reload timer in the StartDevice handler:
   `osal_start_reload_timer(extBlePeripheral_TaskID, SBP_PEROID_EVT, 40);` (40 ms ≈ 25 fps). In the
   event handler, drive the driver:
   ```c
   if ( events & SBP_PEROID_EVT ) { mlb7_ws2812_tick(); return ( events ^ SBP_PEROID_EVT ); }
   ```
4. **Command dispatch.** In `simpleProfileChangeCB()` for `SIMPLEPROFILE_CHAR5`, after
   `SimpleProfile_GetParameter(SIMPLEPROFILE_CHAR5, newValue)`, route non-zero opcodes to the driver:
   ```c
   if (newValue[0] != 0)
       mlb7_ws2812_handle_cmd(newValue, SimpleProfile_GetChar5Len());
   ```
   (Opcode `0` is left to the sample's notify-test timer.) See `docs/PROTOCOL.md` for the opcode table.

## F. Capture the CHAR5 write length (`source/simpleIBeaconProfile_ota.c` / `.h`)

The `06` bulk-pixel command is variable length, so the profile must expose how many bytes were written:

```c
/* simpleIBeaconProfile_ota.c */
static uint16 simpleProfileChar5Len = 0;         /* near the other statics */

/* in the CHAR5 write handler, where `len` is the written length: */
simpleProfileChar5Len = len;

uint16 SimpleProfile_GetChar5Len( void ) { return simpleProfileChar5Len; }
```
```c
/* simpleIBeaconProfile_ota.h */
extern uint16 SimpleProfile_GetChar5Len( void );
```
Also make sure CHAR5 is allowed to receive a long write (the sample sets
`SimpleProfile_SetParameter(SIMPLEPROFILE_CHAR5, IBEACON_ATT_LONG_PKT, &reset)` during init).

---

With A–F applied and my `firmware/src/*` in `source/`, `make` produces
`build/extBlePeripheral.hex`. See `firmware/README.md` for the build command and `docs/` for flashing.
