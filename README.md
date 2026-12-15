# Intent to Silicon

Intent to Silicon asks how far an AI engineering agent can go from a person's stated
intent to software made for one piece of hardware: no general-purpose operating system,
no frameworks, no layers the application does not need. Each release is a complete
computing environment, written in assembly, that anyone can download and run.

This README is the project's single source of information. The website at
<https://jalam1001.github.io/intent-to-silicon/> is built from it on every change, so the
two always say the same thing.

**Current release: v0.2** (2026-12-15). Two targets, both verified in QEMU:

- ARM64, Raspberry Pi 3 Model B: `system.img`, 13,824 bytes, integer calculator.
- RISC-V, Kendryte K230: `system-riscv64.img`, 15,904 bytes, floating-point calculator
  with a full-screen text interface.

Neither has been run on a physical board yet. Every result below comes from emulation.

## Run it on Android (Termux)

Install QEMU for the target you want (or both) and download the launcher once:

    pkg install qemu-system-aarch64-headless qemu-system-riscv64-headless curl
    curl -fsSLO https://github.com/Jalam1001/intent-to-silicon/releases/latest/download/run.sh
    bash run.sh

`bash run.sh` asks which computer to start (1 for ARM64, 2 for RISC-V) and remembers the
answer. To choose without the question:

    bash run.sh --target riscv64
    bash run.sh --target arm64

The launcher checks for a newer release, downloads it only when there is one, verifies
every file against the release's SHA-256 checksums, keeps the previous release, works
offline, and keeps itself up to date. `bash run.sh --rollback` goes back one release and
`bash run.sh --list` shows what is installed. Details:
[docs/delivery.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/delivery.md).

Direct downloads for v0.2:
[run.sh](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.2/run.sh),
[system-riscv64.img](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.2/system-riscv64.img),
[system.img](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.2/system.img),
[SHA256SUMS](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.2/SHA256SUMS),
[manifest.txt](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.2/manifest.txt).
All releases: <https://github.com/Jalam1001/intent-to-silicon/releases>.

## Vision

- **Human intent.** A person states what they want in plain words: the application, the
  hardware, the constraints. Each release starts from such a requirements document,
  kept in the repository.
- **AI engineering.** An AI agent (Claude) does the engineering: chooses the design,
  writes the code, builds and tests it, documents it and prepares the release. The person
  decides; the agent does the work and reports what it verified and what it could not.
- **Hardware-specific software generation.** Instead of fitting an application onto a
  general-purpose operating system, the agent generates only what this application needs
  on this hardware: a boot stage, a small kernel that protects itself, and the application.
- **JITAD, Just-in-Time Application Delivery.** The long-term goal: the application's
  requirements and the hardware's capabilities decide the software infrastructure, which
  is generated when it is needed instead of being carried around in advance. Put the
  application on the device and it starts.

Every release keeps the same principles: a minimal boot stage, a minimal kernel for this
one application, hardware-enforced privilege separation and memory protection, three
system calls, an unprivileged application, no guest operating system, and all code that
runs on the target written in assembly. Host-side scripts (build, tests, launcher) use
Bash and Python.

## Version 0.1: ARM64 proof of concept (Raspberry Pi 3 Model B)

Target: Raspberry Pi 3 Model B (Broadcom BCM2837, four ARM Cortex-A53 cores), emulated by
QEMU's `raspi3b` machine. QEMU loads the raw image at address 0x80000 itself; no Raspberry
Pi firmware is needed in QEMU.

- **Boot stage** (`firmware/boot.s`, 574 bytes): parks cores 1 to 3, moves the CPU from
  exception level 2 to 1 and sets up the PL011 UART.
- **Protected kernel** (`kernel/`, 8,208 bytes): exception vectors, MMU with
  write-or-execute pages and kernel/user separation, three system calls (read, write,
  exit), application loading, fault handling, restart after a crash, and a check that the
  kernel's own code is unchanged.
- **Calculator** (`applications/calculator/calc.s`, 1,884 bytes): signed 64-bit integer
  arithmetic, running at EL0 and reaching the UART only through system calls.
- **System image**: 13,840 bytes in v0.1-rc1 and v0.1-rc2, 13,824 bytes in v0.1 (only the
  version string got shorter). Running, the system uses 126,976 bytes of RAM in mapped
  pages.
- **Android result**: on 2026-12-14 the v0.1-rc1 image ran in QEMU 11.1.4 under Termux on
  Javed's Android phone: `2+2` gave 4, `2*3` gave 6, `3/2` gave 1, and `2x3` was rejected.
- **Verification**: 148 boot, functional, security and timing checks; 5 of 5 deliberately
  weakened kernels caught; isolation checks read from QEMU's own exception log; resource
  and delivery tests. Results: `tests/results/v0.1/`.
