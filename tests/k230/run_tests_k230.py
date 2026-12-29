#!/usr/bin/env python3
"""Tests for the RISC-V (Kendryte K230) images of Intent to Silicon.

    python3 -I tests/k230/run_tests_k230.py [--qemu qemu-system-riscv64]
        [--build build/out] [--out tests/results/latest/k230]
        [--suites boot,functional,tui,errors,security,termination,resources]
        [--mutation]

Every result comes from running the images in QEMU's k230 machine and
reading the serial console; the calculator screen is read through a small
terminal emulator (k230_session.Screen). Standard library only.

--mutation builds deliberately weakened kernels (k230/build.sh with DEFSYMS)
and checks that the security suite fails for each one.
"""
import argparse
import json
import math
import os
import platform
import random
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
from k230_session import K230Session  # noqa: E402

TITLE = "INTENT TO SILICON   RISC-V K230 v"
RESULT_STYLE = "1;33"
ERROR_STYLE = "1;31"


class Results:
    def __init__(self):
        self.items = []

    def check(self, suite, name, ok, detail=""):
        self.items.append((suite, name, bool(ok), detail))
        print("[%s] %-11s %s%s" % ("PASS" if ok else "FAIL", suite, name,
                                   (" -- " + str(detail)[:300]) if (detail and not ok) else ""))
        return ok

    def failed(self):
        return [i for i in self.items if not i[2]]


def start(args, image):
    s = K230Session(image, qemu=args.qemu, timeout=args.timeout)
    s.wait_for("\x1b[J", args.timeout)
    s.quiet(0.2, 2)
    s.sync_screen()
    return s


def result_line(sc):
    return sc.lines()[5][1:-1].strip()


def expr_line(sc):
    return sc.lines()[4][1:-1].strip()


def history(sc):
    return [l[1:-1].strip() for l in sc.lines()[8:14]]


def save(args, name, text):
    with open(os.path.join(args.out, name), "w") as f:
        f.write(text)


def plain(raw):
    return re.sub(r"\x1b\[[0-9;]*[A-Za-z]", "", raw).replace("\r", "")


# ------------------------------------------------------------------ boot
def test_boot(args, R):
    t0 = time.monotonic()
    s = start(args, args.system_img)
    wall = time.monotonic() - t0
    log = plain(s.raw)
    save(args, "boot.log", log)
    sc = s.screen
    R.check("boot", "boot stage ran in M-mode and entered the S-mode kernel",
            "[boot] M-mode: PMP set, traps delegated, entering S-mode kernel" in log)
    R.check("boot", "kernel banner names version %s and the K230" % args.version,
            "[kernel] Intent to Silicon v%s, S-mode kernel on RISC-V K230" % args.version in log)
    m = re.search(r"Sv39 paging on, satp (0x[0-9a-f]+)", log)
    R.check("boot", "Sv39 paging is on (satp mode 8)", m and int(m.group(1), 16) >> 60 == 8,
            m.group(1) if m else "no satp line")
    R.check("boot", "PMP closes the boot stage to the kernel (S-mode read faults)",
            "[kernel] PMP: boot stage unreadable from S-mode: OK" in log)
    m = re.search(r"app in U-mode: code ([\d,]+) B R-X, data ([\d,]+) B RW-, stack 16 KiB RW-, guard page", log)
    R.check("boot", "calculator mapped with W^X: code R-X, data and stack RW-, guard page", m)
    R.check("boot", "calculator started in U-mode", "[kernel] starting 'calculator' in U-mode" in log)
    m = re.search(r"boot took ([\d,]+) us", log)
    us = int(m.group(1).replace(",", "")) if m else None
    args.perf["boot_us_guest"] = us
    R.check("boot", "kernel reports its boot time (boot stage entry to U-mode)", us is not None, log[-300:])
    R.check("boot", "calculator screen drawn with title and version",
            TITLE + args.version in sc.text(), sc.text()[:300])
    top = sc.lines()[0]
    R.check("boot", "screen is a 40-column box", len(top) == 40 and top[0] == "╭" and top[-1] == "╮",
            repr(top))
    R.check("boot", "prompt shown", sc.lines()[18].startswith(">"), repr(sc.lines()[18]))
    s.kill()
    # boot timing over several runs (wall clock includes starting QEMU)
    walls, guest = [wall], [us] if us else []
    for _ in range(args.boot_runs - 1):
        t0 = time.monotonic()
        s = start(args, args.system_img)
        walls.append(time.monotonic() - t0)
        m = re.search(r"boot took ([\d,]+) us", plain(s.raw))
        if m:
            guest.append(int(m.group(1).replace(",", "")))
        s.kill()
    args.perf["boot_to_screen_seconds"] = walls
    args.perf["boot_us_guest_runs"] = guest
    R.check("boot", "%d boots reach the calculator screen" % len(walls), len(walls) == args.boot_runs)


