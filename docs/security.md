# Security: what is enforced, how it is tested, and what it does not cover

## Mechanisms

All of these are enforced by the Cortex-A53's own hardware (the MMU and the exception
levels), set up by our kernel.

- **Privilege separation.** The kernel runs at EL1, the application at EL0. EL0 cannot
  execute system instructions (MSR/MRS of system registers, ERET, HVC, SMC); they trap
  to the kernel as undefined instructions.
- **Memory protection.** Kernel code, data, stack and page tables are not accessible at
  EL0. The page tables are read-only even to the kernel once the MMU is on.
- **W^X.** SCTLR_EL1.WXN makes every writable page non-executable, at EL0 and EL1.
  Application code is read-only; application data and stack are not executable.
- **Peripheral protection.** The peripheral window (UART, GPIO, power manager) is mapped
  for EL1 only. The application reaches the console only through `read` and `write`.
- **Other traps.** WFI/WFE, interrupt masking (DAIF), the virtual counter and FP/SIMD
  all trap from EL0.
- **Guard pages.** Unmapped pages below the user stack and the kernel stack turn an
  overflow into a fault.
- **System call validation.** Unknown numbers return -ENOSYS. Buffers must fit inside
  one user segment with the right access, with wrap-around and length checks, and are
  then accessed with EL0-permission loads and stores.
- **Fault containment.** Any exception from EL0 that is not a system call ends the
  application. The kernel prints what happened (exception class, fault address), checks
  its own integrity and either restarts the application (if its header asks for that,
  at most 64 times per boot) or halts cleanly. The system never runs on in an unknown state.
- **Integrity check.** After every application exit or fault the kernel re-hashes its
  code, read-only data and page tables (FNV-1a, 64-bit) and compares control registers
  (SCTLR, VBAR, TTBR0, TCR, MAIR) and a canary with the values recorded at boot.

## Tests

`tests/run_tests.py` (security suite) runs `sectest.img`, a separate assembly program
that tries 25 forbidden operations, one per run (the kernel restarts it after each fault),
then 14 invalid or hostile system calls. Each attempt must be stopped with the expected
exception class, followed by a passing integrity check with an unchanged hash.

`crashtest.img` (a test-only build of the calculator with a `crash` command) shows that
when the calculator itself faults, the kernel reports it, restarts the calculator, and the
next calculation works. It is never released.

`tests/mutation_test.sh` builds five deliberately weakened kernels (kernel data writable
from EL0, kernel code readable from EL0, peripherals open to EL0, `write()` without its
buffer check, FP/SIMD not trapped) and confirms that the security tests fail for every one
of them. This is the evidence that the tests can detect a missing protection.

`tests/isolation_evidence.py` repeats the calculator and security runs with QEMU's own
exception log switched on (`-d int`), so the evidence does not rest on what our kernel
prints. It checks that the system drops from EL2 to EL1 before anything else, that every
return to EL0 lands in the user region, that every exception from EL0 is taken to EL1,
that each blocked operation raises the expected exception class in both QEMU's log and the
kernel's report, and that the kernel itself never faults. Results, expected against
observed: `docs/security-report.md` (v0.1: 53 of 53).

## Limitations

These tests show that the listed protections work in QEMU. They do not show that the
system is secure in general.

- **Timer (since v0.4).** Until v0.3 the kernel had no timer, so an application stuck
  in an endless loop held the CPU for ever. From v0.4 the kernel stops an application
  that runs 5 seconds at EL0 without a system call (security attempt 28 tests it). The
  limit is real time as QEMU sees it.
- **QEMU is not the hardware.** QEMU's TCG emulation does not enforce stack-pointer
  alignment checks, so that check was removed from the test app. Other behaviours could
  differ on a real Cortex-A53; nothing has been run on a physical board.
- **Single core.** Cores 1-3 are parked in a loop. There is no cross-core protection to test.
- **Side channels** (Spectre, timing) are not addressed.
- **The integrity check detects, it does not prevent**, and it covers code, read-only data,
  page tables and selected registers, not the kernel's variables.
- **No address randomization.** Everything is at fixed addresses by design.
- **The image is trusted as a whole.** The kernel does not authenticate the embedded
  application; both come from the same build.