- **Physical board**: an SD card package with the official Pi firmware
  (`pi3-sdcard-v0.1.zip`, attached to the v0.1 release) is prepared but has not been run on
  a board. See [hardware/README.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/hardware/README.md).

In v0.2 the ARM64 code is unchanged apart from its version string, and it passes the same
tests (see Verified results below).

## Version 0.2: RISC-V interactive calculator (Kendryte K230)

### The hardware and what QEMU emulates

The Kendryte K230 (Canaan) has two 64-bit RISC-V cores (XuanTie C908) and a neural
processing unit. QEMU 11.1's `k230` machine emulates one C908 core (RV64GC: integer,
multiply, atomics, single and double floating point, compressed instructions; machine,
supervisor and user modes; Sv39 virtual memory; physical memory protection), the CLINT
timer, the PLIC interrupt controller, two watchdogs and five 16550 UARTs, with at least
2 GiB of RAM at address 0. It does not emulate the vector unit or the AI accelerator, so
v0.2 uses neither. Reference: <https://www.qemu.org/docs/master/system/riscv/k230.html>.

QEMU starts the image with `-bios`: the raw file is loaded at address 0 and the core
starts there in machine mode. No OpenSBI, U-Boot or device tree is used.

    qemu-system-riscv64 -M k230 -bios system-riscv64.img -nographic -no-reboot

### Implementation

All code that runs on the K230 is RISC-V assembly, in `k230/`.

- **Boot stage** (`k230/firmware/boot.s`, 612 bytes, machine mode): sets up UART0,
  programs physical memory protection so that supervisor and user code cannot touch the
  boot stage's page, can use only the first 2 MiB of RAM and only UART0 among the devices,
  hands traps to the kernel, and switches to supervisor mode. Afterwards it handles one
  request from the kernel: shut down, which it does through the watchdog so that QEMU
  exits.
- **Kernel** (`k230/kernel/`, 4,232 bytes, supervisor mode): Sv39 page tables built at
  boot (kernel code read-only and executable, kernel data read-write and never
  executable, application pages user-only), trap handling, three system calls (read,
  write, exit), checks on every pointer and length an application passes, a guard page
  under the application's stack, restart of the application after a crash, a check that
  its own code is unchanged (a hash at start and at exit), and a self-test that physical
  memory protection really blocks it.
- **Calculator** (`k230/applications/calculator/`, 7,576 bytes with its header and data,
  user mode): reaches the terminal only through the read and write system calls.

The kernel starts at 0x1000, in its own page, instead of right after the boot stage. This
costs 3,484 bytes of padding but makes boot about 100 times faster in QEMU, because QEMU
cannot cache translated code for a page that is split between two protection regions.
Details: [docs/k230.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/k230.md).

### The calculator and its text interface

A full-screen interface drawn with ANSI escape sequences in a 40-column box: title, a
display with the expression and result, the last six calculations, the memory value,
and a key line. It works in any terminal, including Termux.

- Arithmetic: `+ - * /`, brackets, unary minus, double-precision floating point, results
  shown to 12 significant digits.
- Functions: `sqrt(x)`, powers with `^` (whole and fractional exponents), percentages
  (`50%` is 0.5; `200+10%` is 220 and `200-10%` is 180), `ans` for the last result.
- Memory: `ms` stores the result, `mr` recalls it, `m+` and `m-` add and subtract, `mc`
  clears it.
- Keys: Enter calculates, Backspace deletes, the up arrow recalls the last line, Ctrl-U or
  Esc clears the line, Ctrl-L redraws; a line that starts with an operator continues
  from the last result.
- Commands: `help` (or `?`), `clear` (or `c`) clears the display and history, `ac` also
  clears memory, `exit` (or `quit`, `q`) ends the calculator.
- Errors appear in the display and the calculator carries on: syntax errors and unknown
  words with the character position, bracket mismatch, division by zero, square root of
  a negative number, results too large, negative base with a fractional exponent, and
  numbers out of range.

### Size and memory

| Part | Bytes |
|---|---:|
| Boot stage (machine mode) | 612 |
| Padding to the end of the boot stage's 4 KiB page | 3,484 |
| Kernel (supervisor mode) | 4,232 |
| Calculator (user mode), header, code and data | 7,576 |
| **system-riscv64.img** | **15,904** |

Running, the system uses 90,112 bytes of guest RAM: the image (16 KiB in pages), the
kernel's data, page tables and stack (45,056 bytes), and the calculator's code, data and
stack pages. QEMU insists that the K230's 2 GiB of RAM is configured, but only uses host
memory for pages the guest touches; the whole QEMU process peaked at about 37 MB on the
test machine.

### Verified results (QEMU, not hardware)