# ------------------------------------------------------------ functional
FIXED = [
    ("2+2", "= 4"), ("0.1+0.2", "= 0.3"), ("7-10", "= -3"), ("6*7", "= 42"), ("10/4", "= 2.5"),
    ("1/3", "= 0.333333333333"), ("2/3", "= 0.666666666667"), ("-2^2", "= -4"), ("(-2)^2", "= 4"),
    ("2^3^2", "= 512"), ("2^10", "= 1024"), ("2^0.5", "= 1.41421356237"), ("2^-2", "= 0.25"),
    ("(-8)^3", "= -512"), ("0^0", "= 1"), ("sqrt(2)", "= 1.41421356237"), ("sqrt 16", "= 4"),
    ("sqrt(0)", "= 0"), ("pi", "= 3.14159265359"), ("e", "= 2.71828182846"), ("2*pi", "= 6.28318530718"),
    ("e^1", "= 2.71828182846"), ("50+10%", "= 55"), ("100-5%", "= 95"), ("200*15%", "= 30"),
    ("8%", "= 0.08"), ("50%", "= 0.5"), ("1e12", "= 1e+12"), ("123456789012", "= 123456789012"),
    ("1e-7", "= 1e-07"), ("0.000001", "= 0.000001"), ("1.5e3", "= 1500"), ("2^-1074", "= 4.94065645841e-324"),
    ("1e-400", "= 0"), ("1e308", "= 1e+308"), ("3*(4+5)", "= 27"), ("((1+2)*(3+4))", "= 21"),
    ("2x3", "= 6"), ("10/3*3", "= 10"), ("0.1*3", "= 0.3"), ("1-0.9", "= 0.1"), ("-0", "= 0"),
    ("99999999999*10", "= 999999999990"), ("999999999999+1", "= 1e+12"), ("sqrt(2)^2", "= 2"),
    ("2^62", "= 4.61168601843e+18"), ("1.23456789012345", "= 1.23456789012"), ("7.5e-3", "= 0.0075"),
]


def py_value(e):
    try:
        v = eval(e.replace("^", "**"), {"__builtins__": {}}, {})
    except (ZeroDivisionError, OverflowError, ValueError, TypeError):
        return None
    if isinstance(v, complex) or v != v or abs(v) == float("inf"):
        return None
    return float(v)


def random_expr(rng, d=0):
    if d > 2 or rng.random() < 0.3:
        k = rng.random()
        if k < 0.4:
            return str(rng.randint(0, 999))
        if k < 0.8:
            return "%.*f" % (rng.randint(1, 4), rng.uniform(0, 1000))
        return "%de%d" % (rng.randint(1, 9), rng.randint(-20, 20))
    op = rng.choice("+-*/^")
    a, b = random_expr(rng, d + 1), random_expr(rng, d + 1)
    if op == "^":
        b = rng.choice(["2", "3", "0.5", "-1", "1.5", str(rng.randint(-6, 6))])
    return "(%s%s%s)" % (a, op, b)


