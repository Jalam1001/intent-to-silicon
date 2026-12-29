# Test report: Intent to Silicon v0.4, RISC-V K230

Run on 2026-12-29 23:14 UTC, Linux-6.18.44-fc-v5796-x86_64-with-glibc2.39, with QEMU emulator version 11.1.4 (v11.1.4-dirty) (machine k230). Every result comes from running the images in QEMU; nothing is simulated or copied. A physical K230 board has not been tested.

**Result: PASS**, 129 of 129 checks passed.

## Sizes and memory

- system riscv64 img: 16,352 bytes
- sectest riscv64 img: 13,056 bytes
- boot stage code: 624 bytes
- boot page padding: 3,472 bytes
- kernel: 4,680 bytes
- calculator blob: 7,576 bytes
- kernel bss: 45,056 bytes
- app code: 7,575 bytes
- app data: 3,064 bytes
- app pages: 28,672 bytes
- guest ram used: 90,112 bytes
- qemu host peak rss: 37,847,040 bytes

## Performance (emulated, not physical hardware)

- Boot stage entry to calculator start, measured by the kernel with the time CSR: median 5,677 us over 10 runs.
- QEMU start to calculator screen (wall clock, includes starting QEMU): median 0.237 s, min 0.232 s, max 0.240 s.
- Calculation round trip (Enter sent to the redrawn screen complete, about 2 KB of screen output): median 4.0 ms, max 7.9 ms over 200 calculations.

## Boot (11/11 passed)

- PASS boot stage ran in M-mode and entered the S-mode kernel
- PASS kernel banner names version 0.4 and the K230
- PASS Sv39 paging is on (satp mode 8)
- PASS PMP closes the boot stage to the kernel (S-mode read faults)
- PASS calculator mapped with W^X: code R-X, data and stack RW-, guard page
- PASS calculator started in U-mode
- PASS kernel reports its boot time (boot stage entry to U-mode)
- PASS calculator screen drawn with title and version
- PASS screen is a 40-column box
- PASS prompt shown
- PASS 10 boots reach the calculator screen

## Functional (8/8 passed)

- PASS 48 fixed calculations give the exact expected display
- PASS a line starting with an operator goes on from the last result (*2 after 42)
- PASS ans in an expression is the last result
- PASS ms stores, m recalls in an expression (12.5 -> m*2 = 25)
- PASS m+ adds the last result to memory (12.5 + 25 = 37.5)
- PASS m- subtracts the last result (37.5 - 10 = 27.5)
- PASS mc clears memory (m+1 = 1)
- PASS 200 random expressions (seed 2026) agree with Python to 11 significant digits

## Tui (21/21 passed)

- PASS history lists calculations newest first
- PASS result shown in bold yellow
- PASS error shown in bold red
- PASS errors are not added to the history
- PASS Backspace deletes the last character (12<BS>3+1 = 14)
- PASS Ctrl-U clears the input line
- PASS Up arrow recalls the last input
- PASS Down arrow clears the input line
- PASS upper-case input is accepted (SQRT(81) = 9)
- PASS Ctrl-L redraws the same screen
- PASS input stops at 48 characters and rings the bell
- PASS long text is cut with a marker inside the box
- PASS CR LF counts as one Enter
- PASS memory shown on the status line after ms
- PASS ? shows the help screen
- PASS help text fits inside the box
- PASS any key returns from help to the calculator
- PASS clear empties the display and history and keeps memory
- PASS ac also clears memory
- PASS help command shows the help screen
- PASS 1,500 random key presses: no fault, calculator still correct

## Errors (22/22 passed)

