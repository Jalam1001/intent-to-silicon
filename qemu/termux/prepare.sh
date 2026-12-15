#!/bin/sh
# prepare.sh TERMUX_PACKAGES_DIR PATCH_DIR
# Copies the Intent to Silicon QEMU patches into Termux's QEMU recipe and
# limits the build to the one target we ship (aarch64-softmmu).
set -eu
tp=$1; patches=$2
pkg=$tp/packages/qemu-system-x86-64-headless
[ -f "$pkg/build.sh" ] || { echo "no QEMU recipe at $pkg" >&2; exit 1; }
for p in "$patches"/*.patch; do
  [ -e "$p" ] || continue
  cp "$p" "$pkg/1$(basename "$p")"
  echo "added patch $(basename "$p")"
done
# Only the AArch64 system emulator; drop the per-target subpackages.
sed -i '/QEMU_TARGETS+=/d' "$pkg/build.sh"
sed -i 's/^\tlocal QEMU_TARGETS=""/\tlocal QEMU_TARGETS="aarch64-softmmu"/' "$pkg/build.sh"
grep -n 'QEMU_TARGETS=' "$pkg/build.sh"
rm -f "$pkg"/qemu-system-*.subpackage.sh "$pkg"/qemu-user-*.subpackage.sh
# man page links for targets we no longer build
sed -i 's/for i in aarch64 arm i386 m68k ppc ppc64 riscv32 riscv64 x86_64; do/for i in aarch64; do/' "$pkg/build.sh"
