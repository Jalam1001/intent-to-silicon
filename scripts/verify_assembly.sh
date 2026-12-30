#!/usr/bin/env bash
# verify_assembly.sh - check that every byte of target-side software in the
# released image comes from ARM64 assembly source written for this project.
#
#   scripts/verify_assembly.sh [build-dir]      (run ./build.sh first)
#
# Checks, each reported PASS or FAIL:
#  1. Target source tree (firmware/, kernel/, applications/) holds only assembly
#     (.s), assembly include files (.inc) and linker scripts (.ld).
#  2. The linker maps of system.img and calculator.bin load only object files
#     built by build.sh from those .s files: no libraries (.a), no C runtime,
#     no other objects.
#  3. No object file carries a compiler's mark (.comment section, GCC/clang
#     producer strings, DWARF producer), which assembler output does not have.
#  4. The linked images have no undefined symbols, so nothing is expected from
#     outside the project.
#  5. Every .s file listed in build.sh exists and is in git (no generated or
#     downloaded target source), apart from build/gen/version.inc (one .ascii line).
#  6. system.img is exactly objcopy of system.elf, so nothing else is added after linking.
#  7. From v0.6: the assembly language model image (llm-asm-pi3.img) passes the
#     same checks: its kernel (the I2S_LLM build) and its app (llm/llm_asm.s and
#     applications/lib/ulib.s) are assembly only. (llm-pi3.img, whose app is
#     llm/llm.c, is C and is left out.)
set -uo pipefail
cd "$(dirname "$0")/.."
B="${1:-build}"
CROSS="${CROSS:-aarch64-linux-gnu-}"
pass=0; fail=0
ok()  { echo "[PASS] $*"; pass=$((pass+1)); }
bad() { echo "[FAIL] $*"; fail=$((fail+1)); }
[ -f "$B/out/system.elf" ] || { echo "verify_assembly.sh: run ./build.sh first" >&2; exit 2; }

# 1. source tree
other="$(git ls-files firmware kernel applications | grep -Ev '\.(s|inc|ld)$' || true)"
if [ -z "$other" ]; then
  ok "target source is assembly only: $(git ls-files firmware kernel applications | grep -c '\.s$') .s, $(git ls-files firmware kernel applications | grep -c '\.inc$') .inc, $(git ls-files firmware kernel applications | grep -c '\.ld$') .ld files"
else
  bad "target source tree has non-assembly files: $other"
fi

# 2. linker inputs
for m in system calculator; do
  # "LOAD linker stubs" is ld's own placeholder for branch veneers; checked below.
  loads="$(awk '/^LOAD / && $0 != "LOAD linker stubs" {print $2}' "$B/out/$m.map")"
  stubs="$(grep -E 'linker stubs|veneer' "$B/out/$m.map" | grep -vx 'LOAD linker stubs' || true)"
  if [ -z "$stubs" ]; then ok "$m: the linker added no code of its own (no veneers)"; else bad "$m: linker stubs present: $stubs"; fi
  unexpected="$(grep -Ev "^build/obj/[A-Za-z0-9_]+\.o$" <<<"$loads" || true)"   # build.sh always links from build/obj
  if [ -z "$unexpected" ] && [ -n "$loads" ]; then
    ok "$m: linker loaded only project objects: $(tr '\n' ' ' <<<"$loads")"
  else
    bad "$m: linker loaded other inputs: $unexpected"
  fi
  if grep -Eq '\.a\(|crt[0-9i]|libc|libgcc' "$B/out/$m.map"; then
    bad "$m: map mentions a library or C runtime"
  else
    ok "$m: no library, libgcc or C runtime in the link map"
  fi
done

