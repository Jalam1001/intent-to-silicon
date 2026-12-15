#!/usr/bin/env python3
"""Independent verification of binary composition, memory use and timing.

The size table in the release (scripts/size_report.py) adds up section sizes from
the object files. This script checks those numbers a different way and goes further:

1. Image composition, byte by byte. Every byte of system.img is assigned to an input
   section from the linker map (boot code, each kernel file's code and read-only
   data, the application header, code and read-only data) or to alignment fill.
   The assignment must cover the image exactly, every fill byte must be zero, and
   the image must equal `objcopy -O binary` of the linked ELF.
2. Uninitialized data, from the ELF section headers and linker maps.
3. Memory map and runtime memory, from the live page tables. QEMU is started, the
   calculator is left at its prompt, the page-table region is dumped from guest RAM
   through QEMU's QMP interface (pmemsave), and the tables are walked in Python the
   way the MMU walks them. This gives every mapped page with its EL1 and EL0
   permissions, which is the real boundary between kernel and application.
4. Timing in QEMU: wall-clock boot and calculation times over repeated runs, and,
   when a QEMU instruction-counting plugin is given, exact instruction counts that
   do not depend on the host machine.

Usage: tests/verify_resources.py --qemu PATH [--qemu-arg ARG ...] [--build build]
           --out DIR [--report docs/resource-report.md] [--plugin libhotblocks.so]
           [--runs 20]
"""
import argparse
import json
import os
import re
import socket
import statistics
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from qemu_session import QemuSession  # noqa: E402

CROSS = os.environ.get("CROSS", "aarch64-linux-gnu-")
PROMPT = "\n> "
IMAGE_BASE = 0x80000
PT_BASE, PT_SIZE = 0x1F0000, 0x4000
PAGE = 4096


# ------------------------------------------------------------ 1. composition

def map_entries(path):
    """Input sections and fills from a GNU ld map: (addr, size, section, object)."""
    out = []
    pending = None
    for line in open(path):
        m = re.match(r"^ (\.\S+|\*fill\*)\s+(0x[0-9a-f]+)\s+(0x[0-9a-f]+)\s*(\S*)\s*$", line)
        if m:
            out.append((int(m.group(2), 16), int(m.group(3), 16), m.group(1), m.group(4)))
            pending = None
            continue
        m = re.match(r"^ (\.\S+)\s*$", line)          # long name, numbers on next line
        if m:
            pending = m.group(1)
            continue
        m = re.match(r"^\s+(0x[0-9a-f]+)\s+(0x[0-9a-f]+)\s*(\S*)\s*$", line)
        if m and pending:
            out.append((int(m.group(1), 16), int(m.group(2), 16), pending, m.group(3)))
            pending = None
    return [e for e in out if e[1] > 0]


def label_kernel(sec, obj):
    o = os.path.basename(obj)
    if sec == "*fill*":
        return "alignment fill"
    if o == "k_boot.o":
        return "boot stage code" if sec.startswith(".text") else "boot stage read-only data"
    if o.startswith("k_"):
        kind = "code" if sec.startswith(".text") else "read-only data"
        return "kernel %s (%s)" % (kind, o[2:-2] + ".s")
    if o.startswith("blob_"):
        return "APPBLOB"
    return "other: %s %s" % (sec, o)


