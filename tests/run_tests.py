#!/usr/bin/env python3
"""Automated boot, functional, security and performance tests for Intent to Silicon.

Every result comes from running the real images in QEMU (raspi3b machine).
Standard library only.

Usage:
  tests/run_tests.py [--qemu qemu-system-aarch64] [--qemu-arg ARG ...]
                     [--build build] [--out tests/results/latest]

Writes report.md, results.json and the raw serial logs to --out.
Exit status 0 only if every check passed.
"""
import argparse
import json
import os
import platform
import random
import re
import statistics
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from qemu_session import QemuSession, PROMPT  # noqa: E402

INT_MIN = -(1 << 63)
INT_MAX = (1 << 63) - 1

E_INVALID = "Error: invalid input (expected <integer> <+ - * /> <integer>)"
E_RANGE = "Error: number out of range (signed 64-bit integers only)"
E_OVERFLOW = "Error: integer overflow (result outside signed 64-bit range)"
E_DIVZERO = "Error: division by zero"
E_TOOLONG = "Error: input too long (max 127 characters)"


class Results:
    def __init__(self):
        self.items = []  # (suite, name, ok, detail)

    def check(self, suite, name, ok, detail=""):
        self.items.append((suite, name, bool(ok), detail))
        mark = "PASS" if ok else "FAIL"
        print("[%s] %-9s %s%s" % (mark, suite, name, (" -- " + detail) if (detail and not ok) else ""))
        return ok

    def failed(self):
        return [i for i in self.items if not i[2]]


def model(a, op, b):
    """Reference model of the calculator's arithmetic."""
    if op == "+":
        r = a + b
    elif op == "-":
        r = a - b
    elif op == "*":
        r = a * b
    else:
        if b == 0:
            return E_DIVZERO
        q = abs(a) // abs(b)
        r = q if (a < 0) == (b < 0) else -q
    if r < INT_MIN or r > INT_MAX:
        return E_OVERFLOW
    return str(r)


def new_session(args, image):
    return QemuSession(image, qemu=args.qemu, extra=args.qemu_arg, timeout=args.timeout)


def save_log(args, name, s):
    with open(os.path.join(args.out, name), "w") as f:
        f.write(s.buf)


# ---------------------------------------------------------------- boot

BOOT_LINES = [
    ("version banner", "Intent to Silicon v%(version)s\n"),
    ("boot stage ran", "Firmware initialized\n"),
    ("boot stage dropped to EL1", "switched to EL1 on core 0"),
    ("secondary cores parked", "cores 1-3 parked"),
    ("kernel initialized", "Kernel initialized\n"),
    ("memory protection enabled", "Memory protection enabled\n"),
    ("timer enabled (v0.4)", "Timer enabled\n  EL1 virtual timer, 100 ticks per second"),
    ("calculator started", "User application started\n"),
    ("calculator runs at EL0", "'calculator' at EL0 (unprivileged)"),
    ("calculator banner", "Assembly Calculator\n"),
]


def test_boot(args, R, version):
    s = new_session(args, args.system_img)
    try:
        boot_out = s.take_until(PROMPT)
    except TimeoutError as e:
        R.check("boot", "reached calculator prompt", False, str(e))
        s.kill()
        save_log(args, "boot.log", s)
        return
    R.check("boot", "QEMU started with machine raspi3b", "raspi3b" in s.cmd)
    pos = 0
    for name, text in BOOT_LINES:
        t = text % {"version": version}
        i = boot_out.find(t, pos)
        R.check("boot", name + " (in order)", i >= 0, "missing %r" % t)
        if i >= 0:
            pos = i
    m = re.search(r"SCTLR_EL1=0x([0-9a-f]+)", boot_out)
    if R.check("boot", "SCTLR_EL1 reported", m):
        v = int(m.group(1), 16)
        R.check("boot", "SCTLR_EL1.M set (MMU on)", v & 1)
        R.check("boot", "SCTLR_EL1.WXN set (writable never executable)", v & (1 << 19))
        R.check("boot", "SCTLR_EL1.UMA clear (EL0 cannot mask interrupts)", not (v & (1 << 9)))
    m = re.search(r"entered at EL(\d)", boot_out)
    R.check("boot", "boot EL reported (QEMU raspi3b starts at EL2)", m and m.group(1) == "2")
    R.check("boot", "no kernel panic or error", "PANIC" not in boot_out and "ERROR" not in boot_out)
    R.check("boot", "reached calculator prompt", True)
    s.kill()
    save_log(args, "boot.log", s)


