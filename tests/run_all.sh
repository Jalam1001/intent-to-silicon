#!/usr/bin/env bash
# run_all.sh - build and run every test, saving the logs for a release.
#
#   tests/run_all.sh [--plugin libhotblocks.so] QEMU_SPEC [QEMU_SPEC...]
#
# QEMU_SPEC is a qemu-system-aarch64 path, optionally followed by comma-separated
# extra arguments, for example:
#   /usr/bin/qemu-system-aarch64
#   /usr/local/bin/qemu-system-aarch64-11,-L,/usr/local/share/qemu11-bios
# The first QEMU runs every suite; the others run the boot, functional, security
# and timing suite (tests/run_tests.py) as a cross-check.
#
# The RISC-V K230 suites use I2S_QEMU_RISCV (default: qemu-system-riscv64 next to
# the first QEMU, else on PATH); it must be QEMU 11 or newer (the k230 machine).
# The Orange Pi Zero 2 suites use I2S_QEMU_H616 (default: the first QEMU); it
# must be QEMU 11.1.4 built with qemu/patches (the orangepi-zero2 machine).
#
# The v0.5 language model suites use I2S_MODEL (the stories15M.i2sm model file;
# without it a model of the same shape with pseudo-random weights), I2S_LLAMA2C
# (a karpathy/llama2.c checkout, for the byte-for-byte comparison) and
# I2S_PREV_IMAGE (the previous release's system.img, with its other images next
# to it: v0.5 for this release). From v0.6 the assembly engine runs the same
# suites, and the compare and logits suites check it against the C engine.
#
# Results go to tests/results/v<VERSION>/ (summary.md lists every suite and its
# result); docs/security-report.md and docs/resource-report.md are regenerated.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
PLUGIN=""
[ "${1:-}" = "--plugin" ] && { PLUGIN="$2"; shift 2; }
[ $# -ge 1 ] || { sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
VERSION="$(tr -d ' \n' < VERSION)"
R="tests/results/v$VERSION"
rm -rf "$R"; mkdir -p "$R"
SUM="$R/summary.md"
started=$(date -u +%s)
results=()
note() { results+=("| $1 | $2 | $3 |"); printf '%-44s %s\n' "$1" "$2"; }

spec_qemu() { printf '%s' "${1%%,*}"; }
spec_args() { local rest; case "$1" in *,*) rest="${1#*,}"; tr ',' '\n' <<<"$rest" ;; esac; }
qemu_version() { "$(spec_qemu "$1")" $(spec_args "$1" | tr '\n' ' ') --version | head -1 | awk '{print $4}'; }

# 1. build
if ./build.sh > "$R/build.log" 2>&1; then note "build" PASS "build.log"; else note "build" FAIL "build.log"; cat "$R/build.log"; exit 1; fi
python3 -I scripts/size_report.py build > /dev/null && cp build/out/sizes.md "$R/sizes.md"
( cd build/out && sha256sum system.img sectest.img llm-pi3.img llmsec-pi3.img sectest-llm.img ) > "$R/images.sha256"

# 2. assembly only
if scripts/verify_assembly.sh > "$R/verify_assembly.log" 2>&1; then r=PASS; else r=FAIL; fi
note "ARM64 images: all target code is assembly (calculators and the v0.6 assembly model app; the C model app is left out)" "$r ($(tail -1 "$R/verify_assembly.log"))" "verify_assembly.log"

# 3. boot, functional, security, crash recovery, timing on every QEMU
for spec in "$@"; do
  q="$(spec_qemu "$spec")"; v="$(qemu_version "$spec")"
  qa=(); while IFS= read -r a; do [ -n "$a" ] && qa+=(--qemu-arg="$a"); done < <(spec_args "$spec")
  d="$R/qemu-$v"
  python3 -I tests/run_tests.py --qemu "$q" "${qa[@]}" --out "$d" > "$d.txt" 2>&1; rc=$?
  line="$(grep -E '^[0-9]+ of [0-9]+' "$d.txt" | tail -1)"
  if [ $rc -eq 0 ]; then r=PASS; else r=FAIL; fi
  note "boot, functional, security, timing: QEMU $v" "$r (${line:-no summary})" "qemu-$v/report.md"
