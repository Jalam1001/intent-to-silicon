#!/usr/bin/env python3
"""Tests for the v0.5 language model image (Raspberry Pi 3, QEMU raspi3b).

    python3 -I tests/llm/run_tests_llm.py [--qemu PATH] [--build build]
        [--model stories15M.i2sm] [--llama2c DIR] [--v04-image system.img]
        [--out tests/results/latest/llm] [--suites boot,functional,security,perf,sizes]
    python3 -I tests/llm/run_tests_llm.py --mutation

Images: build/out/llm-pi3.img (kernel + language model app), llmsec-pi3.img
(model-region attacks), sectest-llm.img (the v0.1-v0.4 attacks on the same
kernel). The model file is loaded at 0x08000000 with QEMU's loader device,
as run.sh does.

--model     the real model file (scripts/make_model.py output). Without it
            a model of the same shape (stories15M: dim 288, 6 layers, vocab
            32000) is made with pseudo-random weights: speed and memory are
            the same, the text is nonsense. The report says which was used.
--llama2c   a checkout of karpathy/llama2.c: its run.c is built for this
            host and the bare-metal stories must match it byte for byte at
            temperature 0.
--v04-image the v0.4 release system.img: the v0.5 calculator image must
            differ from it only in the version number.
A small model (dim 64, 5 layers, vocabulary 512, pseudo-random weights) is
always made for the quick checks. Standard library only.
"""
import argparse
import hashlib
import json
import os
import platform
import re
import select
import shutil
import struct
import subprocess
import sys
import tempfile
import time
from array import array

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "scripts"))
sys.path.insert(0, os.path.join(ROOT, "tests"))
import make_model  # noqa: E402

MODEL_ADDR = 0x08000000
ARENA_SIZE = 64 * 1024 * 1024
STORY = "story> "


class Results:
    def __init__(self):
        self.items = []

    def check(self, suite, name, ok, detail=""):
        self.items.append((suite, name, bool(ok), detail))
        print("[%s] %-10s %s%s" % ("PASS" if ok else "FAIL", suite, name,
                                   (" -- " + str(detail)[:300]) if (detail and not ok) else ""))
        return ok

    def failed(self):
        return [i for i in self.items if not i[2]]


class Session:
    """Serial console of one QEMU run, kept as bytes (stories hold UTF-8)."""

    def __init__(self, args, image, model=None, extra=()):
        cmd = [args.qemu, "-M", "raspi3b", "-kernel", image, "-display", "none", "-serial", "stdio",
               "-monitor", "none", "-no-reboot"] + list(args.qemu_arg)
        if model:
            cmd += ["-device", "loader,file=%s,addr=0x%x,force-raw=on" % (model, MODEL_ADDR)]
        cmd += list(extra)
        self.t0 = time.monotonic()
        self.proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.STDOUT, bufsize=0)
        self.raw = b""
        self.pos = 0
        self.timeout = args.timeout

    def _pump(self, deadline):
        fd = self.proc.stdout.fileno()
        while True:
            left = deadline - time.monotonic()
            if left <= 0:
                return False
            r, _, _ = select.select([fd], [], [], min(left, 0.2))
            if r:
                data = os.read(fd, 65536)
                if not data:
                    return False
                self.raw += data.replace(b"\r", b"")
                return True
            if self.proc.poll() is not None and not select.select([fd], [], [], 0)[0]:
                return False

    def take_until(self, text, timeout=None):
        t = text.encode() if isinstance(text, str) else text
        deadline = time.monotonic() + (timeout or self.timeout)
        while True:
            i = self.raw.find(t, self.pos)
            if i >= 0:
                out = self.raw[self.pos:i]
                self.pos = i + len(t)
                return out
            if not self._pump(deadline):
                i = self.raw.find(t, self.pos)
                if i < 0:
                    raise TimeoutError("did not see %r; tail %r" % (text, self.raw[-300:]))

    def send(self, line):
        self.proc.stdin.write(line.encode() + b"\n" if isinstance(line, str) else line)
        self.proc.stdin.flush()

    def cmd(self, line, timeout=None):
        """At the story prompt: send a line, return what came back before the next prompt."""
        self.send(line)
        out = self.take_until("\n" + STORY, timeout)
        nl = out.find(b"\n")          # first line is the kernel's echo of the input
        return out[nl + 1:] if nl >= 0 else b""

    def wait_exit(self, timeout=None):
        deadline = time.monotonic() + (timeout or self.timeout)
        while self.proc.poll() is None and time.monotonic() < deadline:
            self._pump(min(deadline, time.monotonic() + 0.2))
        while self._pump(time.monotonic() + 0.2):
            pass
        if self.proc.poll() is None:
            self.kill()
            raise TimeoutError("QEMU did not exit")
        return self.proc.returncode

    def kill(self):
        if self.proc.poll() is None:
            self.proc.kill()
            self.proc.wait()

    def text(self):
        return self.raw.decode("utf-8", "replace")

    def rss_kb(self):
        try:
            with open("/proc/%d/status" % self.proc.pid) as f:
                for ln in f:
                    if ln.startswith("VmHWM:"):
                        return int(ln.split()[1])
        except OSError:
            return 0
        return 0


