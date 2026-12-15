# Intent to Silicon

Intent to Silicon asks how far an AI engineering agent can go from a person's stated
intent to software made for one piece of hardware: no general-purpose operating system,
no frameworks, no layers the application does not need. Each release is a complete
computing environment, written in assembly, that anyone can download and run.

This README is the project's single source of information. The website at
<https://jalam1001.github.io/intent-to-silicon/> is built from it on every change, so the
two always say the same thing.

**Current release: v0.3** (2026-12-15). Three targets, all verified in QEMU:

- ARM64, Raspberry Pi 3 Model B: `system.img`, 13,824 bytes, integer calculator.
- RISC-V, Kendryte K230: `system-riscv64.img`, 15,904 bytes, floating-point calculator
  with a full-screen text interface.
- ARM64, Orange Pi Zero 2 (Allwinner H616): an 18,432-byte BOOT0 on `sdcard-h616.img`,
  the same full-screen calculator, on a QEMU machine that this project wrote because
  QEMU had none for this board.

None has been run on a physical board yet. Every result below comes from emulation.

## Run it on Android (Termux)

Install QEMU and download the launcher once:

    pkg install qemu-system-aarch64-headless qemu-system-riscv64-headless curl
    curl -fsSLO https://github.com/Jalam1001/intent-to-silicon/releases/latest/download/run.sh
    bash run.sh

`bash run.sh` asks which computer to start (1 for the Raspberry Pi 3, 2 for the K230,
3 for the Orange Pi Zero 2) and remembers the answer. To choose without the question:

    bash run.sh --target h616
    bash run.sh --target riscv64
    bash run.sh --target arm64

The Orange Pi Zero 2 needs this project's own QEMU machine. Each release carries that
QEMU built for Termux (`qemu-system-aarch64-i2s`, about 31 MB); `run.sh` downloads it,
checks it like every other file and starts it. It uses the libraries of the
`qemu-system-aarch64-headless` package above, so nothing has to be compiled on the phone.

The launcher checks for a newer release, downloads it only when there is one, verifies
every file against the release's SHA-256 checksums, keeps the previous release, works
offline, and keeps itself up to date. `bash run.sh --rollback` goes back one release and
`bash run.sh --list` shows what is installed. Details:
[docs/delivery.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/delivery.md).

Direct downloads for v0.3:
[run.sh](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.3/run.sh),
[sdcard-h616.img](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.3/sdcard-h616.img),
[qemu-system-aarch64-i2s](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.3/qemu-system-aarch64-i2s),
[system-riscv64.img](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.3/system-riscv64.img),
[system.img](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.3/system.img),
[SHA256SUMS](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.3/SHA256SUMS),
[manifest.txt](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.3/manifest.txt).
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

In v0.2 and v0.3 the ARM64 code is unchanged apart from its version string, and it
passes the same tests.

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

## Version 0.3: Orange Pi Zero 2 (Allwinner H616), an AI-written QEMU machine

QEMU had no machine for the Orange Pi Zero 2. Its Allwinner boards are all 32-bit, and
the H616 has four 64-bit Cortex-A53 cores. So v0.3 has two parts: first a new QEMU
machine for the board, then the protected calculator system for it. Both were written by
Claude from the H616 manual, the Linux device tree and U-Boot's boot-image format.
Details: [docs/h616.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/h616.md).

### The QEMU machine

`orangepi-zero2` is a 628-line patch to QEMU 11.1.4 (`qemu/patches/`). It reuses QEMU's
Cortex-A53, GIC-400, 16550 UART, Allwinner SD host and watchdog models, and adds the H616
memory map, SRAM, DRAM, the board, and a boot ROM loader that reads an eGON BOOT0 image
from the SD card at 8 KiB into SRAM at 0x20000, as the real chip does. About 60 other
blocks of the memory map (display, GPU, USB, Ethernet, clocks, pins and more) are
present only as placeholders that read as zero. No Allwinner code or firmware is used.

Known deviations from the board, documented in docs/h616.md: core 0 starts directly in
64-bit mode (the real boot ROM starts in 32-bit mode, and the image carries the stub that
switches, but QEMU cannot run that switch); DRAM works without the controller being set
up (the system does not use DRAM); the clock and pin registers are not modelled, so the
kernel's writes to them are not checked by QEMU.

For Android, the patched QEMU is built with Termux's own package builder and tested in a
Termux container on every change. It is attached to the release as
`qemu-system-aarch64-i2s`.

### The system and the calculator

The same design as before, in ARM64 assembly for the H616: a boot stage that goes from
EL3 to EL1 and parks three cores, a kernel at EL1 with the MMU (no page both writable and
executable), three system calls with pointer checks, a guard page, an integrity check
and a watchdog halt, and the calculator at EL0. The calculator is the v0.2 full-screen
one, ported instruction by instruction: floating point, brackets, `sqrt`, powers,
percentages, `pi`, `e`, `ans`, history, memory (`ms`, `mr`, `m+`, `m-`, `mc`), `clear`,
help and `exit`. Everything runs in the chip's 224 KiB of on-chip SRAM.

### Size and memory

| Part | Bytes |
|---|---:|
| eGON BOOT0 header | 96 |
| Boot stage (EL3 to EL1) | 799 |
| Kernel (EL1) | 8,100 |
| Calculator (EL0), header, code and data | 8,303 |
| Padding (page boundary for W^X, 512-byte sectors) | 1,134 |
| **boot0-h616.bin** | **18,432** |

