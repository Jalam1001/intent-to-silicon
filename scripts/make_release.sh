#!/usr/bin/env bash
# make_release.sh - assemble the files attached to a GitHub release.
#   scripts/make_release.sh [build-dir] [out-dir]
# Produces in out-dir (default build/release):
#   system.img    ARM64 image QEMU loads for the Raspberry Pi 3 (raspi3b)
#   system-riscv64.img  RISC-V image QEMU loads for the Kendryte K230 (k230), from v0.2
#   sdcard-h616.img  Orange Pi Zero 2 (Allwinner H616) SD card image for this
#                 project's orangepi-zero2 QEMU machine, from v0.3
#   qemu-system-aarch64-i2s  that QEMU built for Termux (only when QEMU_TERMUX=path is set)
#   llm-pi3.img   ARM64 image with the language model app for the Raspberry Pi 3, from v0.5
#   llm-asm-pi3.img  the same app written in ARM64 assembly, from v0.6
#   stories15M.i2sm  the model file run.sh loads at 0x08000000 (only when MODEL_FILE=path is set)
#   chat-k230.img the K230 kernel with the chat app for small GGUF models, from v0.7
#   chat-models.txt  the models run.sh offers for the chat (downloaded from Hugging Face on first use)
#   manifest.txt  version, tag, machine, sizes, checksum, source commit
#   run.sh        the Termux launcher, so run.sh can update itself
#   SHA256SUMS    SHA-256 of every file above except sizes*.md
#   sizes.md      size table for the release notes
set -euo pipefail
cd "$(dirname "$0")/.."
B="${1:-build}"
OUT="${2:-$B/release}"
VERSION="$(tr -d ' \n' < VERSION)"
TAG="v$VERSION"
[ -f "$B/out/system.img" ] || { echo "make_release.sh: run ./build.sh first" >&2; exit 1; }
python3 -I scripts/size_report.py "$B" >/dev/null
rm -rf "$OUT"; mkdir -p "$OUT"
python3 -I scripts/k230_sizes.py "$B" >/dev/null
python3 -I scripts/h616_sizes.py "$B" >/dev/null
cp "$B/out/system.img" "$B/out/system-riscv64.img" "$B/out/sdcard-h616.img" "$B/out/sizes.md" \
   "$B/out/sizes-riscv64.md" "$B/out/sizes-h616.md" run.sh "$OUT/"
LFILES=()
if [ -f "$B/out/llm-pi3.img" ]; then
  cp "$B/out/llm-pi3.img" "$OUT/"; LFILES+=(llm-pi3.img)
fi
if [ -f "$B/out/llm-asm-pi3.img" ]; then
  cp "$B/out/llm-asm-pi3.img" "$OUT/"; LFILES+=(llm-asm-pi3.img)
fi
if [ -n "${MODEL_FILE:-}" ]; then
  cp "$MODEL_FILE" "$OUT/stories15M.i2sm"; LFILES+=(stories15M.i2sm)
fi
if [ -f "$B/out/chat-k230.img" ]; then
  cp "$B/out/chat-k230.img" "$OUT/"; cp k230/chat/models.txt "$OUT/chat-models.txt"; LFILES+=(chat-k230.img chat-models.txt)
fi
QFILES=()
if [ -n "${QEMU_TERMUX:-}" ]; then
  cp "$QEMU_TERMUX" "$OUT/qemu-system-aarch64-i2s"; chmod 755 "$OUT/qemu-system-aarch64-i2s"
  QFILES=(qemu-system-aarch64-i2s)
