#!/usr/bin/env python3
"""Tests for the v0.7 K230 chat (chat-k230.img) of Intent to Silicon.

    python3 -I tests/k230chat/run_tests_chat.py --models DIR [--qemu qemu-system-riscv64]
        [--build build/out] [--out tests/results/latest/k230chat]
        [--suites boot,tui,functional,errors,security,sizes]
        [--real DIR] [--ref PATH-TO-ref] [--vocab-test DIR] [--prev-image system-riscv64.img]
        [--mutation]

--models: the stand-in test models from make_test_models.py (tiny shapes, the real
Qwen2 tokenizer, random weights). --real: a directory with the real model files
(qwen2.5-0.5b-instruct-q8_0.gguf, Qwen3-0.6B-Q8_0.gguf) for the suites real and
compare; --ref: llama.cpp reference program (tests/k230chat/ref.cpp) for compare;
--vocab-test: directory with llama.cpp's ggml-vocab-qwen2.gguf.inp/.out.

Every result comes from running the images in QEMU's k230 machine (or, for the
host checks, the same engine source compiled for this computer). QEMU results
are QEMU results; no physical K230 board is tested here.
"""
import argparse
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "tests", "k230"))
from k230_session import K230Session, Screen  # noqa: E402

TITLE = "INTENT TO SILICON  CHAT   K230 v0.7"
REAL = [("qwen2.5-0.5b-instruct-q8_0.gguf", "Qwen2.5 0.5B Instruct", "qwen2"), ("Qwen3-0.6B-Q8_0.gguf", "Qwen3 0.6B", "qwen3")]
QUESTIONS = ["What is the capital of France?", "Write a haiku about a small computer.",
             "Explain in two sentences what an operating system kernel does."]


class Results:
    def __init__(self):
        self.items = []

    def check(self, suite, name, ok, detail=""):
        self.items.append((suite, name, bool(ok), detail))
        print("[%s] %-10s %s%s" % ("PASS" if ok else "FAIL", suite, name,
                                  (" -- " + str(detail)[:300]) if (detail and not ok) else ""), flush=True)
        return ok

    def failed(self):
        return [i for i in self.items if not i[2]]


class ChatSession(K230Session):
    """QEMU k230 with the chat image, a model file at 0x40001000, its size at 0x40000000."""

    def __init__(self, image, model=None, name=None, qemu="qemu-system-riscv64", timeout=60.0, size=None):
        self.timeout = timeout
        self.cmd = [qemu, "-M", "k230", "-bios", image, "-display", "none", "-serial", "stdio",
                    "-monitor", "none", "-no-reboot"]
        if model:
            sz = size if size is not None else os.path.getsize(model)
            self.cmd += ["-device", "loader,file=%s,addr=0x40001000,force-raw=on" % model,
                         "-device", "loader,addr=0x40000000,data=%d,data-len=8" % sz]
        if name:
            self.namefile = tempfile.NamedTemporaryFile(delete=False, suffix=".bin")
            self.namefile.write(name.encode() + b"\0"); self.namefile.close()
            self.cmd += ["-device", "loader,file=%s,addr=0x40000010,force-raw=on" % self.namefile.name]
        import codecs
        self.t0 = time.monotonic()
        self.proc = subprocess.Popen(self.cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.STDOUT, bufsize=0)
        self.raw = ""
        self.pos = 0
        self.screen = Screen(rows=40, cols=80)
        self.fed = 0
        self.dec = codecs.getincrementaldecoder("utf-8")("replace")

    def key(self, data):
        mark = len(self.raw)
        self.send(data)
        self.pos = mark
        self.quiet(0.25, 3)
        return self.sync_screen()

    def wait_text(self, text, timeout=None):
        """wait for text in the output with colour codes taken out"""
        deadline = time.monotonic() + (timeout or self.timeout)
        while text not in plain(self.raw[self.pos:]):
            if not self._pump(deadline):
                raise TimeoutError("did not see %r; got tail %r" % (text, plain(self.raw[-400:])))
        self.pos = len(self.raw)

    def plain_line(self, text, timeout=None):
        """plain mode: send a line, wait for the next '> ' prompt; return the output between"""
        mark = len(self.raw)
        self.send(text + "\r")
        self.pos = mark
        self.wait_for("\n> ", timeout or self.timeout)
        return self.raw[mark:self.pos]


