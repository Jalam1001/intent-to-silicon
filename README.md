# Intent to Silicon

## From Human Intent to Hardware-Specific Computing

**An open engineering research project by Javed Alam, implemented with Anthropic Claude (Duet).**

[![Intent to Silicon poster: the workflow from intent to generated boot code, kernel and application tested in QEMU; v0.3 results in QEMU (Raspberry Pi 3 ARM64 13,824 bytes, 148 checks; Kendryte K230 RISC-V 15,904 bytes, 121 checks; Orange Pi Zero 2 ARM64 H616 18,432 bytes, 113 checks; physical hardware validation pending); ASM Chat as the complementary project and the vision of distributed intelligence](site/materials/intent-to-silicon-poster.png)](site/materials/intent-to-silicon-poster.png)

**Project website: <https://jalam1001.github.io/intent-to-silicon/>**

What if the software infrastructure of a computer were determined by what a person wanted to accomplish, rather than by the requirements of a general-purpose operating system?

Intent to Silicon investigates this question through AI-assisted engineering. A person specifies an application, its target hardware and its constraints. An AI engineering agent designs, implements and tests a computing environment specifically for that purpose. Instead of beginning with an existing operating system and adding an application, the project begins with the application requirements and generates the infrastructure needed to execute them.

The objective is not to eliminate every abstraction or to replace all existing software with assembly. It is to investigate how much of the conventional computing stack can be removed when the application and hardware are known in advance.

## Experimental Results

The current documented release, v0.7 (December 30, 2026), implements protected calculator environments for three hardware targets across two instruction-set architectures, runs a small language model on the Raspberry Pi 3 without an operating system (with an inference engine written in C and the same engine written by hand in assembly), and runs a chat with real small models from Hugging Face (Qwen2.5 0.5B and Qwen3 0.6B) on the Kendryte K230 without an operating system.

| Target | Architecture | Guest binary | Reported checks passed |
|---|---|---:|---:|
| Raspberry Pi 3 Model B | ARM64 | 14,048 bytes | 159 |
| Kendryte K230 | RISC-V | 16,352 bytes | 129 |
| Orange Pi Zero 2 (H616) | ARM64 | 18,432 bytes | 122 |
| Raspberry Pi 3 Model B, language model, C engine (v0.5) | ARM64 | 26,520 bytes, plus a 61,250,032-byte model file | 68 |
| Raspberry Pi 3 Model B, language model, assembly engine (v0.6) | ARM64 | 26,512 bytes, plus the same model file | 64 |
| Kendryte K230, chat with Qwen2.5 0.5B or Qwen3 0.6B (v0.7) | RISC-V | 50,776 bytes, plus a 640 to 680 MB model file from Hugging Face | 117 |

Each environment includes boot code, a small protected kernel and an application executing at reduced privilege. The Raspberry Pi implementation provides integer arithmetic; the other two provide floating-point calculators with interactive terminal interfaces.

