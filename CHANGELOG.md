# Changelog

Each release lists what changed and how big the image QEMU loads is, so growth from
version to version stays visible. Details per release are in `docs/releases/`.

| Release | system.img | Boot stage | Kernel | Application | Notes |
|---|---:|---:|---:|---:|---|
| v0.1-rc2 | 13,840 bytes | 578 | 8,208 | 1,884 (calculator) | fixes run.sh stopping on Android with a false "no raspi3b" |
| v0.1-rc1 | 13,840 bytes | 578 | 8,208 | 1,884 (calculator) | first release candidate, for testing on Android |

## v0.1-rc2 (2026-12-14)

- run.sh: the QEMU machine check could report "no raspi3b machine" even when QEMU has
  it. With `set -o pipefail`, `qemu -machine help | grep -q raspi3b` fails if grep
  stops reading before QEMU finishes writing. This stopped the first test on Android.
  run.sh now reads the whole list first, and on a real failure prints the start of
  QEMU's machine list.
- New delivery check (28 in total) that reproduces the problem with a QEMU that keeps
  writing after the raspi3b line; it fails on rc1's run.sh and passes on rc2's.
- tests/mutation_test.sh no longer counts a test run that failed to start as a catch.
- No change to the boot stage, kernel or calculator; the image is the same size.

## v0.1-rc1 (2026-12-14)

First complete stack for the Raspberry Pi 3 Model B in QEMU (`raspi3b`), all in ARM64
assembly:

- Boot stage: parks cores 1-3, EL2 to EL1, PL011 UART at 115200.
- Kernel: exception vectors, MMU with kernel/user separation and W^X, kernel-only
  peripherals, system calls read/write/exit, application loader, fault containment with
  restart, kernel integrity check, halt.
- Calculator at EL0: signed 64-bit + - * /, overflow and division-by-zero reporting,
  input validation, line editing.
- Security test application (25 forbidden operations, 14 hostile system calls).
- run.sh for Termux: update check, SHA-256 verification, atomic install, offline use,
  rollback.