def start_chat(args, model, name=None, image=None, timeout=None):
    s = ChatSession(image or args.chat_img, model, name, args.qemu, timeout or args.timeout)
    s.wait_for("[chat] ready", timeout or args.timeout)
    s.quiet(0.2, 2)
    s.sync_screen()
    return s


def plain(text):
    return re.sub(r"\x1b\[[0-9;]*[A-Za-z]", "", text).replace("\r", "")


def save(args, name, text):
    with open(os.path.join(args.out, name), "w") as f:
        f.write(text)


def box_ok(lines):
    """the box: 40 columns, rounded corners, every row closed on the right"""
    top = next((i for i, l in enumerate(lines) if l.startswith("\u256d")), None)
    if top is None:
        return False, "no box"
    bot = next((i for i, l in enumerate(lines) if l.startswith("\u2570")), None)
    rows = lines[top:bot + 1] if bot else []
    bad = [l for l in rows if len(l) != 40]
    return (not bad and bot - top + 1 == 21), "%d rows, odd widths %r" % (len(rows), bad[:2])


def area(lines):
    top = next(i for i, l in enumerate(lines) if l.startswith("\u256d"))
    return [l[2:38].rstrip() for l in lines[top + 4:top + 17]]


def status(lines):
    top = next(i for i, l in enumerate(lines) if l.startswith("\u256d"))
    return lines[top + 18][2:38].rstrip(), lines[top + 19][2:38].rstrip()


# ---------------------------------------------------------------- host build
def build_host(args):
    exe = os.path.join(args.out, "host-engine")
    subprocess.run(["gcc", "-O2", "-fno-builtin", "-ffp-contract=off", "-DQW_HOST", "-I", os.path.join(ROOT, "k230", "chat"),
                    "-o", exe, os.path.join(HERE, "host.c"), os.path.join(ROOT, "k230", "chat", "engine.c"), "-lm"],
                   check=True)
    return exe


def host(args, *a):
    return subprocess.run([args.host] + list(a), capture_output=True, text=True, timeout=3600).stdout


# ---------------------------------------------------------------- suites
def test_boot(args, R):
    tiny = os.path.join(args.models, "tiny.gguf")
    s = start_chat(args, tiny, "Tiny test")
    k = plain(s.raw)
    R.check("boot", "boot stage, kernel and app start (QEMU k230)", "[boot] M-mode" in k and "[kernel] starting 'chat' in U-mode" in k, k[-300:])
    R.check("boot", "kernel checks the model file (GGUF version 3, size)",
            re.search(r"model file: GGUF version 3, %s bytes at 0x40001000" % format(os.path.getsize(tiny), ","), k), k)
    R.check("boot", "kernel maps the model R-- and 256 MiB of working memory RW-, neither executable",
            "model mapped R-- at 0xC0001000, working memory 268,435,456 B RW- at 0x100000000 (zeroed every run), neither executable" in k)
    m = re.search(r"boot took ([0-9,]+) us", k)
    args.perf["boot_us"] = int(m.group(1).replace(",", "")) if m else None
    L = s.screen.lines()
    ok, why = box_ok(L)
    R.check("boot", "chat screen is the 40-column box (21 rows)", ok, why)
    R.check("boot", "header reads " + TITLE, any(TITLE in l for l in L))
    R.check("boot", "model line: the name from run.sh, weights type and size", any("Tiny test  Q8_0  16 MB" in l for l in L), L[:4])
    a = " ".join(area(L))
    R.check("boot", "welcome note from Chat with the load time", re.search(r"Chat Model loaded in [0-9.]+ s\. It runs bare metal on the K230", a), a)
    st, hint = status(L)
    R.check("boot", "status Ready with the memory used", re.match(r"Ready\. Memory \d+ MB of 2 GB", st), st)
    R.check("boot", "command line /new /info /help /quit", hint == "/new  /info  /help  /quit", hint)
    R.check("boot", "status word in green, labels in colour, text bright white (no dim text)",
            s.screen.attr_of("Ready.") == "1;32" and s.screen.attr_of("Chat") == "36" and s.screen.attr_of("It runs") == "1;37"
            and "\x1b[2m" not in s.raw, (s.screen.attr_of("Ready."), s.screen.attr_of("Chat"), s.screen.attr_of("It runs")))
    save(args, "screen-start.txt", s.screen.text())
    s.kill()
    s = start_chat(args, tiny)
    R.check("boot", "without a name from run.sh the model line uses general.name", any("tiny test model  Q8_0  16 MB" in l for l in s.screen.lines()))
    s.kill()