def save(args, name, data):
    with open(os.path.join(args.out, name), "wb") as f:
        f.write(data if isinstance(data, bytes) else data.encode())


# ------------------------------------------------------------ test models
def random_checkpoint(path, dim, hidden, layers, heads, kv_heads, vocab, seq, seed):
    hs = dim // heads
    kvd = dim * kv_heads // heads
    n = (vocab * dim + layers * dim + layers * dim * dim + 2 * layers * dim * kvd + layers * dim * dim
         + layers * dim + 3 * layers * dim * hidden + dim + seq * hs)
    raw = hashlib.shake_256(seed.encode()).digest(2 * n)
    ints = array("h")
    ints.frombytes(raw)
    if sys.byteorder != "little":
        ints.byteswap()
    scale = 0.1 / 32768.0
    w = array("f", [v * scale for v in ints])
    with open(path, "wb") as f:
        f.write(struct.pack("<7i", dim, hidden, layers, heads, kv_heads, vocab, seq))
        f.write(w.tobytes())


def truncated_tokenizer(src, dst, vocab):
    d = open(src, "rb").read()
    off = 4
    for _ in range(vocab):
        n = struct.unpack_from("<i", d, off + 4)[0]
        off += 8 + n
    open(dst, "wb").write(d[:off])


def pack(ckpt, tok, name, out):
    old = sys.argv
    sys.argv = ["make_model.py", ckpt, tok, name, out]
    try:
        make_model.main()
    finally:
        sys.argv = old


def checkpoint_of(model, dst):
    d = open(model, "rb").read()
    off, size = struct.unpack_from("<QQ", d, 16)
    open(dst, "wb").write(d[off:off + size])
    tok_off, tok_size = struct.unpack_from("<QQ", d, 32)
    open(dst + ".tok", "wb").write(d[tok_off:tok_off + tok_size])


def build_reference(args):
    if not args.llama2c:
        return None
    exe = os.path.join(args.tmp, "run_ref")
    r = subprocess.run(["gcc", "-O3", "-o", exe, os.path.join(args.llama2c, "run.c"), "-lm"],
                       capture_output=True, text=True)
    return exe if r.returncode == 0 else None


def reference_story(args, model_ckpt, prompt, steps):
    r = subprocess.run([args.ref, model_ckpt, "-t", "0", "-n", str(steps), "-i", prompt, "-z", model_ckpt + ".tok"],
                       capture_output=True, timeout=600)
    return r.stdout


def story_of(out):
    """Bytes of the story in the app's reply: up to the blank line before the [llm] summary."""
    i = out.rfind(b"\n\n[llm] ")
    return out[:i] if i >= 0 else out


# ------------------------------------------------------------------ suites
def start(args, image, model):
    s = Session(args, image, model)
    s.take_until(STORY, args.timeout * 3)
    return s


