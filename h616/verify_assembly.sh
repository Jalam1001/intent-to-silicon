#!/usr/bin/env bash
# h616/verify_assembly.sh - check that every byte of target-side software in the
# Orange Pi Zero 2 (H616) images comes from ARM64 assembly source written for
# this project. (h616/tools/mkegon.py is a host tool: it only fills in the eGON
# header's length and checksum and places BOOT0 on the SD card image; check 6
# confirms that nothing else changes.)
#
#   h616/verify_assembly.sh [h616-build-dir]     (default build/h616; run ./build.sh first)
#
# The same six checks as scripts/verify_assembly.sh, for the h616/ tree.
set -uo pipefail
cd "$(dirname "$0")/.."
B="${1:-build/h616}"
CROSS="${CROSS:-aarch64-linux-gnu-}"
pass=0; fail=0
ok()  { echo "[PASS] $*"; pass=$((pass+1)); }
bad() { echo "[FAIL] $*"; fail=$((fail+1)); }
[ -f "$B/out/sdcard-h616.elf" ] || { echo "h616/verify_assembly.sh: run ./build.sh first" >&2; exit 2; }
T="h616/firmware h616/kernel h616/applications"

# 1. source tree
files="$(git ls-files $T)"
other="$(grep -Ev '\.(s|inc|ld)$' <<<"$files" || true)"
if [ -z "$other" ]; then
  ok "H616 target source is assembly only: $(grep -c '\.s$' <<<"$files") .s, $(grep -c '\.inc$' <<<"$files") .inc, $(grep -c '\.ld$' <<<"$files") .ld files"
else
  bad "H616 target source has non-assembly files: $other"
fi

# 2. linker inputs
for m in sdcard-h616 sectest-h616 calculator sectest; do
  loads="$(awk '/^LOAD / && $0 != "LOAD linker stubs" {print $2}' "$B/out/$m.map")"   # "linker stubs": ld's own veneer section, empty here
  unexpected="$(grep -Ev "^$B/obj/[A-Za-z0-9_]+\.o$" <<<"$loads" || true)"
  if [ -z "$unexpected" ] && [ -n "$loads" ]; then
    ok "$m: linker loaded only project objects ($(wc -l <<<"$loads") files)"
  else
    bad "$m: linker loaded other inputs: $unexpected"
  fi
  if grep -Eq '\.a\(|crt[0-9i]|libc|libgcc' "$B/out/$m.map"; then bad "$m: map mentions a library or C runtime"; fi
done

# 3. no compiler marks
marked=""
for o in "$B"/obj/*.o; do
  if "${CROSS}readelf" -S "$o" | grep -Eq '\.comment|\.debug_info'; then marked="$marked $o"; continue; fi
  if strings -a "$o" | grep -Eiq 'GCC: \(|clang version|rustc'; then marked="$marked $o"; fi
done
if [ -z "$marked" ]; then ok "no object has a compiler's mark ($(ls "$B"/obj/*.o | wc -l) objects)"; else bad "compiler marks in:$marked"; fi
missing=""
for o in "$B"/obj/*.o; do
  n="$(basename "$o" .o)"; case "$n" in blob_*) n=app_blob ;; *) n="${n#*_}" ;; esac
  git ls-files $T | grep -qE "/$n\.s$" || missing="$missing $o"
done
if [ -z "$missing" ]; then ok "every object file comes from a tracked .s source"; else bad "objects with no .s source:$missing"; fi

# 4. no undefined symbols
for e in sdcard-h616 sectest-h616; do
  u="$("${CROSS}nm" -u "$B/out/$e.elf")"
  if [ -z "$u" ]; then ok "$e.elf has no undefined symbols"; else bad "$e.elf has undefined symbols: $u"; fi
done

# 5. the only generated input is one .ascii line
gen="$(cat "$B/gen/version.inc")"
if [ "$(wc -l < "$B/gen/version.inc")" -eq 1 ] && grep -Eq '^ +\.ascii "[0-9A-Za-z.-]+"$' "$B/gen/version.inc"; then
  ok "the only generated input is version.inc: ${gen# }"
else
  bad "generated input: $gen"
fi

# 6. BOOT0 = objcopy of the ELF, with only the eGON length and checksum filled in
#    and zero padding to a 512-byte sector; the SD card image holds it at 8 KiB
t="$(mktemp)"; "${CROSS}objcopy" -O binary "$B/out/sdcard-h616.elf" "$t"
if python3 -I - "$t" "$B/out/boot0-h616.bin" "$B/out/sdcard-h616.img" <<'PY'
import struct, sys
raw, boot0, sd = (open(p, "rb").read() for p in sys.argv[1:4])
ok = len(boot0) % 512 == 0 and len(boot0) >= len(raw) and boot0[len(raw):] == bytes(len(boot0) - len(raw))
ok = ok and boot0[:12] == raw[:12] and boot0[20:len(raw)] == raw[20:] and raw[12:16] == struct.pack("<I", 0x5F0A6C39)
length, = struct.unpack_from("<I", boot0, 16)
s = (sum(struct.unpack_from("<%dI" % (len(boot0) // 4), boot0)) - struct.unpack_from("<I", boot0, 12)[0] + 0x5F0A6C39) & 0xFFFFFFFF
ok = ok and length == len(boot0) and s == struct.unpack_from("<I", boot0, 12)[0]
ok = ok and sd[8192:8192 + len(boot0)] == boot0 and sd[:8192] == bytes(8192) and sd[8192 + len(boot0):] == bytes(len(sd) - 8192 - len(boot0))
sys.exit(0 if ok else 1)
PY
then ok "boot0-h616.bin is objcopy -O binary of its ELF plus the eGON length and checksum; sdcard-h616.img holds only it"
else bad "boot0-h616.bin or sdcard-h616.img differs from its ELF beyond the eGON fields"; fi
rm -f "$t"
echo "$pass of $((pass+fail)) H616 assembly checks passed"
[ "$fail" -eq 0 ]