`sdcard-h616.img` is 65,536 bytes: BOOT0 at 8 KiB, padded because QEMU needs an SD card
image whose size is a power of two. Running, the system uses 92,160 bytes of SRAM and no
DRAM. The QEMU process peaked at about 38 MB on the test machine.

### Verified results (QEMU, not hardware)

Measured with the patched QEMU 11.1.4 on 2026-12-15.

- Orange Pi Zero 2: 113 of 113 checks passed: boot from the SD card through the boot ROM
  model, EL3 to EL1, MMU on, 48 calculations with exact displays, 200 random expressions
  compared with Python, the text interface, 19 error cases, exit with the integrity
  check and the watchdog halt, sizes.
- Security: 25 forbidden attempts by a test application (kernel memory, page tables,
  devices, running data as code, privileged instructions and registers, counters, stack
  overflow) and 14 system call checks. Every attempt was stopped, and the kernel's hash
  was the same after each one.
- 6 of 6 deliberately weakened kernels were caught by the security tests.
- Speed in QEMU: from starting QEMU to the calculator screen about 0.23 s; from Enter to
  the redrawn screen about 3 ms; exit to QEMU closed 0.5 s (the watchdog's shortest
  timeout).
- Regression: the ARM64 Pi 3 image passes its 148 checks and the RISC-V K230 image its
  121; 5 of 5 weakened kernels are caught for each.
- Launcher: 74 of 74 delivery checks, now with the third target, the release's own QEMU
  file and its checksum, and the v0.2 launcher on the phone updating itself to v0.3.
- In a Termux container (aarch64), the release's QEMU starts, and `run.sh` boots the
  Orange Pi image with it and computes.

### Known limitations

- Emulation only. No Orange Pi Zero 2 has been tested, and the QEMU machine is a minimal
  model, not a full one. The image includes the 32-bit start-up stub a real board needs,
  but that path has never run.
- The `qemu-system-aarch64-i2s` file is built for Termux on 64-bit ARM Android only.
  On a computer, build QEMU 11.1.4 with the patch (docs/h616.md).
- No timer interrupt, as in v0.1 and v0.2: an endless loop in the application is not
  stopped.
- One core is used.

## Release history

| Date (UTC) | Release | Images | Notes |
|---|---|---|---|
| 2026-12-14 | v0.1-rc1 | ARM64 13,840 bytes | first release candidate; ran on Android in Termux |
| 2026-12-14 | v0.1-rc2 | ARM64 13,840 bytes | launcher reports a QEMU that cannot start |
| 2026-12-15 | v0.1 | ARM64 13,824 bytes | verification, Pi 3 SD card package, launcher updates itself |
| 2026-12-15 | v0.2 | ARM64 13,824 bytes, RISC-V 15,904 bytes | RISC-V K230 target, floating-point calculator with text interface, launcher for both targets, website |
| 2026-12-15 | v0.3 | ARM64 13,824 bytes, RISC-V 15,904 bytes, H616 BOOT0 18,432 bytes | Orange Pi Zero 2 QEMU machine (new), H616 system and calculator, QEMU for Termux in the release, launcher for three targets |

Per-release details: [CHANGELOG.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/CHANGELOG.md)
and [docs/releases/](https://github.com/Jalam1001/intent-to-silicon/tree/main/docs/releases).

## Build and test (developers)

Needs GNU binutils for aarch64 and riscv64 (`aarch64-linux-gnu-as`, `riscv64-linux-gnu-as`
and their `ld` and `objcopy`), QEMU 11 or newer for the K230 tests, and QEMU 11.1.4 with
`qemu/patches` for the Orange Pi tests (`scripts/ci_qemu.sh PREFIX` builds it).

    ./build.sh                                      # all three targets, into build/out/
    tests/run_all.sh /path/to/qemu-system-aarch64   # every suite, logs in tests/results/v<version>/
    python3 -I tests/k230/run_tests_k230.py --qemu qemu-system-riscv64
    python3 -I tests/k230/run_tests_k230.py --qemu qemu-system-riscv64 --mutation
    k230/verify_assembly.sh                         # all RISC-V target code is assembly
    python3 -I tests/h616/run_tests_h616.py --qemu PREFIX/bin/qemu-system-aarch64
    python3 -I tests/h616/run_tests_h616.py --qemu PREFIX/bin/qemu-system-aarch64 --mutation
    h616/verify_assembly.sh                         # all H616 target code is assembly

Layout: `firmware/`, `kernel/` and `applications/` are the ARM64 target; `k230/` is the
RISC-V target; `h616/` is the Orange Pi Zero 2 target; `qemu/` holds the QEMU machine
patch and the Termux build; `run.sh` is the launcher; `tests/` holds the tests and their results;
`docs/` the documents; `site/` builds the website from this README.

## Documents

- [docs/h616.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/h616.md): the Orange Pi Zero 2 QEMU machine (emulated and missing parts, deviations), the H616 system, sizes, verification
- [docs/k230.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/k230.md): RISC-V K230 architecture, memory map, protection, system calls, measurements
- [docs/architecture.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/architecture.md): ARM64 architecture
- [docs/security.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/security.md) and [docs/security-report.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/security-report.md): ARM64 protections and results
- [docs/resource-report.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/resource-report.md): ARM64 image, memory, timing
- [docs/delivery.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/delivery.md): the launcher, updates, checksums, rollback
- [docs/cost-log.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/cost-log.md): time, plan usage and money spent per stage
- [PRD.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/PRD.md) (v0.1) [docs/prd/v0.2.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/prd/v0.2.md) and [docs/prd/v0.3.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/prd/v0.3.md): the requirements
