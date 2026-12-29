#!/usr/bin/env bash
# h616/build.sh - build the Orange Pi Zero 2 (Allwinner H616) images from source.
#
#   h616/build.sh [OUT-DIR]          (default build/h616 at the repository top)
#
# Host requirements: GNU binutils for AArch64 (aarch64-linux-gnu-as/ld/objcopy,
# or another prefix via CROSS=...) and python3 (standard library only).
# Extra assembler symbols (test-only kernel mutants): DEFSYMS="MUT_X=1 ...".
# Output (OUT-DIR/out):
#   boot0-h616.bin        BOOT0: eGON header + boot stage + kernel + calculator
#   sdcard-h616.img       64 KiB SD card image with BOOT0 at 8 KiB (run.sh boots this)
#   sectest-h616.img      SD card image with the security test application
#   *.elf, *.map for inspection; calculator.bin / sectest.bin (the app blobs)
set -euo pipefail
H="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$H/.." && pwd)"
B="${1:-$ROOT/build/h616}"
OUT="$B/out"
CROSS="${CROSS:-aarch64-linux-gnu-}"
AS="${CROSS}as"; LD="${CROSS}ld"; OBJCOPY="${CROSS}objcopy"
for t in "$AS" "$LD" "$OBJCOPY" python3; do
  command -v "$t" >/dev/null || { echo "h616/build.sh: missing $t" >&2; exit 1; }
done
VERSION="$(tr -d ' \n' < "$ROOT/VERSION")"
rm -rf "$B"; mkdir -p "$OUT" "$B/gen" "$B/obj"
printf '    .ascii "%s"\n' "$VERSION" > "$B/gen/version.inc"

DEFS=()
for d in ${DEFSYMS:-}; do DEFS+=(--defsym "$d"); done
ASFLAGS=(-march=armv8-a -I "$H/kernel" -I "$H/applications/lib" -I "$B/gen")
LDFLAGS=(--no-warn-rwx-segments -z noexecstack --build-id=none -nostdlib)

build_app() {   # name source...   (EL0 application -> app.bin)
  local name=$1; shift
  local objs=()
  for src in "$@" "$H/applications/lib/ulib.s"; do
    local o="$B/obj/${name}_$(basename "${src%.s}").o"
    "$AS" "${ASFLAGS[@]}" -I "$(dirname "$src")" -o "$o" "$src"
    objs+=("$o")
  done
  "$LD" "${LDFLAGS[@]}" -T "$H/applications/lib/app.ld" -Map "$OUT/$name.map" -o "$OUT/$name.elf" "${objs[@]}"
  mkdir -p "$B/$name"
  # app blob = header + code + read-only data, then initialised data (no page padding)
  "$OBJCOPY" -O binary -j .text "$OUT/$name.elf" "$B/$name/rx.bin"
  "$OBJCOPY" -O binary -j .data "$OUT/$name.elf" "$B/$name/rw.bin"
  cat "$B/$name/rx.bin" "$B/$name/rw.bin" > "$B/$name/app.bin"
  cp "$B/$name/app.bin" "$OUT/$name.bin"
}
C="$H/applications/calculator"
build_app calculator "$C/calc.s" "$C/eval.s" "$C/fp.s"
build_app sectest    "$H/applications/sectest/sectest.s"

# Boot stage (EL3 -> EL1) and kernel (EL1)
KOBJS=()
for src in "$H/firmware/boot.s" "$H/kernel/uart.s" "$H/kernel/mmu.s" "$H/kernel/exceptions.s" "$H/kernel/kmain.s" "$H/kernel/timer.s"; do
  o="$B/obj/k_$(basename "${src%.s}").o"
  "$AS" "${ASFLAGS[@]}" "${DEFS[@]}" -o "$o" "$src"
  KOBJS+=("$o")
done
build_image() {   # image-name app-name boot0-name
  local img=$1 app=$2 boot0=$3
  "$AS" "${ASFLAGS[@]}" -I "$B/$app" -o "$B/obj/blob_$app.o" "$H/kernel/app_blob.s"
  "$LD" "${LDFLAGS[@]}" -T "$H/kernel/kernel.ld" -Map "$OUT/$img.map" -o "$OUT/$img.elf" "${KOBJS[@]}" "$B/obj/blob_$app.o"
  "$OBJCOPY" -O binary "$OUT/$img.elf" "$B/$img.raw"
  python3 -I "$H/tools/mkegon.py" "$B/$img.raw" "$OUT/$boot0" "$OUT/$img.img" >/dev/null
}
build_image sdcard-h616  calculator boot0-h616.bin
build_image sectest-h616 sectest    boot0-sectest-h616.bin
echo "Built Intent to Silicon v$VERSION for Orange Pi Zero 2 (H616):"
( cd "$OUT" && ls -l boot0-h616.bin sdcard-h616.img sectest-h616.img calculator.bin sectest.bin | awk '{print "  " $9 ": " $5 " bytes"}' )
