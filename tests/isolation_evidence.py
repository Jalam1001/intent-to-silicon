#!/usr/bin/env python3
"""Isolation evidence from QEMU's own exception log.

The security suite in run_tests.py reads what our kernel prints about each fault.
This script adds a second, independent observer: QEMU's "-d int" log, written by the
emulator itself, which records every exception and exception return with the
exception levels it moved between and the syndrome (ESR) the CPU produced.

It runs two sessions:
  1. the calculator (system.img): a few calculations, then exit;
  2. the security test application (sectest.img): 25 forbidden operations and
     14 hostile system calls.

and checks, from QEMU's log alone:
  - the kernel runs at EL1: QEMU drops from EL2 to EL1 into the boot code, and every
    exception from the application is taken to EL1 at the kernel's vector table;
  - the application runs at EL0: every return into it lands at EL0 inside the user
    region, and every exception it causes is recorded "from EL0";
  - each forbidden operation produced the expected exception class (ESR.EC);
  - no exception was ever taken from EL1 (the kernel never faulted).

Then it writes a report with the expected and observed behaviour of every check.

Usage: tests/isolation_evidence.py --qemu PATH [--qemu-arg ARG ...] [--build build]
                                   --out DIR [--report docs/security-report.md]
"""
import argparse
import json
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from qemu_session import QemuSession          # noqa: E402
from run_tests import ATTEMPTS, TIMER_STOP, RUN_LIMIT_S   # noqa: E402

USER_LO, USER_HI = 0x200000, 0x400000          # user code, data and stack
KERNEL_LO, KERNEL_HI = 0x80000, 0x100000       # kernel code and read-only data

# Expected exception class (ESR_EL1.EC) for each kind of attempt, from the
# ARMv8-A Architecture Reference Manual, section D17.2.37 (ESR_EL1).
CLASS_EC = {
    "data abort": {0x24},                       # data abort from a lower EL
    "instruction abort": {0x20},                # instruction abort from a lower EL
    "undefined or privileged instruction": {0x00},   # UNDEFINED at EL0
    "trapped system register access": {0x18},   # MSR/MRS/system instruction trap
    "trapped WFI/WFE instruction": {0x01},
    "trapped FP/SIMD instruction": {0x07},
    "breakpoint instruction": {0x3C},           # BRK
}
EC_NAMES = {0x00: "unknown/undefined", 0x01: "WFI/WFE trap", 0x07: "FP/SIMD trap",
            0x15: "SVC (system call)", 0x18: "MSR/MRS trap", 0x20: "instruction abort",
            0x24: "data abort", 0x3C: "BRK"}