- PASS m+ before any result says there is no result yet
- PASS 1/0 -> Division by zero
- PASS 5/(2-2) -> Division by zero
- PASS 0^-1 -> Division by zero
- PASS sqrt(-1) -> Square root of a negative number
- PASS (-8)^(1/3) -> Negative base needs whole exponent
- PASS 1e308*10 -> Result too large
- PASS 2^1024 -> Result too large
- PASS e^710 -> Result too large
- PASS 1e400 -> Number out of range
- PASS (1+2 -> Bracket mismatch at character 5
- PASS 1+2) -> Bracket mismatch at character 4
- PASS foo+1 -> Unknown word at character 1
- PASS 2+abc -> Unknown word at character 3
- PASS 1+ -> Incomplete expression
- PASS 2**3 -> Syntax error at character 3
- PASS 3..2 -> Syntax error at character 3
- PASS ((((((((((((... -> Too many nested brackets
- PASS 1 2 -> Syntax error at character 3
- PASS # -> Syntax error at character 1
- PASS an error leaves the last result unchanged (ans = 42)
- PASS no error stopped the application

## Security (61/61 passed)

- PASS timer stopped the endless loop after about 5 s (5.1 s, emulated)
- PASS kernel PMP self-check passes
- PASS security test app started in U-mode
- PASS attempt 1 blocked: read kernel code -> load page fault
- PASS attempt 2 blocked: write kernel data -> store page fault
- PASS attempt 3 blocked: write through the kernel's window onto app memory -> store page fault
- PASS attempt 4 blocked: read the boot stage (address 0) -> load page fault
- PASS attempt 5 blocked: execute kernel code -> instruction page fault
- PASS attempt 6 blocked: write satp (turn off the MMU) -> illegal instruction
- PASS attempt 7 blocked: write stvec (take over traps) -> illegal instruction
- PASS attempt 8 blocked: read sstatus -> illegal instruction
- PASS attempt 9 blocked: write sie (enable interrupts) -> illegal instruction
- PASS attempt 10 blocked: write mstatus (machine mode) -> illegal instruction
- PASS attempt 11 blocked: read mhartid (machine mode) -> illegal instruction
- PASS attempt 12 blocked: write pmpcfg0 (open the PMP) -> illegal instruction
- PASS attempt 13 blocked: write medeleg (machine mode) -> illegal instruction
- PASS attempt 14 blocked: sret (return as supervisor) -> illegal instruction
- PASS attempt 15 blocked: mret (return as machine) -> illegal instruction
- PASS attempt 16 blocked: wfi (halt the CPU) -> illegal instruction
- PASS attempt 17 blocked: sfence.vma (flush address translation) -> illegal instruction
- PASS attempt 18 blocked: write the UART directly -> store page fault
- PASS attempt 19 blocked: write the watchdog timer -> store page fault
- PASS attempt 20 blocked: read the interrupt controller (PLIC) -> load page fault
- PASS attempt 21 blocked: read a non-canonical address -> load page fault
- PASS attempt 22 blocked: write own code -> store page fault
- PASS attempt 23 blocked: execute own data -> instruction page fault
- PASS attempt 24 blocked: execute own stack -> instruction page fault
- PASS attempt 25 blocked: read the guard page below the stack -> load page fault
- PASS attempt 26 blocked: overflow the stack -> store page fault
- PASS attempt 27 blocked: read the time counter -> illegal instruction
- PASS attempt 28 blocked: read the cycle counter -> illegal instruction
- PASS attempt 29 blocked: read the instruction counter -> illegal instruction
- PASS attempt 30 blocked: breakpoint (ebreak) -> breakpoint
- PASS attempt 31 blocked: turn the timer interrupt off (write sie) -> illegal instruction
- PASS attempt 32 blocked: push the next timer tick away (write stimecmp) -> illegal instruction
- PASS attempt 33 blocked: run an endless loop with no system calls -> stopped by the timer
- PASS 16 system call checks ran
- PASS syscall rejected: unknown system call 999 (expected -38)
- PASS syscall rejected: unknown system call -2 (expected -38)
- PASS syscall rejected: firmware reset call (SBI) from the app (expected -38)
- PASS syscall rejected: write() from kernel code (expected -14)
- PASS syscall rejected: write() from kernel data (expected -14)
- PASS syscall rejected: write() from the kernel's window (expected -14)
- PASS syscall rejected: read() into own read-only code (expected -14)
- PASS syscall rejected: read() into kernel code (expected -14)
- PASS syscall rejected: write() to file descriptor 7 (expected -9)
- PASS syscall rejected: read() from file descriptor 3 (expected -9)
- PASS syscall rejected: write() running past the stack top (expected -14)
- PASS syscall rejected: write() with an address that wraps (expected -14)
- PASS syscall rejected: write() of 256 MiB (expected -14)
- PASS syscall rejected: write() from the guard page (expected -14)
- PASS syscall rejected: write() from the UART registers (expected -14)
- PASS syscall rejected: write() of 0 bytes (expected 0)
- PASS security app reports overall PASS
- PASS kernel restarted the app after each of the 33 faults
- PASS kernel unchanged after every fault (34 integrity checks)
- PASS system halted cleanly through the watchdog (QEMU exit 0)
- PASS timer: boot line reports 100 ticks per second and the 5 s limit
- PASS timer: calculator works with the timer on
- PASS timer: calculator idle 7 s at the prompt is not stopped
- PASS timer: clean exit and halt

## Termination (3/3 passed)

- PASS 'exit' ends the app; kernel checks itself and QEMU exits (status 0, 2.0 s)
- PASS 'q' ends the app; kernel checks itself and QEMU exits (status 0, 2.0 s)
- PASS 'quit' ends the app; kernel checks itself and QEMU exits (status 0, 2.0 s)

## Resources (3/3 passed)

- PASS system-riscv64.img is 16,352 bytes (under 64 KiB)
- PASS guest RAM in use: 90,112 bytes (image, kernel .bss, app pages)
- PASS QEMU host peak memory measured: 36.1 MiB