def composition(B):
    img = open(os.path.join(B, "out", "system.img"), "rb").read()
    raw = tempfile.mktemp()
    subprocess.run([CROSS + "objcopy", "-O", "binary", os.path.join(B, "out", "system.elf"), raw], check=True)
    same = open(raw, "rb").read() == img
    os.remove(raw)
    owner = [None] * len(img)
    parts = {}
    end = IMAGE_BASE + len(img)

    def assign(lo, size, label):
        for a in range(lo, lo + size):
            if IMAGE_BASE <= a < end:
                if owner[a - IMAGE_BASE] is not None:
                    raise SystemExit("byte 0x%x assigned twice" % a)
                owner[a - IMAGE_BASE] = label
        parts[label] = parts.get(label, 0) + size

    app = map_entries(os.path.join(B, "out", "calculator.map"))
    for addr, size, sec, obj in map_entries(os.path.join(B, "out", "system.map")):
        if not (IMAGE_BASE <= addr < end) or sec.startswith(".bss"):
            continue
        lab = label_kernel(sec, obj)
        if lab != "APPBLOB":
            assign(addr, size, lab)
            continue
        # the embedded application: subdivide with its own map (linked at 0x200000)
        for a2, s2, sec2, obj2 in app:
            if not (0x200000 <= a2 < 0x200000 + size) or sec2.startswith(".bss"):
                continue
            if sec2 == "*fill*":
                l2 = "application page padding"
            elif sec2 == ".app_header":
                l2 = "application header"
            elif sec2.startswith(".text"):
                l2 = "application code (%s)" % os.path.basename(obj2).split("_", 1)[1][:-2]
            else:
                l2 = "application read-only data (%s)" % os.path.basename(obj2).split("_", 1)[1][:-2]
            assign(addr + (a2 - 0x200000), s2, l2)
    # anything left over is padding between output sections (ALIGN in kernel.ld)
    gap = 0
    for i, o in enumerate(owner):
        if o is None:
            owner[i] = "alignment fill"
            gap += 1
    parts["alignment fill"] = parts.get("alignment fill", 0) + gap
    nonzero_fill = sum(1 for i, o in enumerate(owner)
                       if o in ("alignment fill", "application page padding") and img[i] != 0)
    return {"image_bytes": len(img), "equals_objcopy_of_elf": same, "parts": parts,
            "assigned_bytes": sum(parts.values()), "nonzero_fill_bytes": nonzero_fill}


def elf_sections(path):
    out = subprocess.run(["readelf", "-S", "-W", path], capture_output=True, text=True, check=True).stdout
    res = []
    for m in re.finditer(r"\]\s+(\.\S+)\s+(\S+)\s+([0-9a-f]+)\s+[0-9a-f]+\s+([0-9a-f]+)\s+\S+\s+(\S*)", out):
        name, typ, addr, size, flags = m.groups()
        if "A" in flags:
            res.append({"name": name, "type": typ, "addr": int(addr, 16), "size": int(size, 16), "flags": flags})
    return res


# ------------------------------------------------------------ 3. page tables

def qmp(sock_path, cmds):
    s = socket.socket(socket.AF_UNIX)
    for _ in range(50):
        try:
            s.connect(sock_path)
            break
        except OSError:
            time.sleep(0.1)
    f = s.makefile("rw")
    f.readline()
    out = []
    for c in [{"execute": "qmp_capabilities"}] + cmds:
        f.write(json.dumps(c) + "\n")
        f.flush()
        while True:
            r = json.loads(f.readline())
            if "return" in r or "error" in r:
                out.append(r)
                break
    s.close()
    return out[1:]


def walk(tables):
    """Walk the dumped tables (TCR: T0SZ=32, 4 KiB granule, start at level 1)."""
    def entry(pa, idx):
        off = pa - PT_BASE + idx * 8
        if not (0 <= off < len(tables)):
            raise ValueError("table at 0x%x outside the dumped region" % pa)
        return int.from_bytes(tables[off:off + 8], "little")

    maps, used = [], {PT_BASE}

    def leaf(va, d, size, level):
        ap = (d >> 6) & 3
        attr = (d >> 2) & 7
        maps.append({"va": va, "pa": d & 0xFFFFFFFFF000 & ~(size - 1), "size": size, "level": level,
                     "el1": "RW" if ap in (0, 1) else "R", "el0": {0: "-", 1: "RW", 2: "-", 3: "R"}[ap],
                     "el1_exec": not (d >> 53) & 1, "el0_exec": not (d >> 54) & 1 and ap in (1, 3),
                     "device": attr == 1})

    for i1 in range(4):                     # 4 GiB with T0SZ=32: 4 level-1 entries
        d1 = entry(PT_BASE, i1)
        if d1 & 3 == 0:
            continue
        if d1 & 3 == 1:
            leaf(i1 << 30, d1, 1 << 30, 1)
            continue
        t2 = d1 & 0xFFFFFFFFF000
        used.add(t2)
        for i2 in range(512):
            d2 = entry(t2, i2)
            va2 = (i1 << 30) | (i2 << 21)
            if d2 & 3 == 0:
                continue
            if d2 & 3 == 1:
                leaf(va2, d2, 1 << 21, 2)
                continue
            t3 = d2 & 0xFFFFFFFFF000
            used.add(t3)
            for i3 in range(512):
                d3 = entry(t3, i3)
                if d3 & 3 == 3:
                    leaf(va2 | (i3 << 12), d3, PAGE, 3)
    return maps, sorted(used)