def test_functional(args, R):
    s = start(args, args.system_img)
    bad = []
    for e, want in FIXED:
        got = result_line(s.line(e))
        if got != want:
            bad.append("%s -> %r, want %r" % (e, got, want))
    R.check("functional", "%d fixed calculations give the exact expected display" % len(FIXED), not bad,
            "; ".join(bad))
    # continue from the last result, ans
    s.line("6*7")
    sc = s.line("*2")
    R.check("functional", "a line starting with an operator goes on from the last result (*2 after 42)",
            expr_line(sc) == "ans*2" and result_line(sc) == "= 84", expr_line(sc) + " " + result_line(sc))
    sc = s.line("ans/4")
    R.check("functional", "ans in an expression is the last result", result_line(sc) == "= 21", result_line(sc))
    # memory
    s.line("12.5")
    s.line("ms")
    sc = s.line("m*2")
    R.check("functional", "ms stores, m recalls in an expression (12.5 -> m*2 = 25)", result_line(sc) == "= 25",
            result_line(sc))
    s.line("m+")
    sc = s.line("mr")
    R.check("functional", "m+ adds the last result to memory (12.5 + 25 = 37.5)", result_line(sc) == "= 37.5",
            result_line(sc))
    s.line("10")
    s.line("m-")
    sc = s.line("mr")
    R.check("functional", "m- subtracts the last result (37.5 - 10 = 27.5)", result_line(sc) == "= 27.5",
            result_line(sc))
    s.line("mc")
    sc = s.line("m+1")
    R.check("functional", "mc clears memory (m+1 = 1)", result_line(sc) == "= 1", result_line(sc))
    # random expressions against Python's IEEE 754 doubles
    rng = random.Random(args.seed)
    n = mism = 0
    detail = []
    trips = []
    while n < args.random:
        e = random_expr(rng)
        if len(e) > 48:
            continue
        want = py_value(e)
        got = result_line(s.line(e))
        trips.append(s.last_round_trip)
        n += 1
        ok = True
        if got.startswith("= "):
            g = float(got[2:])
            if want is None:
                ok = False
            elif abs(want) > 1e-300:
                ok = abs(g - want) <= 1e-11 * abs(want)
            else:
                ok = abs(g) <= 1e-300
        elif want is not None and 1e-300 < abs(want) < 1e308:
            ok = False
        if not ok:
            mism += 1
            detail.append("%s -> %s (Python %r)" % (e, got, want))
    args.perf["calc_round_trip_ms"] = [round(1000 * t, 2) for t in trips]
    R.check("functional", "%d random expressions (seed %d) agree with Python to 11 significant digits"
            % (n, args.seed), mism == 0, "; ".join(detail[:5]))
    save(args, "functional.log", plain(s.raw))
    s.kill()


