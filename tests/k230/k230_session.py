"""Drive the K230 (RISC-V) image in QEMU over its serial console.

Standard library only. Screen is a small terminal emulator that understands
the escape sequences the calculator uses, so tests can read the screen the
way a person would see it.
"""
import os
import re
import select
import subprocess
import codecs
import time

QEMU = os.environ.get("I2S_QEMU_RISCV", "qemu-system-riscv64")
PROMPT = "\x1b[1;32m> \x1b[0m"


class Screen:
    """80x40 character grid fed with the raw output stream."""

    def __init__(self, rows=40, cols=80):
        self.rows, self.cols = rows, cols
        self.clear()
        self.bold_cells = set()

    def clear(self):
        self.grid = [[" "] * self.cols for _ in range(self.rows)]
        self.attr = [[""] * self.cols for _ in range(self.rows)]
        self.r = self.c = 0
        self.cur = ""

    def feed(self, text):
        i = 0
        while i < len(text):
            ch = text[i]
            if ch == "\x1b":
                m = re.match(r"\x1b\[([0-9;]*)([A-Za-z])", text[i:])
                if not m:
                    i += 1
                    continue
                args, cmd = m.group(1), m.group(2)
                i += m.end()
                if cmd == "H":
                    self.r = self.c = 0
                elif cmd == "G":
                    self.c = max(int(args or "1") - 1, 0)
                elif cmd == "J":
                    if args == "2":
                        for r in range(self.rows):
                            self.grid[r] = [" "] * self.cols
                            self.attr[r] = [""] * self.cols
                    else:
                        self.grid[self.r][self.c:] = [" "] * (self.cols - self.c)
                        for r in range(self.r + 1, self.rows):
                            self.grid[r] = [" "] * self.cols
                elif cmd == "K":
                    self.grid[self.r][self.c:] = [" "] * (self.cols - self.c)
                elif cmd == "m":
                    self.cur = "" if args in ("", "0") else args
                continue
            i += 1
            if ch == "\r":
                self.c = 0
            elif ch == "\n":
                self.r = min(self.r + 1, self.rows - 1)
            elif ch == "\b":
                self.c = max(self.c - 1, 0)
            elif ch == "\x07":
                pass
            elif ch >= " ":
                if self.c < self.cols:
                    self.grid[self.r][self.c] = ch
                    self.attr[self.r][self.c] = self.cur
                self.c += 1

    def lines(self):
        return ["".join(row).rstrip() for row in self.grid]

    def text(self):
        return "\n".join(self.lines()).rstrip()

    def attr_of(self, needle):
        """Style of the first character of needle on screen (or None)."""
        for r, line in enumerate(self.lines()):
            c = line.find(needle)
            if c >= 0:
                return self.attr[r][c]
        return None


class K230Session:
    def __init__(self, image, qemu=QEMU, timeout=20.0):
        self.timeout = timeout
        self.cmd = [qemu, "-M", "k230", "-bios", image, "-display", "none",
                    "-serial", "stdio", "-monitor", "none", "-no-reboot"]
        self.t0 = time.monotonic()
        self.proc = subprocess.Popen(self.cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.STDOUT, bufsize=0)
        self.raw = ""
        self.pos = 0
        self.screen = Screen()
        self.fed = 0
        self.dec = codecs.getincrementaldecoder("utf-8")("replace")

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
                self.raw += self.dec.decode(data)
                return True
            if self.proc.poll() is not None:
                r, _, _ = select.select([fd], [], [], 0)
                if not r:
                    return False

    def wait_for(self, text, timeout=None):
        deadline = time.monotonic() + (timeout or self.timeout)
        while True:
            i = self.raw.find(text, self.pos)
            if i >= 0:
                self.pos = i + len(text)
                return time.monotonic() - self.t0
            if not self._pump(deadline):
                raise TimeoutError("did not see %r; got tail %r" % (text, self.raw[-400:]))

    def quiet(self, gap=0.3, limit=5.0):
        """Read until no output for gap seconds."""
        end = time.monotonic() + limit
        while time.monotonic() < end:
            if not self._pump(time.monotonic() + gap):
                break

    def sync_screen(self):
        self.screen.feed(self.raw[self.fed:])
        self.fed = len(self.raw)
        return self.screen

    def send(self, data):
        if isinstance(data, str):
            data = data.encode()
        self.proc.stdin.write(data)
        self.proc.stdin.flush()

    def line(self, text):
        """Type a line and press Enter; wait for the redraw to finish."""
        mark = len(self.raw)
        t0 = time.monotonic()
        self.send(text + "\r")
        self.pos = mark
        self.wait_for("\x1b[J")
        self.last_round_trip = time.monotonic() - t0
        self.quiet(0.15, 2)
        return self.sync_screen()

    def finish(self, timeout=10):
        try:
            self.proc.wait(timeout)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait()
        self.quiet(0.1, 1)
        return self.proc.returncode

    def kill(self):
        if self.proc.poll() is None:
            self.proc.kill()
            self.proc.wait()
