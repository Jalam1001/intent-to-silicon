#!/usr/bin/env bash
# make_sdcard.sh - build the physical Raspberry Pi 3 deployment package.
#
# Usage: scripts/make_sdcard.sh [build-dir] [out-dir]
#   (defaults: build, build/out)
# Produces <out>/pi3-sdcard/ and <out>/pi3-sdcard-v<VERSION>.zip containing the
# boot firmware (downloaded and SHA-256 checked by hardware/fetch_firmware.sh),
# config.txt, system.img, README.txt, LICENCE.broadcom and SHA256SUMS.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
B="${1:-build}"; OUT="${2:-$B/out}"
VERSION="$(cat "$ROOT/VERSION")"
CACHE="${I2S_FIRMWARE_CACHE:-$B/firmware}"
[ -f "$B/out/system.img" ] || { echo "make_sdcard.sh: build first ($B/out/system.img missing)" >&2; exit 1; }
"$ROOT/hardware/fetch_firmware.sh" "$CACHE"
D="$OUT/pi3-sdcard"
rm -rf "$D"; mkdir -p "$D"
cp "$CACHE"/bootcode.bin "$CACHE"/start.elf "$CACHE"/fixup.dat "$CACHE"/LICENCE.broadcom "$D/"
cp "$ROOT/hardware/pi3-sdcard/config.txt" "$ROOT/hardware/pi3-sdcard/README.txt" "$D/"
cp "$B/out/system.img" "$D/"
(cd "$D" && sha256sum bootcode.bin start.elf fixup.dat config.txt system.img LICENCE.broadcom README.txt > SHA256SUMS)
# reproducible zip: fixed timestamps, sorted names, no extra attributes
find "$D" -type f -exec touch -d '2026-01-01 00:00:00 UTC' {} +
ZIP="$OUT/pi3-sdcard-v$VERSION.zip"
rm -f "$ZIP"
(cd "$OUT" && find pi3-sdcard -type f | LC_ALL=C sort | TZ=UTC zip -q -X -D "$(basename "$ZIP")" -@)
echo "$ZIP ($(wc -c < "$ZIP" | tr -d ' ') bytes):"
(cd "$D" && wc -c bootcode.bin start.elf fixup.dat config.txt system.img | sed 's/^/  /')