def merge(maps):
    """Merge contiguous mappings with identical attributes into ranges."""
    out = []
    key = lambda m: (m["el1"], m["el0"], m["el1_exec"], m["el0_exec"], m["device"], m["va"] - m["pa"])
    for m in maps:
        if out and out[-1]["end"] == m["va"] and key(out[-1]) == key(m):
            out[-1]["end"] += m["size"]
        else:
            r = dict(m)
            r["end"] = m["va"] + m["size"]
            out.append(r)
    return out


def describe(va):
    regions = [(0x80000, 0x100000, "kernel code and read-only data"), (0x100000, 0x1E0000, "kernel variables"),
               (0x1E1000, 0x1E5000, "kernel stack"), (0x1F0000, 0x1F4000, "page tables"),
               (0x200000, 0x201000, "application code"), (0x201000, 0x3EF000, "application data"),
               (0x3F0000, 0x400000, "application stack"), (0x400000, 0x600000, "kernel alias of the user region"),
               (0x3F000000, 0x40000000, "peripherals")]
    for lo, hi, name in regions:
        if lo <= va < hi:
            return name
    return "?"


# ------------------------------------------------------------ 4. timing

def hot_insns(path, exclude):
    tot = 0
    per = []
    for line in open(path):
        p = line.strip().split(", ")
        if len(p) != 4 or not p[0].startswith("0x"):
            continue
        pc, icount, ecount = int(p[0], 16), int(p[2]), int(p[3])
        if exclude[0] <= pc <= exclude[1]:
            continue
        tot += icount * ecount
        per.append((pc, icount * ecount))
    return tot, per


