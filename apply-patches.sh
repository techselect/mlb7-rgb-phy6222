#!/usr/bin/env bash
#
# apply-patches.sh - apply the MLB7 firmware changes to a fresh Phyplus PHY6222 SDK tree.
#
# This performs the mechanical edits from firmware/patches/SDK_PATCHES.md *in place* on YOUR copy of
# the (proprietary, not-included) SDK, plus copies this repo's own sources into the project. It is:
#   - idempotent  : safe to re-run; already-applied edits are detected and skipped,
#   - conservative: it backs up every file it touches to <file>.mlb7.orig (once), and for any edit whose
#                   anchor it can't find it prints a MANUAL step (pointing to SDK_PATCHES.md) instead of
#                   guessing — it never force-edits a file it doesn't recognize.
#
# A few steps CANNOT be scripted safely (they need files from pvvx/THB2, or editing a vendor file whose
# exact shape varies) and are always reported as MANUAL:
#   - grafting components/driver/clock/clock.{c,h}, components/driver/dma/dma.h, and libc/*.c   (SDK_PATCHES A)
#   - extracting lib/rf/rf_phy_driver.sdk.o from libphy6222_rf.a + the components.mk LIBS line  (SDK_PATCHES A/C)
#   - the SimpleProfile_GetChar5Len() length capture in simpleIBeaconProfile_ota.{c,h}          (SDK_PATCHES F)
#
# After running, run ./build.sh <sdk-project> — its preflight re-checks every edit.
#
# Usage:   ./apply-patches.sh /path/to/SDK/projects/ble_peripheral/extBlePeripheral
#          ./apply-patches.sh --revert /path/to/.../extBlePeripheral   # restore *.mlb7.orig backups
#
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="$REPO_DIR/firmware/src"

REVERT=0
SDK_PROJECT="${MLB7_SDK_PROJECT:-}"
for a in "$@"; do
    case "$a" in
        --revert) REVERT=1 ;;
        -h|--help) grep '^#' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) SDK_PROJECT="$a" ;;
    esac
done

if [ -t 1 ]; then R=$'\e[31m'; G=$'\e[32m'; Y=$'\e[33m'; B=$'\e[36m'; N=$'\e[0m'; else R=; G=; Y=; B=; N=; fi
applied=0; already=0; manual=0
APPLIED(){ echo "  ${G}APPLIED${N} $*"; applied=$((applied+1)); }
SKIP(){    echo "  ${B}ALREADY${N} $*"; already=$((already+1)); }
MANUAL(){  echo "  ${Y}MANUAL ${N} $*"; manual=$((manual+1)); }
die(){ echo "${R}error:${N} $*" >&2; exit 1; }

[ -n "$SDK_PROJECT" ] || die "no SDK project path. See: ./apply-patches.sh --help"
[ -d "$SDK_PROJECT" ] || die "not found: $SDK_PROJECT"
SDK_PROJECT="$(cd "$SDK_PROJECT" && pwd)"
[ -f "$SDK_PROJECT/gcc/Makefile" ] || die "'$SDK_PROJECT' has no gcc/Makefile (point me at .../extBlePeripheral)."
SDK_ROOT="$(cd "$SDK_PROJECT/../../.." && pwd)"

MAIN_C="$SDK_PROJECT/main.c"; [ -f "$MAIN_C" ] || MAIN_C="$SDK_PROJECT/source/main.c"
MK="$SDK_PROJECT/gcc/Makefile"
LD="$SDK_ROOT/components/gcc/phy62x2.ld"
APP="$SDK_PROJECT/source/extBlePeripheral.c"

backup(){ [ -f "$1.mlb7.orig" ] || cp "$1" "$1.mlb7.orig"; }

# ---- revert ----
if [ "$REVERT" -eq 1 ]; then
    echo "${B}==>${N} Reverting *.mlb7.orig backups under $SDK_ROOT"
    n=0
    while IFS= read -r -d '' b; do f="${b%.mlb7.orig}"; cp "$b" "$f"; rm -f "$b"; echo "  restored ${f#$SDK_ROOT/}"; n=$((n+1)); done \
        < <(find "$SDK_ROOT" -name '*.mlb7.orig' -print0 2>/dev/null)
    # remove our copied-in sources
    for f in mlb7_ws2812.c mlb7_ws2812.h mlb7_probe.c mlb7_probe.h; do rm -f "$SDK_PROJECT/source/$f"; done
    echo "reverted $n file(s)."; exit 0
fi

echo "${B}==>${N} SDK project: $SDK_PROJECT"
echo "${B}==>${N} Applying patches (idempotent; backups -> *.mlb7.orig)"