def test_tui(args, R):
    tiny = os.path.join(args.models, "tiny.gguf")
    s = start_chat(args, tiny, "Tiny test")
    s.line("/long 6")
    a = area(s.screen.lines())
    R.check("tui", "/long 6 is confirmed", any("Longest answer set to 6 tokens." in l for l in a), a)
    mark = len(s.raw)
    s.send("Hello there\r")
    s.pos = mark
    s.wait_text("Done  ", 60); s.quiet(0.3, 3); s.sync_screen()
    seg = plain(s.raw[mark:])
    R.check("tui", "status shows Reading n of m with a bar while the question is read", re.search(r"Reading  1 of (\d+)  [\u2588\u2591]{11}", seg) and any(a == b for a, b in re.findall(r"Reading  (\d+) of (\d+)  \u2588{11}", seg)), seg[-200:])
    R.check("tui", "status shows Writing with tokens and tok/s while it answers", re.search(r"Writing  \d+ tokens?  [0-9.]+ tok/s", seg))
    R.check("tui", "while busy the command line says Ctrl-A then X stops QEMU", "Ctrl-A then X stops QEMU" in seg)
    L = s.screen.lines(); a = area(L); st, hint = status(L)
    R.check("tui", "your message under You (green)", "You" in a and "Hello there" in a and s.screen.attr_of("You") == "1;32", a)
    R.check("tui", "the answer under the model's label (Qwen, yellow)", "Qwen" in a and s.screen.attr_of("Qwen") == "1;33", a)
    R.check("tui", "status Done with tokens, seconds and tok/s", re.match(r"Done  6 tokens  [0-9.]+ s  [0-9.]+ tok/s", st), st)
    R.check("tui", "command line back to /new /info /help /quit", hint == "/new  /info  /help  /quit", hint)
    ok, why = box_ok(L); R.check("tui", "box intact after an answer", ok, why)
    save(args, "screen-answer.txt", s.screen.text())
    s.line("/help")
    a = area(s.screen.lines())
    want = ["/new    start a new conversation", "/temp N creativity, 0 to 1.5 (now 0:", "        same answer every time)",
            "/long N longest answer in tokens", "        (now 6)", "/quit   stop (back to Termux)"]
    R.check("tui", "/help lists the commands as drawn (with the current settings)", all(w in a for w in want), a)
    save(args, "screen-help.txt", s.screen.text())
    s.line("/info")
    a = " ".join(area(s.screen.lines()))
    R.check("tui", "/info: layout, weights, file size, memory, conversation length", all(x in a for x in
            ["Layout qwen2, 2 layers", "Weights Q8_0", "File %s B, read-only" % format(os.path.getsize(tiny), ","), "Working memory", "Conversation", "of 1024 tokens"]), a)
    s.line("/temp 0.7")
    R.check("tui", "/temp 0.7 is confirmed", "Creativity set to 0.7: answers vary." in " ".join(area(s.screen.lines())))
    s.line("/temp 9")
    R.check("tui", "/temp out of range is refused with a hint", "Use /temp with a number from 0 to 1.5" in " ".join(area(s.screen.lines())))
    s.line("/temp 0")
    s.line("/bogus")
    R.check("tui", "an unknown command points to /help", "Unknown command. Type /help for the list." in " ".join(area(s.screen.lines())))
    # scrolling: many lines now
    s.key(b"\x1b[A"); s.key(b"\x1b[A")
    a = area(s.screen.lines())
    R.check("tui", "Up arrow scrolls back; the bottom row says more below", a[-1].startswith("\u25bc more below"), a[-2:])
    s.key(b"\x1b[B"); s.key(b"\x1b[B")
    a = area(s.screen.lines())
    R.check("tui", "Down arrow scrolls forward to the newest line", not a[-1].startswith("\u25bc"), a[-2:])
    R.check("tui", "older lines above are marked", a[0].startswith("\u25b2 earlier messages above"), a[0])
    # typing: backspace, UTF-8, long input
    s.key(b"abc"); s.key(b"\x7f")
    R.check("tui", "typing shows at the > prompt; backspace removes a character", any(l.startswith("> ab") and not l.startswith("> abc") for l in s.screen.lines()))
    s.key(b"\x15")
    s.key("caf\u00e9 \u00fc".encode())
    R.check("tui", "UTF-8 input is shown as typed", any(l.startswith("> caf\u00e9 \u00fc") for l in s.screen.lines()))
    s.key(b"\x15"); s.key(b"x" * 70)
    pl = [l for l in s.screen.lines() if l.startswith("> ")]
    R.check("tui", "a long input shows its end on one line", pl and len(pl[-1]) <= 40 and pl[-1].endswith("xxx"), pl[-1:])
    s.key(b"\x15")
    s.line("/new")
    a = area(s.screen.lines())
    R.check("tui", "/new clears the conversation", "New conversation. Type a question at the > prompt." in " ".join(a) and "Hello there" not in a, a)
    # context full
    s.line("/ctx 40"); s.line("/long 4")
    mark = len(s.raw)
    s.send("One\r"); s.pos = mark; s.wait_text("Done  ", 60); s.quiet(0.3, 2)
    mark = len(s.raw)
    s.send("Two\r"); s.pos = mark; s.wait_text("Done  ", 60); s.quiet(0.3, 2); s.sync_screen()
    a = " ".join(area(s.screen.lines()))
    R.check("tui", "a full conversation starts a new one and says so", "This conversation reached 40 tokens, so a new one started. The model no longer sees the earlier part." in a, a)
    save(args, "screen-context-full.txt", s.screen.text())
    s.send("/quit\r")
    rc = s.finish(15)
    k = plain(s.raw[-600:])
    R.check("tui", "/quit stops the app and QEMU ends (kernel halt)", "[chat] stopping the K230" in k and "exited with status 0" in k and "system halt" in k, k)
    s.kill()


