#!/usr/bin/env bash
# k230/build.sh - build the RISC-V (Kendryte K230) system images from source.
#
#   k230/build.sh [OUT-DIR]          (default build/k230 at the repository top)
#
# Host requirements: GNU binutils for RISC-V (riscv64-linux-gnu-as/ld/objcopy),
# or the same tools with another prefix via CROSS_RISCV=... Extra assembler
# symbols (test-only kernel mutants) can be passed as DEFSYMS="MUT_X=1 ...".
# Output (OUT-DIR/out):
#   system-riscv64.img    boot stage + kernel + calculator (the image run.sh boots)
#   sectest-riscv64.img   boot stage + kernel + security test application
#   *.elf, *.map for inspection; calculator.bin / sectest.bin (the app blobs)
set -euo pipefail
K="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$K/.." && pwd)"
B="${1:-$ROOT/build/k230}"
OUT="$B/out"
CROSS="${CROSS_RISCV:-riscv64-linux-gnu-}"
AS="${CROSS}as"; LD="${CROSS}ld"; OBJCOPY="${CROSS}objcopy"
for t in "$AS" "$LD" "$OBJCOPY"; do
  command -v "$t" >/dev/null || { echo "k230/build.sh: missing $t (install binutils-riscv64-linux-gnu)" >&2; exit 1; }
done
VERSION="$(tr -d ' \n' < "$ROOT/VERSION")"
rm -rf "$B"; mkdir -p "$OUT" "$B/gen" "$B/obj"
printf '    .ascii "%s"\n' "$VERSION" > "$B/gen/version.inc"

DEFS=()
for d in ${DEFSYMS:-}; do DEFS+=(--defsym "$d"); done
# RV64GC without the vector unit: exactly what QEMU's thead-c908 model provides.
ASFLAGS=(-march=rv64imafdc_zicsr_zifencei -mabi=lp64d -I "$K/kernel" -I "$K/applications/lib" -I "$B/gen")
LDFLAGS=(--no-warn-rwx-segments -z noexecstack --build-id=none -nostdlib)

build_app() {   # name source...   (U-mode application -> app.bin)
  local name=$1; shift
  local objs=()
  for src in "$@" "$K/applications/lib/ulib.s"; do
    local o="$B/obj/${name}_$(basename "${src%.s}").o"
    "$AS" "${ASFLAGS[@]}" -I "$(dirname "$src")" -o "$o" "$src"
    objs+=("$o")
  done
  "$LD" "${LDFLAGS[@]}" -T "$K/applications/lib/app.ld" -Map "$OUT/$name.map" -o "$OUT/$name.elf" "${objs[@]}"
  mkdir -p "$B/$name"
  # app blob = header + code + read-only data, then initialised data
  "$OBJCOPY" -O binary -j .app_header -j .text -j .rodata "$OUT/$name.elf" "$B/$name/rx.bin"
  "$OBJCOPY" -O binary -j .data "$OUT/$name.elf" "$B/$name/rw.bin"
  cat "$B/$name/rx.bin" "$B/$name/rw.bin" > "$B/$name/app.bin"
  cp "$B/$name/app.bin" "$OUT/$name.bin"
}
build_app calculator "$K/applications/calculator/calc.s" "$K/applications/calculator/eval.s" "$K/applications/calculator/fp.s"
build_app sectest    "$K/applications/sectest/sectest.s"

# Boot stage (M-mode) and kernel (S-mode); kmain.s carries the app blob.
KOBJS=()
for src in "$K/firmware/boot.s" "$K/kernel/entry.s" "$K/kernel/uart.s" "$K/kernel/mmu.s" "$K/kernel/timer.s"; do
  o="$B/obj/k_$(basename "${src%.s}").o"
  "$AS" "${ASFLAGS[@]}" "${DEFS[@]}" -o "$o" "$src"
  KOBJS+=("$o")
done
build_image() {   # image-name app-name
  local img=$1 app=$2
  "$AS" "${ASFLAGS[@]}" "${DEFS[@]}" -I "$B/$app" -o "$B/obj/k_kmain_$app.o" "$K/kernel/kmain.s"
  "$LD" "${LDFLAGS[@]}" -T "$K/kernel/kernel.ld" -Map "$OUT/$img.map" -o "$OUT/$img.elf" "${KOBJS[@]}" "$B/obj/k_kmain_$app.o"
  "$OBJCOPY" -O binary "$OUT/$img.elf" "$OUT/$img.img"
}
build_image system-riscv64  calculator
build_image sectest-riscv64 sectest
echo "Built Intent to Silicon v$VERSION for RISC-V K230:"
( cd "$OUT" && ls -l system-riscv64.img sectest-riscv64.img calculator.bin sectest.bin | awk '{print "  " $9 ": " $5 " bytes"}' )
