# Architecture

Design rule (from Javed, 2026-12-14): stay as close to bare metal as possible and
make the system as small as the application allows, so one image can be dropped on a
device and run. Every kernel feature below exists because the calculator, security or
the hardware needs it, and the whole system is one file, `system.img`.

## The four layers

| Layer | What | Where | Written in |
|---|---|---|---|
| 1. Virtual hardware | QEMU `raspi3b`: BCM2837, 4x Cortex-A53, 1 GiB RAM, PL011 UART | QEMU | (QEMU) |
| 2. Boot stage | Park cores 1-3, leave EL2 for EL1, set up the UART, jump to the kernel | `firmware/boot.s` | ARM64 assembly |
| 3. Kernel | Vectors, MMU, system calls, loader, fault handling, integrity check | `kernel/*.s` | ARM64 assembly |
| 4. Application | Calculator at EL0 | `applications/calculator/calc.s` | ARM64 assembly |

No third-party firmware is used under QEMU: `qemu-system-aarch64 -M raspi3b -kernel system.img`
loads the raw image at 0x80000, holds cores 1-3 in a spin loop and starts core 0 at EL2,
which is what the Raspberry Pi's own firmware does on real hardware. On a real board the
closed Raspberry Pi firmware would do that step (see `hardware/README.md`).

## Boot sequence

1. QEMU (or the Pi firmware) loads `system.img` at 0x80000 and starts core 0 at EL2.
2. `boot.s` parks any core whose MPIDR is not 0, then configures EL2 so EL1 runs in
   AArch64 with no traps to EL2, sets SCTLR_EL1 to a known value (MMU off) and drops to EL1.
3. At EL1 it sets the kernel stack, zeroes the kernel's variables, stack and page-table
   area, sets up the PL011 UART (GPIO14/15, 115200 8N1 from a 48 MHz clock) and prints
   "Firmware initialized".
4. `kernel_main` installs the exception vectors, disables FP/SIMD and EL0 timer access,
   validates the embedded application header, builds the page tables, turns the MMU on
   and records a hash of its own code, read-only data and page tables.
5. The loader copies the application into the user region and enters it at EL0 with `eret`.

## Memory map (identity mapped, 4 KiB pages)

| Address | Contents | EL1 | EL0 |
|---|---|---|---|
| 0x00000000-0x0007FFFF | unmapped | - | - |
| 0x00080000- | kernel code | read, execute | none |
| after code, to 0x000FFFFF | kernel read-only data (includes the app image) | read | none |
| 0x00100000-0x001DFFFF | kernel variables (canary first) | read, write | none |
| 0x001E0000 | kernel stack guard page | unmapped | unmapped |
| 0x001E1000-0x001E4FFF | kernel stack, 16 KiB | read, write | none |
| 0x001F0000-0x001F3FFF | page tables | read only | none |
| 0x00200000- | application code | read | read, execute |
| next page | application data and bss | read, write | read, write |
| 0x003EF000 | user stack guard page | unmapped | unmapped |
| 0x003F0000-0x003FFFFF | user stack, 64 KiB | read, write | read, write |
| 0x00400000-0x005FFFFF | kernel-only alias of the user region, used by the loader | read, write | none |
| 0x3F000000-0x3FFFFFFF | peripherals (UART, GPIO, power manager) | device memory | none |

SCTLR_EL1.WXN is set, so no page is both writable and executable at either level.
The kernel never executes user pages (PXN on every user page).

## System calls

Three, numbered as in Linux on AArch64 so the calling convention is familiar
(`x8` = number, `x0`-`x2` = arguments, `svc #0`, result in `x0`):

| Call | Number | Why it exists |
|---|---|---|
| `read(fd, buf, len)` | 63 | the calculator reads a line from the console (fd 0) |
| `write(fd, buf, len)` | 64 | the calculator prints results (fd 1 or 2) |
| `exit(status)` | 93 | the calculator ends; the kernel checks itself and halts |

Anything else returns `-ENOSYS` (-38). Buffers must lie wholly inside one user segment
with the right access, otherwise `-EFAULT` (-14); bad descriptors give `-EBADF` (-9).
The kernel copies user data with `LDTRB`/`STTRB`, which apply EL0 permissions, as a
second line of defence behind the range check.

The console line discipline lives in `read`: it echoes, handles backspace, Ctrl-C
(cancel the line) and Ctrl-D (end of input at the start of a line).

## Kernel components and their justification

| Component | File | Required by |
|---|---|---|
| UART driver (init, put, get, flush) | `kernel/uart.s` | the calculator's only I/O is the serial console |
| Exception vectors, frame save/restore | `kernel/exceptions.s` | EL0 can enter the kernel only through them: system calls and faults |
| System call dispatch, read/write/exit | `kernel/exceptions.s` | the calculator's authorized interface to the hardware |
| User buffer validation | `kernel/exceptions.s` | stops an app from making the kernel read or write memory for it |
| Fault reporting and app termination | `kernel/exceptions.s`, `kernel/kmain.s` | a faulting app must not take the system down |
| Page tables and MMU enable | `kernel/mmu.s` | hardware-enforced kernel/user separation and W^X |
| Application loader and header check | `kernel/kmain.s` | load the app into its own memory, refuse a malformed image |
| Restart after a fault (app flag) | `kernel/kmain.s` | the system keeps running after an app crash; capped at 64 per boot |
| Kernel integrity check | `kernel/kmain.s` | evidence after every app exit or fault that the kernel is unchanged |
| Halt | `kernel/kmain.s` | stops the board (QEMU exits) when the app exits normally |

Not included, on purpose: interrupts and timers, scheduling, multiple cores, networking,
storage, filesystems, dynamic memory allocation, device tree parsing.

## Application image format

Each application starts with a 64-byte header (`applications/lib/app.inc`): magic
`I2SAPP01`, entry point, size of the code segment, file and memory size of the data
segment, flags (bit 0: restart after a fault) and a 16-byte name. The kernel checks the
header before the MMU is on and maps the segments from it. The application is embedded
in the kernel image at build time; there is no filesystem to load it from.

## Calculator

Input: `<integer> <operator> <integer>`, with optional spaces, where the operator is one of
`+ - * /` and each integer may carry one `+` or `-` sign attached to its digits.
Commands: `help`, `exit` (or `quit`).

- Integers are signed 64-bit: -9223372036854775808 to 9223372036854775807.
  A number outside that range is reported as out of range, not wrapped.
- Overflow of `+`, `-`, `*` and the one overflowing division (MIN / -1) is reported.
- Division truncates toward zero (7 / 2 = 3, -7 / 2 = -3, 7 / -2 = -3); division by zero
  is reported.
- Lines longer than 127 characters are rejected as a whole.