def plain_session(args, model, image=None):
    s = start_chat(args, model, image=image)
    s.send("/plain on\r"); s.wait_for("[plain mode]"); s.quiet(0.2, 2)
    s.send("/ids on\r"); s.wait_for("[ids on]"); s.quiet(0.2, 2)
    return s


def parse_plain(out):
    p = re.search(r"\[prompt ids ([0-9 ]+)\]", out)
    g = re.search(r"\[ids ([0-9 ]*)\]", out)
    st = re.search(r"\[prompt (\d+) tokens in ([0-9.]+) s \(([0-9.]+) tok/s\); reply (\d+) tokens in ([0-9.]+) s \(([0-9.]+) tok/s\)", out)
    ans = out
    if p:
        ans = out[p.end():]
    ans = ans.split("\n[ids")[0].strip("\r\n")
    return ([int(x) for x in p.group(1).split()] if p else None, [int(x) for x in g.group(1).split()] if g else None, st, ans)


def chatml_ids(args, mi, msg, qwen3):
    """the prompt the app should build, from the host encoder and the vocab ids"""
    enc = lambda t: [int(x) for x in host(args, mi["path"], "--encode", t).split()]
    ids = []
    if not qwen3:
        ids += [mi["im_start"]] + enc("system\nYou are a helpful assistant.") + [mi["im_end"]] + enc("\n")
    ids += [mi["im_start"]] + enc("user\n") + enc(msg) + [mi["im_end"]] + enc("\n") + [mi["im_start"]] + enc("assistant\n")
    if qwen3 and mi.get("think"):
        ids += [mi["think"][0]] + enc("\n\n") + [mi["think"][1]] + enc("\n\n")
    return ids


def vocab_ids(path):
    sys.path.insert(0, HERE)
    import gguf_tool
    _, kv, _ = gguf_tool.read(path)
    toks = [v for k, t, v in kv if k == "tokenizer.ggml.tokens"][0][1]
    idx = {t: i for i, t in enumerate(toks)}
    return {"path": path, "im_start": idx.get(b"<|im_start|>"), "im_end": idx.get(b"<|im_end|>"),
            "think": (idx[b"<think>"], idx[b"</think>"]) if b"<think>" in idx and b"</think>" in idx else None}