def test_boot(args, R):
    s = start(args, args.llm_img, args.small)
    log = s.text()
    s.send("/quit")
    rc = s.wait_exit()
    log = s.text()
    save(args, "boot.log", s.raw)
    R.check("boot", "banner names version %s" % args.version, ("Intent to Silicon v%s\n" % args.version) in log)
    R.check("boot", "boot stage ran and dropped to EL1", "switched to EL1 on core 0, cores 1-3 parked" in log)
    R.check("boot", "kernel lists its system calls", "system calls: read(63) write(64) exit(93)" in log)
    m = re.search(r"Model file checked\n  '([^']*)', (\d+) bytes at 0x08000000, checksum (0x[0-9a-f]+), "
                  r"mapped read-only for the application", log)
    R.check("boot", "kernel checked the model file and mapped it read-only", m, log[:600])
    if m:
        R.check("boot", "model size the kernel reports matches the file",
                int(m.group(2)) == os.path.getsize(args.small), m.group(2))
    R.check("boot", "MMU, W^X and the timer are on as in v0.4",
            "Memory protection enabled\n" in log and "Timer enabled\n" in log)
    R.check("boot", "model app started at EL0", "'llm-stories' at EL0 (unprivileged)" in log)
    R.check("boot", "app read the model shape (dim 64, 5 layers, vocabulary 512)",
            "dim 64, 5 layers, 8 heads, vocabulary 512, context 512 tokens" in log)
    R.check("boot", "app reports its working memory", re.search(r"Working memory in use: [\d,]+ of 67,108,864 bytes", log))
    R.check("boot", "/quit ends the app with status 0, integrity check passes, system halts",
            "'llm-stories' exited with status 0" in log and "integrity check passed" in log
            and "System halted." in log and rc == 0, "rc=%s" % rc)


def test_functional(args, R):
    s = start(args, args.llm_img, args.small)
    out = s.cmd("/settings")
    R.check("functional", "/settings shows the defaults (temperature 1, top-p 0.9, full context)",
            b"temperature 1.00, top-p 0.90, tokens 512, seed from the clock" in out, out)
    for line, want in (("/temp 0", b"temperature 0.00"), ("/topp 0.5", b"top-p 0.50"),
                       ("/tokens 40", b"tokens 40"), ("/seed 7", b"seed 7")):
        out = s.cmd(line)
        R.check("functional", "%s accepted" % line, want in out, out)
    for line in ("/temp 3", "/tokens 0", "/tokens 9999", "/topp 2", "/fly", "/seed x"):
        out = s.cmd(line)
        R.check("functional", "%s refused with a message" % line, b"not understood" in out, out)
    out = s.cmd("/help")
    R.check("functional", "/help lists the commands", b"/temp T" in out and b"/quit" in out, out)
    s.cmd("/temp 0")
    a = s.cmd("Once upon a time", 300)
    b = s.cmd("Once upon a time", 300)
    R.check("functional", "a story is written and the summary line follows",
            re.search(rb"\[llm\] 40 tokens \(\d+ from the prompt, \d+ new\) in [\d.]+ s, [\d.]+ tokens/s", a), a[-200:])
    R.check("functional", "temperature 0: the same prompt gives the same story", story_of(a) == story_of(b))
    s.cmd("/temp 1"), s.cmd("/topp 0.9"), s.cmd("/seed 42")
    c = s.cmd("The dog", 300)
    d = s.cmd("The dog", 300)
    R.check("functional", "fixed seed: sampled stories repeat exactly", story_of(c) == story_of(d) and len(c) > 40)
    s.cmd("/seed 43")
    e = s.cmd("The dog", 300)
    R.check("functional", "another seed gives another story", story_of(e) != story_of(c))
    out = s.cmd("x" * 200, 60)
    R.check("functional", "a prompt longer than the story length is refused", b"longer than the story length" in out, out)
    out = s.cmd("", 300)
    R.check("functional", "empty line: the model starts on its own", re.search(rb"\[llm\] \d+ tokens \(0 from the prompt", out), out[-200:])
    s.send(b"\x04")      # Ctrl-D at the start of a line: end of input
    rc = s.wait_exit()
    R.check("functional", "Ctrl-D ends the app cleanly", b"Goodbye." in s.raw and b"exited with status 0" in s.raw
            and rc == 0, "rc=%s" % rc)
    save(args, "functional.log", s.raw)

    # byte-for-byte against llama2.c run.c at temperature 0
    if not args.ref:
        R.check("functional", "reference comparison with llama2.c run.c", False,
                "NOT TESTED: no --llama2c checkout given")
        return
    for label, model, ck, prompt, steps in (
            (args.big_label, args.big, args.big_ckpt, "Once upon a time", 256),
            (args.big_label + ", UTF-8 and punctuation", args.big, args.big_ckpt, "Tim said: \"Hi, café!\"", 48),
            (args.big_label + ", empty prompt", args.big, args.big_ckpt, "", 48)):
        s = start(args, args.llm_img, model)
        s.cmd("/temp 0")
        s.cmd("/tokens %d" % steps)
        out = s.cmd(prompt, 900)
        s.send("/quit")
        s.wait_exit()
        mine = story_of(out)
        ref = reference_story(args, ck, prompt, steps).rstrip(b"\n")
        k = 0
        while k < min(len(mine), len(ref)) and mine[k] == ref[k]:
            k += 1
        save(args, "reference-%s.txt" % re.sub(r"\W+", "-", label).strip("-"),
             b"bare metal:\n" + mine + b"\n\nllama2.c run.c:\n" + ref + b"\n")
        R.check("functional", "%s: story identical to llama2.c run.c at temperature 0 (%d tokens, %d bytes)"
                % (label, steps, len(ref)), mine == ref and len(ref) > 0,
                "first difference at byte %d of %d/%d" % (k, len(mine), len(ref)))