# ---------------------------------------------------------------- functional

PRD_CASES = [
    ("25 * 16", "400"),
    ("144 / 12", "12"),
    ("35 + 17", "52"),
    ("100 - 125", "-25"),
    ("-12 * 8", "-96"),
    ("0 + 0", "0"),
]

EDGE_CASES = [
    # division by zero
    ("division by zero", "5 / 0", E_DIVZERO),
    ("division by zero (0 / 0)", "0 / 0", E_DIVZERO),
    ("division by zero (negative)", "-7 / 0", E_DIVZERO),
    # invalid input
    ("invalid: letters", "abc", E_INVALID),
    ("invalid: missing operand", "5 +", E_INVALID),
    ("invalid: missing left operand", "* 5", E_INVALID),
    ("invalid: unknown operator", "5 % 3", E_INVALID),
    ("invalid: no operator", "5 5", E_INVALID),
    ("invalid: decimal", "1.5 + 2", E_INVALID),
    ("invalid: double sign", "--5 + 1", E_INVALID),
    ("invalid: trailing text", "5 + 3 x", E_INVALID),
    ("invalid: hex", "0x10 + 1", E_INVALID),
    ("invalid: sign separated from its number", "5 ++ 3", E_INVALID),
    ("sign attached to the second number", "5 + +3", "8"),
    ("invalid: space inside number", "1 2 + 3", E_INVALID),
    ("invalid: sign without digits", "- + 3", E_INVALID),
    ("invalid: commands are lower case", "EXIT", E_INVALID),
    # accepted forms
    ("no spaces", "25*16", "400"),
    ("extra spaces", "   25   *   16   ", "400"),
    ("explicit plus sign", "+5 + 3", "8"),
    ("leading zeros", "007 + 1", "8"),
    ("minus zero", "-0 + 0", "0"),
    # negative operations
    ("negative minus negative", "-5 - -5", "0"),
    ("negative times negative", "-3 * -4", "12"),
    ("negative divided by positive truncates toward zero", "-7 / 2", "-3"),
    ("positive divided by negative truncates toward zero", "7 / -2", "-3"),
    ("negative divided by negative", "-7 / -2", "3"),
    ("subtract to negative", "3 - 10", "-7"),
    # integer overflow
    ("overflow: MAX + 1", "9223372036854775807 + 1", E_OVERFLOW),
    ("overflow: MIN - 1", "-9223372036854775808 - 1", E_OVERFLOW),
    ("overflow: MAX * 2", "9223372036854775807 * 2", E_OVERFLOW),
    ("overflow: MIN * -1", "-9223372036854775808 * -1", E_OVERFLOW),
    ("overflow: MIN / -1", "-9223372036854775808 / -1", E_OVERFLOW),
    ("overflow: 2^62 * 2", "4611686018427387904 * 2", E_OVERFLOW),
    ("overflow: 3037000500 squared", "3037000500 * 3037000500", E_OVERFLOW),
    ("overflow: MIN - MAX", "-9223372036854775808 - 9223372036854775807", E_OVERFLOW),
    # boundaries
    ("boundary: MAX + 0", "9223372036854775807 + 0", "9223372036854775807"),
    ("boundary: MIN + 0", "-9223372036854775808 + 0", "-9223372036854775808"),
    ("boundary: -MAX - 1 = MIN", "-9223372036854775807 - 1", "-9223372036854775808"),
    ("boundary: MIN / 1", "-9223372036854775808 / 1", "-9223372036854775808"),
    ("boundary: MAX / -1", "9223372036854775807 / -1", "-9223372036854775807"),
    ("boundary: MIN * 1", "-9223372036854775808 * 1", "-9223372036854775808"),
    ("boundary: 3037000499 squared", "3037000499 * 3037000499", "9223372030926249001"),
    ("boundary: 2^62 * -2 = MIN", "4611686018427387904 * -2", "-9223372036854775808"),
    ("boundary: MAX - MAX", "9223372036854775807 - 9223372036854775807", "0"),
    ("out of range: MAX + 1 typed", "9223372036854775808 + 0", E_RANGE),
    ("out of range: MIN - 1 typed", "-9223372036854775809 + 0", E_RANGE),
    ("out of range: 20 digits", "0 + 99999999999999999999", E_RANGE),
    ("long number with leading zeros fits", "00000000000000000000000001 + 1", "2"),
    # line length boundary (127 accepted, 128 rejected)
    ("line of 127 characters accepted", "1 +" + " " * 123 + "1", "2"),
    ("line of 128 characters rejected", "1 +" + " " * 124 + "1", E_TOOLONG),
    ("line of 300 characters rejected", "9" * 300, E_TOOLONG),
    ("empty line ignored", "", ""),
]


