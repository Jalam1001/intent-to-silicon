# Intent to Silicon

A complete, minimal computing stack for the Raspberry Pi 3 Model B, written from
scratch in ARM64 assembly and run in QEMU (`raspi3b` machine), including QEMU under
Termux on Android.

The whole system is one 13,840-byte file, `system.img` (v0.1-rc2): a 578-byte boot stage, an
8,208-byte kernel and a 1,884-byte calculator, plus page alignment. QEMU loads it
directly; no other firmware is needed.

Status: v0.1-rc2, a release candidate for testing on Android. v0.1 is tagged after
that test. Test results: `tests/results/v0.1-rc2/`.

## Run it on Android (Termux)

    pkg install qemu-system-aarch64-headless curl
    curl -fsSLO https://github.com/Jalam1001/intent-to-silicon/releases/latest/download/run.sh
    bash run.sh

After that, `bash run.sh` is all you need: it checks for a newer release, downloads and
verifies it only when there is one, keeps the previous one, and works offline.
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

## Tests

    python3 -I tests/run_tests.py     # boot, functional, security, crash recovery, timing
    tests/mutation_test.sh             # weakened kernels must be caught
    tests/delivery_test.sh             # run.sh update, corruption, interruption, offline, rollback

## Documents

- `PRD.md`: the requirements
- `docs/architecture.md`: layers, memory map, system calls, why each kernel part exists
- `docs/security.md`: protections, tests and limitations
- `docs/delivery.md`: run.sh, atomic updates, integrity versus publisher authentication
- `hardware/README.md`: the board, its price, and what a real SD card would need
- `docs/cost-log.md`: time and money spent
- `CHANGELOG.md` and `docs/releases/`: what each version added and its size
