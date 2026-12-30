#!/usr/bin/env python3
"""Tests for the language model images (Raspberry Pi 3, QEMU raspi3b).

    python3 -I tests/llm/run_tests_llm.py [--engine c|asm] [--qemu PATH] [--build build]
        [--model stories15M.i2sm] [--llama2c DIR] [--prev-image v0.5/system.img]
        [--out tests/results/latest/llm] [--suites boot,functional,security,perf,sizes,compare]
    python3 -I tests/llm/run_tests_llm.py --mutation

Images: build/out/llm-pi3.img (kernel + language model app in C, v0.5),
llm-asm-pi3.img (the same kernel + the same app written in ARM64 assembly,
v0.6), llmsec-pi3.img (model-region attacks), sectest-llm.img (the v0.1-v0.4
attacks on the same kernel). The model file is loaded at 0x08000000 with
QEMU's loader device, as run.sh does.

--engine    which app the boot, functional, security and perf suites run:
            c (llm-pi3.img, default) or asm (llm-asm-pi3.img). The kernel
            attack suites run with c only (the kernel is the same).
logits      builds copies of both apps that print a hash of all logits after
            every step and checks that they are identical bit for bit.
compare     runs both images on the same model file, prompts and settings
            (greedy and sampled, several seeds, top-p on and off) and checks
            that the stories are identical byte for byte; it also measures
            both speeds and sizes.

--model     the real model file (scripts/make_model.py output). Without it
            a model of the same shape (stories15M: dim 288, 6 layers, vocab
            32000) is made with pseudo-random weights: speed and memory are
            the same, the text is nonsense. The report says which was used.
--llama2c   a checkout of karpathy/llama2.c: its run.c is built for this
            host and the bare-metal stories must match it byte for byte at
            temperature 0.
--prev-image the previous release's system.img (v0.5): this release's
            calculator images, and the C language model image llm-pi3.img when
            the previous release's copy sits next to it, must differ from them
            only in the version number.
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
    R.check("boot", "model app '%s' started at EL0" % args.app, ("'%s' at EL0 (unprivileged)" % args.app) in log)
    if args.engine == "asm":
        R.check("boot", "app says its engine is hand-written ARM64 assembly", "Engine: hand-written ARM64 assembly\n" in log)
    R.check("boot", "app read the model shape (dim 64, 5 layers, vocabulary 512)",
            "dim 64, 5 layers, 8 heads, vocabulary 512, context 512 tokens" in log)
    R.check("boot", "app reports its working memory", re.search(r"Working memory in use: [\d,]+ of 67,108,864 bytes", log))
    R.check("boot", "/quit ends the app with status 0, integrity check passes, system halts",
            ("'%s' exited with status 0" % args.app) in log and "integrity check passed" in log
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
    if args.engine == "c":
        test_kernel_attacks(args, R)
    test_model_files(args, R)


def test_kernel_attacks(args, R):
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


def test_model_files(args, R):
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
                and "No model file is loaded." in log and ("'%s' exited with status 2" % args.app) in log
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


def app_bytes(build, objs):
    """Code, read-only data and data of the given object files (what the app really holds, before page padding)."""
    n = 0
    for o in objs:
        out = subprocess.run([os.environ.get("CROSS", "aarch64-linux-gnu-") + "size", "-A", os.path.join(build, "obj", o)],
                             capture_output=True, text=True).stdout
        for ln in out.splitlines():
            f = ln.split()
            if len(f) >= 2 and f[1].isdigit() and f[0].startswith((".text", ".rodata", ".data", ".app_header")):
                n += int(f[1])
    return n


def test_sizes(args, R):
    out = os.path.join(args.build, "out")
    p = args.perf
    names = ("llm-pi3.img", "llm.bin", "llm-asm-pi3.img", "llm-asm.bin", "system.img")
    sz = {n: os.path.getsize(os.path.join(out, n)) for n in names}
    sz["c_app_bytes"] = app_bytes(args.build, ["llm_start.o", "llm_llm.o", "llm_ulib.o"])
    sz["asm_app_bytes"] = app_bytes(args.build, ["llmasm_llm_asm.o", "llm_ulib.o"])
    for img, app, what in (("llm-pi3.img", "llm.bin", "C"), ("llm-asm-pi3.img", "llm-asm.bin", "assembly")):
        R.check("sizes", "%s (boot stage + kernel + model app in %s) is %d bytes" % (img, what, sz[img]), sz[img] < 64 * 1024)
        R.check("sizes", "%s is %d bytes (page-aligned)" % (app, sz[app]), sz[app] < 32 * 1024)
    R.check("sizes", "app code and data before page padding: assembly %d bytes, C %d bytes"
            % (sz["asm_app_bytes"], sz["c_app_bytes"]), 0 < sz["asm_app_bytes"] < 32 * 1024 and sz["c_app_bytes"] > 0)
    pv, cv = args.prev_version, args.version
    if args.prev_image:
        for name in ("system.img", "system-riscv64.img", "sdcard-h616.img", "llm-pi3.img"):
            old = os.path.join(os.path.dirname(args.prev_image), name)
            if not os.path.exists(old):
                R.check("sizes", "%s compared with v%s" % (name, pv), False, "NOT TESTED: no v%s %s next to --prev-image" % (pv, name))
                continue
            a, b = open(old, "rb").read(), open(os.path.join(out, name), "rb").read()
            diff = [i for i in range(min(len(a), len(b))) if a[i] != b[i]]
            egon = range(8192 + 12, 8192 + 16)      # the eGON BOOT0 checksum, which covers the version string
            ver = [i for i in diff if not (name.startswith("sdcard") and i in egon)]
            what = {"system.img": "Raspberry Pi 3 calculator", "system-riscv64.img": "K230 calculator",
                    "sdcard-h616.img": "Orange Pi calculator", "llm-pi3.img": "C language model (v0.5 engine)"}[name]
            R.check("sizes", "%s %s: same size as v%s and only the version number differs%s"
                    % (what, name, pv, " (and the BOOT0 checksum over it)" if name.startswith("sdcard") else ""),
                    len(a) == len(b) and ver and all(chr(a[i]) == pv[-1] and chr(b[i]) == cv[-1] for i in ver),
                    "%d bytes differ" % len(diff))
    else:
        R.check("sizes", "images compared with the previous release", False, "NOT TESTED: no --prev-image given")
    cross = os.environ.get("CROSS", "aarch64-linux-gnu-")
    for elf in ("llm.elf", "llm-asm.elf"):
        nm = subprocess.run([cross + "nm", "-u", os.path.join(out, elf)], capture_output=True, text=True).stdout.split()
        R.check("sizes", "%s links nothing from outside the project (no libc, no libgcc)" % elf, nm == [], " ".join(nm))
    mp = open(os.path.join(out, "llm-asm.map")).read()
    loads = re.findall(r"^LOAD (\S+\.o)$", mp, re.M)
    srcs = {"llmasm_llm_asm.o": "llm/llm_asm.s", "llm_ulib.o": "applications/lib/ulib.s"}
    R.check("sizes", "assembly engine is linked from assembly sources only (%s)"
            % ", ".join(srcs[os.path.basename(x)] for x in loads if os.path.basename(x) in srcs),
            loads and all(os.path.basename(x) in srcs for x in loads), " ".join(loads))
    p["sizes"] = sz


COMPARE = [   # label, settings, prompt, story length
    ("temperature 0", ["/temp 0"], "Once upon a time", 256),
    ("temperature 0, UTF-8 and punctuation", ["/temp 0"], "Tim said: \"Hi, caf\u00e9!\"", 48),
    ("temperature 0, empty prompt", ["/temp 0"], "", 48),
    ("temperature 1, top-p 0.9, seed 42", ["/temp 1", "/topp 0.9", "/seed 42"], "The dog", 200),
    ("temperature 1, top-p off, seed 7", ["/temp 1", "/topp 1", "/seed 7"], "Lily wanted", 150),
    ("temperature 0.5, top-p 0.5, seed 123", ["/temp 0.5", "/topp 0.5", "/seed 123"], "A little bird", 150),
    ("temperature 2, top-p 0.95, seed 99, empty prompt", ["/temp 2", "/topp 0.95", "/seed 99"], "", 100),
]


def run_engine(args, image, model):
    """One boot of an engine: the start-up text, /settings, /help, then every COMPARE story."""
    t0 = time.monotonic()
    s = Session(args, image, model)
    head = s.take_until(STORY, args.timeout * 3)
    boot = time.monotonic() - t0
    res = {"head": head, "settings": s.cmd("/settings"), "help": s.cmd("/help"), "stories": [], "boot": boot}
    for label, sets, prompt, steps in COMPARE:
        for c in sets + ["/tokens %d" % steps]:
            s.cmd(c)
        t1 = time.monotonic()
        out = s.cmd(prompt, 1500)
        res["stories"].append((out, time.monotonic() - t1))
    res["rss"] = s.rss_kb()
    s.send("/quit")
    res["rc"] = s.wait_exit()
    res["raw"] = s.raw
    return res


def test_compare(args, R):
    """The assembly engine against the C engine: same model, same prompts and settings, same stories."""
    p = args.perf.setdefault("compare", {})
    for label, model in (("small model", args.small), (args.big_label, args.big)):
        key = "big" if model == args.big and model != args.small else "small"
        c = run_engine(args, args.c_img, model)
        a = run_engine(args, args.asm_img, model)
        save(args, "compare-%s-c.log" % key, c["raw"])
        save(args, "compare-%s-asm.log" % key, a["raw"])
        hc = c["head"][c["head"].find(b"Model:"):]
        ha = a["head"][a["head"].find(b"Model:"):]
        strip = lambda h: re.sub(rb"Working memory in use: [\d,]+", b"", h)
        R.check("compare", "%s: start-up text, /settings and /help are the same in both engines" % label,
                strip(hc) == strip(ha) and c["settings"] == a["settings"] and c["help"] == a["help"] and hc,
                "C %r / asm %r" % (hc[:120], ha[:120]))
        lines = []
        for i, (lab, sets, prompt, steps) in enumerate(COMPARE):
            oc, oa = c["stories"][i][0], a["stories"][i][0]
            sc, sa = story_of(oc), story_of(oa)
            mc = re.search(rb"\[llm\] (\d+) tokens \((\d+) from the prompt, (\d+) new\) in ([\d.]+) s(?:, ([\d.]+) tokens/s)?", oc)
            ma = re.search(rb"\[llm\] (\d+) tokens \((\d+) from the prompt, (\d+) new\) in ([\d.]+) s(?:, ([\d.]+) tokens/s)?", oa)
            k = 0
            while k < min(len(sc), len(sa)) and sc[k] == sa[k]:
                k += 1
            R.check("compare", "%s, %s: identical story, %s tokens (%d bytes)"
                    % (label, lab, mc.group(1).decode() if mc else "?", len(sc)),
                    mc and ma and sc == sa and mc.group(1, 2, 3) == ma.group(1, 2, 3),
                    "first difference at byte %d of %d/%d" % (k, len(sc), len(sa)))
            lines.append(b"### " + lab.encode() + b"\nC engine:\n" + sc + b"\n\nassembly engine:\n" + sa + b"\n")
            if i == 0:
                tc = float(mc.group(5)) if mc and mc.group(5) else None
                ta = float(ma.group(5)) if ma and ma.group(5) else None
                p[key] = {"model": label, "tokens": int(mc.group(1)) if mc else None,
                          "c_tokens_per_second": tc, "asm_tokens_per_second": ta,
                          "c_host_seconds": round(c["stories"][0][1], 2), "asm_host_seconds": round(a["stories"][0][1], 2),
                          "c_boot_to_prompt_seconds": round(c["boot"], 2), "asm_boot_to_prompt_seconds": round(a["boot"], 2)}
                wc = re.search(rb"Working memory in use: ([\d,]+)", c["head"])
                wa = re.search(rb"Working memory in use: ([\d,]+)", a["head"])
                p[key]["c_working_memory_bytes"] = int(wc.group(1).replace(b",", b"")) if wc else None
                p[key]["asm_working_memory_bytes"] = int(wa.group(1).replace(b",", b"")) if wa else None
                R.check("compare", "%s: speed measured, C %s and assembly %s tokens/s (temperature 0, %s tokens)"
                        % (label, tc, ta, mc.group(1).decode() if mc else "?"), tc and ta)
        save(args, "compare-%s-stories.txt" % key, b"\n".join(lines))
        R.check("compare", "%s: both engines end cleanly" % label, c["rc"] == 0 and a["rc"] == 0
                and b"Goodbye." in c["raw"] and b"Goodbye." in a["raw"], "rc %s/%s" % (c["rc"], a["rc"]))


# ------------------------------------------------------------------ logits
LOGIT_C = r"""static void i2s_dbg(const float *v, int n, int tag) {
    u32 h = 2166136261u; const u32 *w = (const u32 *)v; for (int i = 0; i < n; i++) h = (h ^ w[i]) * 16777619u;
    outc('#'); outu(tag); outc(' '); outu(h); outc('\n');
}
"""
LOGIT_ASM = """
i2s_dbg:                                // x0 = floats, w1 = count, x2 = tag: prints #tag FNV-1a of the bits
    stp     x19, x30, [sp, #-48]!
    stp     x20, x21, [sp, #16]
    mov     x19, x0
    mov     w20, w1
    mov     x21, x2
    movz    w3, #0x9dc5
    movk    w3, #0x811c, lsl #16
    movz    w4, #0x0193
    movk    w4, #0x0100, lsl #16
1:  cbz     w20, 2f
    ldr     w0, [x19], #4
    eor     w3, w3, w0
    mul     w3, w3, w4
    sub     w20, w20, #1
    b       1b
2:  mov     w19, w3
    mov     w0, #'#'
    bl      outc
    mov     x0, x21
    bl      outu
    mov     w0, #' '
    bl      outc
    mov     w0, w19
    bl      outu
    mov     w0, #10
    bl      outc
    ldp     x20, x21, [sp, #16]
    ldp     x19, x30, [sp], #48
    ret
"""


def build_logit_images(args):
    """Copies of both apps that print a hash of all logits after every forward pass, on the same kernel."""
    cross = os.environ.get("CROSS", "aarch64-linux-gnu-")
    obj = os.path.join(args.build, "obj")
    bsh = open(os.path.join(ROOT, "build.sh")).read()
    m = re.search(r"CFLAGS_LLM=\((.*?)\)", bsh, re.S)
    cflags = m.group(1).split()
    w = os.path.join(args.tmp, "logits")
    os.makedirs(w, exist_ok=True)
    c = open(os.path.join(ROOT, "llm", "llm.c")).read()
    c = c.replace("/* ---- sampler, as run.c ---- */", LOGIT_C + "/* ---- sampler, as run.c ---- */", 1)
    c = c.replace("        float *lg = forward(token, pos);\n", "        float *lg = forward(token, pos);\n        i2s_dbg(lg, p.vocab_size, pos);\n", 1)
    a = open(os.path.join(ROOT, "llm", "llm_asm.s")).read()
    a = a.replace("\n// llm_main:", LOGIT_ASM + "\n// llm_main:", 1)
    a = a.replace("    bl      forward\n    sub     w2, w20, #1\n",
                  "    bl      forward\n    str     x0, [sp, #88]\n    ldr     w1, [x28, #G_VOC]\n    sxtw    x2, w24\n"
                  "    bl      i2s_dbg\n    ldr     x0, [sp, #88]\n    sub     w2, w20, #1\n", 1)
    if c.count("i2s_dbg(") != 2 or a.count("bl      i2s_dbg") != 1:
        return None
    open(os.path.join(w, "llm.c"), "w").write(c)
    open(os.path.join(w, "llm_asm.s"), "w").write(a)
    asf = ["-march=armv8-a", "-I", os.path.join(ROOT, "kernel"), "-I", os.path.join(ROOT, "applications", "lib"),
           "-I", os.path.join(args.build, "gen")]
    ldf = ["--no-warn-rwx-segments", "-z", "noexecstack", "--build-id=none", "-nostdlib"]
    kobjs = [os.path.join(obj, "lk_%s.o" % n) for n in ("boot", "uart", "mmu", "timer", "exceptions", "kmain")]
    run = lambda cmd: subprocess.run(cmd, check=True, capture_output=True)
    run([cross + "gcc"] + cflags + ["-c", "-o", os.path.join(w, "c.o"), os.path.join(w, "llm.c")])
    run([cross + "as"] + asf + ["-o", os.path.join(w, "a.o"), os.path.join(w, "llm_asm.s")])
    imgs = {}
    for name, objs in (("c", [os.path.join(obj, "llm_start.o"), os.path.join(w, "c.o"), os.path.join(obj, "llm_ulib.o")]),
                       ("asm", [os.path.join(w, "a.o"), os.path.join(obj, "llm_ulib.o")])):
        d = os.path.join(w, name)
        os.makedirs(d, exist_ok=True)
        run([cross + "ld"] + ldf + ["-T", os.path.join(ROOT, "llm", "llm.ld"), "-o", os.path.join(d, "app.elf")] + objs)
        run([cross + "objcopy", "-O", "binary", os.path.join(d, "app.elf"), os.path.join(d, "app.bin")])
        run([cross + "as"] + asf + ["-I", d, "-o", os.path.join(d, "blob.o"), os.path.join(ROOT, "kernel", "app_blob.s")])
        run([cross + "ld"] + ldf + ["-T", os.path.join(ROOT, "kernel", "kernel.ld"), "-o", os.path.join(d, "k.elf")]
            + kobjs + [os.path.join(d, "blob.o")])
        run([cross + "objcopy", "-O", "binary", os.path.join(d, "k.elf"), os.path.join(d, "img")])
        imgs[name] = os.path.join(d, "img")
    return imgs


def test_logits(args, R):
    """Every logit of every step, bit for bit: both apps with one line added that prints a hash of the
    32-bit patterns of all logits after each forward pass. The C copy's story is also checked against the
    unchanged C image, so the added line did not change the C engine's arithmetic."""
    imgs = build_logit_images(args)
    if not imgs:
        R.check("logits", "instrumented copies built", False, "the insertion points were not found")
        return
    steps = 200
    runs = {}
    for name, img in (("c", imgs["c"]), ("asm", imgs["asm"]), ("c-plain", args.c_img)):
        s = start(args, img, args.big)
        for c in ("/temp 1", "/topp 0.9", "/seed 42", "/tokens %d" % steps):
            s.cmd(c)
        runs[name] = s.cmd("The dog", 1500)
        s.send("/quit")
        s.wait_exit()
    hc = re.findall(rb"#(\d+) (\d+)\n", runs["c"])
    ha = re.findall(rb"#(\d+) (\d+)\n", runs["asm"])
    first = next((i for i, (x, y) in enumerate(zip(hc, ha)) if x != y), None)
    save(args, "logits-hashes.txt", b"".join(b"%s %s %s\n" % (x[0], x[1], y[1]) for x, y in zip(hc, ha)))
    vocab = struct.unpack_from("<7i", open(args.big, "rb").read(),
                               struct.unpack_from("<Q", open(args.big, "rb").read(), 16)[0])[5]
    R.check("logits", "%s: all %s logits identical bit for bit at each of %d steps (temperature 1, top-p 0.9, seed 42)"
            % (args.big_label, format(abs(vocab), ","), len(hc)),
            len(hc) == len(ha) and len(hc) > 0 and first is None,
            "first difference at step %s of %d/%d" % (first, len(hc), len(ha)))
    plain = story_of(re.sub(rb"#\d+ \d+\n", b"", runs["c"]))
    R.check("logits", "the instrumented C copy writes the same story as the unchanged C image",
            plain == story_of(runs["c-plain"]) and len(plain) > 0)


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
    L = ["# Test report: Intent to Silicon v%s, language model on the Raspberry Pi 3 (%s engine%s)"
         % (args.version, "assembly" if args.engine == "asm" else "C", ", and the comparison of both" if p.get("compare") else ""), "",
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
              "- Program image %s (boot stage, kernel, model app): %s bytes" % (os.path.basename(args.llm_img), format(p.get("sizes", {}).get(os.path.basename(args.llm_img), 0), ",")),
              "- Model app alone (%s, page-aligned): %s bytes" % (args.app_bin, format(p.get("sizes", {}).get(args.app_bin, 0), ",")),
              "- Model file: %s bytes" % format(b["model_file_bytes"], ","),
              "- Working memory the app uses in the arena: %s bytes" % format(b["working_memory_bytes"] or 0, ","),
              "- Speed: %s tokens per second after the first token (%s tokens), QEMU peak memory on the host %s KB"
              % (b["tokens_per_second"], b["tokens"], format(b["qemu_peak_rss_kb"], ",")), ""]
    cb = p.get("compare", {}).get("big")
    if cb:
        sz = p.get("sizes", {})
        L += ["## Assembly engine against the C engine (%s)" % cb["model"], "",
              "| | C engine (v0.5) | Assembly engine (v0.6) |", "|---|---:|---:|",
              "| Tokens per second, temperature 0, %s tokens | %s | %s |" % (cb["tokens"], cb["c_tokens_per_second"], cb["asm_tokens_per_second"]),
              "| Host seconds for that story | %s | %s |" % (cb["c_host_seconds"], cb["asm_host_seconds"]),
              "| Working memory | %s | %s |" % (format(cb["c_working_memory_bytes"] or 0, ","), format(cb["asm_working_memory_bytes"] or 0, ","))]
        if sz:
            L += ["| App code and data (before page padding) | %s | %s |" % (format(sz.get("c_app_bytes", 0), ","), format(sz.get("asm_app_bytes", 0), ",")),
                  "| Image QEMU loads | %s | %s |" % (format(sz.get("llm-pi3.img", 0), ","), format(sz.get("llm-asm-pi3.img", 0), ","))]
        L += ["", "Stories compared: %d settings on each of two models, byte for byte." % len(COMPARE), ""]
    for suite in ("boot", "functional", "security", "perf", "sizes", "compare", "logits"):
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
    ap.add_argument("--prev-image", "--v04-image", dest="prev_image")
    ap.add_argument("--engine", choices=("c", "asm"), default="c")
    ap.add_argument("--out", default="tests/results/latest/llm")
    ap.add_argument("--timeout", type=float, default=30.0)
    ap.add_argument("--suites", default="boot,functional,security,perf,sizes")
    ap.add_argument("--mutation", action="store_true")
    args = ap.parse_args()
    if args.mutation:
        sys.exit(0 if run_mutation(args) else 1)
    out = os.path.join(args.build, "out")
    args.c_img, args.asm_img = os.path.join(out, "llm-pi3.img"), os.path.join(out, "llm-asm-pi3.img")
    args.llm_img = args.asm_img if args.engine == "asm" else args.c_img
    args.app = "llm-stories-asm" if args.engine == "asm" else "llm-stories"
    args.app_bin = "llm-asm.bin" if args.engine == "asm" else "llm.bin"
    args.llmsec_img = os.path.join(out, "llmsec-pi3.img")
    args.sectest_llm_img = os.path.join(out, "sectest-llm.img")
    args.version = open(os.path.join(ROOT, "VERSION")).read().strip()
    mj, mn = args.version.split(".")[:2]
    args.prev_version = "%s.%d" % (mj, int(mn) - 1)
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
        elif wanted & {"functional", "perf", "compare", "logits"}:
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
                         ("perf", test_perf), ("sizes", test_sizes), ("compare", test_compare),
                         ("logits", test_logits)):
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
            if fn.startswith("reference-") or (fn.startswith("compare-") and fn.endswith("-stories.txt")):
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
