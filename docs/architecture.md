# Architecture

Design rule (from Javed, 2026-12-14): stay as close to bare metal as possible and
make the system as small as the application allows, so one image can be dropped on a
device and run. Every kernel feature below exists because the calculator, security or
the hardware needs it, and the whole system is one file, `system.img`.

This document describes v0.1 as built from this repository. Each claim about the
running system is backed by a test named in the last section; the register values are
copied from the source files named beside them.

## The four layers

| Layer | What | Where | Written in |
|---|---|---|---|
| 1. Virtual hardware | QEMU `raspi3b`: BCM2837, 4x Cortex-A53, 1 GiB RAM, PL011 UART | QEMU | (QEMU) |
| 2. Boot stage | Park cores 1-3, leave EL2 for EL1, set up the UART, jump to the kernel | `firmware/boot.s` | ARM64 assembly |
| 3. Kernel | Vectors, MMU, system calls, loader, fault handling, integrity check | `kernel/*.s` | ARM64 assembly |
| 4. Application | Calculator at EL0 | `applications/calculator/calc.s`, `applications/lib/ulib.s` | ARM64 assembly |

No third-party firmware is used under QEMU: `qemu-system-aarch64 -M raspi3b -kernel system.img`
loads the raw image at 0x80000, holds cores 1-3 in a spin loop and starts core 0 at EL2,
which is what the Raspberry Pi's own firmware does on real hardware. On a real board the
closed Raspberry Pi firmware does that step (see `hardware/README.md`).

All target-side code written for this project is ARM64 assembly; `scripts/verify_assembly.sh`
checks this mechanically (see "Verification" below). The only tools used to build it are
the GNU assembler, linker and objcopy (`build.sh`).

## Execution sequence, power-on to halt

1. **Load.** QEMU (or the Pi firmware) copies `system.img` to physical 0x80000 and starts
   core 0 at EL2 with the MMU off. Cores 1-3 wait on the spin table and are never released.
2. **Core check** (`boot.s`, `_start`). Any core whose `MPIDR_EL1.Aff0` is not 0 sleeps in
   a `wfe` loop forever. This is a safety net: under QEMU and on the Pi only core 0 arrives.
3. **Leave EL3, if started there** (not the case under QEMU or with the default Pi stub):
   `SCR_EL3 = 0x5B1` (non-secure, EL2 enabled, AArch64 below, SMC disabled), `SPSR_EL3 = 0x3C9`
   (EL2h, interrupts masked), `eret`.
4. **Leave EL2.** `HCR_EL2 = 1<<31` (EL1 is AArch64, nothing else virtualized or trapped),
   `CNTHCTL_EL2 |= 3` and `CNTVOFF_EL2 = 0` (EL1 could use the counters; nothing does yet),
   `CPTR_EL2 = 0x33FF` and `HSTR_EL2 = 0` (no traps to EL2), `VPIDR/VMPIDR_EL2` copied from
   the real IDs, `SCTLR_EL1 = 0x30D00800` (MMU and caches off, RES1 bits), `SPSR_EL2 = 0x3C5`
   (EL1h, D/A/I/F masked), `eret` to EL1.
5. **EL1 early setup.** `SCTLR_EL1` is written again (for a start at EL1), `SP` is set to the
   top of the kernel stack, and three regions are zeroed: kernel variables (.bss), the
   kernel stack and the page-table area.
6. **Console.** `uart_init` sets GPIO14/15 to ALT0 with no pull-up or pull-down, programs the
   PL011 for 115200 8N1 from its 48 MHz clock (IBRD 26, FBRD 3), masks all UART interrupts
   (it is polled) and enables TX and RX. The boot stage prints its banner and the levels it
   entered and switched to.
7. **Kernel entry** (`kmain.s`, `kernel_main`). `VBAR_EL1 = vectors` (0x80800),
   `CPACR_EL1 = 0` (FP/SIMD trapped at EL0 and EL1), `CNTKCTL_EL1 = 0` (no EL0 access to
   timers or counters), `MDSCR_EL1 = 0`.
8. **Application header check** (`app_validate`, MMU still off): magic `I2SAPP01`, segment
   sizes page-aligned and within the user region below the stack, file size not above
   memory size, the embedded image long enough for both segments, entry point inside the
   code segment and 4-byte aligned. A bad
   header prints an error and halts.
9. **Page tables** (`mmu.s`, `mmu_build_tables`): built in the 16 KiB at 0x1F0000 from the
   linker symbols and the validated header, then cleaned from the cache.