fi
COMMIT="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
DIRTY=""; git diff --quiet HEAD 2>/dev/null || DIRTY=" (uncommitted changes)"
sizes_json="$B/out/sizes.json"
get() { python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval("d"+sys.argv[2]))' "$sizes_json" "$1"; }
{
  echo "name=Intent to Silicon"
  echo "version=$VERSION"
  echo "tag=$TAG"
  echo "board=Raspberry Pi 3 Model B (BCM2837, 4x Cortex-A53)"
  echo "qemu_machine=raspi3b"
  echo "qemu_command=qemu-system-aarch64 -M raspi3b -kernel system.img -nographic -no-reboot"
  echo "load_address=0x80000"
  echo "image=system.img"
  echo "image_bytes=$(wc -c < "$OUT/system.img" | tr -d ' ')"
  echo "image_sha256=$(sha256sum "$OUT/system.img" | awk '{print $1}')"
  echo "boot_stage_bytes=$(get '["firmware"]["loaded"]')"
  echo "kernel_bytes=$(get '["kernel"]["loaded"]')"
  echo "calculator_bytes=$(get '["calculator"]["loaded"]')"
  echo "app_header_bytes=$(get '["app_header"]')"
  echo "padding_bytes=$(get '["system.img_padding"]')"
  echo "runtime_memory_bytes=$(get '["runtime_memory"]["total"]')"
  echo "targets=arm64 riscv64 h616$( [ -f "$OUT/llm-pi3.img" ] && echo ' llm')$( [ -f "$OUT/llm-asm-pi3.img" ] && echo ' llm-asm')$( [ -f "$OUT/chat-k230.img" ] && echo ' chat')"
  rv() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$B/out/sizes-riscv64.json" "$1"; }
  echo "riscv64_image=system-riscv64.img"
  echo "riscv64_board=Kendryte K230 (XuanTie C908, RV64GC)"
  echo "riscv64_qemu_machine=k230"
  echo "riscv64_qemu_command=qemu-system-riscv64 -M k230 -bios system-riscv64.img -nographic -no-reboot"
  echo "riscv64_load_address=0x0"
  echo "riscv64_image_bytes=$(wc -c < "$OUT/system-riscv64.img" | tr -d ' ')"
  echo "riscv64_image_sha256=$(sha256sum "$OUT/system-riscv64.img" | awk '{print $1}')"
  echo "riscv64_boot_stage_bytes=$(rv boot_stage_bytes)"
  echo "riscv64_kernel_bytes=$(rv kernel_bytes)"
  echo "riscv64_calculator_bytes=$(rv calculator_bytes)"
  echo "riscv64_padding_bytes=$(rv boot_page_padding_bytes)"
  h6() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$B/out/sizes-h616.json" "$1"; }
  echo "h616_image=sdcard-h616.img"
  echo "h616_board=Orange Pi Zero 2 (Allwinner H616, 4x Cortex-A53)"
  echo "h616_qemu_machine=orangepi-zero2 (added by this project: qemu/patches, QEMU 11.1.4)"
  echo "h616_qemu_command=qemu-system-aarch64 -M orangepi-zero2 -nographic -no-reboot -drive file=sdcard-h616.img,if=sd,format=raw"
  echo "h616_boot=H616 boot ROM model reads eGON BOOT0 from SD offset 8 KiB into SRAM A1 at 0x20000"
  echo "h616_image_bytes=$(wc -c < "$OUT/sdcard-h616.img" | tr -d ' ')"
  echo "h616_image_sha256=$(sha256sum "$OUT/sdcard-h616.img" | awk '{print $1}')"
  echo "h616_boot0_bytes=$(h6 boot0_bytes)"
  echo "h616_egon_header_bytes=$(h6 egon_header_bytes)"
  echo "h616_boot_stage_bytes=$(h6 boot_stage_bytes)"
  echo "h616_kernel_bytes=$(h6 kernel_bytes)"
  echo "h616_calculator_bytes=$(h6 calculator_bytes)"
  echo "h616_padding_bytes=$(h6 padding_bytes)"
  echo "h616_runtime_sram_bytes=$(h6 runtime_sram_bytes)"
  if [ ${#QFILES[@]} -gt 0 ]; then
    echo "h616_qemu_termux=qemu-system-aarch64-i2s (Android Termux, aarch64; uses the libraries of pkg qemu-system-aarch64-headless)"
    echo "h616_qemu_termux_bytes=$(wc -c < "$OUT/qemu-system-aarch64-i2s" | tr -d ' ')"
  fi
  if [ -f "$OUT/llm-pi3.img" ]; then
    echo "llm_image=llm-pi3.img"
    echo "llm_board=Raspberry Pi 3 Model B (QEMU raspi3b)"
    echo "llm_qemu_command=qemu-system-aarch64 -M raspi3b -kernel llm-pi3.img -device loader,file=stories15M.i2sm,addr=0x08000000,force-raw=on -nographic -no-reboot"
    echo "llm_image_bytes=$(wc -c < "$OUT/llm-pi3.img" | tr -d ' ')"
    echo "llm_image_sha256=$(sha256sum "$OUT/llm-pi3.img" | awk '{print $1}')"
    echo "llm_app_bytes=$(wc -c < "$B/out/llm.bin" | tr -d ' ')"
    echo "llm_app_language=C (freestanding, no libc), port of karpathy/llama2.c run.c (MIT)"
    echo "llm_model_load_address=0x08000000"
    echo "llm_arena=0x20000000, 67108864 bytes"
  fi
  if [ -f "$OUT/llm-asm-pi3.img" ]; then
    echo "llm_asm_image=llm-asm-pi3.img"
    echo "llm_asm_qemu_command=qemu-system-aarch64 -M raspi3b -kernel llm-asm-pi3.img -device loader,file=stories15M.i2sm,addr=0x08000000,force-raw=on -nographic -no-reboot"
    echo "llm_asm_image_bytes=$(wc -c < "$OUT/llm-asm-pi3.img" | tr -d ' ')"
    echo "llm_asm_image_sha256=$(sha256sum "$OUT/llm-asm-pi3.img" | awk '{print $1}')"
    echo "llm_asm_app_bytes=$(wc -c < "$B/out/llm-asm.bin" | tr -d ' ')"
    echo "llm_asm_app_language=ARM64 assembly, written by hand (same program as llm_app, same stories)"
  fi
  if [ -f "$OUT/stories15M.i2sm" ]; then
    echo "llm_model=stories15M.i2sm (karpathy/tinyllamas stories15M.bin and llama2.c tokenizer.bin, MIT)"
    echo "llm_model_bytes=$(wc -c < "$OUT/stories15M.i2sm" | tr -d ' ')"
    echo "llm_model_sha256=$(sha256sum "$OUT/stories15M.i2sm" | awk '{print $1}')"
  fi
  if [ -f "$OUT/chat-k230.img" ]; then
    echo "chat_image=chat-k230.img"
    echo "chat_board=Kendryte K230 (QEMU k230: one XuanTie C908 core, no vector unit, 2 GiB)"
    echo "chat_qemu_command=qemu-system-riscv64 -M k230 -bios chat-k230.img -device loader,file=MODEL.gguf,addr=0x40001000,force-raw=on -device loader,addr=0x40000000,data=SIZE,data-len=8 -nographic -no-reboot"
    echo "chat_image_bytes=$(wc -c < "$OUT/chat-k230.img" | tr -d ' ')"
    echo "chat_image_sha256=$(sha256sum "$OUT/chat-k230.img" | awk '{print $1}')"
    echo "chat_app_bytes=$(wc -c < "$B/out/chat.bin" | tr -d ' ')"
    echo "chat_app_language=C (freestanding, no libc); reads GGUF files (Qwen2, Qwen3, Llama layouts; Q8_0, Q4_0, F16, BF16, F32 weights)"
    echo "chat_model_load_address=0x40001000 (size word at 0x40000000, name at 0x40000010), mapped read-only at 0xC0001000"
    echo "chat_arena=0x30000000, 268435456 bytes, mapped at 0x100000000"
    echo "chat_models=chat-models.txt"
  fi
  echo "firmware_blobs=none"
  echo "source_commit=$COMMIT$DIRTY"
} > "$OUT/manifest.txt"
( cd "$OUT" && sha256sum system.img system-riscv64.img sdcard-h616.img manifest.txt run.sh "${QFILES[@]}" "${LFILES[@]}" > SHA256SUMS )
echo "Release files for $TAG in $OUT:"
( cd "$OUT" && ls -l | awk 'NR>1 {print "  " $9 ": " $5 " bytes"}' )
