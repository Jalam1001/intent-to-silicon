#!/usr/bin/env python3
"""qemu_chat.py QEMU IMAGE MODEL.gguf LINE... - type lines into the bare-metal chat (k230) and print the transcript.
Waits for the "> " prompt before each line. Timeout per line: 900 s."""
import os, select, subprocess, sys, time
qemu, img, model, lines = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
size = os.path.getsize(model)
p = subprocess.Popen([qemu, '-M', 'k230', '-bios', img, '-device', 'loader,file=%s,addr=0x10000000,force-raw=on' % model,
                      '-device', 'loader,addr=0x0FFFF000,data=%d,data-len=8' % size, '-nographic', '-no-reboot'],
                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
buf = b''
def wait_prompt(t):
    global buf
    end = time.time() + t
    while time.time() < end:
        r, _, _ = select.select([p.stdout], [], [], 1)
        if r:
            d = os.read(p.stdout.fileno(), 65536)
            if not d: return False
            sys.stdout.write(d.decode('utf-8', 'replace').replace('\r', '')); sys.stdout.flush(); buf += d
            if buf.endswith(b'> '): buf = b''; return True
    return False
ok = wait_prompt(300)
for l in lines:
    if not ok: print('\n[timeout]'); break
    for ch in (l + '\r').encode(): p.stdin.write(bytes([ch])); p.stdin.flush(); time.sleep(0.002)
    ok = wait_prompt(900)
p.kill()
sys.exit(0 if ok else 1)