10. **MMU on** (`mmu_enable`): `MAIR_EL1`, `TCR_EL1`, `TTBR0_EL1`, TLB invalidate, then
    `SCTLR_EL1 = 0x30D8181D`. The kernel reads `SCTLR_EL1` back and halts if bit 0 (M) is clear.
11. **Integrity baseline**: a kernel canary is written and a hash of kernel code, read-only
    data (which includes the embedded application) and the page tables is recorded,
    together with `SCTLR_EL1`, `VBAR_EL1`, `TTBR0_EL1`, `TCR_EL1` and `MAIR_EL1`.
12. **Load the application** (`app_load`): its pages are copied from the kernel image into the
    user region through the kernel-only alias window, .bss and the user stack are zeroed,
    and the data and instruction caches are synchronized (`dc cvau`, `ic iallu`).
13. **Enter EL0** (`enter_user`): kernel `SP` reset to the top of the kernel stack,
    `SP_EL0 = 0x400000`, `ELR_EL1 = entry`, `SPSR_EL1 = 0` (EL0t, AArch64), every general
    register cleared, `eret`.
14. **Run.** The calculator reads lines and prints results through system calls. The kernel
    runs only when the calculator makes a system call or faults.
15. **Termination**, one of:
    - `exit` system call: the kernel prints the exit status, re-checks its integrity and halts.
    - Fault (any exception from EL0 other than `svc`): the kernel prints what happened,
      re-checks its integrity and, because the calculator's header sets the restart flag,
      loads a fresh copy and starts it again (step 12). After 64 runs in one boot it halts
      instead, so a crash loop cannot run forever.
    - Failed integrity check: the kernel prints `INTEGRITY CHECK FAILED` and halts.
16. **Halt** (`system_halt`): prints `System halted.`, waits for the UART to drain and asks the
    BCM2837 power manager for a watchdog reset into the "halt" partition (`PM_RSTS` partition
    bits set, `PM_WDOG = 10`, full reset in `PM_RSTC`). Under QEMU that is a guest reset, which
    `-no-reboot` turns into QEMU exiting. On a Pi the firmware reads the halt partition and
    stays off.

Measured cost of this sequence (from `docs/resource-report.md`): about 145,000 instructions
for boot to the prompt plus exit, of which about 62,000 are the loader copying the
application byte by byte and about 49,000 compute the kernel hash (once at boot, once at
exit).

## Exception levels

| Level | Who runs there | How it is reached |
|---|---|---|
| EL3 | nothing (QEMU and the Pi start below it) | - |
| EL2 | the first few instructions of `boot.s` only | power-on |
| EL1 | boot stage after step 4, and the kernel | `eret` from EL2 |
| EL0 | the calculator, only | `eret` from the kernel (step 13) |

EL1 always uses `SP_EL1` (EL1h). At EL1 all four interrupt masks stay set for the whole
boot, so the kernel is never interrupted. At EL0 `SPSR_EL1 = 0` leaves them clear, but no
device is programmed to raise an interrupt (UART interrupts masked, no interrupt controller
or timer set up). If one did arrive, it would be taken to EL1 and handled as a fault of the
application.

## Memory map (identity mapped, 4 KiB pages)

| Address | Contents | EL1 | EL0 |
|---|---|---|---|
| 0x00000000-0x0007FFFF | unmapped (spin table and firmware area) | - | - |
| 0x00080000-0x00081FFF | kernel code (boot stage, UART, MMU, vectors, kernel) | read, execute | none |
| 0x00082000-0x00083FFF | kernel read-only data, including the embedded application | read | none |
| 0x00100000-0x00100FFF | kernel variables (canary first) | read, write | none |
| 0x001E0000 | kernel stack guard page | unmapped | unmapped |
| 0x001E1000-0x001E4FFF | kernel stack, 16 KiB | read, write | none |
| 0x001F0000-0x001F3FFF | page tables | read only | none |
| 0x00200000-0x00200FFF | application code and read-only data | read | read, execute |
| 0x00201000-0x00201FFF | application data and .bss | read, write | read, write |
| 0x003EF000 | user stack guard page | unmapped | unmapped |
| 0x003F0000-0x003FFFFF | user stack, 64 KiB | read, write | read, write |
| 0x00400000-0x005FFFFF | kernel-only alias of the user region (2 MiB block), used by the loader | read, write | none |
| 0x3F000000-0x3FFFFFFF | peripherals (UART, GPIO, power manager), 8 x 2 MiB blocks | device memory, read, write | none |