Measured with QEMU 11.1.4, the version Termux ships, on 2026-12-15. Full reports:
[tests/results/v0.2/](https://github.com/Jalam1001/intent-to-silicon/tree/main/tests/results/v0.2).

- RISC-V K230: 121 of 121 checks passed: boot and kernel start, 48 calculations with
  exact displays, 200 random expressions compared with Python, the text interface, 19
  error cases, application exit and kernel integrity, sizes and memory.
- Security: a separate test application (`k230/applications/sectest/`) made 30 forbidden
  attempts (reading or writing kernel memory, running data or stack as code, privileged
  instructions and registers, device access, stack overflow) and 16 malformed system
  calls. Every attempt was stopped by the hardware or the kernel; the kernel restarted
  the application each time and its own code was unchanged at the end.
- 5 of 5 deliberately weakened RISC-V kernels (writable kernel code, executable data, no
  pointer checks, counters open to the application, physical memory protection open)
  were caught by the security tests.
- Speed in QEMU: from reset to the calculator about 4 ms of guest time; from starting
  QEMU to the screen about 0.2 s; from Enter to the redrawn screen about 3 ms.
- ARM64 regression: the v0.2 ARM64 image passes all 148 v0.1 checks, 5 of 5 weakened
  kernels are caught, and the isolation and resource checks pass.
- Launcher: 58 of 58 delivery checks: both targets, the menu, checksum failures, damaged
  installs repaired, offline use, rollback, and the v0.1 launcher updating itself to v0.2.

### Known limitations

- Emulation only. No K230 or Pi 3 board has been tested.
- No timer interrupt: an application stuck in an endless loop is not stopped. The
  calculator has no unbounded loops, but the kernel does not enforce this.
- Exiting takes about 2 seconds, because the system halts through the watchdog's shortest
  timeout (QEMU's k230 machine has no other power-off device).
- One core is used; the K230's second core, vector unit and AI accelerator are not.
- Results are rounded to 12 significant digits for display; very large and very small
  results are shown in scientific form.
- A physical K230 boots from its boot ROM and SD card, not QEMU's `-bios` loading; that
  path is not part of v0.2.

## Future research track: Allwinner H616 (Orange Pi Zero 2)

Planned, not started. The Orange Pi Zero 2 uses the Allwinner H616 (four Cortex-A53
cores). QEMU has no H616 board, and its existing Allwinner machines are all 32-bit. The
experiment is to first write the missing QEMU board implementation (CPU cluster, memory
map, UART, interrupt controller, timers) and only then generate the application
environment for it, the same way as for the Pi 3 and the K230. No Allwinner code is part
of v0.2.

## Release history

| Date (UTC) | Release | Images | Notes |
|---|---|---|---|
| 2026-12-14 | v0.1-rc1 | ARM64 13,840 bytes | first release candidate; ran on Android in Termux |
| 2026-12-14 | v0.1-rc2 | ARM64 13,840 bytes | launcher reports a QEMU that cannot start |
| 2026-12-15 | v0.1 | ARM64 13,824 bytes | verification, Pi 3 SD card package, launcher updates itself |
| 2026-12-15 | v0.2 | ARM64 13,824 bytes, RISC-V 15,904 bytes | RISC-V K230 target, floating-point calculator with text interface, launcher for both targets, website |

Per-release details: [CHANGELOG.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/CHANGELOG.md)
and [docs/releases/](https://github.com/Jalam1001/intent-to-silicon/tree/main/docs/releases).

## Build and test (developers)

Needs GNU binutils for aarch64 and riscv64 (`aarch64-linux-gnu-as`, `riscv64-linux-gnu-as`
and their `ld` and `objcopy`), and QEMU 11 or newer for the K230 tests.

    ./build.sh                                      # both targets, into build/out/
    tests/run_all.sh /path/to/qemu-system-aarch64   # every suite, logs in tests/results/v<version>/
    python3 -I tests/k230/run_tests_k230.py --qemu qemu-system-riscv64
    python3 -I tests/k230/run_tests_k230.py --qemu qemu-system-riscv64 --mutation
    k230/verify_assembly.sh                         # all RISC-V target code is assembly

Layout: `firmware/`, `kernel/` and `applications/` are the ARM64 target; `k230/` is the
RISC-V target; `run.sh` is the launcher; `tests/` holds the tests and their results;
`docs/` the documents; `site/` builds the website from this README.

## Documents

- [docs/k230.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/k230.md): RISC-V K230 architecture, memory map, protection, system calls, measurements
- [docs/architecture.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/architecture.md): ARM64 architecture
- [docs/security.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/security.md) and [docs/security-report.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/security-report.md): ARM64 protections and results
- [docs/resource-report.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/resource-report.md): ARM64 image, memory, timing
- [docs/delivery.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/delivery.md): the launcher, updates, checksums, rollback
- [docs/cost-log.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/cost-log.md): time, plan usage and money spent per stage
- [PRD.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/PRD.md) (v0.1) and [docs/prd/v0.2.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/prd/v0.2.md): the requirements as written