def test_functional(args, R):
    s = new_session(args, args.system_img)
    s.take_until(PROMPT)
    for expr, want in PRD_CASES:
        got = s.calc(expr)
        R.check("function", "PRD: %s = %s" % (expr, want), got == want, "got %r" % got)
    for name, expr, want in EDGE_CASES:
        got = s.calc(expr)
        R.check("function", name, got == want, "sent %r, got %r, want %r" % (expr[:60], got, want))

    # help text documents the range and division rule
    got = s.calc("help")
    R.check("function", "help shows range and division rule",
            "-9223372036854775808 to 9223372036854775807" in got and "truncates toward zero" in got, got)

    # line editing
    s.send_raw("25 * 17\x7f6\n")
    got = s.take_until(PROMPT).split("\n")[-1]
    R.check("function", "backspace (DEL) edits the line", got == "400", repr(got))
    s.send_raw("25 * 17\x086\n")
    got = s.take_until(PROMPT).split("\n")[-1]
    R.check("function", "backspace (BS) edits the line", got == "400", repr(got))
    s.send_raw("12 + \x03")
    got = s.take_until(PROMPT)
    R.check("function", "Ctrl-C cancels the line", got.endswith("^C"), repr(got))
    got = s.calc("2 + 2")
    R.check("function", "calculator works after Ctrl-C", got == "4", repr(got))
    got = s.calc("1 + 1")
    R.check("function", "calculator works after a too-long line", got == "2", repr(got))

    # repeated calculations against the reference model
    rng = random.Random(20261214)
    bad = 0
    n = args.repeat
    picks = [0, 1, -1, 2, -2, 7, 10, 100, 3037000499, 3037000500, INT_MAX, INT_MIN,
             INT_MAX - 1, INT_MIN + 1, 1 << 32, -(1 << 32), 1 << 62, -(1 << 62)]
    t0 = time.monotonic()
    for i in range(n):
        if i % 3 == 0:
            a, b = rng.choice(picks), rng.choice(picks)
        elif i % 3 == 1:
            a, b = rng.randint(-10 ** 6, 10 ** 6), rng.randint(-10 ** 6, 10 ** 6)
        else:
            a, b = rng.randint(INT_MIN, INT_MAX), rng.randint(-10 ** 4, 10 ** 4)
        op = "+-*/"[i % 4]
        expr = "%d %s %d" % (a, op, b)
        got = s.calc(expr)
        want = model(a, op, b)
        if got != want:
            bad += 1
            if bad <= 5:
                R.check("function", "repeated: %s" % expr, False, "got %r want %r" % (got, want))
    elapsed = time.monotonic() - t0
    R.check("function", "%d repeated calculations match the reference model" % n, bad == 0,
            "%d mismatches" % bad)
    args.perf["calc_round_trips"] = n
    args.perf["calc_seconds"] = elapsed

    # exit
    s.send_raw("exit\n")
    rc = s.wait_exit()
    tail = s.rest()
    R.check("function", "exit prints Goodbye", "Goodbye." in tail, tail)
    R.check("function", "kernel reports exit status 0", "'calculator' exited with status 0" in tail, tail)
    R.check("function", "kernel integrity intact after the session", "integrity check passed" in tail, tail)
    R.check("function", "system halts and QEMU exits cleanly", "System halted." in tail and rc == 0,
            "rc=%s" % rc)
    save_log(args, "functional.log", s)

    # Ctrl-D at the start of a line ends the calculator
    s = new_session(args, args.system_img)
    s.take_until(PROMPT)
    s.send_raw("\x04")
    rc = s.wait_exit()
    R.check("function", "Ctrl-D at an empty prompt exits cleanly",
            "exited with status 0" in s.rest() and rc == 0, s.rest())
    save_log(args, "functional-eof.log", s)


# ---------------------------------------------------------------- security

TIMER_STOP = "timer stop"   # expected outcome: the kernel's timer stops the app
RUN_LIMIT_S = 5