# ---- 0. copy our own sources ----
for f in mlb7_ws2812.c mlb7_ws2812.h mlb7_probe.c mlb7_probe.h; do
    if cmp -s "$SRC_DIR/$f" "$SDK_PROJECT/source/$f" 2>/dev/null; then SKIP "source/$f"; else cp "$SRC_DIR/$f" "$SDK_PROJECT/source/$f"; APPLIED "source/$f"; fi
done

# helper: insert LINE after the first line matching ANCHOR (fixed string), if GUARD not already present
insert_after(){ # file anchor line guard desc
    local file="$1" anchor="$2" line="$3" guard="$4" desc="$5"
    if grep -qF -- "$guard" "$file"; then SKIP "$desc"; return; fi
    if grep -qF -- "$anchor" "$file"; then
        backup "$file"
        awk -v a="$anchor" -v l="$line" '{print} index($0,a){print l}' "$file" > "$file.tmp" && mv "$file.tmp" "$file"
        APPLIED "$desc"
    else MANUAL "$desc — anchor not found; see firmware/patches/SDK_PATCHES.md"; fi
}
insert_before(){ # file anchor line guard desc
    local file="$1" anchor="$2" line="$3" guard="$4" desc="$5"
    if grep -qF -- "$guard" "$file"; then SKIP "$desc"; return; fi
    if grep -qF -- "$anchor" "$file"; then
        backup "$file"
        awk -v a="$anchor" -v l="$line" 'index($0,a){print l} {print}' "$file" > "$file.tmp" && mv "$file.tmp" "$file"
        APPLIED "$desc"
    else MANUAL "$desc — anchor not found; see firmware/patches/SDK_PATCHES.md"; fi
}
sed_once(){ # file from to guard desc
    local file="$1" from="$2" to="$3" guard="$4" desc="$5"
    if grep -qF -- "$guard" "$file"; then SKIP "$desc"; return; fi
    if grep -qF -- "$from" "$file"; then backup "$file"; perl -0pi -e "s/\Q$from\E/$to/" "$file"; APPLIED "$desc"
    else MANUAL "$desc — text not found; see firmware/patches/SDK_PATCHES.md"; fi
}

# ---- 1. main.c : 32 MHz clock + LOG_INIT ----
[ -f "$MAIN_C" ] || die "main.c not found in project."
sed_once "$MAIN_C" "g_system_clk = SYS_CLK_DLL_48M" "g_system_clk = SYS_CLK_DBL_32M" "SYS_CLK_DBL_32M" "main.c: clock -> SYS_CLK_DBL_32M"
sed_once "$MAIN_C" "LOG_INIT(DEFAULT_UART_BAUD)" "LOG_INIT()" "LOG_INIT()" "main.c: LOG_INIT() no-arg"

# ---- 2. gcc/Makefile ----
insert_after "$MK" "DEF := -DEXT_ADV_ENABLE" "DEF += -DLEGACY" "-DLEGACY" "Makefile: -DLEGACY"
insert_after "$MK" "CFLAGS += -Wall"          "CFLAGS += -fpermissive" "-fpermissive" "Makefile: -fpermissive"
# SRCS += mlb7_ws2812.c  (anchor on any existing SRCS line)
if grep -qF "mlb7_ws2812.c" "$MK"; then SKIP "Makefile: SRCS += mlb7_ws2812.c"; else
    anchor=$(grep -m 1 -E '^[[:space:]]*SRCS' "$MK" || true)
    if [ -n "$anchor" ]; then backup "$MK"; awk -v a="$anchor" '{print} $0==a{print "SRCS += mlb7_ws2812.c"}' "$MK" > "$MK.tmp" && mv "$MK.tmp" "$MK"; APPLIED "Makefile: SRCS += mlb7_ws2812.c"
    else MANUAL "Makefile: add 'SRCS += mlb7_ws2812.c' (no SRCS line found)"; fi
fi
# 11 ext-adv --defsym aliases (after the --just-symbols line)
if grep -qF "defsym=_symrom_LL_SetExtAdvEnable" "$MK"; then SKIP "Makefile: ext-adv --defsym aliases"; else
    anchor=$(grep -m 1 -F -- "--just-symbols" "$MK" || true)
    if [ -n "$anchor" ]; then
        backup "$MK"
        {
          for sym in HCI_LE_SetExtAdvDataCmd HCI_LE_SetExtAdvEnableCmd HCI_LE_SetExtAdvParamCmd \
                     HCI_LE_SetExtAdvSetRandomAddressCmd HCI_LE_SetExtScanRspDataCmd \
                     LL_ClearAdvSets LL_SetExtAdvData LL_SetExtAdvEnable LL_SetExtAdvParam \
                     LL_SetExtAdvSetRandomAddress LL_SetExtScanRspData; do
            echo "LFLAGS += -Wl,--defsym=_symrom_${sym}=${sym}"
          done
        } > "$MK.defsym"
        awk -v a="$anchor" -v f="$MK.defsym" '{print} $0==a{while((getline l < f)>0) print l; close(f)}' "$MK" > "$MK.tmp" && mv "$MK.tmp" "$MK"
        rm -f "$MK.defsym"; APPLIED "Makefile: 11 ext-adv --defsym aliases"
    else MANUAL "Makefile: add the 11 --defsym aliases (no --just-symbols line found) — SDK_PATCHES §C"; fi