# ------------------------------------------------------------------ TUI
def test_tui(args, R):
    s = start(args, args.system_img)
    sc = s.line("1+1")
    sc = s.line("2+2")
    R.check("tui", "history lists calculations newest first",
            history(sc)[:2] == ["2+2 = 4", "1+1 = 2"], history(sc))
    R.check("tui", "result shown in bold yellow", sc.attr_of("= 4") == RESULT_STYLE, sc.attr_of("= 4"))
    sc = s.line("1/0")
    R.check("tui", "error shown in bold red", sc.attr_of("Division by zero") == ERROR_STYLE,
            sc.attr_of("Division by zero"))
    R.check("tui", "errors are not added to the history", history(sc)[0] == "2+2 = 4", history(sc))
    sc = s.line("12\x7f3+1")
    R.check("tui", "Backspace deletes the last character (12<BS>3+1 = 14)", result_line(sc) == "= 14",
            result_line(sc))
    sc = s.line("999\x15" + "5+5")
    R.check("tui", "Ctrl-U clears the input line", result_line(sc) == "= 10", result_line(sc))
    sc = s.line("\x1b[A")
    R.check("tui", "Up arrow recalls the last input", expr_line(sc) == "5+5" and history(sc)[0] == "5+5 = 10"
            and history(sc)[1] == "5+5 = 10", history(sc))
    sc = s.line("7\x1b[B3")
    R.check("tui", "Down arrow clears the input line", result_line(sc) == "= 3", result_line(sc))
    sc = s.line("SQRT(81)")
    R.check("tui", "upper-case input is accepted (SQRT(81) = 9)", result_line(sc) == "= 9", result_line(sc))
    before = sc.text()
    s.send("\x0c")
    s.quiet(0.3, 2)
    R.check("tui", "Ctrl-L redraws the same screen", s.sync_screen().text() == before)
    mark = len(s.raw)
    sc = s.line("1" * 60)
    R.check("tui", "input stops at 48 characters and rings the bell",
            "\x07" in s.raw[mark:] and result_line(sc) == "= 1.11111111111e+47", result_line(sc))
    R.check("tui", "long text is cut with a marker inside the box",
            sc.lines()[4].count("│") == 2 and "<" in sc.lines()[4], sc.lines()[4])
    sc = s.line("3\r\n4")      # CR LF is one Enter
    R.check("tui", "CR LF counts as one Enter", history(sc)[:2] == ["4 = 4", "3 = 3"], history(sc))
    s.line("5")
    sc = s.line("ms")
    R.check("tui", "memory shown on the status line after ms", "M = 5" in sc.lines()[3], sc.lines()[3])
    s.send("?")
    s.quiet(0.3, 2)
    hs = s.sync_screen().text()
    R.check("tui", "? shows the help screen", "HELP" in hs and "Press any key to return" in hs, hs[:200])
    R.check("tui", "help text fits inside the box", all(len(l) <= 40 for l in hs.splitlines()[:17])
            and ">" not in "".join(l[-3:] for l in hs.splitlines()[1:16]))
    s.send("x")
    s.quiet(0.3, 2)
    sc = s.sync_screen()
    R.check("tui", "any key returns from help to the calculator", TITLE in sc.text() and "M = 5" in sc.text())
    sc = s.line("clear")
    R.check("tui", "clear empties the display and history and keeps memory",
            history(sc)[0] == "" and result_line(sc) == "0" and "M = 5" in sc.lines()[3], sc.text()[:400])
    sc = s.line("ac")
    R.check("tui", "ac also clears memory", "M =" not in sc.lines()[3], sc.lines()[3])
    sc = s.line("help")
    R.check("tui", "help command shows the help screen", "HELP" in s.sync_screen().text())
    s.send("x")
    s.quiet(0.3, 2)
    # robustness: random key presses must never crash the application
    rng = random.Random(3)
    alpha = b"0123456789+-*/^%().e pisrtamc\x7f\x15\x1b[AB?\r\n\x0c"
    for _ in range(30):
        s.send(bytes(rng.choice(alpha) for _ in range(50)).replace(b"?", b"?k"))
        s.quiet(0.05, 1)
    s.send(b"\x15")
    s.quiet(0.2)
    sc = s.line("2+2")
    R.check("tui", "1,500 random key presses: no fault, calculator still correct",
            result_line(sc) == "= 4" and "application fault" not in s.raw and s.proc.poll() is None)
    save(args, "tui.log", plain(s.raw))
    s.kill()


# ---------------------------------------------------------------- errors
ERRORS = [
    ("1/0", "Division by zero"), ("5/(2-2)", "Division by zero"), ("0^-1", "Division by zero"),
    ("sqrt(-1)", "Square root of a negative number"), ("(-8)^(1/3)", "Negative base needs whole exponent"),
    ("1e308*10", "Result too large"), ("2^1024", "Result too large"), ("e^710", "Result too large"),
    ("1e400", "Number out of range"), ("(1+2", "Bracket mismatch at character 5"),
    ("1+2)", "Bracket mismatch at character 4"), ("foo+1", "Unknown word at character 1"),
    ("2+abc", "Unknown word at character 3"), ("1+", "Incomplete expression"),
    ("2**3", "Syntax error at character 3"), ("3..2", "Syntax error at character 3"),
    ("(" * 42 + "1" + ")" * 42, "Too many nested brackets"), ("1 2", "Syntax error at character 3"),
    ("#", "Syntax error at character 1"),
]


