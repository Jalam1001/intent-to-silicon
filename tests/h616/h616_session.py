"""Drive the Orange Pi Zero 2 (Allwinner H616) SD-card image in QEMU over UART0.

Standard library only. Reuses the K230 screen emulator and session logic;
only the QEMU command line differs (the image is an SD card read by the
modelled H616 boot ROM).
"""
import codecs
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "k230"))
from k230_session import K230Session, Screen, PROMPT  # noqa: E402,F401

QEMU = os.environ.get("I2S_QEMU_H616", "qemu-system-aarch64")


class H616Session(K230Session):
    def __init__(self, image, qemu=QEMU, timeout=20.0):
        self.timeout = timeout
        self.cmd = [qemu, "-M", "orangepi-zero2", "-display", "none", "-serial", "stdio",
                    "-monitor", "none", "-no-reboot",
                    "-drive", "file=%s,if=sd,format=raw,snapshot=on" % image]
        self.t0 = time.monotonic()
        self.proc = subprocess.Popen(self.cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.STDOUT, bufsize=0)
        self.raw = ""
        self.pos = 0
        self.screen = Screen()
        self.fed = 0
        self.dec = codecs.getincrementaldecoder("utf-8")("replace")