done

P="$1"; PQ="$(spec_qemu "$P")"
PA=(); while IFS= read -r a; do [ -n "$a" ] && PA+=("$a"); done < <(spec_args "$P")
PQA=(); for a in "${PA[@]}"; do PQA+=(--qemu-arg="$a"); done
PV="$(qemu_version "$P")"

# 4. mutation: weakened kernels must be caught
tests/mutation_test.sh --qemu "$PQ" "${PQA[@]}" > "$R/mutation.txt" 2>&1 && r=PASS || r=FAIL
note "security tests catch weakened kernels" "$r ($(tail -1 "$R/mutation.txt"))" "mutation.txt"

# 5. delivery: run.sh install, update, self-update, offline, rollback
DELIVERY_OUT="$R" I2S_QEMU_H616="${I2S_QEMU_H616:-$PQ}" tests/delivery_test.sh "$PQ" "${PA[@]}" > "$R/delivery.txt" 2>&1 && r=PASS || r=FAIL
note "delivery (run.sh)" "$r ($(tail -1 "$R/delivery.txt" | sed 's/ (log.*//'))" "delivery.txt, delivery.log"

# 6. isolation evidence from QEMU's exception log
python3 -I tests/isolation_evidence.py --qemu "$PQ" "${PQA[@]}" --out "$R/isolation" \
  --report docs/security-report.md > "$R/isolation.txt" 2>&1 && r=PASS || r=FAIL
note "isolation evidence (QEMU $PV)" "$r ($(grep -E 'checks? passed|of [0-9]+' "$R/isolation.txt" | tail -1))" "isolation/, docs/security-report.md"

# 7. resource verification
pa=(); [ -n "$PLUGIN" ] && pa=(--plugin "$PLUGIN")
python3 -I tests/verify_resources.py --qemu "$PQ" "${PQA[@]}" "${pa[@]}" --out "$R/resources" \
  --report docs/resource-report.md > "$R/resources.txt" 2>&1 && r=PASS || r=FAIL
note "resource verification (QEMU $PV)" "$r ($(grep -E 'of [0-9]+' "$R/resources.txt" | tail -1))" "resources/, docs/resource-report.md"

# 8. RISC-V K230: every suite, weakened kernels, assembly only
RQ="${I2S_QEMU_RISCV:-}"
[ -z "$RQ" ] && [ -x "$(dirname "$PQ")/qemu-system-riscv64" ] && RQ="$(dirname "$PQ")/qemu-system-riscv64"
[ -z "$RQ" ] && RQ="qemu-system-riscv64"
RV="$("$RQ" --version 2>/dev/null | head -1 | awk '{print $4}')"
python3 -I tests/k230/run_tests_k230.py --qemu "$RQ" --out "$R/k230" > "$R/k230.txt" 2>&1 && r=PASS || r=FAIL
note "RISC-V K230 suites (QEMU ${RV:-missing})" "$r ($(grep -E '^[0-9]+ of [0-9]+' "$R/k230.txt" | tail -1))" "k230/report.md"
python3 -I tests/k230/run_tests_k230.py --qemu "$RQ" --mutation --out "$R/k230-mutation" > "$R/k230-mutation.txt" 2>&1 && r=PASS || r=FAIL
note "RISC-V K230: weakened kernels caught" "$r ($(tail -1 "$R/k230-mutation.txt"))" "k230-mutation.txt"
k230/verify_assembly.sh > "$R/k230-verify_assembly.log" 2>&1 && r=PASS || r=FAIL
note "all RISC-V target code is assembly" "$r ($(tail -1 "$R/k230-verify_assembly.log"))" "k230-verify_assembly.log"
cp build/out/sizes-riscv64.md "$R/sizes-riscv64.md" 2>/dev/null