def answer_checks(args, R, suite, model, label, qwen3, questions, steps):
    """bare metal (plain mode, greedy) against the host build of the same engine"""
    mi = vocab_ids(model)
    s = plain_session(args, model)
    s.plain_line("/long %d" % steps)
    speeds = []
    for q in questions:
        out = s.plain_line(q, timeout=1800)
        pids, gids, st, ans = parse_plain(out)
        want = chatml_ids(args, mi, q, qwen3)
        R.check(suite, "%s: prompt ids for %r = the ChatML template encoded on the host" % (label, q[:24]), pids == want, (pids, want))
        hg = host(args, model, "--ids", ",".join(map(str, pids or [0])), str(steps)).split()[1:]
        hg = [int(x) for x in hg]
        stop = {mi["im_end"], 151643}
        exp = []
        for t in hg:
            exp.append(t)
            if t in stop:
                break
        R.check(suite, "%s: answer to %r token for token = host build (%d tokens)" % (label, q[:24], len(gids or [])), gids == exp, (gids, exp))
        if st:
            speeds.append({"question": q, "prompt_tokens": int(st.group(1)), "prompt_s": float(st.group(2)), "prompt_tps": float(st.group(3)),
                           "reply_tokens": int(st.group(4)), "reply_s": float(st.group(5)), "reply_tps": float(st.group(6)), "answer": ans})
        s.plain_line("/new")
    s.kill()
    return speeds


def test_functional(args, R):
    for f, label, q3 in (("tiny.gguf", "tiny qwen2", False), ("tiny-qwen3.gguf", "tiny qwen3", True)):
        answer_checks(args, R, "functional", os.path.join(args.models, f), label, q3,
                      QUESTIONS + ["Grüße aus Köln! 東京は晴れ。 1234 + 5678 = ?"], 24)
    if args.vocab_test:
        out = host(args, os.path.join(args.models, "tiny.gguf"), "--vocabtest", os.path.join(args.vocab_test, "ggml-vocab-qwen2.gguf.inp"))
        want = open(os.path.join(args.vocab_test, "ggml-vocab-qwen2.gguf.out")).read()
        a, b = out.strip("\n").split("\n"), want.strip("\n").split("\n")
        same = sum(1 for x, y in zip(a, b) if x.strip() == y.strip())
        R.check("functional", "tokenizer = llama.cpp's Qwen2 tokenizer test list (%d of %d texts)" % (same, len(b)), same == len(b) and len(a) == len(b))
    # temperature: varies with the seed, repeatable with the same seed
    s = plain_session(args, os.path.join(args.models, "tiny.gguf"))
    s.plain_line("/long 12"); s.plain_line("/temp 1.2"); s.plain_line("/seed 7")
    a1 = parse_plain(s.plain_line("Tell me a story"))[1]; s.plain_line("/new"); s.plain_line("/seed 7")
    a2 = parse_plain(s.plain_line("Tell me a story"))[1]; s.plain_line("/new"); s.plain_line("/seed 8")
    a3 = parse_plain(s.plain_line("Tell me a story"))[1]
    s.kill()
    R.check("functional", "/temp 1.2: same seed gives the same answer, another seed another one", a1 == a2 and a1 != a3, (a1, a2, a3))


def test_errors(args, R):
    cases = [(None, "No model file was loaded.", "model file: none loaded"),
             ("not-gguf.bin", "This is not a GGUF model file.", "model file: not a GGUF file"),
             ("too-big.gguf", "This model file is too big.", "larger than the 1 GiB model region"),
             ("cut.gguf", "the file is cut short", None),
             ("q4k.gguf", "weights are Q4_K, which this program", None),
             ("nochat.gguf", "it has no chat tokens", None),
             ("spm.gguf", "tokenizer is not byte-level BPE", None)]
    for f, msg, kmsg in cases:
        model = os.path.join(args.models, f) if f else None
        s = ChatSession(args.chat_img, model, None, args.qemu, 60)
        try:
            s.wait_for("[chat] ", 60); s.quiet(0.3, 3); s.sync_screen()
        except TimeoutError as e:
            R.check("errors", "%s: clear message" % (f or "no model"), False, str(e)); s.kill(); continue
        txt = plain(s.raw)
        R.check("errors", "%s: the chat says %r in red and waits for Enter" % (f or "no model", msg),
                msg in txt and "Press Enter to stop the K230." in txt and "\x1b[1;31m" in s.raw, txt[-300:])
        if kmsg:
            R.check("errors", "%s: the kernel says %r" % (f or "no model", kmsg), kmsg in txt)
        if f == "q4k.gguf":
            save(args, "screen-not-supported.txt", s.screen.text())
        s.send("\r")
        s.finish(15)
        R.check("errors", "%s: Enter stops the K230 (exit status 0)" % (f or "no model"), "exited with status 0" in plain(s.raw))
        s.kill()


