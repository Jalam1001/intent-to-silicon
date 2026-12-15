#!/usr/bin/env bash
# make_release.sh - assemble the files attached to a GitHub release.
#   scripts/make_release.sh [build-dir] [out-dir]
# Produces in out-dir (default build/release):
#   system.img    the one file QEMU loads (kernel + boot stage + calculator)
#   manifest.txt  version, tag, machine, sizes, checksum, source commit
#   run.sh        the Termux launcher, so run.sh can update itself
#   SHA256SUMS    SHA-256 of system.img, manifest.txt and run.sh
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
cp "$B/out/system.img" "$B/out/sizes.md" run.sh "$OUT/"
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
  echo "firmware_blobs=none"
  echo "source_commit=$COMMIT$DIRTY"
} > "$OUT/manifest.txt"
( cd "$OUT" && sha256sum system.img manifest.txt run.sh > SHA256SUMS )
echo "Release files for $TAG in $OUT:"
( cd "$OUT" && ls -l | awk 'NR>1 {print "  " $9 ": " $5 " bytes"}' )
