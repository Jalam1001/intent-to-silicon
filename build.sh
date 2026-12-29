#!/usr/bin/env bash
# build.sh - build the Intent to Silicon system images from source.
# Host requirements: GNU binutils for AArch64 (aarch64-linux-gnu-as/ld/objcopy)
# or the same tools with another prefix via CROSS=..., plus sha256sum.
# Builds both targets: ARM64 (Raspberry Pi 3, here) and RISC-V (Kendryte K230,
# k230/build.sh, which needs binutils-riscv64-linux-gnu; SKIP_K230=1 skips it),
# and the Orange Pi Zero 2 / Allwinner H616 (h616/build.sh, same AArch64 tools;
# SKIP_H616=1 skips it).
# Output (build/out/):
#   system.img   ARM64: kernel + calculator  (the image run.sh boots for arm64)
#   system-riscv64.img, sectest-riscv64.img   RISC-V K230 images (from build/k230)
#   sdcard-h616.img, sectest-h616.img, boot0-h616.bin   Orange Pi Zero 2 images (from build/h616)
#   sectest.img  kernel + security test application
#   crashtest.img  test-only calculator with a "crash" command (not released)
#   *.map, *.elf for inspection, SHA256SUMS
set -euo pipefail
cd "$(dirname "$0")"

CROSS="${CROSS:-aarch64-linux-gnu-}"
AS="${CROSS}as"
LD="${CROSS}ld"
OBJCOPY="${CROSS}objcopy"
for t in "$AS" "$LD" "$OBJCOPY"; do
  command -v "$t" >/dev/null || { echo "build.sh: missing $t (install binutils-aarch64-linux-gnu)" >&2; exit 1; }
done

VERSION="$(tr -d ' \n' < VERSION)"
B=build
OUT=$B/out
rm -rf "$B"
mkdir -p "$OUT" "$B/gen" "$B/obj"

ASFLAGS=(-march=armv8-a -I kernel -I applications/lib -I "$B/gen")
LDFLAGS=(--no-warn-rwx-segments -z noexecstack --build-id=none -nostdlib)

printf '    .ascii "%s"\n' "$VERSION" > "$B/gen/version.inc"

# Layer 4 / test applications (EL0)
build_app() {   # name [--defsym SYM=VAL] source...
  local name=$1; shift
  local defs=()
  if [ "${1:-}" = "--defsym" ]; then defs=(--defsym "$2"); shift 2; fi
  local objs=()
  for src in "$@" applications/lib/ulib.s; do
    local o="$B/obj/${name}_$(basename "${src%.s}").o"
    "$AS" "${ASFLAGS[@]}" "${defs[@]}" -o "$o" "$src"
    objs+=("$o")
  done
  "$LD" "${LDFLAGS[@]}" -T applications/lib/app.ld -Map "$OUT/$name.map" -o "$OUT/$name.elf" "${objs[@]}"
  mkdir -p "$B/$name"
  "$OBJCOPY" -O binary "$OUT/$name.elf" "$B/$name/app.bin"
  cp "$B/$name/app.bin" "$OUT/$name.bin"
}
build_app calculator applications/calculator/calc.s
build_app sectest    applications/sectest/sectest.s
build_app crashtest  --defsym CRASH_TEST=1 applications/calculator/calc.s

# Layers 2 and 3 (boot stage + kernel), shared by both images
KOBJS=()
for src in firmware/boot.s kernel/uart.s kernel/mmu.s kernel/timer.s kernel/exceptions.s kernel/kmain.s; do
  o="$B/obj/k_$(basename "${src%.s}").o"
  "$AS" "${ASFLAGS[@]}" -o "$o" "$src"
  KOBJS+=("$o")
done

build_image() {   # image-name app-name
  local img=$1 app=$2
  "$AS" "${ASFLAGS[@]}" -I "$B/$app" -o "$B/obj/blob_$app.o" kernel/app_blob.s
  "$LD" "${LDFLAGS[@]}" -T kernel/kernel.ld -Map "$OUT/$img.map" -o "$OUT/$img.elf" "${KOBJS[@]}" "$B/obj/blob_$app.o"
  "$OBJCOPY" -O binary "$OUT/$img.elf" "$OUT/$img.img"
}
build_image system  calculator
build_image sectest sectest
build_image crashtest crashtest   # test-only: calculator with a "crash" command

IMGS=(system.img sectest.img)
if [ "${SKIP_K230:-0}" != 1 ]; then
  k230/build.sh "$B/k230" >/dev/null
  cp "$B/k230/out/system-riscv64.img" "$B/k230/out/sectest-riscv64.img" "$OUT/"
  IMGS+=(system-riscv64.img sectest-riscv64.img)
fi
if [ "${SKIP_H616:-0}" != 1 ]; then
  CROSS="$CROSS" h616/build.sh "$B/h616" >/dev/null
  cp "$B/h616/out/sdcard-h616.img" "$B/h616/out/sectest-h616.img" "$B/h616/out/boot0-h616.bin" "$OUT/"
  IMGS+=(sdcard-h616.img sectest-h616.img boot0-h616.bin)
fi

( cd "$OUT" && sha256sum "${IMGS[@]}" > SHA256SUMS )
echo "Built Intent to Silicon v$VERSION:"
( cd "$OUT" && ls -l "${IMGS[@]}" calculator.bin sectest.bin | awk '{print "  " $9 ": " $5 " bytes"}' && sed 's/^/  sha256 /' SHA256SUMS )
