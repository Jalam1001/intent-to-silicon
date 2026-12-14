"""Drive the Intent to Silicon image in QEMU over its serial console.

Standard library only. Starts QEMU with the PL011 UART on stdin/stdout,
waits for the calculator prompt before each line (input sent before the
kernel sets up the UART is dropped by QEMU), and returns what the system
printed in reply.
"""
import os
import select
import subprocess
import time

PROMPT = "\n> "


class QemuSession:
    def __init__(self, image, qemu="qemu-system-aarch64", extra=None, timeout=20.0):
        self.timeout = timeout
        cmd = [qemu, "-M", "raspi3b", "-kernel", image, "-display", "none",
               "-serial", "stdio", "-monitor", "none", "-no-reboot"]
        if extra:
            cmd += extra
        self.cmd = cmd
        self.t0 = time.monotonic()
        self.proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.STDOUT, bufsize=0)
        self.buf = ""      # everything received, \r removed
        self.pos = 0       # start of output not yet consumed by the test
        self.marks = {}    # first-seen times of strings, for boot timing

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
                self.buf += data.decode("utf-8", "replace").replace("\r", "")
                return True
            if self.proc.poll() is not None:
                # drain anything left
                r, _, _ = select.select([fd], [], [], 0)
                if not r:
                    return False

    def wait_for(self, text, timeout=None):
        """Wait until text appears after the current position. Returns the time
        (seconds since QEMU start) it was first seen, or raises TimeoutError."""
        deadline = time.monotonic() + (timeout or self.timeout)
        while True:
            i = self.buf.find(text, self.pos)
            if i >= 0:
                return time.monotonic() - self.t0
            if not self._pump(deadline):
                i = self.buf.find(text, self.pos)
                if i >= 0:
                    return time.monotonic() - self.t0
                raise TimeoutError("did not see %r; got tail %r" % (text, self.buf[-400:]))

    def take_until(self, text, timeout=None):
        """Wait for text, return output from the current position up to it, and
        move past it."""
        self.wait_for(text, timeout)
        i = self.buf.find(text, self.pos)
        out = self.buf[self.pos:i]
        self.pos = i + len(text)
        return out

    def send_raw(self, data):
        self.proc.stdin.write(data if isinstance(data, bytes) else data.encode())
        self.proc.stdin.flush()

    def calc(self, line):
        """Send one line at the prompt and return the reply (without the echo
        or the next prompt). Assumes the previous prompt was consumed."""
        self.send_raw(line + "\n")
        out = self.take_until(PROMPT)
        # first line of out is the echo of what we typed
        nl = out.find("\n")
        return out[nl + 1:] if nl >= 0 else ""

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

    def rest(self):
        return self.buf[self.pos:]