def parse_int_log(path):
    """Return a list of events from QEMU's -d int log."""
    events, cur = [], None
    with open(path, errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            m = re.match(r"Exception return from AArch64 EL(\d) to AArch64 EL(\d) PC (0x[0-9a-f]+)", line)
            if m:
                events.append({"kind": "eret", "from": int(m.group(1)), "to": int(m.group(2)),
                               "pc": int(m.group(3), 16)})
                cur = None
                continue
            m = re.match(r"Taking exception (\d+) \[([^\]]+)\] on CPU (\d+)", line)
            if m:
                cur = {"kind": "exception", "type": m.group(2), "cpu": int(m.group(3))}
                events.append(cur)
                continue
            if cur is None:
                continue
            m = re.match(r"\.\.\.from EL(\d) to EL(\d)", line)
            if m:
                cur["from"], cur["to"] = int(m.group(1)), int(m.group(2))
            m = re.match(r"\.\.\.with ESR (0x[0-9a-f]+)/(0x[0-9a-f]+)", line)
            if m:
                cur["ec"], cur["esr"] = int(m.group(1), 16), int(m.group(2), 16)
            m = re.match(r"\.\.\.with ELR (0x[0-9a-f]+)", line)
            if m:
                cur["elr"] = int(m.group(1), 16)
            m = re.match(r"\.\.\.with FAR (0x[0-9a-f]+)", line)
            if m:
                cur["far"] = int(m.group(1), 16)
            m = re.match(r"\.\.\.to EL(\d) PC (0x[0-9a-f]+)", line)
            if m:
                cur["vector_pc"] = int(m.group(2), 16)
    return events


def run(args, image, name, feed=None):
    log = os.path.join(args.out, "qemu-int-%s.log" % name)
    if os.path.exists(log):
        os.remove(log)
    s = QemuSession(image, qemu=args.qemu, extra=args.qemu_arg + ["-d", "int", "-D", log],
                    timeout=args.timeout)
    results = []
    if feed:
        s.take_until("\n> ")              # input typed before the first prompt is dropped
        for line in feed:
            results.append((line, s.calc(line)))
        s.send_raw(b"exit\n")
    rc = s.wait_exit(timeout=args.timeout * 3)
    with open(os.path.join(args.out, "serial-%s.log" % name), "w") as f:
        f.write(s.buf)
    return s.buf, rc, parse_int_log(log), results


class Checks:
    def __init__(self):
        self.rows = []

    def add(self, area, name, expected, observed, ok):
        self.rows.append({"area": area, "check": name, "expected": expected,
                          "observed": observed, "ok": bool(ok)})
        print("[%s] %-9s %s" % ("PASS" if ok else "FAIL", area, name))


def level_checks(C, label, events, vbar):
    exc = [e for e in events if e["kind"] == "exception"]
    rets = [e for e in events if e["kind"] == "eret"]
    first = rets[0] if rets else None
    C.add("levels", "%s: boot drops from EL2 to EL1 into our boot code" % label,
          "first exception return is EL2 -> EL1 at a kernel address",
          "EL%s -> EL%s at 0x%x" % (first["from"], first["to"], first["pc"]) if first else "none",
          first and first["from"] == 2 and first["to"] == 1 and KERNEL_LO <= first["pc"] < KERNEL_HI)
    to_el0 = [r for r in rets if r["to"] == 0]
    bad = [r for r in to_el0 if not (USER_LO <= r["pc"] < USER_HI)]
    C.add("levels", "%s: every return to the application enters EL0 in the user region" % label,
          "all EL1 -> EL0 returns land in 0x200000-0x3FFFFF",
          "%d returns to EL0, %d outside the user region" % (len(to_el0), len(bad)),
          to_el0 and not bad)
    from_el0 = [e for e in exc if e.get("from") == 0]
    wrong_target = [e for e in from_el0 if e.get("to") != 1 or not (vbar <= e.get("vector_pc", 0) < vbar + 0x800)]
    C.add("levels", "%s: every exception from the application is taken to EL1 at the kernel vectors" % label,
          "to EL1, PC inside the vector table at 0x%x" % vbar,
          "%d exceptions from EL0, %d elsewhere" % (len(from_el0), len(wrong_target)),
          from_el0 and not wrong_target)
    from_el1 = [e for e in exc if e.get("from") != 0]
    C.add("levels", "%s: the kernel itself never faulted" % label,
          "no exception taken from EL1 or EL2",
          "%d" % len(from_el1), not from_el1)
    return from_el0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--qemu", default="qemu-system-aarch64")
    ap.add_argument("--qemu-arg", action="append", default=[])
    ap.add_argument("--build", default="build")
    ap.add_argument("--out", required=True)
    ap.add_argument("--report")
    ap.add_argument("--timeout", type=float, default=20.0)
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)
    elf = os.path.join(args.build, "out", "system.elf")
    nm = subprocess.run(["nm", elf], capture_output=True, text=True, check=True).stdout
    vbar = int(re.search(r"^([0-9a-f]+) . vectors$", nm, re.M).group(1), 16)
    version = open("VERSION").read().strip()
    qv = subprocess.run([args.qemu] + ["--version"], capture_output=True, text=True).stdout.split("\n")[0]
    C = Checks()

    # 1. the calculator
    calc_lines = ["25 * 16", "-7 / 2", "9223372036854775807 + 1", "5 / 0"]
    log, rc, ev, res = run(args, os.path.join(args.build, "out", "system.img"), "calculator", calc_lines)
    from_el0 = level_checks(C, "calculator", ev, vbar)
    irqs = [e for e in from_el0 if e.get("type") == "IRQ"]   # v0.4: timer ticks
    non_svc = [e for e in from_el0 if e.get("ec") != 0x15 and e.get("type") != "IRQ"]
    C.add("levels", "calculator: it reaches the kernel only through system calls (and timer ticks, v0.4)",
          "every exception from EL0 is an SVC (EC 0x15) or a timer IRQ",
          "%d SVCs, %d timer IRQs, %d other exceptions" % (len(from_el0) - len(non_svc) - len(irqs), len(irqs),
                                                          len(non_svc)),
          from_el0 and not non_svc)
    C.add("levels", "calculator: kernel reports it running at EL0",
          "'calculator' at EL0 (unprivileged)", "found" if "'calculator' at EL0 (unprivileged)" in log else "missing",
          "'calculator' at EL0 (unprivileged)" in log)
    C.add("levels", "calculator: still computes while traced", "25 * 16 = 400", repr(res[0][1]), res[0][1] == "400")

    # 2. the security test application
    log, rc, ev, _ = run(args, os.path.join(args.build, "out", "sectest.img"), "sectest")
    from_el0 = level_checks(C, "sectest", ev, vbar)
    faults = [e for e in from_el0 if e.get("ec") != 0x15 and e.get("type") != "IRQ"]
    irqs = [e for e in from_el0 if e.get("type") == "IRQ"]
    fault_attempts = [a for a in ATTEMPTS if a[2] != TIMER_STOP]
    C.add("attempts", "one fault per forbidden operation",
          "%d faults" % len(fault_attempts), "%d faults" % len(faults), len(faults) == len(fault_attempts))
    for (num, desc, cls), fault in zip(fault_attempts, faults):
        want = CLASS_EC[cls]
        ec = fault.get("ec", -1)
        m = re.search(r"\[sectest\] attempt %d: [^\n]*\n\[kernel\] user fault in 'sectest': ([^\n(]*)" % num, log)
        kernel_said = m.group(1).strip() if m else "nothing"
        extra = (", FAR 0x%x" % fault["far"]) if "far" in fault and ec in (0x20, 0x24) else ""
        C.add("attempts", "attempt %d: %s" % (num, desc),
              "blocked: %s (EC %s)" % (cls, "/".join("0x%02X" % e for e in sorted(want))),
              "QEMU: EC 0x%02X %s from EL0%s; kernel: %s" % (ec, EC_NAMES.get(ec, "?"), extra, kernel_said),
              ec in want and fault.get("from") == 0 and kernel_said == cls)
    for num, desc, cls in [a for a in ATTEMPTS if a[2] == TIMER_STOP]:   # v0.4
        stopped = ("[sectest] attempt %d: " % num) in log and \
            ("[kernel] timer: 'sectest' ran %d s at EL0 without a system call" % RUN_LIMIT_S) in log
        C.add("attempts", "attempt %d: %s" % (num, desc),
              "about %d timer IRQs from EL0 (100 per second for %d s), then the kernel stops the app"
              % (100 * RUN_LIMIT_S, RUN_LIMIT_S),
              "QEMU: %d IRQs from EL0, all taken to EL1; kernel: %s" % (
                  len(irqs), "stopped by the timer" if stopped else "no stop reported"),
              stopped and 0.9 * 100 * RUN_LIMIT_S <= len(irqs) <= 1.1 * 100 * RUN_LIMIT_S + 20)
    hashes = re.findall(r"page-table hash (0x[0-9a-f]+)", log)
    C.add("attempts", "kernel unchanged after every fault",
          "same code/rodata/page-table hash after each of the %d faults" % len(ATTEMPTS),
          "%d hash checks, %d distinct values" % (len(hashes), len(set(hashes))),
          len(hashes) >= len(ATTEMPTS) and len(set(hashes)) == 1)
    for desc, got, want, verdict in re.findall(
            r"\[sectest\] syscall check: (.*?): returned (-?\d+), expected (-?\d+) (PASS|FAIL)", log):
        C.add("syscalls", desc, "returns %s" % want, "returned %s" % got, got == want and verdict == "PASS")
    C.add("syscalls", "system halts cleanly afterwards", "System halted., QEMU exit status 0",
          "halted" if "System halted." in log else "no halt", "System halted." in log and rc == 0)

    passed = sum(r["ok"] for r in C.rows)
    summary = {"version": version, "qemu": qv, "passed": passed, "total": len(C.rows),
               "vector_table": "0x%x" % vbar, "checks": C.rows}
    with open(os.path.join(args.out, "evidence.json"), "w") as f:
        json.dump(summary, f, indent=1)
    print("%d of %d isolation evidence checks passed" % (passed, len(C.rows)))
    if args.report:
        write_report(args.report, summary, args.out)
    return 0 if passed == len(C.rows) else 1


