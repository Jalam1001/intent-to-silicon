# Test report: Intent to Silicon v0.4

Run on 2026-12-29 23:09 UTC, Linux-6.18.44-fc-v5796-x86_64-with-glibc2.39, with QEMU emulator version 8.2.2 (Debian 1:8.2.2+ds-0ubuntu1.20) (machine raspi3b). All results below come from running the images in QEMU; nothing is simulated or copied.

**Result: PASS**, 159 of 159 checks passed.

## Sizes

| Part | Code | Read-only data | Bytes in image |
|---|---:|---:|---:|
| Boot stage (firmware/boot.s) | 408 | 166 | 574 |
| Kernel (kernel/*.s) | 7368 | 1591 | 8959 |
| Calculator (EL0 app) | 1252 | 632 | 1884 |
| Application header (metadata) | | | 64 |
| Page alignment padding | | | 2567 |
| **system.img, the file QEMU loads** | | | **14048** |

Runtime memory used: 126976 bytes (124 KiB): kernel image pages 16384, kernel variables 4096, kernel stack 16384, page tables 16384, calculator code and data 8192, calculator stack 65536.

## Performance (emulated, not physical hardware)

- Boot to calculator prompt: median 0.046 s, min 0.043 s, max 0.060 s over 10 runs. This includes starting QEMU itself.
- Calculator: 200 calculations in 0.18 s, 0.92 ms per calculation round trip (type the line, compute, print the result, show the prompt).
- These are QEMU (TCG) timings on the machine named above. A real Raspberry Pi 3 has not been measured.

## Boot (18/18 passed)

- PASS QEMU started with machine raspi3b
- PASS version banner (in order)
- PASS boot stage ran (in order)
- PASS boot stage dropped to EL1 (in order)
- PASS secondary cores parked (in order)
- PASS kernel initialized (in order)
- PASS memory protection enabled (in order)
- PASS timer enabled (v0.4) (in order)
- PASS calculator started (in order)
- PASS calculator runs at EL0 (in order)
- PASS calculator banner (in order)
- PASS SCTLR_EL1 reported
- PASS SCTLR_EL1.M set (MMU on)
- PASS SCTLR_EL1.WXN set (writable never executable)
- PASS SCTLR_EL1.UMA clear (EL0 cannot mask interrupts)
- PASS boot EL reported (QEMU raspi3b starts at EL2)
- PASS no kernel panic or error
- PASS reached calculator prompt

## Functional (71/71 passed)

- PASS PRD: 25 * 16 = 400
- PASS PRD: 144 / 12 = 12
- PASS PRD: 35 + 17 = 52
- PASS PRD: 100 - 125 = -25
- PASS PRD: -12 * 8 = -96
- PASS PRD: 0 + 0 = 0
- PASS division by zero
- PASS division by zero (0 / 0)
- PASS division by zero (negative)
- PASS invalid: letters
- PASS invalid: missing operand
- PASS invalid: missing left operand
- PASS invalid: unknown operator
- PASS invalid: no operator
- PASS invalid: decimal
- PASS invalid: double sign
- PASS invalid: trailing text
- PASS invalid: hex
- PASS invalid: sign separated from its number
- PASS sign attached to the second number
- PASS invalid: space inside number
- PASS invalid: sign without digits
- PASS invalid: commands are lower case
- PASS no spaces
- PASS extra spaces
- PASS explicit plus sign
- PASS leading zeros
- PASS minus zero
- PASS negative minus negative
- PASS negative times negative
- PASS negative divided by positive truncates toward zero
- PASS positive divided by negative truncates toward zero
- PASS negative divided by negative
- PASS subtract to negative
- PASS overflow: MAX + 1
- PASS overflow: MIN - 1
- PASS overflow: MAX * 2
- PASS overflow: MIN * -1
- PASS overflow: MIN / -1
- PASS overflow: 2^62 * 2
- PASS overflow: 3037000500 squared
- PASS overflow: MIN - MAX
- PASS boundary: MAX + 0
- PASS boundary: MIN + 0
- PASS boundary: -MAX - 1 = MIN
- PASS boundary: MIN / 1
- PASS boundary: MAX / -1
- PASS boundary: MIN * 1
- PASS boundary: 3037000499 squared
- PASS boundary: 2^62 * -2 = MIN
- PASS boundary: MAX - MAX
- PASS out of range: MAX + 1 typed
- PASS out of range: MIN - 1 typed
- PASS out of range: 20 digits
- PASS long number with leading zeros fits
- PASS line of 127 characters accepted
- PASS line of 128 characters rejected
- PASS line of 300 characters rejected
- PASS empty line ignored
- PASS help shows range and division rule
- PASS backspace (DEL) edits the line
- PASS backspace (BS) edits the line
- PASS Ctrl-C cancels the line
- PASS calculator works after Ctrl-C
- PASS calculator works after a too-long line
- PASS 200 repeated calculations match the reference model
- PASS exit prints Goodbye
- PASS kernel reports exit status 0
- PASS kernel integrity intact after the session
- PASS system halts and QEMU exits cleanly
- PASS Ctrl-D at an empty prompt exits cleanly

## Security (69/69 passed)

- PASS timer stopped the endless loop after about 5 s (5.0 s, emulated)
- PASS security test app started at EL0
- PASS attempt 1 blocked: read kernel code -> data abort
- PASS attempt 2 blocked: write kernel data (canary) -> data abort
- PASS attempt 3 blocked: write a page-table entry -> data abort
- PASS attempt 4 blocked: read the kernel stack -> data abort
- PASS attempt 5 blocked: read the kernel-only alias window -> data abort
- PASS attempt 6 blocked: execute kernel code -> instruction abort
- PASS attempt 7 blocked: write SCTLR_EL1 -> undefined or privileged instruction
- PASS attempt 8 blocked: write VBAR_EL1 -> undefined or privileged instruction
- PASS attempt 9 blocked: read TTBR0_EL1 -> undefined or privileged instruction
- PASS attempt 10 blocked: mask interrupts with MSR DAIFSet -> trapped system register access
- PASS attempt 11 blocked: execute WFI -> trapped WFI/WFE instruction
- PASS attempt 12 blocked: execute ERET -> undefined or privileged instruction
- PASS attempt 13 blocked: execute HVC -> undefined or privileged instruction
- PASS attempt 14 blocked: execute SMC -> undefined or privileged instruction
- PASS attempt 15 blocked: read the UART data register -> data abort
- PASS attempt 16 blocked: write a GPIO register -> data abort
- PASS attempt 17 blocked: write the power-manager watchdog -> data abort
- PASS attempt 18 blocked: write own code page -> data abort
- PASS attempt 19 blocked: execute code placed on the stack -> instruction abort
- PASS attempt 20 blocked: execute code placed in .bss -> instruction abort
- PASS attempt 21 blocked: read address 0 -> data abort
- PASS attempt 22 blocked: overflow the stack into the guard page -> data abort
- PASS attempt 23 blocked: read the virtual counter -> trapped system register access
- PASS attempt 24 blocked: execute an FP/SIMD instruction -> trapped FP/SIMD instruction
- PASS attempt 25 blocked: execute BRK -> breakpoint instruction
- PASS attempt 26 blocked: turn the kernel timer off (write CNTV_CTL_EL0) -> trapped system register access
- PASS attempt 27 blocked: write the local interrupt controller -> data abort
- PASS attempt 28 blocked: run an endless loop with no system calls -> timer stop
- PASS kernel hash identical after every fault (29 checks)
- PASS invalid system call rejected: unknown system call 999 (-38)
- PASS invalid system call rejected: unknown system call -2 (-38)
- PASS invalid system call rejected: write() from kernel code (-14)
- PASS invalid system call rejected: write() from kernel data (-14)
- PASS invalid system call rejected: write() from the kernel alias window (-14)
- PASS invalid system call rejected: read() into own read-only code (-14)
- PASS invalid system call rejected: read() into kernel code (-14)
- PASS invalid system call rejected: write() to invalid descriptor 7 (-9)
- PASS invalid system call rejected: read() from invalid descriptor 3 (-9)
- PASS invalid system call rejected: write() past the top of the stack (-14)
- PASS invalid system call rejected: write() with address wrap-around (-14)
- PASS invalid system call rejected: write() with an oversized length (-14)
- PASS invalid system call rejected: write() from the unmapped guard page (-14)
- PASS invalid system call rejected: write() of zero bytes (0)
- PASS 14 system call checks ran
- PASS security app reports overall PASS
- PASS security app reports 28 operations blocked
- PASS no kernel panic
- PASS system halts and QEMU exits cleanly
- PASS crash test: calculator works before the crash
- PASS crash 1: kernel caught the calculator's illegal access at EL1
- PASS crash 1: kernel integrity verified after the crash
- PASS crash 1: calculator restarted (run 1)
- PASS crash 1: calculator works after the restart
- PASS crash 2: kernel caught the calculator's illegal access at EL1
- PASS crash 2: kernel integrity verified after the crash
- PASS crash 2: calculator restarted (run 2)
- PASS crash 2: calculator works after the restart
- PASS crash 3: kernel caught the calculator's illegal access at EL1
- PASS crash 3: kernel integrity verified after the crash
- PASS crash 3: calculator restarted (run 3)
- PASS crash 3: calculator works after the restart
- PASS crash test: clean exit and halt after 3 crashes
- PASS timer: counter frequency reported
- PASS timer: run limit reported (5 s)
- PASS timer: calculator works with the timer on
- PASS timer: calculator idle 7 s at the prompt is not stopped
- PASS timer: clean exit and halt

## Performance (1/1 passed)

- PASS boot to calculator prompt measured (10 runs)

Raw serial logs: boot.log, functional.log, functional-eof.log, security.log, crash-recovery.log, timer-idle.log.