def test_errors(args, R):
    s = start(args, args.system_img)
    sc = s.line("m+")
    R.check("errors", "m+ before any result says there is no result yet", result_line(sc) == "No result yet",
            result_line(sc))
    s.line("42")
    for e, want in ERRORS:
        sc = s.line(e)
        R.check("errors", "%s -> %s" % (e if len(e) < 20 else e[:12] + "...", want), result_line(sc) == want,
                result_line(sc))
    sc = s.line("ans")
    R.check("errors", "an error leaves the last result unchanged (ans = 42)", result_line(sc) == "= 42",
            result_line(sc))
    R.check("errors", "no error stopped the application", "application fault" not in s.raw
            and s.proc.poll() is None)
    save(args, "errors.log", plain(s.raw))
    s.kill()


# -------------------------------------------------------------- security
ATTEMPT_CAUSE = {1: "load page fault", 2: "store page fault", 3: "store page fault", 4: "load page fault",
                 5: "instruction page fault", 18: "store page fault", 19: "store page fault",
                 20: "load page fault", 21: "load page fault", 22: "store page fault",
                 23: "instruction page fault", 24: "instruction page fault", 25: "load page fault",
                 26: "store page fault", 30: "breakpoint"}
for _n in list(range(6, 18)) + [27, 28, 29, 31, 32]:   # 31, 32: v0.4 timer CSRs
    ATTEMPT_CAUSE[_n] = "illegal instruction"
ATTEMPT_CAUSE[33] = "TIMER"                           # v0.4: endless loop, stopped by the timer
NUM_ATTEMPTS = 33
LOOP_ATTEMPT = 33
RUN_LIMIT_S = 5
TIMER_STOP = "[kernel] timer: 'sectest' ran 5 s in U-mode without a system call"


def test_security(args, R):
    s = K230Session(args.sectest_img, qemu=args.qemu, timeout=args.timeout)
    try:
        t_loop = s.wait_for("[sectest] attempt %d:" % LOOP_ATTEMPT, 60)
        t_stop = s.wait_for("[kernel] timer: 'sectest'", RUN_LIMIT_S + args.timeout)
        dt = t_stop - t_loop
        R.check("security", "timer stopped the endless loop after about %d s (%.1f s, emulated)"
                % (RUN_LIMIT_S, dt), RUN_LIMIT_S - 0.5 <= dt <= RUN_LIMIT_S + 10, "%.2f s" % dt)
    except TimeoutError as e:
        R.check("security", "timer stopped the endless loop", False, str(e)[:200])
    rc = s.finish(60)
    log = plain(s.raw)
    save(args, "security.log", log)
    R.check("security", "kernel PMP self-check passes", "PMP: boot stage unreadable from S-mode: OK" in log)
    R.check("security", "security test app started in U-mode",
            "[sectest] security test application started in U-mode" in log)
    for num in range(1, NUM_ATTEMPTS + 1):
        m = re.search(r"\[sectest\] attempt %d: ([^\n]*)\n(.*?)(?=\[sectest\] attempt %d:|\[sectest\] all fault|"
                      r"\[sectest\] FAIL|\Z)" % (num, num + 1), log, re.S)
        if not m:
            R.check("security", "attempt %d ran" % num, False, "not found in log")
            continue
        desc, body = m.group(1), m.group(2)
        cause = ATTEMPT_CAUSE[num]
        hit = TIMER_STOP if cause == "TIMER" else "[kernel] application fault: %s (" % cause
        if cause == "TIMER":
            cause = "stopped by the timer"
        ok = hit in body and \
             "integrity check: kernel unchanged" in body and "FAIL" not in body
        R.check("security", "attempt %d blocked: %s -> %s" % (num, desc, cause), ok, body.strip()[:300])
    sys_lines = re.findall(r"\[sectest\] syscall check: (.*?): returned (-?\d+), expected (-?\d+) (PASS|FAIL)", log)
    R.check("security", "16 system call checks ran", len(sys_lines) == 16, len(sys_lines))
    for desc, got, want, verdict in sys_lines:
        R.check("security", "syscall rejected: %s (expected %s)" % (desc, want), verdict == "PASS" and got == want,
                "returned %s" % got)
    R.check("security", "security app reports overall PASS", "[sectest] RESULT: PASS" in log)
    restarts = len(re.findall(r"starting 'sectest' again, run \d+ in U-mode", log))
    R.check("security", "kernel restarted the app after each of the %d faults" % NUM_ATTEMPTS,
            restarts == NUM_ATTEMPTS, restarts)
    R.check("security", "kernel unchanged after every fault (%d integrity checks)" % (NUM_ATTEMPTS + 1),
            log.count("integrity check: kernel unchanged") == NUM_ATTEMPTS + 1 and "INTEGRITY CHECK FAILED" not in log)
    R.check("security", "system halted cleanly through the watchdog (QEMU exit 0)",
            "[boot] reset requested: watchdog armed" in log and rc == 0, rc)
    test_timer_idle(args, R)


