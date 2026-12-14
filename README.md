# Intent to Silicon

A complete, minimal computing stack for the Raspberry Pi 3 Model B, written from
scratch in ARM64 assembly and run in QEMU (`raspi3b` machine), including QEMU under
Termux on Android.

Status: work in progress toward v0.1. The system boots in QEMU 8.2 and 11.1.4
(the version Termux ships), turns the MMU on, and runs the calculator at EL0.
The automated test suite, `run.sh` and the first release are still being built.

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

See `PRD.md` for the requirements and `docs/` for design notes and the cost log.
