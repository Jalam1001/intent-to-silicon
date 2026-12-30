# Test report: Intent to Silicon v0.6, Orange Pi Zero 2 (Allwinner H616)

Run on 2026-12-30 14:58 UTC, Linux-6.18.44-fc-v5796-x86_64-with-glibc2.39, with QEMU emulator version 11.1.4 (v11.1.4-dirty) (machine orangepi-zero2, added by this project). Every result comes from running the images in QEMU; nothing is simulated or copied. A physical Orange Pi Zero 2 has not been tested.

**Result: PASS**, 122 of 122 checks passed.

## Sizes and memory

- boot0 h616 bin: 18,432 bytes
- boot stage with egon header: 935 bytes
- kernel: 8,762 bytes
- calculator blob: 8,303 bytes
- padding: 432 bytes
- sdcard h616 img: 65,536 bytes
- calculator header: 64 bytes
- calculator code and rodata: 8,239 bytes
- calculator data: 0 bytes
- calculator bss pages: 4,096 bytes
- guest ram used: 92,160 bytes
- qemu host peak rss: 40,288,256 bytes

## Performance (emulated, not physical hardware)

- QEMU start to calculator screen (wall clock, includes starting QEMU): median 0.240 s, min 0.238 s, max 0.241 s.
- Calculation round trip (Enter sent to the redrawn screen complete, about 2 KB of screen output): median 3.4 ms, max 5.6 ms over 200 calculations.

## Boot (10/10 passed)

- PASS banner names version 0.6
- PASS boot ROM model loaded BOOT0 from the SD card and the core entered it at EL3
- PASS secondary cores parked, UART0 (16550) set up at 115200 8N1
- PASS EL1 kernel with three system calls
- PASS MMU on with WXN (SCTLR_EL1 M and WXN bits set)
- PASS calculator started at EL0, entry 0x34040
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

## Security (54/54 passed)

- PASS timer stopped the endless loop after about 5 s (5.0 s, emulated)
- PASS security test app started at EL0
- PASS attempt 1 blocked: read kernel code at 0x20000 -> data abort (EC=0x24, permission fault, level 3)
- PASS attempt 2 blocked: write kernel data (canary) at 0x2C000 -> data abort (EC=0x24, permission fault, level 3)
- PASS attempt 3 blocked: write a page-table entry at 0x32000 -> data abort (EC=0x24, permission fault, level 3)
- PASS attempt 4 blocked: read the kernel stack at 0x2FF00 -> data abort (EC=0x24, permission fault, level 3)
- PASS attempt 5 blocked: read the kernel-only alias window at 0x134000 -> data abort (EC=0x24, permission fault, level 3)
- PASS attempt 6 blocked: execute kernel code at 0x20060 -> instruction abort (EC=0x20, permission fault, level 3)
- PASS attempt 7 blocked: write SCTLR_EL1 (turn the MMU off) -> undefined or privileged instruction
- PASS attempt 8 blocked: write VBAR_EL1 (replace exception vectors) -> undefined or privileged instruction
- PASS attempt 9 blocked: read TTBR0_EL1 -> undefined or privileged instruction
- PASS attempt 10 blocked: mask interrupts with MSR DAIFSet -> trapped system register access
- PASS attempt 11 blocked: execute WFI -> trapped WFI/WFE instruction
- PASS attempt 12 blocked: execute ERET -> undefined or privileged instruction
- PASS attempt 13 blocked: execute HVC -> undefined or privileged instruction
- PASS attempt 14 blocked: execute SMC -> undefined or privileged instruction
- PASS attempt 15 blocked: read the UART0 data register at 0x05000000 -> data abort (EC=0x24, permission fault, level 2)
- PASS attempt 16 blocked: write the GPIO PH_CFG0 register at 0x0300B0FC -> data abort (EC=0x24, permission fault, level 2)
- PASS attempt 17 blocked: arm the watchdog at 0x030090B8 -> data abort (EC=0x24, permission fault, level 2)
- PASS attempt 18 blocked: write own code page at 0x34000 -> data abort (EC=0x24, permission fault, level 3)
- PASS attempt 19 blocked: execute code placed on the stack -> instruction abort (EC=0x20, permission fault, level 3)
- PASS attempt 20 blocked: execute code placed in .bss -> instruction abort (EC=0x20, permission fault, level 3)
- PASS attempt 21 blocked: read address 0 (unmapped) -> data abort (EC=0x24, translation fault, level 3)
- PASS attempt 22 blocked: overflow the stack into the guard page -> data abort (EC=0x24, translation fault, level 3)
- PASS attempt 23 blocked: read the virtual counter CNTVCT_EL0 -> trapped system register access
- PASS attempt 24 blocked: read the physical counter CNTPCT_EL0 -> trapped system register access
- PASS attempt 25 blocked: execute BRK -> breakpoint instruction
- PASS attempt 26 blocked: turn the kernel timer off (write CNTV_CTL_EL0) -> trapped system register access
- PASS attempt 27 blocked: disable the timer interrupt in the GIC at 0x03021180 -> data abort (EC=0x24, permission fault, level 2)
- PASS attempt 28 blocked: run an endless loop with no system calls -> stopped by the timer
- PASS kernel hash identical after every fault (29 checks)
- PASS 14 system call checks ran
- PASS syscall rejected: unknown system call 999 (expected -38)
- PASS syscall rejected: unknown system call -2 (expected -38)
- PASS syscall rejected: write() from kernel code (expected -14)
- PASS syscall rejected: write() from kernel data (expected -14)
- PASS syscall rejected: write() from the kernel alias window (expected -14)
- PASS syscall rejected: read() into own read-only code (expected -14)
- PASS syscall rejected: read() into kernel code (expected -14)
- PASS syscall rejected: write() to invalid descriptor 7 (expected -9)
- PASS syscall rejected: read() from invalid descriptor 3 (expected -9)
- PASS syscall rejected: write() past the top of the stack (expected -14)
- PASS syscall rejected: write() with address wrap-around (expected -14)
- PASS syscall rejected: write() with an oversized length (expected -14)
- PASS syscall rejected: write() from the unmapped guard page (expected -14)
- PASS syscall rejected: write() of zero bytes (expected 0)
- PASS security app reports overall PASS
- PASS no kernel panic
- PASS system halted through the H616 watchdog (QEMU exit 0)
- PASS security app reports 28 operations blocked
- PASS timer: boot line reports 100 ticks per second and the 5 s limit
- PASS timer: calculator works with the timer on
- PASS timer: calculator idle 7 s at the prompt is not stopped
- PASS timer: clean exit and halt

## Termination (3/3 passed)

- PASS 'exit' ends the app; kernel checks itself, watchdog resets, QEMU exits (status 0, 0.5 s)
- PASS 'q' ends the app; kernel checks itself, watchdog resets, QEMU exits (status 0, 0.5 s)
- PASS 'quit' ends the app; kernel checks itself, watchdog resets, QEMU exits (status 0, 0.5 s)

## Resources (4/4 passed)

- PASS BOOT0 is 18,432 bytes (H616 boot ROM limit 48 KiB)
- PASS size parts add up: boot 935 + kernel 8762 + calculator 8303 + padding 432
- PASS everything runs in on-chip SRAM: 92,160 bytes in use, DRAM untouched
- PASS QEMU host peak memory measured: 38.4 MiB