def test_security(args, R):
    tiny = os.path.join(args.models, "tiny.gguf")
    s = ChatSession(args.chatsec_img, tiny, None, args.qemu, 120)
    try:
        s.wait_for("[chatsec] PASS", 120)
    except TimeoutError:
        pass
    s.quiet(0.5, 3); s.kill()
    txt = plain(s.raw)
    save(args, "chatsec.log", txt)
    blocked = re.findall(r"\[kernel\] application fault: ([a-z ]+) \(scause", txt)
    R.check("security", "7 attacks on the model region and working memory each stopped by the kernel", len(blocked) == 7 and "FAIL" not in txt, blocked)
    for name, cause in (("write into the model file", "store page fault"), ("write the model size word", "store page fault"),
                        ("execute code in the model file", "instruction page fault"), ("execute code in the working memory", "instruction page fault"),
                        ("read past the end of the working memory", "load page fault"),
                        ("read the working memory at its physical address", "load page fault"), ("read just below the model region", "load page fault")):
        m = re.search(r"attempt \d+: %s\n.*?application fault: ([a-z ]+) \(" % re.escape(name), txt, re.S)
        R.check("security", "%s: %s" % (name, cause), m and m.group(1) == cause, m.group(1) if m else None)
    checks = re.findall(r"\[chatsec\] check (.*?): \S+ (PASS|FAIL)", txt)
    R.check("security", "after the attacks: %d of 15 checks of what must work pass" % sum(1 for _, r in checks if r == "PASS"),
            len(checks) == 15 and all(r == "PASS" for _, r in checks), [c for c in checks if c[1] != "PASS"])
    R.check("security", "kernel integrity unchanged after every fault", txt.count("integrity check: kernel unchanged") >= 8)
    # the v0.2 attacks (33) on the chat kernel, an app without APPF_MODEL: no model mapping, model calls refused
    s = ChatSession(args.sectest_chat_img, tiny, None, args.qemu, 240)
    try:
        s.wait_for("[sectest] RESULT: PASS", 240)
    except TimeoutError:
        pass
    s.quiet(0.5, 3); s.kill()
    txt = plain(s.raw)
    save(args, "sectest-chat.log", txt)
    R.check("security", "v0.2-v0.4 security test (33 attacks + system calls) passes on the chat kernel", "[sectest] RESULT: PASS (33 fault attempts blocked" in txt, txt[-300:])
    R.check("security", "the chat kernel maps no model for an app that does not ask for one", "model mapped" not in txt)


def test_sizes(args, R):
    sz = {"chat-k230.img (boot stage + kernel + chat app)": os.path.getsize(args.chat_img),
          "chat app (chat.bin: code + data)": os.path.getsize(os.path.join(args.build, "chat.bin")),
          "system-riscv64.img (K230 calculator)": os.path.getsize(os.path.join(args.build, "system-riscv64.img"))}
    args.sizes.update(sz)
    R.check("sizes", "chat image under 64 KiB (%s bytes)" % format(sz["chat-k230.img (boot stage + kernel + chat app)"], ","),
            sz["chat-k230.img (boot stage + kernel + chat app)"] < 65536)
    if args.prev_image:
        a = open(args.prev_image, "rb").read(); b = open(os.path.join(args.build, "system-riscv64.img"), "rb").read()
        diff = [i for i in range(min(len(a), len(b))) if a[i] != b[i]]
        old = os.path.basename(os.path.dirname(os.path.abspath(args.prev_image)))
        R.check("sizes", "K230 calculator image: same size as before and only the version string differs (%d bytes)" % len(diff),
                len(a) == len(b) and all(chr(b[i]) in "0123456789" for i in diff) and len(diff) <= 2, diff[:8])


def test_real(args, R):
    args.real_speed = {}
    for f, label, arch in REAL:
        p = os.path.join(args.real, f)
        if not os.path.exists(p):
            R.check("real", "%s present" % f, False); continue
        sp = answer_checks(args, R, "real", p, label, arch == "qwen3", QUESTIONS, 64)
        args.real_speed[label] = sp
        for x in sp:
            R.check("real", "%s answers %r: %r" % (label, x["question"][:24], x["answer"][:60]), len(x["answer"]) > 0 and x["reply_tokens"] > 0)
        # screen mode with the real model
        s = start_chat(args, p, label, timeout=300)
        mark = len(s.raw); s.send("What is the capital of France?\r"); s.pos = mark
        s.wait_text("Done  ", 900); s.quiet(0.3, 3); s.sync_screen()
        a = " ".join(area(s.screen.lines()))
        R.check("real", "%s on the chat screen: the answer names Paris" % label, "Paris" in a, a)
        save(args, "screen-%s.txt" % arch, s.screen.text())
        s.line("/info")
        m = re.search(r"Working memory ([0-9,]+) B", " ".join(area(s.screen.lines())))
        args.real_wm = getattr(args, "real_wm", {})
        args.real_wm[label] = int(m.group(1).replace(",", "")) if m else None
        R.check("real", "%s: /info gives the working memory (%s bytes)" % (label, m.group(1) if m else "?"), m is not None)
        s.kill()


