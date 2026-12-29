#!/usr/bin/env bash
# mutation_test.sh - show that the security tests can fail.
# Builds deliberately weakened kernels in a temporary copy of the source and
# checks that tests/run_tests.py --suites security reports FAIL for each one.
# A security test that never fails proves nothing; this is the evidence that
# ours notice when a protection is removed.
#
# Usage: tests/mutation_test.sh [extra args for run_tests.py, e.g. --qemu PATH]
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# name | file | sed expression
MUTANTS=(
  "kernel data writable from EL0|kernel/mmu.s|s/^\.equ K_RW,    D_PAGE | D_NORMAL | D_ISH | D_AF | D_AP_KRW/.equ K_RW,    D_PAGE | D_NORMAL | D_ISH | D_AF | D_AP_URW/"
  "kernel code readable from EL0|kernel/mmu.s|s/^\.equ K_TEXT,  D_PAGE | D_NORMAL | D_ISH | D_AF | D_AP_KRO/.equ K_TEXT,  D_PAGE | D_NORMAL | D_ISH | D_AF | D_AP_URO/"
  "peripherals open to EL0|kernel/mmu.s|s/^\.equ DEVICE,  D_BLOCK | D_DEVICE | D_AF | D_AP_KRW/.equ DEVICE,  D_BLOCK | D_DEVICE | D_AF | D_AP_URW/"
  "write() skips the buffer check|kernel/exceptions.s|0,/bl      user_range_ok/s//mov     x0, #1/"
  "FP/SIMD not trapped|kernel/kmain.s|s/msr     cpacr_el1, xzr/msr     cpacr_el1, x9/"
  "timer interrupt not routed (v0.4)|kernel/timer.s|s/^    str     w2, \\[x1, #LOCAL_TIMER_CNTL0\\]/    nop/"
  "virtual timer open to EL0, CNTKCTL_EL1.EL0VTEN (v0.4)|kernel/kmain.s|s/msr     cntkctl_el1, xzr  /mov     x9, #(1 << 8)\\n    msr     cntkctl_el1, x9/"
)

pass=0; fail=0
for m in "${MUTANTS[@]}"; do
  IFS='|' read -r name file expr <<<"$m"
  rm -rf "$WORK/src"; mkdir -p "$WORK/src"
  (cd "$ROOT" && tar --exclude=./build --exclude=./.git -cf - .) | tar -xf - -C "$WORK/src"
  before="$(sha256sum "$WORK/src/$file")"
  if [ "$name" = "FP/SIMD not trapped" ]; then
    # allow FP at EL0: CPACR_EL1.FPEN = 0b11
    sed -i 's/msr     cpacr_el1, xzr/mov     x9, #(3 << 20)\n    msr     cpacr_el1, x9/' "$WORK/src/$file"
  else
    sed -i "$expr" "$WORK/src/$file"
  fi
  if [ "$before" = "$(sha256sum "$WORK/src/$file")" ]; then
    echo "[ERROR] mutant '$name' did not change $file"; fail=$((fail+1)); continue
  fi
  if ! (cd "$WORK/src" && ./build.sh >/dev/null 2>&1); then
    echo "[ERROR] mutant '$name' did not build"; fail=$((fail+1)); continue
  fi
  rm -rf "$WORK/out"
  if (cd "$WORK/src" && python3 -I tests/run_tests.py --suites security --out "$WORK/out" "$@" >/dev/null 2>&1); then
    echo "[MISSED] $name: security tests still passed"; fail=$((fail+1))
  elif [ ! -f "$WORK/out/report.md" ]; then
    # the runner itself failed (bad arguments, missing QEMU): not a catch
    echo "[ERROR] $name: the test run did not complete, no report"; fail=$((fail+1))
  else
    caught="$(grep -c '^- \*\*FAIL\*\*' "$WORK/out/report.md")"
    echo "[CAUGHT] $name: $caught security checks failed"; pass=$((pass+1))
  fi
done
echo "$pass of ${#MUTANTS[@]} weakened kernels were caught"
[ "$fail" -eq 0 ]
