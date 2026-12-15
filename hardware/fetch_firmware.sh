#!/usr/bin/env bash
# fetch_firmware.sh - download the Raspberry Pi boot firmware for the Pi 3 SD card.
#
# Usage: hardware/fetch_firmware.sh DIR
#
# The BCM2837's VideoCore GPU starts before the ARM cores and runs closed firmware
# from the SD card. These files are Broadcom / Raspberry Pi binaries; we cannot
# rebuild them, and they are not part of our system image. They come from the
# official repository github.com/raspberrypi/firmware at a pinned release tag, and
# each file is checked against the SHA-256 recorded here (taken when the tag was
# pinned on 2026-12-14). A mismatch stops the script and nothing is kept.
#
# Licence: boot/LICENCE.broadcom in that repository allows redistribution in binary
# form, unmodified, for use with a Raspberry Pi, with the licence text included.
set -euo pipefail
DIR="${1:?usage: fetch_firmware.sh DIR}"
TAG="1.20250430"
BASE="https://raw.githubusercontent.com/raspberrypi/firmware/$TAG/boot"
FILES=(
  "bootcode.bin     b7f7faf1a1c6957e2abb79b5a5171eea7e75de60745481ab9c3890801619cef9"
  "start.elf        ab505256b80c54a8c34684156e2146ebd373a389cd1b95a4d6accdc54b7f93a5"
  "fixup.dat        35b72b06f658102d1eee57c29fde503e4a590edd280a314ab69874ca9ea5233b"
  "LICENCE.broadcom c7283ff51f863d93a275c66e3b4cb08021a5dd4d8c1e7acc47d872fbe52d3d6b"
)
mkdir -p "$DIR"
tmp="$(mktemp -d "$DIR/.fetch.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
for entry in "${FILES[@]}"; do
  read -r name sum <<<"$entry"
  if [ -f "$DIR/$name" ] && [ "$(sha256sum "$DIR/$name" | cut -d' ' -f1)" = "$sum" ]; then
    echo "have $name (SHA-256 verified)"
    continue
  fi
  echo "downloading $name from raspberrypi/firmware $TAG"
  curl -fsSL --retry 3 -o "$tmp/$name" "$BASE/$name"
  got="$(sha256sum "$tmp/$name" | cut -d' ' -f1)"
  if [ "$got" != "$sum" ]; then
    echo "fetch_firmware.sh: SHA-256 mismatch for $name: expected $sum, got $got" >&2
    exit 1
  fi
  mv "$tmp/$name" "$DIR/$name"
done
echo "firmware $TAG ready in $DIR"