Everything else in the 4 GiB address space is unmapped, so a stray access faults. The
table above is not only the plan: `tests/verify_resources.py` dumps the page tables from
the running system and walks them, and its result is in `docs/resource-report.md`. That
walk finds 126,976 bytes mapped as RAM (31 pages) plus the peripheral window.

SCTLR_EL1.WXN is set, so no page is both writable and executable at either level.
The kernel never executes user pages (PXN on every user page), and the application
never executes kernel pages (UXN on every kernel page, and EL0 has no access to them).

## Page tables and MMU registers

Source: `kernel/mmu.s`.

- **Granule and size**: 4 KiB pages, 32-bit virtual addresses (`T0SZ = 32`), so a walk
  starts at level 1. Only `TTBR0_EL1` is used; `EPD1 = 1` disables walks from `TTBR1_EL1`.
- **TCR_EL1** = `T0SZ 32 | IRGN0 write-back write-allocate | ORGN0 write-back write-allocate |
  SH0 inner shareable | TG0 4 KiB | T1SZ 32 | EPD1 | IPS 32-bit`.
- **MAIR_EL1** = `0xFF`: attribute 0 is normal memory, write-back, read and write allocate;
  attribute 1 (byte 1 = 0x00) is device nGnRnE for the peripherals.
- **SCTLR_EL1** = `0x30D8181D`: MMU on (M), data and instruction caches on (C, I), stack
  alignment checks at EL1 and EL0 (SA, SA0), WXN. Left clear on purpose, so EL0 traps:
  `nTWI`/`nTWE` (WFI/WFE), `UMA` (DAIF access), `UCT` (CTR_EL0), `UCI` (cache maintenance),
  `DZE` (DC ZVA).
- **Tables** (four 4 KiB pages at 0x1F0000):

| Page | Level | Entries used |
|---|---|---|
| 0x1F0000 | L1 | entry 0 -> L2 (covers 0-1 GiB) |
| 0x1F1000 | L2 | entry 0 -> L3 kernel; entry 1 -> L3 user; entry 2: 2 MiB block, kernel alias of the user region; entries 504-511: 2 MiB device blocks for 0x3F000000-0x3FFFFFFF |
| 0x1F2000 | L3 (0x000000-0x1FFFFF) | kernel code RX, rodata R, variables RW, stack RW, page tables R |
| 0x1F3000 | L3 (0x200000-0x3FFFFF) | application code (EL0 RX, EL1 R), data (RW both), stack (RW both) |

- **Descriptor attributes** used: kernel code `AP=EL1 RO, UXN`; kernel rodata and page tables
  `AP=EL1 RO, UXN, PXN`; kernel RW `AP=EL1 RW, UXN, PXN`; user code `AP=RO both, PXN`; user
  RW `AP=RW both, UXN, PXN`; alias and peripherals `AP=EL1 RW, UXN, PXN`. All normal memory
  is inner shareable with the access flag set (no access-flag faults at run time).
- The tables are written with the MMU and caches off and cleaned to the point of coherency
  before the MMU is enabled. Once the MMU is on, the tables map themselves read-only, so
  not even the kernel can change them by accident.

## Stacks

| Stack | Where | Size | Guard | Used by |
|---|---|---|---|---|
| Kernel (`SP_EL1`) | 0x1E1000-0x1E4FFF | 16 KiB | unmapped pages below (0x1E0000) and above (0x1E5000) | boot stage, kernel, every exception |
| User (`SP_EL0`) | 0x3F0000-0x3FFFFF | 64 KiB | unmapped page below (0x3EF000); above is the alias window, which EL0 cannot touch | the calculator |

The kernel stack is reset to its top every time the kernel enters the application and
every time an application ends, so it cannot creep. An exception frame is 272 bytes (31
general registers, `SP_EL0`, `ELR_EL1`, `SPSR_EL1`); system calls do not nest, so the
deepest use is one frame plus a few call levels. Overrunning either stack hits an
unmapped page and faults instead of overwriting something else. Both stacks are zeroed
before use.

## Exceptions

The vector table (`kernel/exceptions.s`) is at 0x80800, 2 KiB aligned as `VBAR_EL1` requires.

