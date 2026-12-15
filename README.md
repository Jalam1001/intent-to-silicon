# Intent to Silicon

A complete, minimal computing stack for the Raspberry Pi 3 Model B, written from
scratch in ARM64 assembly and run in QEMU (`raspi3b` machine), including QEMU under
Termux on Android.

The whole system is one 13,824-byte file, `system.img` (v0.1): a 574-byte boot stage, an
8,208-byte kernel and a 1,884-byte calculator, plus a 64-byte application header and
page alignment. Running, it uses 124 KiB of RAM. QEMU loads it directly; no other
firmware is needed.

Status: v0.1, verified in QEMU (test results: `tests/results/v0.1/`). A package for a
physical Raspberry Pi 3 is included but has not been run on a board yet.

## Run it on Android (Termux)

    pkg install qemu-system-aarch64-headless curl
    curl -fsSLO https://github.com/Jalam1001/intent-to-silicon/releases/latest/download/run.sh
    bash run.sh

After that, `bash run.sh` is all you need: it checks for a newer release, downloads and
verifies it only when there is one, keeps the previous one, works offline, and keeps
itself up to date.
`bash run.sh --rollback` goes back one release. See `docs/delivery.md`.

## Layers

1. Virtual hardware: QEMU `raspi3b` (BCM2837, 4x Cortex-A53). No QEMU firmware
   blob is needed; QEMU loads the raw image at 0x80000 itself.
2. Boot code: `firmware/boot.s` parks cores 1-3, drops from EL2 to EL1 and
   sets up the PL011 UART.
3. Kernel: `kernel/` is a small protected kernel: exception vectors, MMU with
   W^X and kernel/user separation, three system calls (read, write, exit),
   application loading, fault handling and a kernel integrity check.
4. Application: `applications/calculator/calc.s`, a signed 64-bit integer
   calculator that runs at EL0 and reaches the UART only through system calls.

`applications/sectest/sectest.s` is a separate security test application that
deliberately attempts forbidden operations.

## Build

Needs GNU binutils for aarch64 (`aarch64-linux-gnu-as`, `-ld`, `-objcopy`):

    ./build.sh

Outputs land in `build/out/` (`system.img`, `sectest.img`, `SHA256SUMS`).

## Run (desktop QEMU)

    qemu-system-aarch64 -M raspi3b -kernel build/out/system.img -nographic -no-reboot

## Physical Raspberry Pi 3 (untested)

    scripts/make_sdcard.sh             # build/out/pi3-sdcard-v<version>.zip, firmware included

See `hardware/README.md` for the SD card, wiring and what differs from QEMU.

## Tests

    tests/run_all.sh QEMU_PATH         # every suite below, logs in tests/results/v<version>/
    scripts/verify_assembly.sh         # all target code is ARM64 assembly
    python3 -I tests/run_tests.py     # boot, functional, security, crash recovery, timing
    tests/mutation_test.sh             # weakened kernels must be caught
    tests/delivery_test.sh             # run.sh update, self-update, corruption, offline, rollback
    python3 -I tests/isolation_evidence.py --out DIR   # privilege levels from QEMU's exception log
    python3 -I tests/verify_resources.py --out DIR     # image bytes, live page tables, timing

## Documents

- `PRD.md`: the requirements
- `docs/architecture.md`: execution sequence, memory map, MMU, exceptions, system calls, why each component exists
- `docs/security.md`: protections, tests and limitations
- `docs/security-report.md`: security verification results, expected against observed
- `docs/resource-report.md`: image composition, runtime memory, timing, instruction counts
- `docs/delivery.md`: run.sh, atomic updates, integrity versus publisher authentication
- `hardware/README.md`: the board, the physical boot chain, the SD card package, QEMU versus hardware
- `docs/cost-log.md`: time and money spent
- `CHANGELOG.md` and `docs/releases/`: what each version added and its size