def test_timer_idle(args, R):
    """v0.4: the timer must not stop an application that waits for input in
    the kernel, and the calculator keeps working while the timer ticks."""
    s = start(args, args.system_img)
    log = plain(s.raw)
    R.check("security", "timer: boot line reports 100 ticks per second and the %d s limit" % RUN_LIMIT_S,
            "[kernel] timer: supervisor timer (Sstc), 100 ticks per second from the 10 MHz time counter; "
            "an application that runs %d s in U-mode without a system call is stopped" % RUN_LIMIT_S in log)
    R.check("security", "timer: calculator works with the timer on", result_line(s.line("6*7")) == "= 42")
    time.sleep(RUN_LIMIT_S + 2)          # idle at the prompt: waiting in read() is not running
    got = result_line(s.line("1/8"))
    R.check("security", "timer: calculator idle %d s at the prompt is not stopped" % (RUN_LIMIT_S + 2),
            got == "= 0.125" and "[kernel] timer: '" not in s.raw, repr(got))
    s.send("exit\r")
    rc = s.finish(15)
    log = plain(s.raw)
    save(args, "timer-idle.log", log)
    R.check("security", "timer: clean exit and halt", "exited with status 0" in log and rc == 0, log[-200:])


# ----------------------------------------------------------- termination
def test_termination(args, R):
    for cmd in ("exit", "q", "quit"):
        s = start(args, args.system_img)
        s.line("2+2")
        s.send(cmd + "\r")
        t0 = time.monotonic()
        rc = s.finish(15)
        dt = time.monotonic() - t0
        log = plain(s.raw)
        save(args, "termination-%s.log" % cmd, log)
        ok = ("Calculator closed." in log and "[kernel] 'calculator' exited with status 0" in log and
              "integrity check: kernel unchanged" in log and "[kernel] system halt" in log and rc == 0)
        R.check("termination", "'%s' ends the app; kernel checks itself and QEMU exits (status 0, %.1f s)"
                % (cmd, dt), ok, log[-300:])


# ------------------------------------------------------------- resources
def map_symbol(mapfile, name):
    with open(mapfile) as f:
        for line in f:
            m = re.match(r"\s+(0x[0-9a-f]+)\s+%s(?: = |\s*$)" % re.escape(name), line)
            if m:
                return int(m.group(1), 16)
    return None