v0.5 (December 30, 2026) adds a fourth image for the Raspberry Pi 3: the same boot code and protected kernel running a small language model (stories15M, 15 million parameters) with no operating system. The program is 26,520 bytes; the model file it reads is 61,250,032 bytes and the model uses 4,713,984 bytes of working memory. In QEMU it writes about 6.5 to 8.6 tokens per second, and its stories are byte for byte those of the llama2.c reference program. See [Version 0.5](#version-05-a-language-model-on-the-bare-metal-stack).

v0.6 (December 30, 2026) adds the same engine written by hand in ARM64 assembly, on the same kernel and with the same model file. It writes exactly the same stories as the C engine, because every value it computes is bit for bit the same; its code is 23% smaller (9,033 against 11,654 bytes) and in QEMU it is 1.6% to 5.5% faster. See [Version 0.6](#version-06-the-engine-in-hand-written-assembly).

v0.7 (December 30, 2026) adds a chat on the K230: the same boot code and protected kernel, with a chat program in place of the calculator, reading the official GGUF files that Qwen publishes on Hugging Face, unchanged. The program is 50,776 bytes; the model file it reads is 675,710,816 bytes (Qwen2.5 0.5B Instruct) or 639,446,688 bytes (Qwen3 0.6B). In QEMU's K230, one core with no vector unit, it writes about one (Qwen3 0.6B) to 1.2 (Qwen2.5 0.5B) tokens per second. See [Version 0.7](#version-07-a-chat-with-small-hugging-face-models-on-the-k230).

These measurements describe guest binaries, not the complete development environment or emulator. The H616 BOOT0 binary is packaged in a 65,536-byte SD-card image. All three targets have been tested in QEMU; physical-board validation remains outstanding. The reported checks provide evidence for the tested behaviors, not a guarantee of comprehensive security or correctness.

The third experiment also demonstrates a broader engineering capability. When an appropriate QEMU machine was unavailable for the Orange Pi Zero 2, Duet extended QEMU using existing components and hardware documentation. The resulting partial board model enabled development and testing of the calculator environment. It is not a complete hardware emulator and does not establish physical compatibility.

[Download releases](https://github.com/Jalam1001/intent-to-silicon/releases) · [Project website](https://jalam1001.github.io/intent-to-silicon/) · [Source repository](https://github.com/Jalam1001/intent-to-silicon)

## Architectural Vision

### Computational Minimalism

Conventional computing platforms support many applications through reusable layers of software. This generality is valuable, but a dedicated device may not need all of those layers. Intent to Silicon explores application-specific alternatives: retain the mechanisms needed for functionality, protection and reliability while avoiding unnecessary infrastructure. Smaller binaries and fewer dependencies are measurable objectives; improvements in energy consumption and physical performance require separate experiments.

### Hardware-Specific Synthesis

AI-assisted engineering changes the economics of developing specialized software. Rather than requiring a human developer to manually implement every hardware-specific component, an agent can generate code, construct tests, investigate failures and revise the implementation under human direction. Assembly is the experimental choice in the present releases, not a requirement for every future system. Higher-level languages and reusable components remain appropriate when they better satisfy the requirements.

### Just-in-Time Application Delivery (JITAD)

The longer-term objective is to generate and deliver an application together with its required runtime infrastructure when needed. Human intent and hardware capabilities become inputs to an engineering process that produces a deployable system. Requirements, implementation, verification and delivery form an iterative workflow, with human approval and documented evidence governing progression. The current releases demonstrate parts of this workflow, not unrestricted automatic synthesis for arbitrary applications or hardware.

```text
Human intent + target hardware + constraints
                     |
                     v
         AI-assisted system design
                     |
                     v
       Boot code + kernel + application
                     |
                     v
         Build, test and evaluate
                     |
          Revise or approve release
                     |
                     v
          Hardware-specific delivery
```

### Affordable AIoT and Personal Computing

A dedicated computing environment can be designed around a narrowly defined task and an inexpensive device. This creates a research opportunity for personal instruments, educational devices, embedded systems and local intelligent assistants. Smartphones can also serve as accessible development and emulation laboratories, as demonstrated by the project's Android/Termux workflow. The goal is to make experimentation and ownership more accessible, while measuring the actual cost, resource requirements and reliability of each implementation.

## Two Complementary Paths Toward Distributed Intelligence

Intent to Silicon is complemented by [ASM Chat](https://jalam1001.github.io/llm-asm-android/) ([source code on GitHub](https://github.com/Jalam1001/llm-asm-android)), an independently developed project by Javed Alam and GrokBot using jpr5's open-source llm.asm inference engine.

ASM Chat approaches computational minimalism from the application side. It executes a small language model locally on an Android phone using an assembly inference engine, avoiding several conventional machine-learning runtime dependencies. Its native implementation still depends on Android and the underlying operating system; its browser implementation uses llama.cpp compiled to WebAssembly.

Intent to Silicon approaches the same problem from the hardware side. It generates the boot stage, protected kernel and application for a specific target, without a general-purpose guest operating system.

The projects suggest a possible convergence: a hardware-specific computing environment that includes a local AI inference engine and model, with only the infrastructure required for its intended task. A future experimental milestone is to boot a small language model directly on an affordable physical board without a general-purpose operating system. This has not been demonstrated by the current Intent to Silicon releases.

The larger objective is distributed intelligence: computational capability residing on independently owned devices rather than depending exclusively on centralized services. This is a complementary architecture, not a claim that cloud computing will become unnecessary. Its intellectual foundation is discussed in [Beyond the Computing Pyramid: The Emerging Age of Distributed Intelligence](https://jalam1001.github.io/bio/articles/beyond-the-computing-pyramid/).

## Open Engineering and Verification

The project publishes its requirements, source code, build procedures, test results, release artifacts and known limitations so that others can examine and reproduce its work. Javed Alam establishes the research direction, specifies requirements and evaluates progress. Anthropic Claude (Duet) performs AI-assisted design, implementation, testing and documentation under his direction. Human oversight and reproducible evidence remain essential.

The technical documentation below records the actual implementations, delivery procedures and experimental evidence. Future improvements should build on that record rather than obscure the distinction between demonstrated results and research objectives.

## Design principles

Every release keeps the same principles: a minimal boot stage, a minimal kernel for this
one application, hardware-enforced privilege separation and memory protection, three
system calls, an unprivileged application, no guest operating system, and all code that
runs on the target written in assembly. Host-side scripts (build, tests, launcher) use
Bash and Python.

## Run it on Android (Termux)

Install QEMU and download the launcher once:

    pkg install qemu-system-aarch64-headless qemu-system-riscv64-headless curl
    curl -fsSLO https://github.com/Jalam1001/intent-to-silicon/releases/latest/download/run.sh
    bash run.sh

`bash run.sh` asks which computer to start (1 for the Raspberry Pi 3, 2 for the K230,
3 for the Orange Pi Zero 2, 4 for the language model on the Raspberry Pi 3 with the C
engine, 5 for the same model with the assembly engine, 6 for the chat on the K230) and
remembers the answer. To choose without the question:

    bash run.sh --target chat
    bash run.sh --target chat --model qwen3-0.6b
    bash run.sh --target asm
    bash run.sh --target llm
    bash run.sh --target h616
    bash run.sh --target riscv64
    bash run.sh --target arm64

The Orange Pi Zero 2 needs this project's own QEMU machine. Each release carries that
QEMU built for Termux (`qemu-system-aarch64-i2s`, about 31 MB); `run.sh` downloads it,
checks it like every other file and starts it. It uses the libraries of the
`qemu-system-aarch64-headless` package above, so nothing has to be compiled on the phone.

The launcher checks for a newer release, downloads it only when there is one, verifies
every file against the release's SHA-256 checksums, keeps the previous release, works
offline, and keeps itself up to date. The language model's 61 MB model file is
downloaded only the first time target 4 or 5 is started, checked the same way and kept for
later releases. The chat's model is downloaded from Hugging Face the first time it is
chosen (about 640 to 680 MB), checked against the SHA-256 in `chat-models.txt` and kept the
same way; a GGUF file of your own can be chosen too. `bash run.sh --rollback` goes back one release and
`bash run.sh --list` shows what is installed. Details:
[docs/delivery.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/delivery.md).

Direct downloads for v0.7:
[chat-k230.img](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.7/chat-k230.img),
[chat-models.txt](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.7/chat-models.txt),
[run.sh](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.7/run.sh),
[llm-asm-pi3.img](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.7/llm-asm-pi3.img),
[llm-pi3.img](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.7/llm-pi3.img),
[stories15M.i2sm](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.7/stories15M.i2sm),
[sdcard-h616.img](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.7/sdcard-h616.img),
[qemu-system-aarch64-i2s](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.7/qemu-system-aarch64-i2s),
[system-riscv64.img](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.7/system-riscv64.img),
[system.img](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.7/system.img),
[SHA256SUMS](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.7/SHA256SUMS),
[manifest.txt](https://github.com/Jalam1001/intent-to-silicon/releases/download/v0.7/manifest.txt).
All releases: <https://github.com/Jalam1001/intent-to-silicon/releases>.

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
passes the same tests. v0.4 adds the kernel timer (see Version 0.4 below).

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
- No timer interrupt in v0.2 and v0.3: an application stuck in an endless loop was not
  stopped. v0.4 adds the timer (see Version 0.4 below).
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
- No timer interrupt in v0.3, as in v0.1 and v0.2: an endless loop in the application
  was not stopped. v0.4 adds the timer.
- One core is used.

## Version 0.4: a kernel timer on all three targets

Until v0.3 the kernel got control back only when the application made a system call or
crashed, so an application stuck in an endless loop held the processor for ever. v0.4
gives each kernel a hardware timer that interrupts the application 100 times a second.
If the application runs for 5 seconds without a system call, the kernel stops it,
reports it, checks that it is itself unchanged and carries on as after a crash. Waiting
for a key press happens inside the kernel and every system call starts a fresh 5-second
budget, so an idle calculator is never stopped. The calculators are unchanged.

| Target | Timer | Interrupt path |
|---|---|---|
| Raspberry Pi 3 (ARM64) | EL1 virtual timer of the ARM generic timer | BCM2836-style local interrupt controller at 0x40000000, core 0 IRQ |
| Kendryte K230 (RISC-V) | supervisor timer of the Sstc extension (`stimecmp`) | delegated by the M-mode boot stage to the S-mode kernel (only this interrupt) |
| Orange Pi Zero 2 (ARM64) | EL1 virtual timer | GIC-400, interrupt 27; the EL3 boot stage makes it non-secure |

The kernel always runs with interrupts masked, so a tick only ever interrupts the
application, which cannot mask interrupts, touch the timer or reach the interrupt
controller. Code: `kernel/timer.s`, `k230/kernel/timer.s`, `h616/kernel/timer.s`.

### Size

| Image | v0.3 | v0.4 | Change |
|---|---:|---:|---|
| `system.img` (Pi 3) | 13,824 | 14,048 | kernel 8,208 to 8,959 bytes; the timer code fills part of a gap before the exception vectors |
| `system-riscv64.img` (K230) | 15,904 | 16,352 | boot stage 612 to 624, kernel 4,232 to 4,680 |
| `boot0-h616.bin` (Orange Pi) | 18,432 | 18,432 | boot stage 799 to 839, kernel 8,100 to 8,762, padding 1,134 to 432 |
| `sdcard-h616.img` (Orange Pi) | 65,536 | 65,536 | the SD card image around BOOT0 |

Memory while running is unchanged: 126,976 bytes (Pi 3), 90,112 bytes (K230) and
92,160 bytes of on-chip SRAM (Orange Pi).

### Verified results (QEMU, not hardware)

- Pi 3 159 of 159 checks (QEMU 11.1.4 and 8.2.2), K230 129 of 129, Orange Pi 122 of 122:
  every v0.3 check kept, plus the timer checks.
- On each target the security application ends with an endless loop; the kernel stopped
  it after 5.0 to 5.1 seconds. QEMU's own exception log on the Pi 3 shows the 500 timer
  interrupts of those 5 seconds, all taken from EL0 to the kernel's vectors.
- New attempts to switch the timer off or reach the interrupt controller are blocked on
  every target; an idle calculator left 7 seconds at its prompt keeps working.
- Weakened kernels caught: Pi 3 7 of 7, K230 7 of 7, Orange Pi 8 of 8.
- Launcher: 74 of 74 delivery checks.

### Known limitations

- Emulation only; the timer set-up has never run on a physical board.
- The 5-second limit is a fixed kernel constant (`RUN_LIMIT_S`).
- The timer only stops a runaway application; it does not share the processor between
  applications.

Details: [docs/releases/v0.4.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/releases/v0.4.md).

## Version 0.5: a language model on the bare-metal stack

v0.5 runs a small language model on this project's boot stage and protected kernel, with
no operating system, in QEMU's Raspberry Pi 3 machine. The model is `stories15M`: 15
million parameters, trained by Andrej Karpathy on the TinyStories data set (MIT licence).
Type the start of a story and it writes the rest. This is the milestone the project page
names: a small language model booted without a general-purpose operating system.

```text
story> /temp 0
story> Once upon a time
Once upon a time, there was a little girl named Lily. She loved to play outside in the
sunshine. One day, she saw a big, red ball in the sky. It was the sun! She thought it
was so pretty. ...
```

That is the real model's output in QEMU at temperature 0, the same text llama2.c's `run.c`
writes ([the whole story](https://github.com/Jalam1001/intent-to-silicon/blob/main/tests/results/v0.5/llm-real-weights-github/stories.txt)).

### Program, model and memory, kept apart

| | Bytes |
|---|---:|
| **`llm-pi3.img`, the program QEMU loads** (boot stage 574, kernel 10,146, model app 11,590, header 64, padding 4,146) | **26,520** |
| `stories15M.i2sm`, the model file loaded beside it at 0x08000000 (weights 60,816,028, tokenizer 433,869, header 128) | 61,250,032 |
| Working memory the model uses while it writes (key/value cache 3,538,944) | 4,713,984 |

The boot stage and the kernel are ARM64 assembly. The model app's engine (`llm/llm.c`)
is freestanding C with no C library, a port of [llama2.c](https://github.com/karpathy/llama2.c)
`run.c`: C was chosen for v0.5 because it was already working and measured; v0.6 adds the
same engine in assembly, compared with it.

### What the kernel adds

Only in `llm-pi3.img` (the calculator images are built from the same sources without it):
the kernel checks the model file before the app starts (magic, sizes, a checksum over all
61 MB), maps it read-only and never executable, gives the app a 64 MiB working area that
is never executable and is zeroed before each start, and allows floating point only for
an app that declares it. The app prints every token through a system call, so the
5-second timer never stops it while it writes. Details:
[docs/llm.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/llm.md).

### Verified results (QEMU, not hardware)

- 62 of 62 language model checks on QEMU 11.1.4 (the Termux version) and 54 of 54 on
  QEMU 8.2.2, with the real weights on GitHub's runners. At temperature 0 the stories are
  byte for byte those of llama2.c's `run.c` on the same model.
- Speed, one emulated core: 6.9 tokens per second with the real weights on GitHub's
  runner (QEMU 8.2.2), 6.5 (QEMU 11.1.4) and 8.6 (QEMU 8.2.2) on the development machine.
  A 256-token story, the model's limit, takes 30 to 40 seconds.
- On Javed's Android phone, in QEMU in Termux (2026-12-30): 4.1 to 4.3 tokens per
  second; a 240-token story took 58 seconds. His words: "Yes it work great".
- 7 new attacks on the model and its working area are blocked, the whole v0.1 to v0.4
  attack suite still passes on this kernel, 7 damaged or missing model files are refused,
  and 6 of 6 deliberately weakened model kernels are caught.
- Version integrity: every earlier check still runs and passes (Pi 3 159, K230 129,
  Orange Pi 122), and the three calculator images differ from v0.4 only in the version
  number.
- Launcher: 89 of 89 delivery checks; in a Termux container, `run.sh --target llm` writes
  a story with Termux's own QEMU.

### Known limitations

- Emulation only (on a PC and on the phone, both in QEMU); one core of four. stories15M knows only simple English stories and
  holds 256 tokens. Pi 3 only for now.

Details: [docs/releases/v0.5.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/releases/v0.5.md).

## Version 0.6: the engine in hand-written assembly

v0.6 rewrites the language model's inference engine, tokenizer, sampler and console by
hand in ARM64 assembly (`llm/llm_asm.s`). The new image runs on the same boot stage and
kernel as v0.5 and reads the same model file. Nothing in it is compiled.

| | C engine (v0.5) | Assembly engine (v0.6) |
|---|---:|---:|
| Model app, code and data | 11,654 bytes | 9,033 bytes |
| Image QEMU loads | 26,520 bytes (`llm-pi3.img`) | 26,512 bytes (`llm-asm-pi3.img`) |
| Working memory | 4,713,984 bytes | 4,714,176 bytes |
| Tokens per second, real weights, GitHub runner, QEMU 8.2.2 | 4.46 | 4.53 |
| Tokens per second, development PC, QEMU 11.1.4 (the Termux version) | 6.18 | 6.52 |

The two engines write the same stories at every setting: the assembly engine does every
floating-point step in the same order and with the same rounding as the C build, so every
value is the same 32-bit number. The tests check all 32,000 output scores of the model
bit for bit at each of 200 steps, and 14 stories (7 settings on two models) byte for byte.
The code is 23% smaller; the images are almost the same size because both are rounded up
to whole 4 KiB pages. Speed changes little because QEMU emulates every floating-point
multiply-add one at a time and both engines do the same ones; the change that could make
the model much faster is using the Pi's other three cores.

`bash run.sh`, choice 5, starts it; choice 4 is still the C engine. Details:
[docs/releases/v0.6.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/releases/v0.6.md),
[docs/llm.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/llm.md#the-assembly-engine-v06).

### Verified results (QEMU, not hardware)

- Assembly engine against the C engine: 34 of 34 with the real weights on GitHub and on
  QEMU 11.1.4 locally (identical stories, identical logits).
- Assembly engine: 42 of 42 (QEMU 8.2.2) and 40 of 40 (QEMU 11.1.4), with its stories at
  temperature 0 byte for byte those of llama2.c's `run.c`; 20 of 20 assembly-only checks.
- Version integrity: the C engine 68 of 68, Pi 3 calculator 159, K230 129, Orange Pi 122,
  every weakened-kernel suite, isolation 56 and resources 11 all pass; the calculator
  images and the C engine's image differ from v0.5 only in the version number.
- Launcher: 99 of 99 delivery checks; in a Termux container, both engines write the same
  story with Termux's own QEMU.
- On Javed's Android phone, in QEMU in Termux (2026-12-30): choices 4 (C engine) and 5
  (assembly engine) both write their stories and stop when the story is complete. His words:
  "So it's done". No physical board.

## Version 0.7: a chat with small Hugging Face models on the K230

v0.7 puts a chat on the bare-metal K230 stack. The boot stage and protected kernel are
the K230 calculator's; the application is a chat program (`k230/chat/`, C with no
library, and a little assembly) that reads the official GGUF model files Qwen publishes
on Hugging Face, unchanged, and runs them at U-mode with no operating system.

| | Qwen2.5 0.5B Instruct | Qwen3 0.6B |
|---|---:|---:|
| Model file (Q8_0, from Hugging Face) | 675,710,816 bytes | 639,446,688 bytes |
| Program QEMU loads (`chat-k230.img`) | 50,776 bytes | 50,776 bytes |
| Working memory, 1,024-token conversation | 23,218,304 bytes | 128,068,416 bytes |
| Reading the question, tokens per second (GitHub runner, QEMU 11.1.4) | 1.58 | 1.28 |
| Writing the answer, tokens per second | 1.15 to 1.17 | 0.92 to 0.96 |

The kernel checks the model file before the chat starts and maps it read-only into the
chat's address space; 256 MiB of working memory is mapped read-write; neither can hold
code that runs. The chat screen is a 40-column box like the K230 calculator: the model's
name and size at the top, You in green, the model in yellow, a status line that shows it
reading the question and then writing the answer with its speed, and the commands `/new`,
`/info`, `/help`, `/temp`, `/long` and `/quit`. Ctrl-A then X always stops QEMU.

`bash run.sh`, choice 6, starts it and asks which model: Qwen2.5 0.5B Instruct, Qwen3 0.6B,
or a GGUF file of your own (Qwen2, Qwen3 or Llama layout, Q8_0, Q4_0 or F16 weights, at
most 1 GB). Details: [docs/chat.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/chat.md),
[docs/releases/v0.7.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/releases/v0.7.md).

### Verified results (QEMU, not hardware)

- Chat (stand-in models with the real Qwen2 tokenizer): 83 of 83 on GitHub and locally,
  QEMU 11.1.4: boot, the screen as drawn, every command, scrolling, typing, context full,
  `/quit`; prompts and answers token for token the host build; tokenizer 46 of 46 against
  llama.cpp's Qwen2 test list; 7 error cases with their messages.
- Security: 7 of 7 attacks on the model file and working memory stopped by the kernel,
  15 of 15 checks of what must still work, the v0.2 security test (33 attacks) passes on
  the chat kernel; 2 of 2 weakened chat kernels caught.
- Real models on GitHub (both files downloaded from Hugging Face and checked): 34 of 34.
  Both answer three questions correctly on the chat screen and in plain mode, bare metal
  equal to the host build token for token; the next-token choice equals llama.cpp's
  (commit 627e27c) at 380 of 384 steps of llama.cpp's own answers.
- Launcher: 120 of 120 delivery checks, 21 of them new for the chat (model menu,
  download and checksum, a changed file refused, own files, offline, older launchers).
- Version integrity: Pi 3 calculator 159 (158 on QEMU 11.1.4), K230 129, Orange Pi 122,
  C story engine 68, assembly engine 42 (40 on QEMU 11.1.4), the two engines against each
  other 34, every weakened-kernel suite (7, 7, 8, 6 caught), isolation 56, resources 10,
  assembly checks 20, 11 and 11; the K230 calculator image differs from v0.6 only in its
  version number.
- On Javed's Android phone, in QEMU in Termux (2026-12-31, 12:29 UTC): `bash run.sh`,
  choice 6, Qwen2.5 0.5B Instruct downloaded and ran on the chat screen. "add 2 plus 2"
  was answered "2 plus 2 is 4." (8 tokens in 23 s, 0.4 tokens per second). His words:
  "Yes, it worked". No physical board.
- Seen on the phone: in that conversation Qwen2.5 answered "tell me a story" with "I'm
  sorry, but I can't assist with that." The same question as a conversation's first
  message gets a story, from llama.cpp and from this engine alike, with this chat's system
  prompt; with Qwen2.5's own default system prompt ("You are Qwen, created by Alibaba
  Cloud...") both refuse. So it is the 0.5B model's behaviour, not a fault in the chat
  template; `/new` before a new request avoids the earlier messages.

### Known limitations

- QEMU only; no K230 board. The engine uses the C908's T-Head instructions and unaligned
  8-byte loads, which QEMU's C908 has; on a board they are untested.
- QEMU's K230 has one core and no vector unit, so the model runs on one core at about one
  token per second. The board's second core and its vector unit are not used.
- Conversations of up to 1,024 tokens; then a new one starts, with a note on the screen.
- K-quant files (Q4_K, Q6_K, ...) are refused with a message. Liquid AI models and a
  browser page are not in v0.7.

## Release history

| Date (UTC) | Release | Images | Notes |
|---|---|---|---|
| 2026-12-14 | v0.1-rc1 | ARM64 13,840 bytes | first release candidate; ran on Android in Termux |
| 2026-12-14 | v0.1-rc2 | ARM64 13,840 bytes | launcher reports a QEMU that cannot start |
| 2026-12-15 | v0.1 | ARM64 13,824 bytes | verification, Pi 3 SD card package, launcher updates itself |
| 2026-12-15 | v0.2 | ARM64 13,824 bytes, RISC-V 15,904 bytes | RISC-V K230 target, floating-point calculator with text interface, launcher for both targets, website |
| 2026-12-15 | v0.3 | ARM64 13,824 bytes, RISC-V 15,904 bytes, H616 BOOT0 18,432 bytes | Orange Pi Zero 2 QEMU machine (new), H616 system and calculator, QEMU for Termux in the release, launcher for three targets |
| 2026-12-29 | v0.4 | ARM64 14,048 bytes, RISC-V 16,352 bytes, H616 BOOT0 18,432 bytes | kernel timer on all three targets: an application that runs 5 s without a system call is stopped |
| 2026-12-30 | v0.5 | as v0.4, plus the Pi 3 language model image 26,520 bytes and its 61,250,032-byte model file | stories15M language model at EL0 on the protected kernel, no operating system |
| 2026-12-30 | v0.6 | as v0.5, plus the assembly language model image 26,512 bytes (same model file) | the engine written by hand in ARM64 assembly, same stories as the C engine |
| 2026-12-30 | v0.7 | as v0.6, plus the K230 chat image 50,776 bytes (models from Hugging Face) | chat with Qwen2.5 0.5B or Qwen3 0.6B on the K230, no operating system |

Per-release details: [CHANGELOG.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/CHANGELOG.md)
and [docs/releases/](https://github.com/Jalam1001/intent-to-silicon/tree/main/docs/releases).

## Build and test (developers)

Needs GNU binutils for aarch64 and riscv64 (`aarch64-linux-gnu-as`, `riscv64-linux-gnu-as`
and their `ld` and `objcopy`), from v0.5 the AArch64 C compiler (`aarch64-linux-gnu-gcc`,
for the model app; `SKIP_LLM=1` skips it), from v0.7 the RISC-V C compiler
(`riscv64-linux-gnu-gcc`, for the chat; `SKIP_CHAT=1` skips it), QEMU 11 or newer for the K230 tests, and QEMU 11.1.4 with
`qemu/patches` for the Orange Pi tests (`scripts/ci_qemu.sh PREFIX` builds it).

    ./build.sh                                      # all three targets, into build/out/
    tests/run_all.sh /path/to/qemu-system-aarch64   # every suite, logs in tests/results/v<version>/
    python3 -I tests/k230/run_tests_k230.py --qemu qemu-system-riscv64
    python3 -I tests/k230/run_tests_k230.py --qemu qemu-system-riscv64 --mutation
    k230/verify_assembly.sh                         # all RISC-V target code is assembly
    python3 -I tests/h616/run_tests_h616.py --qemu PREFIX/bin/qemu-system-aarch64
    python3 -I tests/h616/run_tests_h616.py --qemu PREFIX/bin/qemu-system-aarch64 --mutation
    h616/verify_assembly.sh                         # all H616 target code is assembly
    scripts/fetch_model.sh ~/model                  # stories15M weights (checked) -> ~/model/stories15M.i2sm
    python3 -I tests/llm/run_tests_llm.py --model ~/model/stories15M.i2sm --llama2c PATH-TO-llama2.c
    python3 -I tests/llm/run_tests_llm.py --engine asm --model ~/model/stories15M.i2sm --llama2c PATH-TO-llama2.c
    python3 -I tests/llm/run_tests_llm.py --model ~/model/stories15M.i2sm --suites compare,logits   # both engines
    python3 -I tests/llm/run_tests_llm.py --mutation
    python3 -I tests/k230chat/make_test_models.py ggml-vocab-qwen2.gguf ~/tm   # stand-in chat models
    python3 -I tests/k230chat/run_tests_chat.py --models ~/tm               # the K230 chat (docs/chat.md)
    python3 -I tests/k230chat/run_tests_chat.py --models ~/tm --mutation

Layout: `firmware/`, `kernel/` and `applications/` are the ARM64 target; `llm/` holds the
model app in C (`llm.c`, v0.5) and in assembly (`llm_asm.s`, v0.6); `k230/` is the
RISC-V target (`k230/chat/` the v0.7 chat); `h616/` is the Orange Pi Zero 2 target; `qemu/` holds the QEMU machine
patch and the Termux build; `run.sh` is the launcher; `tests/` holds the tests and their results;
`docs/` the documents; `site/` builds the website from the supplied landing page and
poster in `site/materials/` (README.md is not used for the website).

## Documents

- [docs/chat.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/chat.md): the K230 chat (v0.7): models, screen, memory map, engine, tests
- [docs/llm.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/llm.md): the language model (v0.5 C engine, v0.6 assembly engine), model file format, kernel support, memory map
- [docs/h616.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/h616.md): the Orange Pi Zero 2 QEMU machine (emulated and missing parts, deviations), the H616 system, sizes, verification
- [docs/k230.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/k230.md): RISC-V K230 architecture, memory map, protection, system calls, measurements
- [docs/architecture.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/architecture.md): ARM64 architecture
- [docs/security.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/security.md) and [docs/security-report.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/security-report.md): ARM64 protections and results
- [docs/resource-report.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/resource-report.md): ARM64 image, memory, timing
- [docs/delivery.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/delivery.md): the launcher, updates, checksums, rollback
- [docs/cost-log.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/cost-log.md): time, plan usage and money spent per stage
- [PRD.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/PRD.md) (v0.1) [docs/prd/v0.2.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/prd/v0.2.md) and [docs/prd/v0.3.md](https://github.com/Jalam1001/intent-to-silicon/blob/main/docs/prd/v0.3.md): the requirements