# The v0.5 language model image (llm-pi3.img) is built from separate objects:
# lk_* (the same boot stage and kernel sources, assembled with I2S_LLM=1),
# llm_* and llmsec_* (its application, llm/llm.c is C) and lblob_*. It is not
# an all-assembly image, so its objects are left out of checks 3 and 3b below,
# which are about system.img and the calculator.
calc_objs() { for o in "$B"/obj/*.o; do case "$(basename "$o")" in lk_*|lblob_*|llm_*|llmsec_*|llmasm_*) ;; *) echo "$o" ;; esac; done; }

# 3. no compiler marks in any object
marked=""
for o in $(calc_objs); do
  if "${CROSS}readelf" -S "$o" | grep -Eq '\.comment|\.debug_info'; then marked="$marked $o"; continue; fi
  if strings -a "$o" | grep -Eiq 'GCC: \(|clang version|rustc'; then marked="$marked $o"; fi
done
if [ -z "$marked" ]; then
  ok "no object has a compiler's .comment, debug producer or version string ($(calc_objs | wc -l) objects)"
else
  bad "compiler marks found in:$marked"
fi

# each object comes from a .s file named in build.sh
missing=""
for o in $(calc_objs); do
  n="$(basename "$o" .o)"
  case "$n" in
    k_*)    s="$(git ls-files firmware kernel | grep -E "/${n#k_}\.s$")" ;;
    blob_*) s="kernel/app_blob.s" ;;
    *)      s="$(git ls-files applications | grep -E "/${n#*_}\.s$")" ;;
  esac
  [ -n "$s" ] && [ -f "$s" ] || missing="$missing $o"
done
if [ -z "$missing" ]; then ok "every object file maps to a tracked .s source"; else bad "objects with no .s source:$missing"; fi

# 4. no undefined symbols
for e in system calculator; do
  u="$("${CROSS}nm" -u "$B/out/$e.elf")"
  if [ -z "$u" ]; then ok "$e.elf has no undefined symbols"; else bad "$e.elf has undefined symbols: $u"; fi
done

# 5. sources named in build.sh are tracked in git
untracked=""
for s in $(grep -oE '(firmware|kernel|applications)/[A-Za-z0-9_/]+\.s' build.sh | sort -u); do
  git ls-files --error-unmatch "$s" >/dev/null 2>&1 || untracked="$untracked $s"
done
gen="$(cat "$B/gen/version.inc")"
if [ -z "$untracked" ] && [ "$(wc -l < "$B/gen/version.inc")" -eq 1 ] && grep -Eq '^ +\.ascii "[0-9A-Za-z.-]+"$' "$B/gen/version.inc"; then
  ok "all assembled sources are tracked; the only generated input is version.inc: ${gen# }"
else
  bad "untracked sources:$untracked / generated input: $gen"
fi

# 6. image = objcopy of the ELF
t="$(mktemp)"; "${CROSS}objcopy" -O binary "$B/out/system.elf" "$t"
if cmp -s "$t" "$B/out/system.img"; then ok "system.img is exactly objcopy -O binary of system.elf"; else bad "system.img differs from its ELF"; fi
rm -f "$t"

# 7. the assembly language model image (v0.6)
if [ -f "$B/out/llm-asm-pi3.elf" ]; then
  objs=""
  for m in llm-asm llm-asm-pi3; do
    loads="$(awk '/^LOAD / && $0 != "LOAD linker stubs" {print $2}' "$B/out/$m.map")"
    stubs="$(grep -E 'linker stubs|veneer' "$B/out/$m.map" | grep -vx 'LOAD linker stubs' || true)"
    unexpected="$(grep -Ev "^build/obj/[A-Za-z0-9_-]+\.o$" <<<"$loads" || true)"
    if [ -z "$stubs" ] && [ -z "$unexpected" ] && [ -n "$loads" ] && ! grep -Eq '\.a\(|crt[0-9i]|libc|libgcc' "$B/out/$m.map"; then
      ok "$m: linker loaded only project objects, no library, C runtime or veneers: $(tr '\n' ' ' <<<"$loads")"
    else
      bad "$m: unexpected linker inputs: $unexpected $stubs"
    fi
    objs="$objs $loads"
    u="$("${CROSS}nm" -u "$B/out/$m.elf")"
    if [ -z "$u" ]; then ok "$m.elf has no undefined symbols"; else bad "$m.elf has undefined symbols: $u"; fi
  done
  marked=""; missing=""
  for o in $(tr ' ' '\n' <<<"$objs" | sort -u); do
    if "${CROSS}readelf" -S "$o" | grep -Eq '\.comment|\.debug_info' || strings -a "$o" | grep -Eiq 'GCC: \(|clang version|rustc'; then marked="$marked $o"; fi
    n="$(basename "$o" .o)"
    case "$n" in
      lk_*)        s="$(git ls-files firmware kernel | grep -E "/${n#lk_}\.s$")" ;;
      lblob_*)     s="kernel/app_blob.s" ;;
      llmasm_*)    s="$(git ls-files llm | grep -E "/${n#llmasm_}\.s$")" ;;
      llm_ulib)    s="applications/lib/ulib.s" ;;
      *)           s="" ;;
    esac
    [ -n "$s" ] && [ -f "$s" ] || missing="$missing $o"
  done
  if [ -z "$marked" ]; then ok "llm-asm-pi3: no object has a compiler's mark"; else bad "llm-asm-pi3: compiler marks in:$marked"; fi
  if [ -z "$missing" ]; then ok "llm-asm-pi3: every object maps to a tracked .s source (llm/llm_asm.s for the model app)"; else bad "llm-asm-pi3: objects with no .s source:$missing"; fi
  t="$(mktemp)"; "${CROSS}objcopy" -O binary "$B/out/llm-asm-pi3.elf" "$t"
  if cmp -s "$t" "$B/out/llm-asm-pi3.img"; then ok "llm-asm-pi3.img is exactly objcopy -O binary of llm-asm-pi3.elf"; else bad "llm-asm-pi3.img differs from its ELF"; fi
  rm -f "$t"
fi

echo "$pass of $((pass+fail)) assembly checks passed"
[ "$fail" -eq 0 ]