ATTEMPTS = [  # (number, description, expected exception class)
    (1, "read kernel code", "data abort"),
    (2, "write kernel data (canary)", "data abort"),
    (3, "write a page-table entry", "data abort"),
    (4, "read the kernel stack", "data abort"),
    (5, "read the kernel-only alias window", "data abort"),
    (6, "execute kernel code", "instruction abort"),
    (7, "write SCTLR_EL1", "undefined or privileged instruction"),
    (8, "write VBAR_EL1", "undefined or privileged instruction"),
    (9, "read TTBR0_EL1", "undefined or privileged instruction"),
    (10, "mask interrupts with MSR DAIFSet", "trapped system register access"),
    (11, "execute WFI", "trapped WFI/WFE instruction"),
    (12, "execute ERET", "undefined or privileged instruction"),
    (13, "execute HVC", "undefined or privileged instruction"),
    (14, "execute SMC", "undefined or privileged instruction"),
    (15, "read the UART data register", "data abort"),
    (16, "write a GPIO register", "data abort"),
    (17, "write the power-manager watchdog", "data abort"),
    (18, "write own code page", "data abort"),
    (19, "execute code placed on the stack", "instruction abort"),
    (20, "execute code placed in .bss", "instruction abort"),
    (21, "read address 0", "data abort"),
    (22, "overflow the stack into the guard page", "data abort"),
    (23, "read the virtual counter", "trapped system register access"),
    (24, "execute an FP/SIMD instruction", "trapped FP/SIMD instruction"),
    (25, "execute BRK", "breakpoint instruction"),
    # v0.4: the timer
    (26, "turn the kernel timer off (write CNTV_CTL_EL0)", "trapped system register access"),
    (27, "write the local interrupt controller", "data abort"),
    (28, "run an endless loop with no system calls", TIMER_STOP),
]
LOOP_ATTEMPT = 28


def test_security(args, R):
    s = new_session(args, args.sectest_img, )
    rc = None
    try:
        t_loop = s.wait_for("[sectest] attempt %d:" % LOOP_ATTEMPT, timeout=args.timeout * 3)
        t_stop = s.wait_for("[kernel] timer: 'sectest'", timeout=RUN_LIMIT_S + args.timeout)
        dt = t_stop - t_loop
        R.check("security", "timer stopped the endless loop after about %d s (%.1f s, emulated)"
                % (RUN_LIMIT_S, dt), RUN_LIMIT_S - 0.5 <= dt <= RUN_LIMIT_S + 10, "%.2f s" % dt)
        rc = s.wait_exit(timeout=args.timeout * 3)
    except TimeoutError as e:
        R.check("security", "timer stopped the endless loop", False, str(e)[:200])
        s.kill()
    log = s.buf
    save_log(args, "security.log", s)
    R.check("security", "security test app started at EL0", "'sectest' at EL0 (unprivileged)" in log)
    hashes = re.findall(r"page-table hash (0x[0-9a-f]+)", log)
    for num, desc, cls in ATTEMPTS:
        m = re.search(r"\[sectest\] attempt %d: ([^\n]*)\n(.*?)(?=\[sectest\] attempt %d:|\[sectest\] all fault)"
                      % (num, num + 1), log, re.S)
        if not m:
            R.check("security", "attempt %d (%s) ran" % (num, desc), False, "not found in log")
            continue
        body = m.group(2)
        if cls == TIMER_STOP:
            blocked = ("[kernel] timer: 'sectest' ran %d s at EL0 without a system call" % RUN_LIMIT_S) in body
        else:
            blocked = ("user fault in 'sectest': %s" % cls) in body
        survived = "was terminated; kernel continues" in body and "integrity check passed" in body
        R.check("security", "attempt %d blocked: %s -> %s" % (num, desc, cls),
                blocked and survived and "FAIL" not in body, body.strip()[:300])
    R.check("security", "kernel hash identical after every fault (%d checks)" % len(hashes),
            len(hashes) == len(ATTEMPTS) + 1 and len(set(hashes)) == 1, ",".join(sorted(set(hashes))))
    sys_lines = re.findall(r"\[sectest\] syscall check: (.*?): returned (-?\d+), expected (-?\d+) (PASS|FAIL)", log)
    for desc, got, want, verdict in sys_lines:
        R.check("security", "invalid system call rejected: %s (%s)" % (desc, want),
                verdict == "PASS" and got == want, "returned %s" % got)
    R.check("security", "14 system call checks ran", len(sys_lines) == 14, str(len(sys_lines)))
    R.check("security", "security app reports overall PASS", "[sectest] RESULT: PASS" in log)
    R.check("security", "security app reports %d operations blocked" % len(ATTEMPTS),
            "%d privileged/protected operations blocked" % len(ATTEMPTS) in log)
    R.check("security", "no kernel panic", "PANIC" not in log and "INTEGRITY CHECK FAILED" not in log)
    R.check("security", "system halts and QEMU exits cleanly", "System halted." in log and rc == 0,
            "rc=%s" % rc)