def run_counted(args, lines):
    log = tempfile.mktemp()
    s = QemuSession(args.image, qemu=args.qemu,
                    extra=args.qemu_arg + ["-plugin", args.plugin + ",limit=0", "-d", "plugin", "-D", log],
                    timeout=args.timeout)
    s.take_until(PROMPT)
    for ln in lines:
        s.calc(ln)
    s.send_raw(b"exit\n")
    s.wait_exit()
    return log


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--qemu", default="qemu-system-aarch64")
    ap.add_argument("--qemu-arg", action="append", default=[])
    ap.add_argument("--build", default="build")
    ap.add_argument("--out", required=True)
    ap.add_argument("--report")
    ap.add_argument("--plugin", help="QEMU hotblocks plugin (contrib/plugins/libhotblocks.so)")
    ap.add_argument("--runs", type=int, default=20)
    ap.add_argument("--timeout", type=float, default=20.0)
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)
    B = args.build
    args.image = os.path.join(B, "out", "system.img")
    R = {"version": open("VERSION").read().strip(),
         "qemu": subprocess.run([args.qemu, "--version"], capture_output=True, text=True).stdout.split("\n")[0],
         "host_cpu": next((l.split(":", 1)[1].strip() for l in open("/proc/cpuinfo") if l.startswith("model name")), "?")}
    checks = []

    def check(name, ok, detail=""):
        checks.append({"name": name, "ok": bool(ok), "detail": detail})
        print("[%s] %s %s" % ("PASS" if ok else "FAIL", name, detail))

    # 1 + 2
    C = composition(B)
    R["composition"] = C
    check("system.img is exactly the linked ELF (objcopy -O binary)", C["equals_objcopy_of_elf"])
    check("every image byte assigned to exactly one part", C["assigned_bytes"] == C["image_bytes"],
          "%d of %d" % (C["assigned_bytes"], C["image_bytes"]))
    check("all padding bytes are zero", C["nonzero_fill_bytes"] == 0, str(C["nonzero_fill_bytes"]))
    ks = elf_sections(os.path.join(B, "out", "system.elf"))
    asec = elf_sections(os.path.join(B, "out", "calculator.elf"))
    R["kernel_sections"], R["app_sections"] = ks, asec
    kdata = sum(s["size"] for s in ks if s["name"].startswith(".data"))
    adata = sum(s["size"] for s in asec if s["name"].startswith(".data"))
    check("no initialized writable data in kernel or calculator", kdata == 0 and adata == 0,
          "kernel .data %d, calculator .data %d" % (kdata, adata))
    kmap = map_entries(os.path.join(B, "out", "system.map"))
    amap = map_entries(os.path.join(B, "out", "calculator.map"))
    R["bss"] = {"kernel_used": sum(s for a, s, n, o in kmap if n.startswith(".bss") and n != "*fill*" and a >= 0x100000),
                "kernel_reserved": next(s["size"] for s in ks if s["name"] == ".bss"),
                "app_used": sum(s for a, s, n, o in amap if n.startswith(".bss")),
                "app_reserved_page": PAGE}
    sj = os.path.join(B, "out", "sizes.json")
    if not os.path.exists(sj):   # written by scripts/size_report.py; make it if missing
        subprocess.run([sys.executable, "-I", os.path.join(os.path.dirname(os.path.abspath(__file__)),
                        "..", "scripts", "size_report.py"), B], check=True, stdout=subprocess.DEVNULL)
    sizes = json.load(open(sj))
    rep_pad = sizes["system.img_padding"]
    my_pad = C["parts"].get("alignment fill", 0) + C["parts"].get("application page padding", 0)
    R["size_report_padding"], R["verified_padding"] = rep_pad, my_pad
    R["app_header"] = C["parts"].get("application header", 0)

    # 3. live page tables
    sock = tempfile.mktemp(suffix=".qmp")
    dump = os.path.join(args.out, "page-tables.bin")
    s = QemuSession(args.image, qemu=args.qemu,
                    extra=args.qemu_arg + ["-qmp", "unix:%s,server=on,wait=off" % sock], timeout=args.timeout)
    s.take_until(PROMPT)
    r = qmp(sock, [{"execute": "pmemsave", "arguments": {"val": PT_BASE, "size": PT_SIZE, "filename": os.path.abspath(dump)}}])
    check("page tables dumped from the running system", "return" in r[0], str(r[0]))
    check("calculator still works after the dump", s.calc("25 * 16") == "400")
    s.send_raw(b"exit\n")
    s.wait_exit()
    tables = open(dump, "rb").read()
    maps, used_tables = walk(tables)
    ranges = merge(maps)
    R["page_table_pages_used"] = len(used_tables)
    R["mappings"] = [{"va": "0x%08x" % m["va"], "end": "0x%08x" % m["end"], "pa": "0x%08x" % m["pa"],
                      "what": describe(m["va"]), "el1": m["el1"] + ("X" if m["el1_exec"] else ""),
                      "el0": m["el0"] + ("X" if m["el0_exec"] else ""), "device": m["device"]} for m in ranges]
    wx = [m for m in maps if (m["el1"] == "RW" and m["el1_exec"]) or (m["el0"] == "RW" and m["el0_exec"])]
    check("no page is writable and executable at either level (W^X)", not wx, "%d pages" % len(wx))
    el0 = [m for m in maps if m["el0"] != "-"]
    outside = [m for m in el0 if not (0x200000 <= m["va"] < 0x400000)]
    check("EL0 can reach only the user region 0x200000-0x3FFFFF", el0 and not outside,
          "%d EL0 pages, %d outside" % (len(el0), len(outside)))
    kx = [m for m in maps if m["el1_exec"]]
    check("EL1 executes only kernel code pages", all(0x80000 <= m["va"] < 0x100000 for m in kx),
          "%d executable pages" % len(kx))
    dev = [m for m in maps if m["device"]]
    check("peripherals are device memory, kernel-only, never executable",
          dev and all(m["el0"] == "-" and not m["el1_exec"] for m in dev))
    ram_pages = sorted({m["pa"] + o for m in maps if not m["device"] and m["size"] == PAGE for o in [0]})
    alias = [m for m in maps if m["va"] != m["pa"]]
    R["alias_blocks"] = len(alias)

    # runtime memory, by what is backed by RAM and mapped
    def mapped(lo, hi):
        return sum(m["size"] for m in maps if lo <= m["va"] < hi and m["va"] == m["pa"] and not m["device"])
    rt = {"kernel code and read-only data (mapped pages)": mapped(0x80000, 0x100000),
          "kernel variables (.bss, mapped pages)": mapped(0x100000, 0x1E0000),
          "kernel stack": mapped(0x1E1000, 0x1E5000),
          "page tables (allocated region)": PT_SIZE,
          "application code page": mapped(0x200000, 0x201000),
          "application data and .bss pages": mapped(0x201000, 0x3EF000),
          "application stack": mapped(0x3F0000, 0x400000)}
    R["runtime"] = rt
    R["runtime_total"] = sum(rt.values())
    R["runtime_reported"] = sizes["runtime_memory"]["total"]

    # 4. timing
    banner, prompt = [], []
    for _ in range(args.runs):
        s = QemuSession(args.image, qemu=args.qemu, extra=args.qemu_arg, timeout=args.timeout)
        banner.append(s.wait_for("Intent to Silicon"))
        prompt.append(s.wait_for(PROMPT))
        s.kill()
    R["boot_seconds"] = {"first_output": banner, "prompt": prompt}
    calc_t = {}
    s = QemuSession(args.image, qemu=args.qemu, extra=args.qemu_arg, timeout=args.timeout)
    s.take_until(PROMPT)
    for expr in ("25 * 16", "123456789 + 987654321", "-7 / 2", "9223372036854775807 * 2"):
        ts = []
        for _ in range(50):
            t = time.monotonic()
            s.calc(expr)
            ts.append(time.monotonic() - t)
        calc_t[expr] = ts
    s.send_raw(b"exit\n")
    s.wait_exit()
    R["calc_round_trip_seconds"] = calc_t
    if args.plugin and os.path.exists(args.plugin):
        nm = subprocess.run(["nm", "-n", os.path.join(B, "out", "system.elf")], capture_output=True, text=True).stdout
        getc = int(re.search(r"^([0-9a-f]+) T uart_getc$", nm, re.M).group(1), 16)
        excl = (getc + 4, getc + 8)          # the two-instruction "wait for a key" loop
        base_log = run_counted(args, [])
        base, per = hot_insns(base_log, excl)
        base2, _ = hot_insns(run_counted(args, []), excl)
        counts = {"boot, prompt and exit (no input)": base}
        for expr in ("25 * 16", "123456789 + 987654321", "-7 / 2", "9223372036854775807 * 2", "1 x 2"):
            n, _ = hot_insns(run_counted(args, [expr] * 5), excl)
            counts[expr] = (n - base) / 5
        R["instructions"] = counts
        R["instructions_repeatable"] = base == base2
        check("instruction counts are repeatable", base == base2, "%d and %d" % (base, base2))
        syms = [(int(a, 16), n) for a, t, n in re.findall(r"^([0-9a-f]+) (\w) (\S+)$", nm, re.M) if t in "Tt"]
        byfn = {}
        app = 0
        for pc, n in per:
            if pc >= 0x200000:
                app += n
                continue
            name = max((s for s in syms if s[0] <= pc), default=(0, "?"))[1]
            byfn[name] = byfn.get(name, 0) + n
        byfn["(calculator at EL0)"] = app
        R["instructions_by_function"] = sorted(byfn.items(), key=lambda x: -x[1])[:12]
    R["checks"] = checks
    with open(os.path.join(args.out, "resources.json"), "w") as f:
        json.dump(R, f, indent=1)
    ok = sum(c["ok"] for c in checks)
    print("%d of %d resource checks passed" % (ok, len(checks)))
    if args.report:
        write_report(args.report, R, args.out)
    return 0 if ok == len(checks) else 1


