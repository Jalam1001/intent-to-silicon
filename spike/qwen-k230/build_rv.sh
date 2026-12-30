#!/bin/sh
# build_rv.sh OUTDIR [extra CFLAGS]  - spike bare-metal image for QEMU k230
set -e; O="$1"; shift
D="$(cd "$(dirname "$0")" && pwd)"
CF="-march=${RVARCH:-rv64gc} -mabi=lp64d -mcmodel=medany -O2 -ffreestanding -nostdlib -nostartfiles -static -no-pie -fno-pie -fno-builtin -fno-math-errno -fno-stack-protector -ffp-contract=off -Wall -Wno-unused-function -Wno-misleading-indentation $*"
riscv64-linux-gnu-gcc $CF -T "$D/link_rv.ld" -Wl,--no-warn-rwx-segments -Wl,--build-id=none -fno-asynchronous-unwind-tables -fno-unwind-tables -o "$O/qbm.elf" "$D/boot_rv.S" "$D/bm.c" "$D/qwen.c" "$D/console.c" -lgcc
riscv64-linux-gnu-objcopy -O binary "$O/qbm.elf" "$O/qbm.bin"
