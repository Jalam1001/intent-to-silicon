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

# v0.5: language model image. Same boot stage and kernel sources assembled
# with I2S_LLM=1 (model file check and mapping, FP/SIMD for apps that ask,
# two extra system calls); the application is freestanding C (llm/llm.c).
# system.img and sectest.img above are built without I2S_LLM and are
# unchanged. SKIP_LLM=1 skips this (no C cross compiler needed then).
if [ "${SKIP_LLM:-0}" != 1 ]; then
  CC="${CC_LLM:-${CROSS}gcc}"
  command -v "$CC" >/dev/null || { echo "build.sh: missing $CC (install gcc-aarch64-linux-gnu, or SKIP_LLM=1)" >&2; exit 1; }
  CFLAGS_LLM=(-O2 -ffreestanding -fno-builtin -fno-math-errno -nostdlib -nostartfiles -fno-pic -fno-pie
              -fno-stack-protector -fno-asynchronous-unwind-tables -fno-unwind-tables -fno-ident
              -mcpu=cortex-a53 -mcmodel=small -Wall -Wextra -Wno-unused-parameter)
  "$CC" "${CFLAGS_LLM[@]}" -c -o "$B/obj/llm_llm.o" llm/llm.c
  "$AS" "${ASFLAGS[@]}" -o "$B/obj/llm_start.o" llm/start.s
  "$AS" "${ASFLAGS[@]}" -o "$B/obj/llm_ulib.o" applications/lib/ulib.s
  "$LD" "${LDFLAGS[@]}" -T llm/llm.ld -Map "$OUT/llm.map" -o "$OUT/llm.elf" "$B/obj/llm_start.o" "$B/obj/llm_llm.o" "$B/obj/llm_ulib.o"
  mkdir -p "$B/llm"; "$OBJCOPY" -O binary "$OUT/llm.elf" "$B/llm/app.bin"; cp "$B/llm/app.bin" "$OUT/llm.bin"
  "$AS" "${ASFLAGS[@]}" -o "$B/obj/llmsec_llmsec.o" llm/llmsec.s
  "$LD" "${LDFLAGS[@]}" -T applications/lib/app.ld -Map "$OUT/llmsec.map" -o "$OUT/llmsec.elf" "$B/obj/llmsec_llmsec.o" "$B/obj/llm_ulib.o"
  mkdir -p "$B/llmsec"; "$OBJCOPY" -O binary "$OUT/llmsec.elf" "$B/llmsec/app.bin"; cp "$B/llmsec/app.bin" "$OUT/llmsec.bin"
  LKOBJS=()
  for src in firmware/boot.s kernel/uart.s kernel/mmu.s kernel/timer.s kernel/exceptions.s kernel/kmain.s; do
    o="$B/obj/lk_$(basename "${src%.s}").o"
    "$AS" "${ASFLAGS[@]}" --defsym I2S_LLM=1 -o "$o" "$src"
    LKOBJS+=("$o")
  done
  build_llm_image() {   # image-name app-name
    "$AS" "${ASFLAGS[@]}" -I "$B/$2" -o "$B/obj/lblob_$2.o" kernel/app_blob.s
    "$LD" "${LDFLAGS[@]}" -T kernel/kernel.ld -Map "$OUT/$1.map" -o "$OUT/$1.elf" "${LKOBJS[@]}" "$B/obj/lblob_$2.o"
    "$OBJCOPY" -O binary "$OUT/$1.elf" "$OUT/$1.img"
  }
  build_llm_image llm-pi3 llm
  # v0.6: the same model app written by hand in ARM64 assembly (llm/llm_asm.s),
  # on the same kernel. Only the project's own assembly is linked.
  "$AS" "${ASFLAGS[@]}" -o "$B/obj/llmasm_llm_asm.o" llm/llm_asm.s
  "$LD" "${LDFLAGS[@]}" -T llm/llm.ld -Map "$OUT/llm-asm.map" -o "$OUT/llm-asm.elf" "$B/obj/llmasm_llm_asm.o" "$B/obj/llm_ulib.o"
  mkdir -p "$B/llm-asm"; "$OBJCOPY" -O binary "$OUT/llm-asm.elf" "$B/llm-asm/app.bin"; cp "$B/llm-asm/app.bin" "$OUT/llm-asm.bin"
  build_llm_image llm-asm-pi3 llm-asm
  build_llm_image llmsec-pi3 llmsec        # model-region attacks (test only)
  build_llm_image sectest-llm sectest      # v0.1-v0.4 attacks on the LLM kernel (test only)
fi

IMGS=(system.img sectest.img)
[ "${SKIP_LLM:-0}" != 1 ] && IMGS+=(llm-pi3.img llm-asm-pi3.img llmsec-pi3.img sectest-llm.img)
if [ "${SKIP_K230:-0}" != 1 ]; then
  k230/build.sh "$B/k230" >/dev/null
  cp "$B/k230/out/system-riscv64.img" "$B/k230/out/sectest-riscv64.img" "$OUT/"
  IMGS+=(system-riscv64.img sectest-riscv64.img)
  if [ "${SKIP_CHAT:-0}" != 1 ]; then   # v0.7: the K230 chat (k230/build.sh)
    cp "$B/k230/out/chat-k230.img" "$B/k230/out/chatsec-k230.img" "$B/k230/out/sectest-chat-k230.img" "$B/k230/out/chat.bin" "$OUT/"
    IMGS+=(chat-k230.img chatsec-k230.img sectest-chat-k230.img)
  fi
fi
if [ "${SKIP_H616:-0}" != 1 ]; then
  CROSS="$CROSS" h616/build.sh "$B/h616" >/dev/null
  cp "$B/h616/out/sdcard-h616.img" "$B/h616/out/sectest-h616.img" "$B/h616/out/boot0-h616.bin" "$OUT/"
  IMGS+=(sdcard-h616.img sectest-h616.img boot0-h616.bin)
fi

( cd "$OUT" && sha256sum "${IMGS[@]}" > SHA256SUMS )
echo "Built Intent to Silicon v$VERSION:"
( cd "$OUT" && ls -l "${IMGS[@]}" calculator.bin sectest.bin $( [ -f llm.bin ] && echo llm.bin llm-asm.bin ) | awk '{print "  " $9 ": " $5 " bytes"}' && sed 's/^/  sha256 /' SHA256SUMS )