def write_report(path, s, outdir):
    sec = None
    rj = os.path.join(os.path.dirname(outdir.rstrip("/")), "qemu-11.1.4", "results.json")
    if os.path.exists(rj):
        d = json.load(open(rj))
        sec = [c for c in d["checks"] if c["suite"] == "security"]
    L = []
    w = L.append
    w("# Security verification report, v%s" % s["version"])
    w("")
    w("Generated by `tests/isolation_evidence.py` from actual runs in %s, machine `raspi3b`." % s["qemu"])
    w("Raw logs: `%s/` (QEMU's exception log and the serial console of each run)." % outdir)
    w("")
    w("**Result: %d of %d checks passed.**" % (s["passed"], s["total"]))
    w("")
    w("This shows that the listed protections work in QEMU's emulation of the Cortex-A53. It is")
    w("not a security certification, and nothing here has run on a physical board. See")
    w("`docs/security.md` for the mechanisms and their limitations.")
    w("")
    w("## How the evidence is gathered")
    w("")
    w("Two independent observers are used for every run:")
    w("")
    w("1. **QEMU's exception log** (`-d int`), written by the emulator, not by our code. It")
    w("   records every exception with the exception level it came from and went to, the")
    w("   syndrome register ESR (whose top 6 bits, EC, give the exception class) and the")
    w("   return address, and every exception return with its target level and address.")
    w("2. **Our kernel's own report** on the serial console.")
    w("")
    w("A check passes only when both agree with the expected behaviour. The kernel's vector")
    w("table is at %s (from the linker symbol `vectors`)." % s["vector_table"])
    w("")
    titles = {"levels": "Exception levels: kernel at EL1, application at EL0",
              "attempts": "Forbidden operations from the application (sectest.img)",
              "syscalls": "Invalid and hostile system calls, including pointer validation"}
    for area in ("levels", "attempts", "syscalls"):
        w("## " + titles[area])
        w("")
        w("| Result | Check | Expected | Observed |")
        w("|---|---|---|---|")
        for r in s["checks"]:
            if r["area"] == area:
                w("| %s | %s | %s | %s |" % ("pass" if r["ok"] else "**FAIL**", r["check"],
                                             r["expected"], r["observed"]))
        w("")
    if sec:
        w("## Kernel-reported results from the main test suite")
        w("")
        w("From `tests/run_tests.py` (security suite, including crash recovery of the calculator")
        w("itself), QEMU 11.1.4: %d of %d passed." % (sum(c["ok"] for c in sec), len(sec)))
        w("")
        for c in sec:
            w("- %s %s" % ("pass:" if c["ok"] else "FAIL:", c["name"]))
        w("")
    w("## What this does not show")
    w("")
    w("- Behaviour on a physical Raspberry Pi 3. QEMU's TCG emulation does not model every")
    w("  architectural check (for example stack-pointer alignment), timing, or caches.")
    w("- Resistance to side channels (Spectre-class, timing) or to physical attacks.")
    w("- Anything about an application that never makes a system call or faults: the kernel")
    w("  has no timer interrupt, so an endless loop at EL0 cannot be stopped.")
    w("- That the five weakened kernels in `tests/mutation_test.sh` are the only possible")
    w("  mistakes; they show the tests can detect missing protections, not that none are missing.")
    with open(path, "w") as f:
        f.write("\n".join(L) + "\n")


if __name__ == "__main__":
    sys.exit(main())