fi
# clean: rule fix (best-effort)
sed_once "$MK" '-rm $(OBJ)' '-rm -f $(OBJS)' '-rm -f $(OBJS)' "Makefile: clean rule fix (optional)"

# ---- 3. components/gcc/phy62x2.ld : KEEP jump table + global config, do NOT keep isr_vector ----
if [ -f "$LD" ]; then
    sed_once "$LD" "*(jump_table_mem_area)" "KEEP(*(jump_table_mem_area))" "KEEP(*(jump_table_mem_area))" "phy62x2.ld: KEEP jump table"
    sed_once "$LD" "*(global_config_area)"  "KEEP(*(global_config_area))"  "KEEP(*(global_config_area))"  "phy62x2.ld: KEEP global config"
    # remove an isr_vector KEEP if present (a bare glob is correct); absence = already fine
    if grep -qF "KEEP(*(*.isr_vector))" "$LD"; then
        backup "$LD"; perl -0pi -e 's/\QKEEP(*(*.isr_vector))\E/*(*.isr_vector)/' "$LD"; APPLIED "phy62x2.ld: un-KEEP isr_vector"
    else SKIP "phy62x2.ld: isr_vector not force-kept"; fi
else MANUAL "phy62x2.ld not found at components/gcc/ — apply SDK_PATCHES §B by hand"; fi

# ---- 4. source/extBlePeripheral.c : include + init + tick + dispatch ----
if [ -f "$APP" ]; then
    insert_before "$APP" "void extBlePeripheral_Init( uint8 task_id )" '#include "mlb7_ws2812.h"' 'mlb7_ws2812.h' "extBlePeripheral.c: #include mlb7_ws2812.h"
    insert_after  "$APP" "osal_set_event( extBlePeripheral_TaskID, SBP_START_DEVICE_EVT );" "    mlb7_ws2812_init();" "mlb7_ws2812_init" "extBlePeripheral.c: driver init"
    insert_before "$APP" "return ( events ^ SBP_PEROID_EVT );" "        mlb7_ws2812_tick();" "mlb7_ws2812_tick" "extBlePeripheral.c: animation tick"
    insert_after  "$APP" "SimpleProfile_GetParameter(SIMPLEPROFILE_CHAR5,newValue);" "        if (newValue[0] != 0) mlb7_ws2812_handle_cmd(newValue, SimpleProfile_GetChar5Len());" "mlb7_ws2812_handle_cmd" "extBlePeripheral.c: CHAR5 dispatch"
else MANUAL "source/extBlePeripheral.c not found — apply SDK_PATCHES §E by hand"; fi

# ---- 5. always-manual steps ----
grep -q "rf_phy_driver.sdk.o" "$SDK_ROOT/components/gcc/components.mk" 2>/dev/null \
    && SKIP "components.mk: precompiled RF object" \
    || MANUAL "RF object: extract rf_phy_driver.o from libphy6222_rf.a -> lib/rf/rf_phy_driver.sdk.o and reference it (SDK_PATCHES §A.4/C)"
[ -f "$SDK_ROOT/components/driver/clock/clock.c" ] && SKIP "graft: clock driver present" \
    || MANUAL "graft: add components/driver/clock/clock.{c,h} + components/driver/dma/dma.h + libc/*.c from pvvx/THB2 (SDK_PATCHES §A)"
grep -q "SimpleProfile_GetChar5Len" "$SDK_PROJECT/source/simpleIBeaconProfile_ota.c" 2>/dev/null \
    && SKIP "profile: SimpleProfile_GetChar5Len()" \
    || MANUAL "profile: add simpleProfileChar5Len + SimpleProfile_GetChar5Len() in simpleIBeaconProfile_ota.{c,h} (SDK_PATCHES §F)"

echo
echo "${B}==>${N} Summary: ${G}$applied applied${N}, ${B}$already already${N}, ${Y}$manual manual${N}"
echo "   Backups: *.mlb7.orig (revert with: ./apply-patches.sh --revert '$SDK_PROJECT')"
if [ "$manual" -gt 0 ]; then
    echo "   ${Y}$manual step(s) need you${N} — see firmware/patches/SDK_PATCHES.md, then re-run."
fi
echo "   Next: ./build.sh '$SDK_PROJECT'   (its preflight re-checks everything)"