def test_compare(args, R):
    args.compare = []
    for f, label, arch in REAL:
        p = os.path.join(args.real, f)
        if not os.path.exists(p):
            continue
        for q in QUESTIONS:
            pr = ("" if arch == "qwen3" else "<|im_start|>system\\nYou are a helpful assistant.<|im_end|>\\n") + \
                 "<|im_start|>user\\n%s<|im_end|>\\n<|im_start|>assistant\\n" % q + ("<think>\\n\\n</think>\\n\\n" if arch == "qwen3" else "")
            rr = subprocess.run([args.ref, p, pr, "64"], capture_output=True, text=True, timeout=1800)
            r = rr.stdout
            mp, mg = re.search(r"^prompt (.*)$", r, re.M), re.search(r"^gen (.*)$", r, re.M)
            if not (mp and mg):
                R.check("compare", "%s %r: llama.cpp reference ran" % (label, q[:24]), False, "exit %s: %s" % (rr.returncode, rr.stderr[-600:]))
                continue
            pids = mp.group(1).split(); gen = mg.group(1).split()
            mi = vocab_ids(p)
            R.check("compare", "%s %r: llama.cpp's prompt ids = this engine's template" % (label, q[:24]), [int(x) for x in pids] == chatml_ids(args, mi, q, arch == "qwen3"))
            tf = host(args, p, "--tf", ",".join(pids), ",".join(gen))
            m = re.search(r"agree (\d+) of (\d+)", tf)
            ag, n = (int(m.group(1)), int(m.group(2))) if m else (0, 64)
            mine = host(args, p, "--ids", ",".join(pids), "64").split()[1:]
            same = 0
            while same < len(gen) and same < len(mine) and gen[same] == mine[same]:
                same += 1
            args.compare.append({"model": label, "question": q, "next_token_agree": ag, "of": n, "greedy_same_prefix": same})
            R.check("compare", "%s %r: next-token choice = llama.cpp at %d of %d steps (at least 95%%); greedy answers agree for the first %d tokens"
                    % (label, q[:24], ag, n, same), ag >= 0.95 * n)


def write_report(args, R):
    total, nfail = len(R.items), len(R.failed())
    L = ["# Test report: Intent to Silicon v%s, K230 chat" % args.version, "",
         "Run on %s, %s, with %s (machine k230, one core, no vector unit). Every QEMU result comes from running the "
         "images in QEMU; the host checks run the same engine source compiled for this computer. A physical K230 "
         "board and a phone have not been tested here." % (time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime()), platform.platform(), args.qemu_version), "",
         "**Result: %s**, %d of %d checks passed." % ("PASS" if nfail == 0 else "FAIL", total - nfail, total), ""]
    if args.sizes:
        L += ["## Sizes", ""] + ["- %s: %s bytes" % (k, format(v, ",")) for k, v in args.sizes.items()] + [""]
    if getattr(args, "real_speed", None):
        L += ["## Real models (QEMU, greedy)", ""]
        for label, sp in args.real_speed.items():
            for x in sp:
                L.append("- %s, %r: read %d tokens at %.2f tok/s, wrote %d tokens at %.2f tok/s. Answer: %s" % (
                    label, x["question"], x["prompt_tokens"], x["prompt_tps"], x["reply_tokens"], x["reply_tps"], x["answer"].replace("\n", " / ")[:300]))
        for label, wm in getattr(args, "real_wm", {}).items():
            L.append("- %s: working memory %s bytes (1,024-token context)" % (label, format(wm, ",") if wm else "?"))
        L.append("")
    if getattr(args, "compare", None):
        L += ["## Against llama.cpp", ""] + ["- %s, %r: next token %d of %d, greedy same for %d tokens" % (
            c["model"], c["question"], c["next_token_agree"], c["of"], c["greedy_same_prefix"]) for c in args.compare] + [""]
    for suite in ("boot", "tui", "functional", "errors", "security", "sizes", "real", "compare"):
        items = [i for i in R.items if i[0] == suite]
        if not items:
            continue
        L += ["## %s (%d/%d passed)" % (suite.capitalize(), sum(1 for i in items if i[2]), len(items)), ""]
        for _, name, ok, detail in items:
            L.append("- %s %s%s" % ("PASS" if ok else "**FAIL**", name, "" if ok or not detail else " (%s)" % str(detail).replace("\n", " ")[:200]))
        L.append("")
    with open(os.path.join(args.out, "report.md"), "w") as f:
        f.write("\n".join(L) + "\n")
    with open(os.path.join(args.out, "results.json"), "w") as f:
        json.dump({"version": args.version, "qemu": args.qemu_version, "passed": total - nfail, "total": total,
                   "checks": [{"suite": a, "name": b, "ok": c} for a, b, c, _ in R.items], "perf": args.perf, "sizes": args.sizes,
                   "real": getattr(args, "real_speed", None), "compare": getattr(args, "compare", None)}, f, indent=2)


