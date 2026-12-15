#!/usr/bin/env bash
# k230/verify_assembly.sh - check that every byte of target-side software in the
# RISC-V K230 images comes from RISC-V assembly source written for this project.
#
#   k230/verify_assembly.sh [k230-build-dir]     (default build/k230; run ./build.sh first)
#
# The same six checks as scripts/verify_assembly.sh, for the k230/ tree.
set -uo pipefail
cd "$(dirname "$0")/.."
B="${1:-build/k230}"
CROSS="${CROSS_RISCV:-riscv64-linux-gnu-}"
pass=0; fail=0
ok()  { echo "[PASS] $*"; pass=$((pass+1)); }
bad() { echo "[FAIL] $*"; fail=$((fail+1)); }
[ -f "$B/out/system-riscv64.elf" ] || { echo "k230/verify_assembly.sh: run ./build.sh first" >&2; exit 2; }
T="k230/firmware k230/kernel k230/applications"

# 1. source tree
files="$(git ls-files $T)"
other="$(grep -Ev '\.(s|inc|ld)$' <<<"$files" || true)"
if [ -z "$other" ]; then
  ok "K230 target source is assembly only: $(grep -c '\.s$' <<<"$files") .s, $(grep -c '\.inc$' <<<"$files") .inc, $(grep -c '\.ld$' <<<"$files") .ld files"
else
  bad "K230 target source has non-assembly files: $other"
fi

# 2. linker inputs
for m in system-riscv64 sectest-riscv64 calculator sectest; do
  loads="$(awk '/^LOAD / {print $2}' "$B/out/$m.map")"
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
  n="$(basename "$o" .o)"; n="${n#*_}"; n="${n%_calculator}"; n="${n%_sectest}"
  git ls-files $T | grep -qE "/$n\.s$" || missing="$missing $o"
done
if [ -z "$missing" ]; then ok "every object file comes from a tracked .s source"; else bad "objects with no .s source:$missing"; fi

# 4. no undefined symbols
for e in system-riscv64 sectest-riscv64; do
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

# 6. image = objcopy of the ELF
t="$(mktemp)"; "${CROSS}objcopy" -O binary "$B/out/system-riscv64.elf" "$t"
if cmp -s "$t" "$B/out/system-riscv64.img"; then ok "system-riscv64.img is exactly objcopy -O binary of its ELF"; else bad "system-riscv64.img differs from its ELF"; fi
rm -f "$t"
echo "$pass of $((pass+fail)) K230 assembly checks passed"
[ "$fail" -eq 0 ]
