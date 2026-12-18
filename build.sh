#!/usr/bin/env bash
#
# build.sh - assemble + build the MLB7-1097-RGB firmware against your Phyplus PHY6222 SDK.
#
# The Phyplus SDK is proprietary and NOT shipped in this repo. This script:
#   1. copies my own sources (firmware/src/*) into the SDK's extBlePeripheral project,
#   2. preflight-checks that the SDK patches from firmware/patches/SDK_PATCHES.md are applied,
#   3. runs `make`,
#   4. verifies the output .hex/.elf layout and copies the .hex into ./dist/.
#
# Run it from WSL / Linux / macOS with the arm-none-eabi GCC toolchain + make installed.
#
# Usage:
#   ./build.sh /path/to/SDK/projects/ble_peripheral/extBlePeripheral
#   MLB7_SDK_PROJECT=/path/to/.../extBlePeripheral ./build.sh
#
# Options:
#   --copy-only   copy my sources + run preflight checks, but do not build
#   --strict      treat preflight warnings as fatal errors
#   -h|--help     show this help
#
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="$REPO_DIR/firmware/src"

COPY_ONLY=0
STRICT=0
SDK_PROJECT="${MLB7_SDK_PROJECT:-}"

usage() { awk 'NR>=2 { if ($0 ~ /^#/) { sub(/^# ?/, ""); print } else exit }' "${BASH_SOURCE[0]}"; exit "${1:-0}"; }

for arg in "$@"; do
    case "$arg" in
        --copy-only) COPY_ONLY=1 ;;
        --strict)    STRICT=1 ;;
        -h|--help)   usage 0 ;;
        -*)          echo "Unknown option: $arg" >&2; usage 1 ;;
        *)           SDK_PROJECT="$arg" ;;
    esac
done

# ---- colors (fall back to plain if not a tty) ----
if [ -t 1 ]; then R=$'\e[31m'; G=$'\e[32m'; Y=$'\e[33m'; B=$'\e[36m'; N=$'\e[0m'; else R=; G=; Y=; B=; N=; fi
info()  { echo "${B}==>${N} $*"; }
ok()    { echo "  ${G}ok${N}   $*"; }
warn()  { echo "  ${Y}warn${N} $*"; WARN=$((WARN+1)); }
die()   { echo "${R}error:${N} $*" >&2; exit 1; }
WARN=0

# ---- locate the SDK project ----
[ -n "$SDK_PROJECT" ] || die "no SDK project path given. See: ./build.sh --help"
[ -d "$SDK_PROJECT" ] || die "SDK project dir not found: $SDK_PROJECT"
SDK_PROJECT="$(cd "$SDK_PROJECT" && pwd)"
[ -f "$SDK_PROJECT/gcc/Makefile" ] || die "'$SDK_PROJECT' doesn't look like the extBlePeripheral project (no gcc/Makefile)."
[ -d "$SDK_PROJECT/source" ]       || die "'$SDK_PROJECT' has no source/ dir."
SDK_ROOT="$(cd "$SDK_PROJECT/../../.." && pwd)"   # projects/ble_peripheral/extBlePeripheral -> SDK root
info "SDK project: $SDK_PROJECT"
info "SDK root:    $SDK_ROOT"

# ---- toolchain check ----
if [ "$COPY_ONLY" -eq 0 ]; then
    command -v make >/dev/null 2>&1 || die "'make' not found."
    command -v arm-none-eabi-gcc >/dev/null 2>&1 || die "'arm-none-eabi-gcc' not found (install the arm-none-eabi toolchain)."
fi

# ---- 1. copy my sources ----
info "Copying my sources into $SDK_PROJECT/source/"
for f in mlb7_ws2812.c mlb7_ws2812.h mlb7_probe.c mlb7_probe.h; do
    [ -f "$SRC_DIR/$f" ] || die "missing repo source: $SRC_DIR/$f"
    cp "$SRC_DIR/$f" "$SDK_PROJECT/source/$f"
    ok "source/$f"
done

