# Changelog

Each release lists what changed and how big the image QEMU loads is, so growth from
version to version stays visible. Details per release are in `docs/releases/`.

| Release | system.img | Boot stage | Kernel | Application | Notes |
|---|---:|---:|---:|---:|---|
| v0.1 | 13,824 bytes | 574 | 8,208 | 1,884 (calculator) | first release, accepted on Android |
| v0.1-rc2 | 13,840 bytes | 578 | 8,208 | 1,884 (calculator) | run.sh reports a QEMU that cannot start, with a fix hint |
| v0.1-rc1 | 13,840 bytes | 578 | 8,208 | 1,884 (calculator) | first release candidate, for testing on Android |

## v0.1 (2026-12-14)

First release. Same system as v0.1-rc2 with the final version string ("0.1"), so the
image is 16 bytes smaller: 13,824 bytes. Accepted on Android in Termux: the release
candidate booted in QEMU's raspi3b machine and the calculator gave correct results
(`tests/results/v0.1-rc1/android.md`).

## v0.1-rc2 (2026-12-14)

- run.sh: the first Android test stopped with "qemu-system-aarch64 has no raspi3b
  machine". The real cause was that QEMU could not start at all: Termux could not load
  a shared library (`libssl.so.4`, needed by `libspice-server.so`), a sign of packages
  out of step after a partial upgrade. run.sh now runs `qemu-system-aarch64 --version`
  first; if QEMU fails to start, it prints QEMU's own error and, in Termux, suggests
  `pkg upgrade`.
- run.sh: the raspi3b check no longer pipes into `grep -q` under `set -o pipefail`,
  which could also give a false "no raspi3b" when grep stops reading early.
- Two new delivery checks (29 in total): a QEMU that fails to start, and a QEMU that
  keeps writing after the raspi3b line. Both fail with rc1's run.sh.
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