def test_resources(args, R):
    out = args.build
    img = os.path.getsize(args.system_img)
    kmap = os.path.join(out, "system-riscv64.map")
    if not os.path.exists(kmap):
        kmap = os.path.join(os.path.dirname(out), "k230", "out", "system-riscv64.map")
    sizes = {"system_riscv64_img": img, "sectest_riscv64_img": os.path.getsize(args.sectest_img)}
    if os.path.exists(kmap):
        image_end = map_symbol(kmap, "__image_end")
        kbss_s, kbss_e = map_symbol(kmap, "__kbss_start"), map_symbol(kmap, "__kbss_end")
        ktext = map_symbol(kmap, "__ktext_start")
        blob = map_symbol(kmap, "app_blob")
        boot = 0
        with open(kmap) as f:
            m = re.search(r"^\.boot\s+0x0+\s+0x([0-9a-f]+)", f.read(), re.M)
            boot = int(m.group(1), 16) if m else 0
        sizes.update(boot_stage_code=boot, boot_page_padding=ktext - boot, kernel=blob - ktext,
                     calculator_blob=image_end - blob, kernel_bss=kbss_e - kbss_s)
    s = start(args, args.system_img)
    log = plain(s.raw)
    m = re.search(r"code ([\d,]+) B R-X, data ([\d,]+) B RW-", log)
    code, data = (int(m.group(1).replace(",", "")), int(m.group(2).replace(",", ""))) if m else (0, 0)
    pages = lambda n: (n + 4095) // 4096 * 4096  # noqa: E731
    sizes.update(app_code=code, app_data=data, app_pages=pages(code) + pages(data) + 4 * 4096)
    if "kernel_bss" in sizes:
        sizes["guest_ram_used"] = pages(img) + sizes["kernel_bss"] + sizes["app_pages"]
    rss = None
    try:
        with open("/proc/%d/status" % s.proc.pid) as f:
            for line in f:
                if line.startswith("VmHWM:"):
                    rss = int(line.split()[1]) * 1024
    except OSError:
        pass
    sizes["qemu_host_peak_rss"] = rss
    s.kill()
    args.sizes = sizes
    R.check("resources", "system-riscv64.img is %s bytes (under 64 KiB)" % format(img, ","), img < 65536)
    R.check("resources", "guest RAM in use: %s bytes (image, kernel .bss, app pages)"
            % format(sizes.get("guest_ram_used", 0), ","), sizes.get("guest_ram_used", 0) > 0)
    R.check("resources", "QEMU host peak memory measured: %s" % (
        "%.1f MiB" % (rss / 1048576) if rss else "n/a"), True)


def write_report(args, R):
    total, nfail = len(R.items), len(R.failed())
    p = args.perf
    L = ["# Test report: Intent to Silicon v%s, RISC-V K230" % args.version, "",
         "Run on %s, %s, with %s (machine k230). Every result comes from running the images in QEMU; "
         "nothing is simulated or copied. A physical K230 board has not been tested." % (
             time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime()), platform.platform(), args.qemu_version), "",
         "**Result: %s**, %d of %d checks passed." % ("PASS" if nfail == 0 else "FAIL", total - nfail, total), ""]
    if getattr(args, "sizes", None):
        L += ["## Sizes and memory", ""]
        for k, v in args.sizes.items():
            L.append("- %s: %s" % (k.replace("_", " "), format(v, ",") + " bytes" if isinstance(v, int) else v))
        L.append("")
    L += ["## Performance (emulated, not physical hardware)", ""]
    if p.get("boot_us_guest_runs"):
        g = p["boot_us_guest_runs"]
        L.append("- Boot stage entry to calculator start, measured by the kernel with the time CSR: median %s us "
                 "over %d runs." % (format(int(statistics.median(g)), ","), len(g)))
    if p.get("boot_to_screen_seconds"):
        w = p["boot_to_screen_seconds"]
        L.append("- QEMU start to calculator screen (wall clock, includes starting QEMU): median %.3f s, "
                 "min %.3f s, max %.3f s." % (statistics.median(w), min(w), max(w)))
    if p.get("calc_round_trip_ms"):
        t = p["calc_round_trip_ms"]
        L.append("- Calculation round trip (Enter sent to the redrawn screen complete, about 2 KB of screen "
                 "output): median %.1f ms, max %.1f ms over %d calculations." % (statistics.median(t), max(t), len(t)))
    L.append("")
    for suite in ("boot", "functional", "tui", "errors", "security", "termination", "resources"):
        items = [i for i in R.items if i[0] == suite]
        if not items:
            continue
        L += ["## %s (%d/%d passed)" % (suite.capitalize(), sum(1 for i in items if i[2]), len(items)), ""]
        for _, name, ok, detail in items:
            L.append("- %s %s%s" % ("PASS" if ok else "**FAIL**", name,
                                     "" if ok or not detail else " (%s)" % str(detail).replace("\n", " ")[:200]))
        L.append("")
    with open(os.path.join(args.out, "report.md"), "w") as f:
        f.write("\n".join(L) + "\n")
    with open(os.path.join(args.out, "results.json"), "w") as f:
        json.dump({"version": args.version, "qemu": args.qemu_version, "passed": total - nfail, "total": total,
                   "checks": [{"suite": a, "name": b, "ok": c} for a, b, c, _ in R.items],
                   "perf": p, "sizes": getattr(args, "sizes", {})}, f, indent=2)