# ---- 2. preflight: are the SDK patches applied? (see firmware/patches/SDK_PATCHES.md) ----
info "Preflight checks (see firmware/patches/SDK_PATCHES.md)"
check() { # check <description> <file> <grep-ere>
    if [ -f "$2" ] && grep -Eq "$3" "$2"; then ok "$1"; else warn "$1 — expected /$3/ in ${2#$SDK_ROOT/}"; fi
}
checknot() { # must NOT match
    if [ -f "$2" ] && grep -Eq "$3" "$2"; then warn "$1 — found /$3/ in ${2#$SDK_ROOT/} (should be removed)"; else ok "$1"; fi
}

MAIN_C="$SDK_PROJECT/main.c"; [ -f "$MAIN_C" ] || MAIN_C="$SDK_PROJECT/source/main.c"
MK="$SDK_PROJECT/gcc/Makefile"
LD="$SDK_ROOT/components/gcc/phy62x2.ld"
APP="$SDK_PROJECT/source/extBlePeripheral.c"

check   "clock set to 32 MHz (SYS_CLK_DBL_32M)"        "$MAIN_C" 'SYS_CLK_DBL_32M'
checknot "48 MHz DLL clock not used"                   "$MAIN_C" 'g_system_clk[[:space:]]*=[[:space:]]*SYS_CLK_DLL_48M'
check   "legacy advertising (-DLEGACY)"                "$MK"     '\-DLEGACY'
check   "driver added to SRCS (mlb7_ws2812.c)"         "$MK"     'mlb7_ws2812\.c'
check   "ext-adv ROM aliases (--defsym)"               "$MK"     '\-\-defsym=_symrom_LL_SetExtAdvEnable'
check   "jump table kept in linker script"             "$LD"     'KEEP\(\*\(jump_table_mem_area\)\)'
checknot "isr_vector NOT force-kept (vector @0x1FFF1838)" "$LD"  'KEEP\(\*\(\*\.isr_vector\)\)'
check   "driver init wired in app"                     "$APP"    'mlb7_ws2812_init'
check   "animation tick wired in app"                  "$APP"    'mlb7_ws2812_tick'
check   "command dispatch wired in app"                "$APP"    'mlb7_ws2812_handle_cmd'

if [ "$WARN" -gt 0 ]; then
    echo
    warn "$WARN preflight warning(s). Apply firmware/patches/SDK_PATCHES.md to the SDK."
    [ "$STRICT" -eq 1 ] && die "preflight failed (--strict)."
fi

if [ "$COPY_ONLY" -eq 1 ]; then
    info "--copy-only: sources copied, skipping build."
    exit 0
fi

# ---- 3. build ----
info "Building (make) in $SDK_PROJECT/gcc"
( cd "$SDK_PROJECT/gcc" && make )

# ---- 4. verify + collect output ----
HEX="$SDK_PROJECT/gcc/build/extBlePeripheral.hex"
ELF="$SDK_PROJECT/gcc/build/extBlePeripheral.elf"
[ -f "$HEX" ] || die "build finished but $HEX not found."

if command -v arm-none-eabi-objdump >/dev/null 2>&1 && [ -f "$ELF" ]; then
    info "Verifying memory layout"
    LAYOUT="$(arm-none-eabi-objdump -h "$ELF")"
    echo "$LAYOUT" | grep -Eq '\.jumptbl[[:space:]]+[0-9a-f]+[[:space:]]+1fff0000' \
        && ok ".jumptbl @ 0x1FFF0000" || warn ".jumptbl not at 0x1FFF0000 (jump table KEEP missing?)"
    echo "$LAYOUT" | grep -Eq '\.entry[[:space:]]+[0-9a-f]+[[:space:]]+1fff1838' \
        && ok ".entry   @ 0x1FFF1838" || warn ".entry not at 0x1FFF1838 (don't KEEP isr_vector)"
fi

# Collect under a project-specific name (the SDK itself emits extBlePeripheral.hex).
OUT="mlb7-rgb-phy6222"
mkdir -p "$REPO_DIR/dist"
cp "$HEX" "$REPO_DIR/dist/$OUT.hex"
[ -f "$ELF" ] && cp "$ELF" "$REPO_DIR/dist/$OUT.elf" || true
if command -v sha256sum >/dev/null 2>&1; then
    ( cd "$REPO_DIR/dist" && sha256sum "$OUT.hex" )
fi

echo
info "${G}Build complete.${N}"
echo "  firmware: $REPO_DIR/dist/$OUT.hex"
echo "  flash it: see docs/BUILD.md"