| Vector group | Handler | Result |
|---|---|---|
| Current EL with SP0 (4) | `el1_unexpected` | cannot happen (EL1 always uses SP_EL1); treated as a kernel bug |
| Current EL with SPx: sync, IRQ, FIQ, SError | `el1_unexpected` | a fault inside the kernel: print `KERNEL PANIC` with ESR, FAR and ELR, halt |
| Lower EL AArch64: sync | `el0_sync` | `svc` (EC 0x15) -> system call; any other class -> fault of the application |
| Lower EL AArch64: IRQ | `el0_irq` | v0.4: the timer tick (CNTV_CTL_EL0.ISTATUS set): count it and resume the application, or stop it after 5 s without a system call; any other IRQ -> fault of the application |
| Lower EL AArch64: FIQ, SError | `el0_fiq`, `el0_serror` | fault of the application (asynchronous exception) |
| Lower EL AArch32 (4) | `el0_aarch32` | fault of the application (AArch32 is not supported) |

Every entry from EL0 saves the full register state in a frame on the kernel stack. For a
fault, `user_fault` prints the application's name, the exception class in words with its
number, the fault kind and level for aborts, `ESR_EL1`, `FAR_EL1` (aborts only) and
`ELR_EL1`, then passes control to `app_terminated`, which never returns to the faulting code.

## Timer (v0.4)

`kernel/timer.s`. The EL1 virtual timer of the ARM generic timer ticks every 10 ms
(`TICK_HZ` 100; the tick length is CNTFRQ_EL0 / 100). `timer_init` runs once with the
MMU still off and routes core 0's virtual timer to IRQ in the BCM2836-style local
interrupt controller (0x40000040 = 0x8), so that controller needs no mapping and stays
out of reach of EL0. `timer_start` runs before every entry to EL0 and after every system
call: it zeroes the tick count and programs the next tick 10 ms ahead, so time spent
waiting in the kernel never counts. Each tick at EL0 reprograms the next one and adds
one to the count; at `RUN_LIMIT_S` x 100 ticks (5 s) `timer_stop` prints
`[kernel] timer: '<name>' ran 5 s at EL0 without a system call, stopped at ELR=...` and
terminates the application through `app_terminated`, like a fault.

The kernel itself is never interrupted: PSTATE.I is set on every exception entry and the
kernel never clears it. EL0 cannot set it either (SCTLR_EL1.UMA = 0), cannot access the
timer registers (CNTKCTL_EL1 = 0) and cannot reach 0x40000000 (unmapped).

## System calls

Three, numbered as in Linux on AArch64 so the calling convention is familiar
(`x8` = number, `x0`-`x2` = arguments, `svc #0`, result in `x0`):

| Call | Number | Why it exists |
|---|---|---|
| `read(fd, buf, len)` | 63 | the calculator reads a line from the console (fd 0) |
| `write(fd, buf, len)` | 64 | the calculator prints results (fd 1 or 2) |
| `exit(status)` | 93 | the calculator ends; the kernel checks itself and halts |

Anything else returns `-ENOSYS` (-38). Buffers must lie wholly inside one user segment
with the right access (stack, data, or for `write` only, code), otherwise `-EFAULT` (-14);
a length that would wrap around the address space is refused the same way. Bad
descriptors give `-EBADF` (-9). The kernel copies user data with `LDTRB`/`STTRB`, which
apply EL0 permissions, as a second line of defence behind the range check. All other
registers are restored unchanged on return.

The console line discipline lives in `read`: it echoes, handles backspace, Ctrl-C
(cancel the line) and Ctrl-D (end of input at the start of a line).

## UART

PL011 UART0 at 0x3F201000, the console on GPIO14 (TX) and GPIO15 (RX), 115200 baud, 8 data
bits, no parity, 1 stop bit, FIFOs on. It is polled: `kputc` waits for space in the
transmit FIFO (and sends CR before LF), `uart_getc` waits for a received byte, `uart_flush` waits until the
transmitter is idle (used before starting the application and before halting, so no
output is lost). On QEMU the UART is connected to the terminal by `-nographic`; on a Pi it
appears on header pins 8 and 10 (see `hardware/README.md`). The application has no access
to it except through `read` and `write`.

## Application termination and restart

| How it ends | What the kernel prints | Then |
|---|---|---|
| `exit(status)` | `[kernel] 'calculator' exited with status N` and the integrity line | halt |
| a fault | `[kernel] user fault in 'calculator': ...` details, `[kernel] 'calculator' was terminated; kernel continues`, the integrity line | reload a fresh copy and restart, up to 64 runs per boot, then halt |
| integrity mismatch after either | `[kernel] INTEGRITY CHECK FAILED` | halt |