MUTANTS = [("model region writable for the app", "MUT_MODEL_WRITABLE=1"), ("working memory executable", "MUT_ARENA_EXEC=1")]


def run_mutation(args):
    caught = 0
    for name, sym in MUTANTS:
        d = tempfile.mkdtemp()
        try:
            subprocess.run([os.path.join(ROOT, "k230", "build.sh"), d], check=True, env=dict(os.environ, DEFSYMS=sym), stdout=subprocess.DEVNULL)
            r = subprocess.run([sys.executable, "-I", os.path.abspath(__file__), "--qemu", args.qemu, "--build", os.path.join(d, "out"),
                                "--models", args.models, "--out", os.path.join(d, "report"), "--suites", "security"],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if r.returncode != 0:
                print("[CAUGHT] %s" % name); caught += 1
            else:
                print("[MISSED] %s: security tests still passed" % name)
        finally:
            shutil.rmtree(d, ignore_errors=True)
    print("%d of %d weakened chat kernels were caught" % (caught, len(MUTANTS)))
    return caught == len(MUTANTS)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--qemu", default=os.environ.get("I2S_QEMU_RISCV", "qemu-system-riscv64"))
    ap.add_argument("--build", default=os.path.join(ROOT, "build", "out"))
    ap.add_argument("--models", required=True)
    ap.add_argument("--out", default=os.path.join(ROOT, "tests", "results", "latest", "k230chat"))
    ap.add_argument("--timeout", type=float, default=60.0)
    ap.add_argument("--suites", default="boot,tui,functional,errors,security,sizes")
    ap.add_argument("--real")
    ap.add_argument("--ref")
    ap.add_argument("--vocab-test")
    ap.add_argument("--prev-image")
    ap.add_argument("--mutation", action="store_true")
    args = ap.parse_args()
    args.models = os.path.abspath(args.models)
    if args.mutation:
        sys.exit(0 if run_mutation(args) else 1)
    args.chat_img = os.path.join(args.build, "chat-k230.img")
    args.chatsec_img = os.path.join(args.build, "chatsec-k230.img")
    args.sectest_chat_img = os.path.join(args.build, "sectest-chat-k230.img")
    with open(os.path.join(ROOT, "VERSION")) as f:
        args.version = f.read().strip()
    v = subprocess.run([args.qemu, "--version"], capture_output=True, text=True).stdout.split("\n")[0]
    args.qemu_version = v.strip() or args.qemu
    args.perf, args.sizes = {}, {}
    os.makedirs(args.out, exist_ok=True)
    args.host = build_host(args)
    R = Results()
    for suite in args.suites.split(","):
        fn = {"boot": test_boot, "tui": test_tui, "functional": test_functional, "errors": test_errors, "security": test_security,
              "sizes": test_sizes, "real": test_real, "compare": test_compare}[suite]
        try:
            fn(args, R)
        except Exception as e:  # a crash in a suite is a failure, not a pass
            R.check(suite, "suite ran to the end", False, repr(e))
    write_report(args, R)
    print("===== report.md")
    print(open(os.path.join(args.out, "report.md")).read())
    print("%d of %d checks passed" % (len(R.items) - len(R.failed()), len(R.items)))
    sys.exit(1 if R.failed() else 0)


if __name__ == "__main__":
    main()
