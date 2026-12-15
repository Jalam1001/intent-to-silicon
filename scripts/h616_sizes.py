#!/usr/bin/env python3
"""Sizes of the Orange Pi Zero 2 (H616) BOOT0 image, read from the linker map.

    python3 -I scripts/h616_sizes.py [build-dir]     (default build)

Prints JSON and writes build-dir/out/sizes-h616.json and sizes-h616.md.
"""
import json
import os
import re
import sys

B = sys.argv[1] if len(sys.argv) > 1 else "build"
H = os.path.join(B, "h616", "out")
pat = re.compile(r"^ (\.text\.boot|\.text|\.rodata)\s+0x[0-9a-f]+\s+0x([0-9a-f]+) \S*/(\w+)\.o$")
sec = {}
for line in open(os.path.join(H, "sdcard-h616.map")):
    m = pat.match(line.rstrip())
    if m:
        sec[(m.group(3), m.group(1))] = int(m.group(2), 16)
boot0 = os.path.getsize(os.path.join(H, "boot0-h616.bin"))
hdr = open(os.path.join(H, "calculator.bin"), "rb").read(64)
rx, rwf, rwm = (int.from_bytes(hdr[o:o + 8], "little") for o in (16, 24, 32))
d = {
    "boot0_bytes": boot0,
    "egon_header_bytes": 96,
    "boot_stage_bytes": sec[("k_boot", ".text.boot")] + sec.get(("k_boot", ".rodata"), 0) - 96,
    "kernel_bytes": sum(v for (o, s), v in sec.items() if o.startswith("k_") and o != "k_boot"),
    "calculator_bytes": sec[("blob_calculator", ".rodata")],
    "calculator_header_bytes": 64,
    "calculator_code_rodata_bytes": rx - 64,
    "calculator_data_bytes": rwf,
    "sdcard_image_bytes": os.path.getsize(os.path.join(H, "sdcard-h616.img")),
    "sectest_boot0_bytes": os.path.getsize(os.path.join(H, "boot0-sectest-h616.bin")),
}
d["padding_bytes"] = boot0 - d["egon_header_bytes"] - d["boot_stage_bytes"] - d["kernel_bytes"] - d["calculator_bytes"]
# on-chip SRAM in use while the calculator runs: BOOT0, kernel .bss 4 KiB, kernel stack 8 KiB,
# page tables 12 KiB, the app's code and data pages, the 32 KiB user stack
d["runtime_sram_bytes"] = boot0 + 4096 + 8192 + 12288 + (rx + 4095) // 4096 * 4096 + rwm + 32768
assert d["padding_bytes"] >= 0, d
json.dump(d, open(os.path.join(B, "out", "sizes-h616.json"), "w"), indent=2)
rows = [("eGON BOOT0 header (read by the H616 boot ROM)", d["egon_header_bytes"]),
        ("Boot stage (EL3 to EL1)", d["boot_stage_bytes"]),
        ("Kernel (EL1), code and read-only data", d["kernel_bytes"]),
        ("Calculator (EL0), header, code and data", d["calculator_bytes"]),
        ("Padding (kernel code page for W^X, 512-byte sectors)", d["padding_bytes"]),
        ("**boot0-h616.bin**", d["boot0_bytes"]),
        ("sdcard-h616.img (BOOT0 at 8 KiB, padded to a power of two for QEMU)", d["sdcard_image_bytes"]),
        ("SRAM in use while the calculator runs (no DRAM used)", d["runtime_sram_bytes"])]
with open(os.path.join(B, "out", "sizes-h616.md"), "w") as f:
    f.write("| Part | Bytes |\n|---|---:|\n")
    for n, v in rows:
        f.write("| %s | %s |\n" % (n, format(v, ",")))
print(json.dumps(d))