A restarted application starts from a clean copy: code and data are copied again from the
kernel image, .bss and the stack are zeroed, and all registers are cleared. Nothing of
the crashed run survives except what it printed.

## Kernel/application boundary, in one place

- The application can execute only its own code page and access only its data page and stack.
- It can reach the kernel only through `svc`, and the kernel checks every argument.
- Every other exception it causes ends it; the kernel and the rest of the system go on.
- It cannot reach peripherals, timers, system registers, cache maintenance, FP/SIMD or
  the interrupt masks: each is either unmapped or traps (`tests/isolation_evidence.py`
  tries 25 such accesses).

## Every component in system.img and why it is there

Byte counts for v0.1 are in `docs/resource-report.md`, section 1, generated from the
linker maps; every byte of the image is assigned to exactly one row there.

| Component (source) | Kind | Why it is necessary |
|---|---|---|
| Boot stage code (`firmware/boot.s`, `.text.boot`) | code | must be first at 0x80000; leaves EL2 so the kernel can run at EL1 with EL0 below it, sets the stack and zeroes memory the kernel relies on |
| Boot messages (`boot.s`, `.rodata`) | read-only data | the boot report the tests and the user read ("Firmware initialized", levels) |
| `zero_range` (`boot.s`) | code | zeroes kernel .bss, the kernel stack and the page tables before they are used |
| UART driver (`kernel/uart.s`) | code | the calculator's only input and output is the serial console; also prints numbers in decimal and hex for the reports |
| Page tables and MMU enable (`kernel/mmu.s`) | code | hardware-enforced kernel/user separation, W^X, kernel-only peripherals |
| Exception vectors and frame save/restore (`kernel/exceptions.s`) | code | the only way from EL0 into the kernel, for system calls and faults |
| System call dispatch, `read`, `write`, `exit`, user range check, line discipline (`exceptions.s`) | code | the calculator's whole interface to the hardware, with argument checks |
| Fault reporting (`exceptions.s`) and its message table (`.rodata`) | code and read-only data | a faulting application must be reported and stopped, not crash the system |
| Kernel main, loader, header check, restart, integrity check, halt (`kernel/kmain.s`) | code | load the application into its own memory, refuse a malformed image, survive application faults, show the kernel is intact after each one, stop cleanly |
| Kernel messages (`kmain.s`, `.rodata`) | read-only data | boot and run reports |
| Application image (`kernel/app_blob.s`, which embeds `calculator.bin`) | read-only data in the kernel | there is no filesystem; the application is carried in the kernel image as the exact page image the loader copies |
| Application header (`applications/lib/app.inc`), 64 bytes | metadata | tells the kernel where the entry point and segments are and whether to restart after a fault |
| Calculator code and messages (`applications/calculator/calc.s`) | code and read-only data | the application this release exists for |
| Application library (`applications/lib/ulib.s`) | code | system call wrappers and string helpers used by the calculator |
| Alignment fill and application page padding | zero bytes | kernel code, kernel read-only data and the application each start on their own 4 KiB page so each gets its own protection; the vector table must be 2 KiB aligned; the application is stored padded to whole pages so it can be copied page for page |

Not in the image, on purpose: interrupt handling and timers, scheduling, multiple cores,
networking, storage, filesystems, dynamic memory allocation, device tree parsing, any C
runtime or library code, and any third-party code.

Initialized writable data: none. The kernel's linker script refuses to link if a `.data`
section appears, so every variable starts as zero in .bss.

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

## Verification

| Claim | Checked by | Result for v0.1 |
|---|---|---|
| All target code is ARM64 assembly written for this project; no C, libraries, runtime or linker-added code | `scripts/verify_assembly.sh` | `tests/results/v0.1/verify_assembly.log` |
| Boot sequence, exception levels, calculator behaviour | `tests/run_tests.py` (boot and functional groups) | `tests/results/v0.1/` |
| The calculator runs at EL0, every way into the kernel is an exception taken to EL1, blocked accesses fault with the expected class | `tests/isolation_evidence.py`, from QEMU's own exception log | `docs/security-report.md` |
| Memory map and permissions as listed above | `tests/verify_resources.py`, from the live page tables | `docs/resource-report.md` |
| Every byte of the image accounted for | `tests/verify_resources.py` and `scripts/size_report.py` | `docs/resource-report.md` |