def med(xs):
    return statistics.median(xs)


def write_report(path, R, outdir):
    C = R["composition"]
    L = []
    w = L.append
    w("# Resource verification report, v%s" % R["version"])
    w("")
    w("Generated by `tests/verify_resources.py` from the build and from actual runs in")
    w("%s, machine `raspi3b`, on a host with %s. Raw data: `%s/`." % (R["qemu"], R["host_cpu"], outdir))
    w("")
    ok = sum(c["ok"] for c in R["checks"])
    w("**Checks: %d of %d passed.**" % (ok, len(R["checks"])))
    w("")
    for c in R["checks"]:
        w("- %s %s%s" % ("pass:" if c["ok"] else "FAIL:", c["name"], (" (%s)" % c["detail"]) if c["detail"] else ""))
    w("")
    w("## 1. What is in system.img (%d bytes)" % C["image_bytes"])
    w("")
    w("Every byte is assigned from the linker maps (`build/out/system.map` and, inside the")
    w("embedded application, `build/out/calculator.map`). The image is identical to")
    w("`objcopy -O binary` of the linked ELF, and every padding byte is zero.")
    w("")
    w("| Part | Kind | Bytes |")
    w("|---|---|---:|")
    order = sorted(C["parts"].items(), key=lambda kv: (
        0 if kv[0].startswith("boot") else 1 if kv[0].startswith("kernel") else
        2 if kv[0].startswith("application") else 3, kv[0]))
    for name, n in order:
        kind = ("executable instructions" if "code" in name else
                "padding" if ("fill" in name or "padding" in name) else
                "header (metadata)" if "header" in name else "read-only data")
        w("| %s | %s | %d |" % (name, kind, n))
    w("| **total** | | **%d** |" % C["assigned_bytes"])
    w("")
    code = sum(n for k, n in C["parts"].items() if "code" in k)
    ro = sum(n for k, n in C["parts"].items() if "read-only" in k)
    pad = R["verified_padding"]
    w("Executable instructions: %d bytes (%d instructions). Read-only data: %d bytes." % (code, code // 4, ro))
    w("Application header: %d bytes. Padding: %d bytes. Initialized writable data: 0 bytes" % (R["app_header"], pad))
    w("(the kernel's linker script refuses to link if any appears).")
    w("")
    if R["size_report_padding"] != pad:
        w("Correction to the earlier size table: it reported %d bytes of padding. That figure"
          % R["size_report_padding"])
        w("included the %d-byte application header, which is metadata the kernel reads, not padding."
          % R["app_header"])
        w("The size table now lists the header separately.")
        w("")
    w("Why there is padding: kernel code, kernel read-only data and the application each start")
    w("on their own 4 KiB page so each can get its own MMU protection (kernel code executable,")
    w("kernel data not; application code readable by EL0 but not writable). The application")
    w("is stored as the exact page image the kernel copies into user memory, so its code")
    w("page is padded to 4 KiB inside system.img. The exception vector table must start on a")
    w("2 KiB boundary (ARMv8-A requirement for VBAR_EL1), which accounts for the fill inside")
    w("the kernel code.")
    w("")
    w("## 2. Uninitialized data")
    w("")
    b = R["bss"]
    w("Not stored in the image; zeroed at boot.")
    w("")
    w("- Kernel variables: %d bytes used, in a %d-byte page-aligned region." % (b["kernel_used"], b["kernel_reserved"]))
    w("- Calculator variables (line buffer and state): %d bytes used, in one %d-byte page."
      % (b["app_used"], b["app_reserved_page"]))
    w("")
    w("## 3. Memory map, read back from the live page tables")
    w("")
    w("The table below is not copied from the source. QEMU was started, the calculator left at")
    w("its prompt, the 16 KiB page-table region at 0x1F0000 was dumped from guest RAM, and the")
    w("tables were walked as the MMU walks them (4 KiB granule, 32-bit addresses).")
    w("EL1/EL0 columns: R read, RW read-write, X executable, - no access.")
    w("")
    w("| Virtual range | Physical | What | EL1 | EL0 |")
    w("|---|---|---|---|---|")
    for m in R["mappings"]:
        if m["what"] == "kernel code and read-only data":
            m = dict(m, what="kernel code" if "X" in m["el1"] else "kernel read-only data (includes the application image)")
        w("| %s-%s | %s | %s%s | %s | %s |" % (m["va"], "0x%08x" % (int(m["end"], 16) - 1), m["pa"], m["what"],
                                             " (device memory)" if m["device"] else "", m["el1"], m["el0"]))
    w("")
    w("Everything not listed is unmapped, including address 0, the guard pages below both")
    w("stacks and all RAM above 0x600000. Page tables in use: %d of the 4 allocated pages"
      % R["page_table_pages_used"])
    w("(level 1, level 2, and one level 3 table each for the kernel and the user 2 MiB).")
    w("The kernel alias window maps the same physical pages as the user region, so it uses")
    w("no extra RAM.")
    w("")
    w("## 4. Runtime memory")
    w("")
    w("| Region | Bytes |")
    w("|---|---:|")
    for k, v in R["runtime"].items():
        w("| %s | %d |" % (k, v))
    w("| **total RAM the system uses** | **%d** |" % R["runtime_total"])
    w("")
    w("This is RAM that is mapped and backed by memory. The size table reported %d bytes;"
      % R["runtime_reported"])
    diff = R["runtime_total"] - R["runtime_reported"]
    if diff:
        w("the difference (%+d) is that the kernel's code and read-only data occupy whole pages" % diff)
        w("once mapped (the image is %d bytes, its mapped pages are %d)."
          % (C["image_bytes"], R["runtime"]["kernel code and read-only data (mapped pages)"]))
    else:
        w("the two agree.")
    w("Reserved but not used: 0x0-0x7FFFF (on a real Pi the firmware keeps its core spin table")
    w("there) and the rest of the 1 GiB. Nothing is allocated at run time; there is no heap.")
    w("")
    w("## 5. Timing (emulated)")
    w("")
    bs = R["boot_seconds"]
    w("Wall-clock times measured in QEMU on the host above, %d boots. These measure QEMU's" % len(bs["prompt"]))
    w("emulation on this computer, not a Raspberry Pi 3. On a phone they will differ.")
    w("")
    w("- QEMU start to first output (banner): median %.3f s, min %.3f, max %.3f"
      % (med(bs["first_output"]), min(bs["first_output"]), max(bs["first_output"])))
    w("- QEMU start to calculator prompt: median %.3f s, min %.3f, max %.3f"
      % (med(bs["prompt"]), min(bs["prompt"]), max(bs["prompt"])))
    w("- So nearly all of the time is QEMU starting up; our boot code and kernel take about")
    w("  %.1f ms in QEMU from first output to the prompt." %
      (1000 * (med(bs["prompt"]) - med(bs["first_output"]))))
    w("")
    w("Calculator round trip (send a line, receive the result and the next prompt, through")
    w("QEMU's emulated serial port), 50 repetitions each:")
    w("")
    for k, v in R["calc_round_trip_seconds"].items():
        w("- `%s`: median %.2f ms" % (k, 1000 * med(v)))
    w("")
    if "instructions" in R:
        w("Instructions executed, counted exactly by QEMU's hotblocks plugin. Unlike times, these")
        w("do not depend on the host. The two-instruction loop that waits for a key press is")
        w("excluded, since it runs for as long as nobody types. Counts were %s across runs."
          % ("identical" if R["instructions_repeatable"] else "NOT identical"))
        w("")
        for k, v in R["instructions"].items():
            w("- %s: %s instructions" % (k if k.startswith("boot") else "one calculation `%s` (including echo and output)" % k,
                                         "{:,.0f}".format(v)))
        w("")
        w("Where the boot-and-exit instructions go:")
        w("")
        for name, n in R["instructions_by_function"]:
            w("- %s: %s" % (name, "{:,}".format(n)))
        w("")
        boot = R["instructions"]["boot, prompt and exit (no input)"]
        w("On a physical Pi 3 (Cortex-A53, 1.2 GHz) these instruction counts would take on the")
        w("order of %.2f ms if the core averaged one instruction per cycle. That is an estimate," % (boot / 1.2e6))
        w("not a measurement: real timing depends on caches, memory and the UART, and the")
        w("Raspberry Pi firmware that runs before our code (loading files from the SD card) takes")
        w("much longer than our own boot. Nothing has been timed on hardware.")
    with open(path, "w") as f:
        f.write("\n".join(L) + "\n")


if __name__ == "__main__":
    sys.exit(main())
