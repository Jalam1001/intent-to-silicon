# Changelog

Each release lists what changed and how big the image QEMU loads is, so growth from
version to version stays visible. Details per release are in `docs/releases/`.

| Release | system.img | Boot stage | Kernel | Application | Notes |
|---|---:|---:|---:|---:|---|
| v0.1-rc1 | 13,824 bytes | 574 | 8,208 | 1,884 (calculator) | first release candidate, for testing on Android |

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