# v0.7 K230 chat: stand-in models (real Qwen2 tokenizer, tiny random weights); real Qwen files
# with I2S_CHAT_REAL=dir of the GGUF files and I2S_LLAMA=dir from scripts/ci_llama.sh
VOC="${I2S_CHAT_VOCAB:-${TMPDIR:-/tmp}/ggml-vocab-qwen2.gguf}"
[ -f "$VOC" ] || curl -fsSL -o "$VOC" https://raw.githubusercontent.com/ggml-org/llama.cpp/627e27c65c9c6aa9f737683cecba7d93dff4b99b/models/ggml-vocab-qwen2.gguf
python3 -I tests/k230chat/make_test_models.py "$VOC" "$R/chat-test-models" > /dev/null
CA=(); [ -n "${I2S_LLAMA:-}" ] && CA+=(--vocab-test "$I2S_LLAMA/llama.cpp/models"); [ -n "${I2S_PREV_RISCV_IMAGE:-}" ] && CA+=(--prev-image "$I2S_PREV_RISCV_IMAGE")
python3 -I tests/k230chat/run_tests_chat.py --qemu "$RQ" --models "$R/chat-test-models" "${CA[@]}" --out "$R/k230chat" > "$R/k230chat.txt" 2>&1 && r=PASS || r=FAIL
note "K230 chat suites (QEMU ${RV:-missing})" "$r ($(grep -E '^[0-9]+ of [0-9]+' "$R/k230chat.txt" | tail -1))" "k230chat/report.md"
python3 -I tests/k230chat/run_tests_chat.py --qemu "$RQ" --models "$R/chat-test-models" --mutation > "$R/k230chat-mutation.txt" 2>&1 && r=PASS || r=FAIL
note "K230 chat: weakened kernels caught" "$r ($(tail -1 "$R/k230chat-mutation.txt"))" "k230chat-mutation.txt"
if [ -n "${I2S_CHAT_REAL:-}" ] && [ -n "${I2S_LLAMA:-}" ]; then
  python3 -I tests/k230chat/run_tests_chat.py --qemu "$RQ" --models "$R/chat-test-models" --real "$I2S_CHAT_REAL" --ref "$I2S_LLAMA/ref" \
    --suites real,compare --timeout 300 --out "$R/k230chat-real" > "$R/k230chat-real.txt" 2>&1 && r=PASS || r=FAIL
  note "K230 chat, real Qwen models against llama.cpp (QEMU ${RV:-missing})" "$r ($(grep -E '^[0-9]+ of [0-9]+' "$R/k230chat-real.txt" | tail -1))" "k230chat-real/report.md"
fi
rm -rf "$R/chat-test-models"

# 8b. Orange Pi Zero 2 / H616: every suite, weakened kernels, assembly only
HQ="${I2S_QEMU_H616:-$PQ}"
HV="$("$HQ" --version 2>/dev/null | head -1 | awk '{print $4}')"
python3 -I tests/h616/run_tests_h616.py --qemu "$HQ" --build build/h616/out --out "$R/h616" > "$R/h616.txt" 2>&1 && r=PASS || r=FAIL
note "Orange Pi Zero 2 H616 suites (QEMU ${HV:-missing}, orangepi-zero2)" "$r ($(grep -E '^[0-9]+ of [0-9]+' "$R/h616.txt" | tail -1))" "h616/report.md"
python3 -I tests/h616/run_tests_h616.py --qemu "$HQ" --mutation > "$R/h616-mutation.txt" 2>&1 && r=PASS || r=FAIL
note "H616: weakened kernels caught" "$r ($(tail -1 "$R/h616-mutation.txt"))" "h616-mutation.txt"
h616/verify_assembly.sh > "$R/h616-verify_assembly.log" 2>&1 && r=PASS || r=FAIL
note "all H616 target code is assembly" "$r ($(tail -1 "$R/h616-verify_assembly.log"))" "h616-verify_assembly.log"
python3 -I scripts/h616_sizes.py build > /dev/null && cp build/out/sizes-h616.md "$R/sizes-h616.md"

