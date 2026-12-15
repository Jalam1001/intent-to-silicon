#!/usr/bin/env bash
# ci_qemu.sh - build QEMU 11.1.4 (the version in Termux) for the CI runners.
#
#   scripts/ci_qemu.sh PREFIX
#
# Ubuntu 24.04 ships QEMU 8.2, which has raspi3b but no k230 machine (added in
# QEMU 11). This builds qemu-system-aarch64 and qemu-system-riscv64 from the
# v11.1.4 tag of QEMU's GitHub mirror into PREFIX, unless PREFIX already has
# them (the workflows cache PREFIX between runs). From v0.3 the patches in
# qemu/patches are applied first, so qemu-system-aarch64 also has this project's
# orangepi-zero2 (Allwinner H616) machine; raspi3b and k230 are unchanged.
set -euo pipefail
PREFIX="$1"
VER=11.1.4
PATCHES="$(cd "$(dirname "$0")/../qemu/patches" && pwd)"
if [ -x "$PREFIX/bin/qemu-system-riscv64" ] && "$PREFIX/bin/qemu-system-riscv64" --version | grep -q "version $VER" \
   && "$PREFIX/bin/qemu-system-aarch64" -machine help | grep -q '^orangepi-zero2 '; then
  echo "QEMU $VER already in $PREFIX"; exit 0
fi
sudo apt-get install -y ninja-build libglib2.0-dev libpixman-1-dev flex bison python3-venv
W="$(mktemp -d)"
git clone --quiet --depth 1 --branch "v$VER" https://github.com/qemu/qemu "$W/qemu"
cd "$W/qemu"
for p in "$PATCHES"/*.patch; do git apply "$p"; echo "applied $(basename "$p")"; done
mkdir build && cd build
../configure --target-list=riscv64-softmmu,aarch64-softmmu --prefix="$PREFIX" \
  --disable-docs --disable-werror --enable-plugins >/dev/null
make -j"$(nproc)" >/dev/null
make install >/dev/null
"$PREFIX/bin/qemu-system-riscv64" -machine help | grep '^k230 '
"$PREFIX/bin/qemu-system-aarch64" -machine help | grep -E '^(raspi3b|orangepi-zero2) '
rm -rf "$W"