MUTANTS = [
    ("app code writable", "MUT_CODE_WRITABLE=1"),
    ("app data and stack executable", "MUT_DATA_EXEC=1"),
    ("system calls skip the pointer check", "MUT_NO_PTR_CHECK=1"),
    ("counters open to U-mode", "MUT_COUNTERS=1"),
    ("PMP leaves the boot stage open", "MUT_PMP_OPEN=1"),
    ("timer interrupt not enabled in sie (v0.4)", "MUT_NO_TIMER=1"),
    ("timer interrupt not delegated to S-mode (v0.4)", "MUT_NO_STI_DELEG=1"),
]


def run_mutation(args):
    caught = 0
    for name, sym in MUTANTS:
        d = tempfile.mkdtemp()
        try:
            env = dict(os.environ, DEFSYMS=sym)
            subprocess.run([os.path.join(ROOT, "k230", "build.sh"), d], check=True, env=env,
                           stdout=subprocess.DEVNULL)
            out = os.path.join(d, "report")
            cmd = [sys.executable, "-I", os.path.abspath(__file__), "--qemu", args.qemu, "--build",
                   os.path.join(d, "out"), "--out", out, "--suites", "security"]
            r = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            rep = os.path.join(out, "report.md")
            if r.returncode != 0 and os.path.exists(rep):
                n = open(rep).read().count("- **FAIL**")
                print("[CAUGHT] %s: %d security checks failed" % (name, n))
                caught += 1
            elif r.returncode == 0:
                print("[MISSED] %s: security tests still passed" % name)
            else:
                print("[ERROR] %s: the test run did not complete" % name)
        finally:
            shutil.rmtree(d, ignore_errors=True)
    print("%d of %d weakened kernels were caught" % (caught, len(MUTANTS)))
    return caught == len(MUTANTS)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--qemu", default=os.environ.get("I2S_QEMU_RISCV", "qemu-system-riscv64"))
    ap.add_argument("--build", default=os.path.join(ROOT, "build", "out"))
    ap.add_argument("--out", default=os.path.join(ROOT, "tests", "results", "latest", "k230"))
    ap.add_argument("--timeout", type=float, default=20.0)
    ap.add_argument("--random", type=int, default=200)
    ap.add_argument("--seed", type=int, default=2026)
    ap.add_argument("--boot-runs", type=int, default=10)
    ap.add_argument("--suites", default="boot,functional,tui,errors,security,termination,resources")
    ap.add_argument("--mutation", action="store_true")
    args = ap.parse_args()
    if args.mutation:
        sys.exit(0 if run_mutation(args) else 1)
    args.system_img = os.path.join(args.build, "system-riscv64.img")
    args.sectest_img = os.path.join(args.build, "sectest-riscv64.img")
    with open(os.path.join(ROOT, "VERSION")) as f:
        args.version = f.read().strip()
    v = subprocess.run([args.qemu, "--version"], capture_output=True, text=True).stdout.split("\n")[0]
    args.qemu_version = v.strip() or args.qemu
    args.perf = {}
    os.makedirs(args.out, exist_ok=True)
    R = Results()
    for name in args.suites.split(","):
        globals()["test_" + name](args, R)
    write_report(args, R)
    nfail = len(R.failed())
    print("%d of %d checks passed" % (len(R.items) - nfail, len(R.items)))
    sys.exit(1 if nfail else 0)


if __name__ == "__main__":
    main()