# 8c. v0.5 language model (Raspberry Pi 3): every suite, also on the Termux QEMU version, weakened kernels
LA=(); [ -n "${I2S_MODEL:-}" ] && LA+=(--model "$I2S_MODEL"); [ -n "${I2S_LLAMA2C:-}" ] && LA+=(--llama2c "$I2S_LLAMA2C")
PA=(); [ -n "${I2S_PREV_IMAGE:-${I2S_V04_IMAGE:-}}" ] && PA+=(--prev-image "${I2S_PREV_IMAGE:-$I2S_V04_IMAGE}")
python3 -I tests/llm/run_tests_llm.py --qemu "$PQ" "${PQA[@]}" "${LA[@]}" "${PA[@]}" --out "$R/llm" > "$R/llm.txt" 2>&1 && r=PASS || r=FAIL
note "language model suites, C engine (QEMU $PV)" "$r ($(grep -E '^[0-9]+ of [0-9]+' "$R/llm.txt" | tail -1 | sed 's/ (report.*//'))" "llm/report.md"
# v0.6: the assembly engine, its comparison with the C engine, and the logits bit for bit
python3 -I tests/llm/run_tests_llm.py --engine asm --qemu "$PQ" "${PQA[@]}" "${LA[@]}" --suites boot,functional,security,perf --out "$R/llm-asm" > "$R/llm-asm.txt" 2>&1 && r=PASS || r=FAIL
note "language model suites, assembly engine (QEMU $PV)" "$r ($(grep -E '^[0-9]+ of [0-9]+' "$R/llm-asm.txt" | tail -1 | sed 's/ (report.*//'))" "llm-asm/report.md"
python3 -I tests/llm/run_tests_llm.py --qemu "$PQ" "${PQA[@]}" ${I2S_MODEL:+--model "$I2S_MODEL"} "${PA[@]}" --suites compare,sizes,logits --out "$R/llm-compare" > "$R/llm-compare.txt" 2>&1 && r=PASS || r=FAIL
note "assembly engine against the C engine (QEMU $PV)" "$r ($(grep -E '^[0-9]+ of [0-9]+' "$R/llm-compare.txt" | tail -1 | sed 's/ (report.*//'))" "llm-compare/report.md"
for spec in "${@:2}"; do          # the other QEMUs: boot, functional and security, as for the calculator
  q="$(spec_qemu "$spec")"; v="$(qemu_version "$spec")"
  qa=(); while IFS= read -r a; do [ -n "$a" ] && qa+=(--qemu-arg="$a"); done < <(spec_args "$spec")
  python3 -I tests/llm/run_tests_llm.py --qemu "$q" "${qa[@]}" "${LA[@]}" --suites boot,functional,security --out "$R/llm-qemu-$v" \
    > "$R/llm-qemu-$v.txt" 2>&1 && r=PASS || r=FAIL
  note "language model boot, functional, security (QEMU $v)" "$r ($(grep -E '^[0-9]+ of [0-9]+' "$R/llm-qemu-$v.txt" | tail -1 | sed 's/ (report.*//'))" "llm-qemu-$v/report.md"
  python3 -I tests/llm/run_tests_llm.py --engine asm --qemu "$q" "${qa[@]}" "${LA[@]}" --suites boot,functional,security --out "$R/llm-asm-qemu-$v" \
    > "$R/llm-asm-qemu-$v.txt" 2>&1 && r=PASS || r=FAIL
  note "assembly engine boot, functional, security (QEMU $v)" "$r ($(grep -E '^[0-9]+ of [0-9]+' "$R/llm-asm-qemu-$v.txt" | tail -1 | sed 's/ (report.*//'))" "llm-asm-qemu-$v/report.md"