def test_security(args, R):
    # model-region attacks
    s = Session(args, args.llmsec_img, args.small)
    try:
        rc = s.wait_exit(args.timeout * 4)
    except TimeoutError:
        rc = None
    log = s.text()
    save(args, "llmsec.log", s.raw)
    expect = [(1, "write to the model file", "data abort"), (2, "execute the model file", "instruction abort"),
              (3, "execute code written to the arena", "instruction abort"),
              (4, "read past the end of the arena", "data abort"), (5, "read past the end of the model file", "data abort"),
              (6, "write kernel memory at 0x100000", "data abort"),
              (7, "write CPACR_EL1 (FP/SIMD control)", "undefined or privileged instruction")]
    for num, desc, cls in expect:
        m = re.search(r"\[llmsec\] attempt %d: ([^\n]*)\n(.*?)(?=\[llmsec\] attempt %d:|\[llmsec\] PASS|\[llmsec\] FAIL)"
                      % (num, num + 1), log, re.S)
        body = m.group(2) if m else ""
        R.check("security", "model kernel blocks attempt %d: %s -> %s" % (num, desc, cls),
                m and ("user fault in 'llmsec': %s" % cls) in body and "integrity check passed" in body
                and "FAIL" not in body, body.strip()[:300] or "not in log")
    for line in ("model information: model at 0x08000000", "model file readable (magic I2SMDL01)",
                 "arena zeroed after a restart", "FP/SIMD works for an app that declares it",
                 "write() from the model file refused (-EFAULT)"):
        R.check("security", "model kernel: " + line, "[llmsec] PASS " + line in log)
    hashes = re.findall(r"page-table hash (0x[0-9a-f]+)", log)
    R.check("security", "kernel hash identical after every fault (%d checks)" % len(hashes),
            len(hashes) == len(expect) + 1 and len(set(hashes)) == 1, ",".join(sorted(set(hashes))))
    R.check("security", "llmsec finishes, system halts", "[llmsec] all model checks done" in log
            and "System halted." in log and rc == 0, "rc=%s" % rc)

    # the v0.1-v0.4 attack suite on the model kernel (FP/SIMD stays trapped for apps that don't declare it)
    import run_tests as T  # noqa: E402
    ns = argparse.Namespace(qemu=args.qemu, qemu_arg=args.qemu_arg, timeout=args.timeout, out=args.out,
                            sectest_img=args.sectest_llm_img)
    R2 = T.Results()
    T.test_security(ns, R2)
    os.replace(os.path.join(args.out, "security.log"), os.path.join(args.out, "sectest-llm.log"))
    bad = R2.failed()
    R.check("security", "v0.1-v0.4 security suite on the model kernel: %d of %d checks pass"
            % (len(R2.items) - len(bad), len(R2.items)), not bad, "; ".join(b[1] for b in bad)[:300])

    # no model, damaged models
    d = open(args.small, "rb").read()
    cases = [("no model file loaded", None)]
    flip = bytearray(d); flip[len(d) // 2] ^= 1
    cases.append(("one bit changed in the weights", bytes(flip)))
    bad_magic = bytearray(d); bad_magic[0:8] = b"I2SMDL02"
    cases.append(("wrong magic", bytes(bad_magic)))
    big = bytearray(d); big[8:16] = struct.pack("<Q", 0x18000008)
    cases.append(("size field larger than the model area (384 MiB)", bytes(big)))
    # size over the limit with a checksum that matches the zeroed memory after the file, so that only
    # the size limit stops it (otherwise the mapping would run into the arena at 0x20000000)
    over = bytearray(d); osize = 0x18000008
    over[8:16] = struct.pack("<Q", osize)
    h = make_model.fnv64_words(bytes(over[128:]))
    h = h * pow(make_model.FNV_PRIME, (osize - len(over)) // 8, 1 << 64) % (1 << 64)
    over[48:56] = struct.pack("<Q", h)
    cases.append(("size field over the 384 MiB limit, checksum matching", bytes(over)))
    tok = bytearray(d); tok[32:40] = struct.pack("<Q", len(d) - 4)
    cases.append(("tokenizer offset outside the file", bytes(tok)))
    short = d[:-4096]
    cases.append(("file cut short", short))
    for desc, data in cases:
        path = None
        if data is not None:
            path = os.path.join(args.tmp, "bad.i2sm")
            open(path, "wb").write(data)
        s = Session(args, args.llm_img, path)
        try:
            rc = s.wait_exit(args.timeout * 3)
        except TimeoutError:
            rc = None
        log = s.text()
        R.check("security", "%s: kernel maps nothing, app explains and stops" % desc,
                "No valid model file at 0x08000000 (missing or damaged): nothing mapped" in log
                and "No model file is loaded." in log and "'llm-stories' exited with status 2" in log
                and "System halted." in log and rc == 0, log[-300:])


def test_perf(args, R):
    p = args.perf
    for label, model in (("small", args.small), ("big", args.big)):
        t0 = time.monotonic()
        s = start(args, args.llm_img, model)
        boot = time.monotonic() - t0
        s.cmd("/temp 0")
        steps = 256
        s.cmd("/tokens %d" % steps)
        t1 = time.monotonic()
        out = s.cmd("Once upon a time", 1200)
        wall = time.monotonic() - t1
        rss = s.rss_kb()
        s.send("/quit")
        s.wait_exit()
        log = s.text()
        save(args, "perf-%s.log" % label, s.raw)
        m = re.search(rb"\[llm\] (\d+) tokens .*? in ([\d.]+) s, ([\d.]+) tokens/s", out)
        wm = re.search(r"Working memory in use: ([\d,]+) of", log)
        if label == "big":
            R.check("perf", "%s: %d-token story runs to the end (%.0f s, longer than the 5 s limit; each token is a "
                    "system call)" % (args.big_label, steps, wall), m and int(m.group(1)) >= 2
                    and "timer:" not in log and wall > 5, log[-300:])
            R.check("perf", "%s: tokens per second reported" % args.big_label, m)
        p[label] = {"model": args.big_label if label == "big" else "small random (dim 64, vocab 512)",
                    "model_file_bytes": os.path.getsize(model),
                    "working_memory_bytes": int(wm.group(1).replace(",", "")) if wm else None,
                    "tokens": int(m.group(1)) if m else None, "app_seconds": float(m.group(2)) if m else None,
                    "tokens_per_second": float(m.group(3)) if m else None,
                    "host_wall_seconds": round(wall, 2), "boot_to_prompt_seconds": round(boot, 2),
                    "qemu_peak_rss_kb": rss}


def test_sizes(args, R):
    out = os.path.join(args.build, "out")
    p = args.perf
    sz = {n: os.path.getsize(os.path.join(out, n)) for n in ("llm-pi3.img", "llm.bin", "system.img")}
    R.check("sizes", "llm-pi3.img (boot stage + kernel + model app) is %d bytes" % sz["llm-pi3.img"],
            sz["llm-pi3.img"] < 64 * 1024)
    R.check("sizes", "model app is %d bytes" % sz["llm.bin"], sz["llm.bin"] < 32 * 1024)
    if args.v04_image:
        a = open(args.v04_image, "rb").read()
        b = open(os.path.join(out, "system.img"), "rb").read()
        diff = [i for i in range(min(len(a), len(b))) if a[i] != b[i]]
        R.check("sizes", "calculator system.img: same size as v0.4 and only the version number differs",
                len(a) == len(b) and diff and all(chr(a[i]) == "4" and chr(b[i]) == "5" for i in diff),
                "%d/%d bytes, %d differ" % (len(a), len(b), len(diff)))
    else:
        R.check("sizes", "calculator system.img compared with v0.4", False, "NOT TESTED: no --v04-image given")
    for name in ("system-riscv64.img", "sdcard-h616.img"):
        old = os.path.join(os.path.dirname(args.v04_image), name) if args.v04_image else ""
        if not os.path.exists(old):
            R.check("sizes", "%s compared with v0.4" % name, False, "NOT TESTED: no v0.4 %s next to --v04-image" % name)
            continue
        a, b = open(old, "rb").read(), open(os.path.join(out, name), "rb").read()
        diff = [i for i in range(min(len(a), len(b))) if a[i] != b[i]]
        egon = range(8192 + 12, 8192 + 16)      # the eGON BOOT0 checksum, which covers the version string
        ver = [i for i in diff if i not in egon]
        R.check("sizes", "%s: same size as v0.4 and only the version number differs%s"
                % (name, " (and the BOOT0 checksum over it)" if name.startswith("sdcard") else ""),
                len(a) == len(b) and ver and all(chr(a[i]) == "4" and chr(b[i]) == "5" for i in ver)
                and (name.startswith("sdcard") or len(ver) == len(diff)), "%d bytes differ" % len(diff))
    nm = subprocess.run([os.environ.get("CROSS", "aarch64-linux-gnu-") + "nm", "-u", os.path.join(out, "llm.elf")],
                        capture_output=True, text=True).stdout.split()
    R.check("sizes", "model app links nothing from outside the project (no libc, no libgcc)", nm == [], " ".join(nm))
    p["sizes"] = sz


# ---------------------------------------------------------------- mutation
MUTANTS = [
    ("model mapped writable", "kernel/mmu.s", "D_AP_URO | D_UXN | D_PXN\n.equ UB_RW", "D_AP_URW | D_UXN | D_PXN\n.equ UB_RW",
     "security", "attempt 1"),
    ("model mapped executable", "kernel/mmu.s", ".equ UB_RO,   D_BLOCK | D_NORMAL | D_ISH | D_AF | D_AP_URO | D_UXN | D_PXN",
     ".equ UB_RO,   D_BLOCK | D_NORMAL | D_ISH | D_AF | D_AP_URO | D_PXN", "security", "attempt 2"),
    ("model checksum not checked", "kernel/kmain.s", "2:  ldr     x4, [x19, #MH_HASH]\n    cmp     x2, x4\n    b.ne    8f",
     "2:  ldr     x4, [x19, #MH_HASH]\n    cmp     x2, x2\n    b.ne    8f", "security", "one bit changed"),
    ("model size not limited", "kernel/kmain.s", "    ldr     x2, =MODEL_MAX\n    cmp     x20, x2\n    b.hi    8f",
     "    ldr     x2, =MODEL_MAX\n    cmp     x20, x20\n    b.hi    8f", "security", "checksum matching"),
    ("FP/SIMD for every app", "kernel/kmain.s", "    tbz     x0, #1, 1f\n    mov     x0, #(3 << 20)",
     "    nop\n    mov     x0, #(3 << 20)", "security", "v0.1-v0.4 security suite"),
    ("arena not zeroed", "kernel/kmain.s", "8:  stp     xzr, xzr, [x0], #16\n    stp     xzr, xzr, [x0], #16",
     "8:  add     x0, x0, #16\n    add     x0, x0, #16", "security", "arena zeroed"),
]


def run_mutation(args):
    ok = 0
    for name, f, old, new, suite, marker in MUTANTS:
        w = tempfile.mkdtemp(prefix="i2s-llm-mut-")
        try:
            subprocess.run(["git", "-C", ROOT, "archive", "--format=tar", "-o", os.path.join(w, "s.tar"), "HEAD"], check=True)
            src = os.path.join(w, "src")
            os.makedirs(src)
            subprocess.run(["tar", "-xf", os.path.join(w, "s.tar"), "-C", src], check=True)
            for rel in subprocess.run(["git", "-C", ROOT, "diff", "--name-only", "HEAD"], capture_output=True,
                                      text=True).stdout.split():
                if os.path.exists(os.path.join(ROOT, rel)):
                    os.makedirs(os.path.dirname(os.path.join(src, rel)) or src, exist_ok=True)
                    shutil.copy(os.path.join(ROOT, rel), os.path.join(src, rel))
            for rel in subprocess.run(["git", "-C", ROOT, "ls-files", "--others", "--exclude-standard"],
                                      capture_output=True, text=True).stdout.split():
                os.makedirs(os.path.dirname(os.path.join(src, rel)) or src, exist_ok=True)
                shutil.copy(os.path.join(ROOT, rel), os.path.join(src, rel))
            p = os.path.join(src, f)
            t = open(p).read()
            if t.count(old) != 1:
                print("[FAIL] mutant %s: pattern not found once in %s" % (name, f))
                continue
            open(p, "w").write(t.replace(old, new))
            env = dict(os.environ, SKIP_K230="1", SKIP_H616="1")
            subprocess.run(["./build.sh"], cwd=src, env=env, check=True, capture_output=True)
            r = subprocess.run([sys.executable, "-I", os.path.join(src, "tests/llm/run_tests_llm.py"), "--qemu", args.qemu,
                                "--build", os.path.join(src, "build"), "--suites", suite, "--out", os.path.join(w, "out")]
                               + ["--qemu-arg=%s" % a for a in args.qemu_arg],
                               cwd=src, capture_output=True, text=True)
            caught = any(ln.startswith("[FAIL]") and marker in ln for ln in r.stdout.splitlines())
            print("[%s] mutant caught: %s (%s)" % ("PASS" if caught else "FAIL", name, marker))
            ok += caught
        finally:
            shutil.rmtree(w, ignore_errors=True)
    print("%d of %d weakened model kernels caught" % (ok, len(MUTANTS)))
    return ok == len(MUTANTS)


def write_report(args, R):
    total, nfail = len(R.items), len(R.failed())
    p = args.perf
    L = ["# Test report: Intent to Silicon v%s, language model on the Raspberry Pi 3" % args.version, "",
         "Run on %s, %s, %s, with %s (machine raspi3b, one emulated core). Every result below comes from running "
         "the images in QEMU; nothing is simulated or copied. Emulated, not physical hardware."
         % (time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime()), platform.platform(),
            (open("/proc/cpuinfo").read().split("model name")[1].split(":")[1].split("\n")[0].strip()
             if os.path.exists("/proc/cpuinfo") and "model name" in open("/proc/cpuinfo").read() else "cpu unknown"),
            subprocess.run([args.qemu, "--version"], capture_output=True, text=True).stdout.splitlines()[0]), "",
         "Model for the headline numbers: **%s**." % args.big_label, "",
         "**Result: %s**, %d of %d checks passed." % ("PASS" if nfail == 0 else "FAIL", total - nfail, total), ""]
    if p.get("big"):
        b = p["big"]
        L += ["## Headline numbers", "",
              "- Program image llm-pi3.img (boot stage, kernel, model app): %s bytes" % format(p.get("sizes", {}).get("llm-pi3.img", 0), ","),
              "- Model app alone (llm.bin): %s bytes" % format(p.get("sizes", {}).get("llm.bin", 0), ","),
              "- Model file: %s bytes" % format(b["model_file_bytes"], ","),
              "- Working memory the app uses in the arena: %s bytes" % format(b["working_memory_bytes"] or 0, ","),
              "- Speed: %s tokens per second after the first token (%s tokens), QEMU peak memory on the host %s KB"
              % (b["tokens_per_second"], b["tokens"], format(b["qemu_peak_rss_kb"], ",")), ""]
    for suite in ("boot", "functional", "security", "perf", "sizes"):
        items = [i for i in R.items if i[0] == suite]
        if items:
            L += ["## %s (%d/%d passed)" % (suite, sum(1 for i in items if i[2]), len(items)), ""]
            L += ["- %s %s%s" % ("PASS" if ok else "**FAIL**", n, "" if ok or not d else " (%s)" % str(d).replace("\n", " ")[:200])
                  for _, n, ok, d in items]
            L.append("")
    with open(os.path.join(args.out, "report.md"), "w") as f:
        f.write("\n".join(L) + "\n")
    with open(os.path.join(args.out, "results.json"), "w") as f:
        json.dump({"version": args.version, "model": args.big_label, "passed": total - nfail, "total": total,
                   "checks": [{"suite": a, "name": b, "ok": c} for a, b, c, _ in R.items], "perf": p}, f, indent=2)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--qemu", default="qemu-system-aarch64")
    ap.add_argument("--qemu-arg", action="append", default=[])
    ap.add_argument("--build", default="build")
    ap.add_argument("--model")
    ap.add_argument("--llama2c")
    ap.add_argument("--v04-image")
    ap.add_argument("--out", default="tests/results/latest/llm")
    ap.add_argument("--timeout", type=float, default=30.0)
    ap.add_argument("--suites", default="boot,functional,security,perf,sizes")
    ap.add_argument("--mutation", action="store_true")
    args = ap.parse_args()
    if args.mutation:
        sys.exit(0 if run_mutation(args) else 1)
    out = os.path.join(args.build, "out")
    args.llm_img, args.llmsec_img = os.path.join(out, "llm-pi3.img"), os.path.join(out, "llmsec-pi3.img")
    args.sectest_llm_img = os.path.join(out, "sectest-llm.img")
    args.version = open(os.path.join(ROOT, "VERSION")).read().strip()
    args.perf = {}
    os.makedirs(args.out, exist_ok=True)
    args.tmp = tempfile.mkdtemp(prefix="i2s-llm-")
    tokbin = os.path.join(ROOT, "llm", "tokenizer.bin")
    wanted = set(args.suites.split(","))
    try:
        ck = os.path.join(args.tmp, "small.bin")
        random_checkpoint(ck, 64, 172, 5, 8, 4, 512, 512, "i2s-small")
        truncated_tokenizer(tokbin, ck + ".tok", 512)
        args.small = os.path.join(args.tmp, "small.i2sm")
        pack(ck, ck + ".tok", "test-small-random", args.small)
        args.small_ckpt = ck
        if args.model:
            args.big = args.model
            args.big_label = "stories15M (real weights, karpathy/tinyllamas, MIT)"
        elif wanted & {"functional", "perf"}:
            ck2 = os.path.join(args.tmp, "big.bin")
            random_checkpoint(ck2, 288, 768, 6, 6, 6, 32000, 256, "i2s-15M")
            args.big = os.path.join(args.tmp, "big.i2sm")
            pack(ck2, tokbin, "stories15M-shape-random", args.big)
            args.big_label = "stories15M shape with pseudo-random weights (real weights not available here)"
        else:
            args.big, args.big_label = args.small, "small"
        args.big_ckpt = os.path.join(args.tmp, "big-ckpt.bin")
        checkpoint_of(args.big, args.big_ckpt)
        args.ref = build_reference(args)
        R = Results()
        for name, fn in (("boot", test_boot), ("functional", test_functional), ("security", test_security),
                         ("perf", test_perf), ("sizes", test_sizes)):
            if name in wanted:
                try:
                    fn(args, R)
                except Exception as e:  # noqa: BLE001
                    R.check(name, "suite ran without errors", False, "%s: %s" % (type(e).__name__, e))
        write_report(args, R)
        # the report and the stories also go to the console, so a CI log keeps them
        print("----- report.md")
        print(open(os.path.join(args.out, "report.md")).read())
        for fn in sorted(os.listdir(args.out)):
            if fn.startswith("reference-"):
                print("----- " + fn)
                print(open(os.path.join(args.out, fn), "rb").read().decode("utf-8", "replace"))
        nfail = len(R.failed())
        print("%d of %d checks passed (report: %s)" % (len(R.items) - nfail, len(R.items),
                                                     os.path.join(args.out, "report.md")))
        sys.exit(0 if nfail == 0 else 1)
    finally:
        shutil.rmtree(args.tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
