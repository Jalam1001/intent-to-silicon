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

# v0.7: the chat image. The same boot stage and kernel sources, assembled with
# I2S_LLM=1 (PMP and page mappings for the model file and working memory, two
# extra system calls); the app is freestanding C (k230/chat/engine.c and
# chat.c) plus k230/chat/start.s. Objects go to obj-chat/, so the checks of
# k230/verify_assembly.sh on the calculator images above see no change.
# SKIP_CHAT=1 skips this (no C cross compiler needed then).
CHAT_IMGS=()
if [ "${SKIP_CHAT:-0}" != 1 ]; then
  CC="${CC_RISCV:-${CROSS}gcc}"
  command -v "$CC" >/dev/null || { echo "k230/build.sh: missing $CC (install gcc-riscv64-linux-gnu, or SKIP_CHAT=1)" >&2; exit 1; }
  C="$K/chat"; CO="$B/obj-chat"; mkdir -p "$CO"
  # T-Head C908 extensions (all in QEMU's thead-c908 CPU); 64-bit loads of packed bytes
  CFLAGS_CHAT=(-march=rv64gc_zba_zbb_zbs_xtheadba_xtheadbb_xtheadbs_xtheadcondmov_xtheadmac_xtheadmemidx_xtheadmempair -mabi=lp64d
    -mcmodel=medany -O2 -ffreestanding -fno-builtin -fno-math-errno -nostdlib -fno-pic -fno-pie -fno-stack-protector
    -ffp-contract=off -fno-asynchronous-unwind-tables -fno-unwind-tables -fstack-usage -DDOT_SWAR -DUNALIGNED_LD -Wall -Wno-misleading-indentation)
  "$CC" "${CFLAGS_CHAT[@]}" -c -o "$CO/chat_engine.o" "$C/engine.c"
  "$CC" "${CFLAGS_CHAT[@]}" -c -o "$CO/chat_chat.o" "$C/chat.c"
  "$AS" -march=rv64gc -mabi=lp64d -o "$CO/chat_start.o" "$C/start.s"
  "$LD" "${LDFLAGS[@]}" -T "$C/chat.ld" -Map "$OUT/chat.map" -o "$OUT/chat.elf" "$CO/chat_start.o" "$CO/chat_chat.o" "$CO/chat_engine.o"
  if "${CROSS}nm" -u "$OUT/chat.elf" | grep -q .; then echo "k230/build.sh: chat.elf has undefined symbols:" >&2; "${CROSS}nm" -u "$OUT/chat.elf" >&2; exit 1; fi
  mkdir -p "$B/chat"
  "$OBJCOPY" -O binary -j .app_header -j .text -j .rodata "$OUT/chat.elf" "$B/chat/rx.bin"
  "$OBJCOPY" -O binary -j .data "$OUT/chat.elf" "$B/chat/rw.bin"
  cat "$B/chat/rx.bin" "$B/chat/rw.bin" > "$B/chat/app.bin"; cp "$B/chat/app.bin" "$OUT/chat.bin"
  cat "$CO"/*.su > "$OUT/chat-stack-usage.txt" 2>/dev/null || true
  # chat security test app (k230/chat/chatsec.s) and the v0.2 sectest on the chat kernel
  "$AS" "${ASFLAGS[@]}" -o "$CO/chatsec_chatsec.o" "$C/chatsec.s"
  "$AS" "${ASFLAGS[@]}" -o "$CO/chatsec_ulib.o" "$K/applications/lib/ulib.s"
  "$LD" "${LDFLAGS[@]}" -T "$K/applications/lib/app.ld" -Map "$OUT/chatsec.map" -o "$OUT/chatsec.elf" "$CO/chatsec_chatsec.o" "$CO/chatsec_ulib.o"
  mkdir -p "$B/chatsec"
  "$OBJCOPY" -O binary -j .app_header -j .text -j .rodata "$OUT/chatsec.elf" "$B/chatsec/rx.bin"
  "$OBJCOPY" -O binary -j .data "$OUT/chatsec.elf" "$B/chatsec/rw.bin"
  cat "$B/chatsec/rx.bin" "$B/chatsec/rw.bin" > "$B/chatsec/app.bin"
  CKOBJS=()
  for src in "$K/firmware/boot.s" "$K/kernel/entry.s" "$K/kernel/uart.s" "$K/kernel/mmu.s" "$K/kernel/timer.s"; do
    o="$CO/lk_$(basename "${src%.s}").o"
    "$AS" "${ASFLAGS[@]}" "${DEFS[@]}" --defsym I2S_LLM=1 -o "$o" "$src"
    CKOBJS+=("$o")
  done
  build_chat_image() {   # image-name app-dir
    local img=$1 app=$2
    "$AS" "${ASFLAGS[@]}" "${DEFS[@]}" --defsym I2S_LLM=1 -I "$B/$app" -o "$CO/lk_kmain_$app.o" "$K/kernel/kmain.s"
    "$LD" "${LDFLAGS[@]}" -T "$K/kernel/kernel.ld" -Map "$OUT/$img.map" -o "$OUT/$img.elf" "${CKOBJS[@]}" "$CO/lk_kmain_$app.o"
    "$OBJCOPY" -O binary "$OUT/$img.elf" "$OUT/$img.img"
  }
  build_chat_image chat-k230        chat
  build_chat_image chatsec-k230     chatsec     # model-region attacks (test only)
  build_chat_image sectest-chat-k230 sectest    # v0.2 attacks on the chat kernel (test only)
  CHAT_IMGS=(chat-k230.img chatsec-k230.img sectest-chat-k230.img chat.bin)
fi
echo "Built Intent to Silicon v$VERSION for RISC-V K230:"
( cd "$OUT" && ls -l system-riscv64.img sectest-riscv64.img calculator.bin sectest.bin "${CHAT_IMGS[@]}" | awk '{print "  " $9 ": " $5 " bytes"}' )