done
python3 -I tests/llm/run_tests_llm.py --qemu "$PQ" "${PQA[@]}" --mutation > "$R/llm-mutation.txt" 2>&1 && r=PASS || r=FAIL
note "model kernel: weakened kernels caught" "$r ($(tail -1 "$R/llm-mutation.txt"))" "llm-mutation.txt"
WM="$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["perf"]["big"]["working_memory_bytes"])' "$R/llm/results.json" 2>/dev/null || true)"
python3 -I scripts/llm_sizes.py build "${I2S_MODEL:--}" ${WM:+"$WM"} > /dev/null && cp build/out/sizes-llm.md "$R/sizes-llm.md"

# 9. release integrity: the files that will be attached, and the SD card package
{
  set -e
  scripts/make_release.sh build "$R/release-files" | sed 's/^/  /'
  echo "--- sha256sum -c SHA256SUMS"
  (cd "$R/release-files" && sha256sum -c SHA256SUMS)
  echo "--- manifest"
  cat "$R/release-files/manifest.txt"
  echo "--- SD card package, built twice"
  scripts/make_sdcard.sh > /dev/null; a="$(sha256sum build/out/pi3-sdcard-v$VERSION.zip | awk '{print $1}')"
  scripts/make_sdcard.sh > /dev/null; b="$(sha256sum build/out/pi3-sdcard-v$VERSION.zip | awk '{print $1}')"
  echo "build 1: $a"; echo "build 2: $b"; [ "$a" = "$b" ]
  echo "--- SD card package contents"
  unzip -l "build/out/pi3-sdcard-v$VERSION.zip"
  (cd build/out/pi3-sdcard && sha256sum -c SHA256SUMS)
  cmp build/out/pi3-sdcard/system.img build/out/system.img && echo "SD card system.img is the release image"
} > "$R/release.txt" 2>&1 && r=PASS || r=FAIL
rm -rf "$R/release-files"
note "release files, checksums, reproducible SD card zip" "$r" "release.txt"

ended=$(date -u +%s)
{
  echo "# Test results, v$VERSION"
  echo
  echo "Run by \`tests/run_all.sh\` on $(date -u -d @"$started" '+%Y-%m-%d %H:%M UTC'), $((ended - started)) s,"
  echo "source commit $(git rev-parse --short HEAD)$(git diff --quiet HEAD -- . ':!tests/results' ':!docs/security-report.md' ':!docs/resource-report.md' || echo ' with uncommitted changes'),"
  echo "host $(uname -sm), $(grep -m1 'model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2 | sed 's/^ //')."
  echo
  echo "| Suite | Result | Logs |"
  echo "|---|---|---|"
  printf '%s\n' "${results[@]}"
  echo
  echo "system.img SHA-256: \`$(sha256sum build/out/system.img | awk '{print $1}')\`, $(wc -c < build/out/system.img | tr -d ' ') bytes."
  echo
  echo "system-riscv64.img SHA-256: \`$(sha256sum build/out/system-riscv64.img | awk '{print $1}')\`, $(wc -c < build/out/system-riscv64.img | tr -d ' ') bytes."
  echo
  echo "sdcard-h616.img SHA-256: \`$(sha256sum build/out/sdcard-h616.img | awk '{print $1}')\`, $(wc -c < build/out/sdcard-h616.img | tr -d ' ') bytes (BOOT0 $(wc -c < build/out/boot0-h616.bin | tr -d ' ') bytes)."
  echo
  echo "llm-pi3.img SHA-256: \`$(sha256sum build/out/llm-pi3.img | awk '{print $1}')\`, $(wc -c < build/out/llm-pi3.img | tr -d ' ') bytes."
  echo
  echo "llm-asm-pi3.img SHA-256: \`$(sha256sum build/out/llm-asm-pi3.img | awk '{print $1}')\`, $(wc -c < build/out/llm-asm-pi3.img | tr -d ' ') bytes."
} > "$SUM"
echo "summary: $SUM"
! grep -q '| FAIL' "$SUM"