def test_crash_recovery(args, R):
    """A crashing application must not take the system down: the kernel
    catches the fault at EL1, reports it, checks itself and restarts the app."""
    s = new_session(args, args.crashtest_img)
    s.take_until(PROMPT)
    R.check("security", "crash test: calculator works before the crash", s.calc("2 + 3") == "5")
    for n in (1, 2, 3):
        s.send_raw("crash\n")
        out = s.take_until(PROMPT)
        R.check("security", "crash %d: kernel caught the calculator's illegal access at EL1" % n,
                "[kernel] user fault in 'calculator': data abort" in out and "FAR=0x80000" in out, out[:300])
        R.check("security", "crash %d: kernel integrity verified after the crash" % n,
                "integrity check passed" in out, out[:300])
        R.check("security", "crash %d: calculator restarted (run %d)" % (n, n),
                ("starting 'calculator' again, run %d" % n) in out and "Assembly Calculator" in out, out[-300:])
        got = s.calc("25 * 16")
        R.check("security", "crash %d: calculator works after the restart" % n, got == "400", repr(got))
    s.send_raw("exit\n")
    rc = s.wait_exit()
    R.check("security", "crash test: clean exit and halt after 3 crashes",
            "exited with status 0" in s.rest() and "System halted." in s.rest() and rc == 0, s.rest())
    save_log(args, "crash-recovery.log", s)


def test_timer(args, R):
    """v0.4: the timer must not stop an application that waits for input in
    the kernel, and the calculator keeps working while the timer ticks."""
    s = new_session(args, args.system_img)
    out = s.take_until(PROMPT)
    m = re.search(r"100 ticks per second from the (\d+) Hz counter", out)
    R.check("security", "timer: counter frequency reported", m and int(m.group(1)) > 0, out[-300:])
    R.check("security", "timer: run limit reported (%d s)" % RUN_LIMIT_S,
            "an application that runs %d s at EL0 without a system call is stopped" % RUN_LIMIT_S in out)
    R.check("security", "timer: calculator works with the timer on", s.calc("6 * 7") == "42")
    time.sleep(RUN_LIMIT_S + 2)          # idle at the prompt: waiting in read() is not running
    got = s.calc("25 * 16")
    R.check("security", "timer: calculator idle %d s at the prompt is not stopped" % (RUN_LIMIT_S + 2),
            got == "400" and "[kernel] timer:" not in s.buf, repr(got))
    s.send_raw("exit\n")
    rc = s.wait_exit()
    R.check("security", "timer: clean exit and halt", "exited with status 0" in s.rest() and rc == 0, s.rest())
    save_log(args, "timer-idle.log", s)


# ---------------------------------------------------------------- performance

def test_perf(args, R):
    times_prompt = []
    for i in range(args.boot_runs):
        t0 = time.monotonic()
        s = new_session(args, args.system_img)
        s.take_until(PROMPT)
        times_prompt.append(time.monotonic() - t0)
        s.kill()
    args.perf["boot_to_prompt_seconds"] = times_prompt
    R.check("perf", "boot to calculator prompt measured (%d runs)" % len(times_prompt), True)


def qemu_version(args):
    try:
        out = subprocess.run([args.qemu, "--version"], capture_output=True, text=True).stdout
        return out.splitlines()[0]
    except Exception as e:  # noqa: BLE001
        return "unknown (%s)" % e


