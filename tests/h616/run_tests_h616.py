#!/usr/bin/env python3
"""Tests for the Orange Pi Zero 2 (Allwinner H616) images of Intent to Silicon.

    python3 -I tests/h616/run_tests_h616.py [--qemu PATH-TO-PATCHED-qemu-system-aarch64]
        [--build build/h616/out] [--out tests/results/latest/h616]
        [--suites boot,functional,tui,errors,security,termination,resources] [--mutation]

The images run in the orangepi-zero2 machine that this project adds to QEMU
(qemu/patches). The calculator is the same program as the K230 one, ported
to ARM64, so the functional, TUI and error suites are the K230 suites run
against this image. Boot, security, termination and resources are H616
specific. Standard library only.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "k230"))
import run_tests_k230 as K  # noqa: E402
from h616_session import H616Session  # noqa: E402

K.TITLE = "INTENT TO SILICON   H616 ARM64 v"
plain, save, Results = K.plain, K.save, K.Results


def start(args, image):
    s = H616Session(image, qemu=args.qemu, timeout=args.timeout)
    s.wait_for("\x1b[J", args.timeout)
    s.quiet(0.2, 2)
    s.sync_screen()
    return s


K.start = start   # the shared calculator suites start sessions through this


# ------------------------------------------------------------------ boot
def test_boot(args, R):
    t0 = time.monotonic()
    s = start(args, args.system_img)
    wall = time.monotonic() - t0
    log = plain(s.raw)
    save(args, "boot.log", log)
    sc = s.screen
    R.check("boot", "banner names version %s" % args.version, ("Intent to Silicon v%s\n" % args.version) in log)
    R.check("boot", "boot ROM model loaded BOOT0 from the SD card and the core entered it at EL3",
            "BOOT0 (ARM64 assembly) from the H616 boot ROM: entered at EL3, switched to EL1 on core 0" in log)
    R.check("boot", "secondary cores parked, UART0 (16550) set up at 115200 8N1",
            "cores 1-3 parked, H616 UART0 (16550) at 115200 8N1" in log)
    R.check("boot", "EL1 kernel with three system calls",
            "EL1 kernel (ARM64 assembly), exception vectors at 0x20800, system calls: read(63) write(64) exit(93)"
            in log)
    m = re.search(r"MMU on, SCTLR_EL1=(0x[0-9a-f]+)", log)
    v = int(m.group(1), 16) if m else 0
    R.check("boot", "MMU on with WXN (SCTLR_EL1 M and WXN bits set)", m and v & 1 and v & (1 << 19),
            m.group(1) if m else "no SCTLR line")
    R.check("boot", "calculator started at EL0, entry 0x34040",
            "'calculator' at EL0 (unprivileged), entry 0x34040" in log)
    R.check("boot", "calculator screen drawn with title and version", K.TITLE + args.version in sc.text(),
            sc.text()[:300])
    top = sc.lines()[0]
    R.check("boot", "screen is a 40-column box", len(top) == 40 and top[0] == "╭" and top[-1] == "╮", repr(top))
    R.check("boot", "prompt shown", sc.lines()[18].startswith(">"), repr(sc.lines()[18]))
    s.kill()
    walls = [wall]
    for _ in range(args.boot_runs - 1):
        t0 = time.monotonic()
        start(args, args.system_img).kill()
        walls.append(time.monotonic() - t0)
    args.perf["boot_to_screen_seconds"] = walls
    R.check("boot", "%d boots reach the calculator screen" % len(walls), len(walls) == args.boot_runs)


# -------------------------------------------------------------- security
ATTEMPTS = [  # (number, expected exception text)
    (1, "data abort (EC=0x24, permission fault, level 3)"), (2, "data abort (EC=0x24, permission fault, level 3)"),
    (3, "data abort (EC=0x24, permission fault, level 3)"), (4, "data abort (EC=0x24, permission fault, level 3)"),
    (5, "data abort (EC=0x24, permission fault, level 3)"),
    (6, "instruction abort (EC=0x20, permission fault, level 3)"),
    (7, "undefined or privileged instruction"), (8, "undefined or privileged instruction"),
    (9, "undefined or privileged instruction"), (10, "trapped system register access"),
    (11, "trapped WFI/WFE instruction"), (12, "undefined or privileged instruction"),
    (13, "undefined or privileged instruction"), (14, "undefined or privileged instruction"),
    (15, "data abort (EC=0x24, permission fault, level 2)"), (16, "data abort (EC=0x24, permission fault, level 2)"),
    (17, "data abort (EC=0x24, permission fault, level 2)"), (18, "data abort (EC=0x24, permission fault, level 3)"),
    (19, "instruction abort (EC=0x20, permission fault, level 3)"),
    (20, "instruction abort (EC=0x20, permission fault, level 3)"),
    (21, "data abort (EC=0x24, translation fault, level 3)"), (22, "data abort (EC=0x24, translation fault, level 3)"),
    (23, "trapped system register access"), (24, "trapped system register access"),
    (25, "breakpoint instruction"),
    # v0.4: the timer
    (26, "trapped system register access"), (27, "data abort (EC=0x24, permission fault, level 2)"),
    (28, "TIMER"),
]
TIMER_STOP = "[kernel] timer: 'sectest' ran 5 s at EL0 without a system call"
RUN_LIMIT_S = 5


def test_security(args, R):
    s = H616Session(args.sectest_img, qemu=args.qemu, timeout=args.timeout)
    try:
        t_loop = s.wait_for("[sectest] attempt 28:", 60)
        t_stop = s.wait_for("[kernel] timer: 'sectest'", RUN_LIMIT_S + args.timeout)
        dt = t_stop - t_loop
        R.check("security", "timer stopped the endless loop after about %d s (%.1f s, emulated)"
                % (RUN_LIMIT_S, dt), RUN_LIMIT_S - 0.5 <= dt <= RUN_LIMIT_S + 10, "%.2f s" % dt)
    except TimeoutError as e:
        R.check("security", "timer stopped the endless loop", False, str(e)[:200])
    rc = s.finish(60)
    log = plain(s.raw)
    save(args, "security.log", log)
    R.check("security", "security test app started at EL0", "'sectest' at EL0 (unprivileged)" in log)
    for num, cause in ATTEMPTS:
        m = re.search(r"\[sectest\] attempt %d: ([^\n]*)\n(.*?)(?=\[sectest\] attempt %d:|\[sectest\] all fault|\Z)"
                      % (num, num + 1), log, re.S)
        if not m:
            R.check("security", "attempt %d ran" % num, False, "not found in log")
            continue
        desc, body = m.group(1), m.group(2)
        hit = TIMER_STOP if cause == "TIMER" else "user fault in 'sectest': " + cause
        if cause == "TIMER":
            cause = "stopped by the timer"
        ok = hit in body and "was terminated; kernel continues" in body \
            and "integrity check passed" in body and "FAIL" not in body
        R.check("security", "attempt %d blocked: %s -> %s" % (num, desc, cause), ok, body.strip()[:300])
    hashes = re.findall(r"page-table hash (0x[0-9a-f]+)", log)
    R.check("security", "kernel hash identical after every fault (%d checks)" % len(hashes),
            len(hashes) == len(ATTEMPTS) + 1 and len(set(hashes)) == 1, ",".join(sorted(set(hashes))))
    sys_lines = re.findall(r"\[sectest\] syscall check: (.*?): returned (-?\d+), expected (-?\d+) (PASS|FAIL)", log)
    R.check("security", "14 system call checks ran", len(sys_lines) == 14, len(sys_lines))
    for desc, got, want, verdict in sys_lines:
        R.check("security", "syscall rejected: %s (expected %s)" % (desc, want), verdict == "PASS" and got == want,
                "returned %s" % got)
    R.check("security", "security app reports overall PASS", "[sectest] RESULT: PASS" in log)
    R.check("security", "no kernel panic", "PANIC" not in log and "INTEGRITY CHECK FAILED" not in log)
    R.check("security", "system halted through the H616 watchdog (QEMU exit 0)",
            "System halted." in log and rc == 0, rc)
    R.check("security", "security app reports %d operations blocked" % len(ATTEMPTS),
            "%d privileged/protected operations blocked" % len(ATTEMPTS) in log)
    test_timer_idle(args, R)


def test_timer_idle(args, R):
    """v0.4: the timer must not stop an application that waits for input in
    the kernel, and the calculator keeps working while the timer ticks."""
    s = start(args, args.system_img)
    log = plain(s.raw)
    R.check("security", "timer: boot line reports 100 ticks per second and the %d s limit" % RUN_LIMIT_S,
            "Timer enabled\n  EL1 virtual timer via the GIC-400, 100 ticks per second from the 24000000 Hz "
            "counter: an application that runs %d s at EL0 without a system call is stopped" % RUN_LIMIT_S in log)
    R.check("security", "timer: calculator works with the timer on", K.result_line(s.line("6*7")) == "= 42")
    time.sleep(RUN_LIMIT_S + 2)          # idle at the prompt: waiting in read() is not running
    got = K.result_line(s.line("1/8"))
    R.check("security", "timer: calculator idle %d s at the prompt is not stopped" % (RUN_LIMIT_S + 2),
            got == "= 0.125" and "[kernel] timer:" not in s.raw, repr(got))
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
              "integrity check passed" in log and "System halted." in log and rc == 0)
        R.check("termination", "'%s' ends the app; kernel checks itself, watchdog resets, QEMU exits "
                "(status 0, %.1f s)" % (cmd, dt), ok, log[-300:])


# ------------------------------------------------------------- resources
def section_sizes(mapfile):
    """Per-object .text.boot/.text/.rodata sizes from the linker map."""
    sizes = {}
    pat = re.compile(r"^ (\.text\.boot|\.text|\.rodata)\s+0x[0-9a-f]+\s+0x([0-9a-f]+) \S*/(\w+)\.o$")
    with open(mapfile) as f:
        for line in f:
            m = pat.match(line.rstrip())
            if m:
                sizes[(m.group(3), m.group(1))] = int(m.group(2), 16)
    return sizes


def test_resources(args, R):
    boot0 = os.path.join(args.build, "boot0-h616.bin")
    kmap = os.path.join(args.build, "sdcard-h616.map")
    b0 = os.path.getsize(boot0)
    sz = section_sizes(kmap)
    boot = sz.get(("k_boot", ".text.boot"), 0) + sz.get(("k_boot", ".rodata"), 0)
    kern = sum(v for (o, sec), v in sz.items() if o.startswith("k_") and o != "k_boot")
    calc = sz.get(("blob_calculator", ".rodata"), 0)
    sizes = {"boot0_h616_bin": b0, "boot_stage_with_egon_header": boot, "kernel": kern,
             "calculator_blob": calc, "padding": b0 - boot - kern - calc,
             "sdcard_h616_img": os.path.getsize(args.system_img)}
    with open(os.path.join(args.build, "calculator.bin"), "rb") as f:
        hdr = f.read(64)
    rx, rwf, rwm = (int.from_bytes(hdr[o:o + 8], "little") for o in (16, 24, 32))
    sizes.update(calculator_header=64, calculator_code_and_rodata=rx - 64, calculator_data=rwf,
                 calculator_bss_pages=rwm)
    # guest RAM: BOOT0 in SRAM, kernel .bss 4 KiB, kernel stack 8 KiB, page tables 12 KiB,
    # the app's code pages and data pages, and the 32 KiB user stack
    sizes["guest_ram_used"] = b0 + 4096 + 8192 + 3 * 4096 + (rx + 4095) // 4096 * 4096 + rwm + 0x8000
    s = start(args, args.system_img)
    rss = None
    try:
        with open("/proc/%d/status" % s.proc.pid) as f:
            for line in f:
                if line.startswith("VmHWM:"):
                    rss = int(line.split()[1]) * 1024
    except OSError:
        pass
    s.kill()
    sizes["qemu_host_peak_rss"] = rss
    args.sizes = sizes
    R.check("resources", "BOOT0 is %s bytes (H616 boot ROM limit 48 KiB)" % format(b0, ","), b0 <= 49152)
    R.check("resources", "size parts add up: boot %d + kernel %d + calculator %d + padding %d"
            % (boot, kern, calc, sizes["padding"]), boot and kern and calc and sizes["padding"] >= 0)
    R.check("resources", "everything runs in on-chip SRAM: %s bytes in use, DRAM untouched"
            % format(sizes["guest_ram_used"], ","), sizes["guest_ram_used"] <= 0x58000 - 0x20000)
    R.check("resources", "QEMU host peak memory measured: %s" % (
        "%.1f MiB" % (rss / 1048576) if rss else "n/a"), True)


# -------------------------------------------------------------- mutation
MUTANTS = [  # name, file under h616/, sed expression
    ("kernel data writable from EL0", "kernel/mmu.s",
     r"s/^\.equ K_RW,    D_PAGE | D_NORMAL | D_ISH | D_AF | D_AP_KRW/.equ K_RW,    D_PAGE | D_NORMAL | D_ISH | D_AF | D_AP_URW/"),
    ("kernel code readable from EL0", "kernel/mmu.s",
     r"s/^\.equ K_TEXT,  D_PAGE | D_NORMAL | D_ISH | D_AF | D_AP_KRO/.equ K_TEXT,  D_PAGE | D_NORMAL | D_ISH | D_AF | D_AP_URO/"),
    ("peripherals open to EL0", "kernel/mmu.s",
     r"s/^\.equ DEVICE,  D_BLOCK | D_DEVICE | D_AF | D_AP_KRW/.equ DEVICE,  D_BLOCK | D_DEVICE | D_AF | D_AP_URW/"),
    # WXN alone already makes writable pages non-executable, so this mutant drops both guards
    ("user data executable (UXN and WXN off)", "kernel/mmu.s",
     r"s/^\.equ U_RW,    D_PAGE | D_NORMAL | D_ISH | D_AF | D_AP_URW | D_UXN | D_PXN/.equ U_RW,    D_PAGE | D_NORMAL | D_ISH | D_AF | D_AP_URW | D_PXN/;"
     r"s/ | (1 << 12) | (1 << 19))/ | (1 << 12))/"),
    ("write() skips the buffer check", "kernel/exceptions.s", r"0,/bl      user_range_ok/s//mov     x0, #1/"),
    ("counters open to EL0", "kernel/kmain.s", r"s/msr     cntkctl_el1, xzr/mov x9, #3\n    msr     cntkctl_el1, x9/"),
    # v0.4: the timer
    ("timer interrupt not enabled in the GIC (v0.4)", "kernel/timer.s",
     r"s/^    str     w2, \[x1, #GICD_ISENABLER0\]/    nop/"),
    ("virtual timer open to EL0, CNTKCTL_EL1.EL0VTEN (v0.4)", "kernel/kmain.s",
     r"s/msr     cntkctl_el1, xzr/mov x9, #(1 << 8)\n    msr     cntkctl_el1, x9/"),
]


def run_mutation(args):
    caught = 0
    for name, path, expr in MUTANTS:
        d = tempfile.mkdtemp()
        try:
            src = os.path.join(d, "src")
            shutil.copytree(ROOT, src, ignore=shutil.ignore_patterns(".git", "build", "results"))
            f = os.path.join(src, "h616", path)
            before = open(f).read()
            subprocess.run(["sed", "-i", expr, f], check=True)
            if open(f).read() == before:
                print("[ERROR] mutant '%s' did not change %s" % (name, path))
                continue
            b = os.path.join(d, "b")
            if subprocess.run([os.path.join(src, "h616", "build.sh"), b], stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL).returncode:
                print("[ERROR] mutant '%s' did not build" % name)
                continue
            out = os.path.join(d, "report")
            r = subprocess.run([sys.executable, "-I", os.path.abspath(__file__), "--qemu", args.qemu, "--build",
                                os.path.join(b, "out"), "--out", out, "--suites", "security"],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            rep = os.path.join(out, "report.md")
            if r.returncode != 0 and os.path.exists(rep):
                print("[CAUGHT] %s: %d security checks failed" % (name, open(rep).read().count("- **FAIL**")))
                caught += 1
            elif r.returncode == 0:
                print("[MISSED] %s: security tests still passed" % name)
            else:
                print("[ERROR] %s: the test run did not complete" % name)
        finally:
            shutil.rmtree(d, ignore_errors=True)
    print("%d of %d weakened kernels were caught" % (caught, len(MUTANTS)))
    return caught == len(MUTANTS)


def write_report(args, R):
    K.write_report(args, R)
    rep = os.path.join(args.out, "report.md")
    t = open(rep).read()
    t = t.replace("Intent to Silicon v%s, RISC-V K230" % args.version,
                  "Intent to Silicon v%s, Orange Pi Zero 2 (Allwinner H616)" % args.version)
    t = t.replace("(machine k230)", "(machine orangepi-zero2, added by this project)")
    t = t.replace("A physical K230 board has not been tested.", "A physical Orange Pi Zero 2 has not been tested.")
    open(rep, "w").write(t)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--qemu", default=os.environ.get("I2S_QEMU_H616", "qemu-system-aarch64"))
    ap.add_argument("--build", default=os.path.join(ROOT, "build", "h616", "out"))
    ap.add_argument("--out", default=os.path.join(ROOT, "tests", "results", "latest", "h616"))
    ap.add_argument("--timeout", type=float, default=20.0)
    ap.add_argument("--random", type=int, default=200)
    ap.add_argument("--seed", type=int, default=2026)
    ap.add_argument("--boot-runs", type=int, default=10)
    ap.add_argument("--suites", default="boot,functional,tui,errors,security,termination,resources")
    ap.add_argument("--mutation", action="store_true")
    args = ap.parse_args()
    if args.mutation:
        sys.exit(0 if run_mutation(args) else 1)
    args.system_img = os.path.join(args.build, "sdcard-h616.img")
    args.sectest_img = os.path.join(args.build, "sectest-h616.img")
    with open(os.path.join(ROOT, "VERSION")) as f:
        args.version = f.read().strip()
    v = subprocess.run([args.qemu, "--version"], capture_output=True, text=True).stdout.split("\n")[0]
    args.qemu_version = v.strip() or args.qemu
    args.perf = {}
    os.makedirs(args.out, exist_ok=True)
    R = Results()
    suites = {"boot": test_boot, "functional": K.test_functional, "tui": K.test_tui, "errors": K.test_errors,
              "security": test_security, "termination": test_termination, "resources": test_resources}
    for name in args.suites.split(","):
        suites[name](args, R)
    write_report(args, R)
    nfail = len(R.failed())
    print("%d of %d checks passed" % (len(R.items) - nfail, len(R.items)))
    sys.exit(1 if nfail else 0)


if __name__ == "__main__":
    main()