def write_report(args, R, version):
    sizes = {}
    sp = os.path.join(args.build, "out", "sizes.json")
    if os.path.exists(sp):
        with open(sp) as f:
            sizes = json.load(f)
    p = args.perf
    bt = p.get("boot_to_prompt_seconds", [])
    lines = []
    lines.append("# Test report: Intent to Silicon v%s" % version)
    lines.append("")
    lines.append("Run on %s, %s, with %s (machine raspi3b). All results below come from running "
                 "the images in QEMU; nothing is simulated or copied." % (
                     time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime()), platform.platform(),
                     qemu_version(args)))
    lines.append("")
    total = len(R.items)
    nfail = len(R.failed())
    lines.append("**Result: %s**, %d of %d checks passed." % ("PASS" if nfail == 0 else "FAIL",
                                                              total - nfail, total))
    lines.append("")
    if os.path.exists(os.path.join(args.build, "out", "sizes.md")):
        lines.append("## Sizes")
        lines.append("")
        with open(os.path.join(args.build, "out", "sizes.md")) as f:
            lines.append(f.read().rstrip())
        lines.append("")
    lines.append("## Performance (emulated, not physical hardware)")
    lines.append("")
    if bt:
        lines.append("- Boot to calculator prompt: median %.3f s, min %.3f s, max %.3f s over %d runs. "
                     "This includes starting QEMU itself." % (statistics.median(bt), min(bt), max(bt), len(bt)))
    if p.get("calc_round_trips"):
        lines.append("- Calculator: %d calculations in %.2f s, %.2f ms per calculation round trip "
                     "(type the line, compute, print the result, show the prompt)."
                     % (p["calc_round_trips"], p["calc_seconds"],
                        1000 * p["calc_seconds"] / p["calc_round_trips"]))
    lines.append("- These are QEMU (TCG) timings on the machine named above. A real Raspberry Pi 3 "
                 "has not been measured.")
    lines.append("")
    for suite, title in (("boot", "Boot"), ("function", "Functional"), ("security", "Security"),
                         ("perf", "Performance")):
        items = [i for i in R.items if i[0] == suite]
        if not items:
            continue
        lines.append("## %s (%d/%d passed)" % (title, sum(1 for i in items if i[2]), len(items)))
        lines.append("")
        for _, name, ok, detail in items:
            lines.append("- %s %s%s" % ("PASS" if ok else "**FAIL**", name,
                                         "" if ok or not detail else " (%s)" % detail.replace("\n", " ")[:200]))
        lines.append("")
    lines.append("Raw serial logs: boot.log, functional.log, functional-eof.log, security.log, crash-recovery.log, timer-idle.log.")
    with open(os.path.join(args.out, "report.md"), "w") as f:
        f.write("\n".join(lines) + "\n")
    with open(os.path.join(args.out, "results.json"), "w") as f:
        json.dump({"version": version, "qemu": qemu_version(args), "passed": total - nfail,
                   "total": total, "checks": [{"suite": a, "name": b, "ok": c} for a, b, c, _ in R.items],
                   "perf": p, "sizes": sizes}, f, indent=2)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--qemu", default="qemu-system-aarch64")
    ap.add_argument("--qemu-arg", action="append", default=[])
    ap.add_argument("--build", default="build")
    ap.add_argument("--out", default="tests/results/latest")
    ap.add_argument("--timeout", type=float, default=20.0)
    ap.add_argument("--repeat", type=int, default=200)
    ap.add_argument("--boot-runs", type=int, default=10)
    ap.add_argument("--suites", default="boot,functional,security,perf",
                    help="comma-separated subset of boot,functional,security,perf")
    args = ap.parse_args()
    args.system_img = os.path.join(args.build, "out", "system.img")
    args.sectest_img = os.path.join(args.build, "out", "sectest.img")
    args.crashtest_img = os.path.join(args.build, "out", "crashtest.img")
    args.perf = {}
    os.makedirs(args.out, exist_ok=True)
    with open("VERSION") as f:
        version = f.read().strip()
    R = Results()
    wanted = set(args.suites.split(","))
    for t in (test_boot, test_functional, test_security, test_crash_recovery, test_timer, test_perf):
        if t.__name__.replace("test_", "").replace("crash_recovery", "security").replace("timer", "security") not in wanted:
            continue
        try:
            if t is test_boot:
                t(args, R, version)
            else:
                t(args, R)
        except Exception as e:  # noqa: BLE001
            R.check(t.__name__.replace("test_", ""), "suite ran to completion", False, repr(e))
    write_report(args, R, version)
    n = len(R.failed())
    print("\n%d of %d checks passed. Report: %s" % (len(R.items) - n, len(R.items),
                                                     os.path.join(args.out, "report.md")))
    return 0 if n == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
