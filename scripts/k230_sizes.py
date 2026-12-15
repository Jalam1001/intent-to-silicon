#!/usr/bin/env python3
"""Sizes of the RISC-V K230 system image, read from the linker map.

    python3 -I scripts/k230_sizes.py [build-dir]     (default build)

Prints JSON and writes build-dir/out/sizes-riscv64.json and sizes-riscv64.md.
"""
import json
import os
import re
import sys

B = sys.argv[1] if len(sys.argv) > 1 else "build"
K = os.path.join(B, "k230", "out")
mp = open(os.path.join(K, "system-riscv64.map")).read()


def sym(name):
    m = re.search(r"^\s+(0x[0-9a-f]+)\s+%s(?: = |\s*$)" % re.escape(name), mp, re.M)
    return int(m.group(1), 16)


def section(name):
    m = re.search(r"^%s\s+0x[0-9a-f]+\s+0x([0-9a-f]+)" % re.escape(name), mp, re.M)
    return int(m.group(1), 16) if m else 0


img = os.path.getsize(os.path.join(K, "system-riscv64.img"))
ktext, blob, end = sym("__ktext_start"), sym("app_blob"), sym("__image_end")
d = {
    "image_bytes": img,
    "boot_stage_bytes": section(".boot"),
    "boot_page_padding_bytes": ktext - section(".boot"),
    "kernel_bytes": blob - ktext,
    "calculator_bytes": end - blob,
    "kernel_bss_bytes": sym("__kbss_end") - sym("__kbss_start"),
    "sectest_image_bytes": os.path.getsize(os.path.join(K, "sectest-riscv64.img")),
}
assert d["boot_stage_bytes"] + d["boot_page_padding_bytes"] + d["kernel_bytes"] + d["calculator_bytes"] == img, d
json.dump(d, open(os.path.join(B, "out", "sizes-riscv64.json"), "w"), indent=2)
rows = [("Boot stage (M-mode)", d["boot_stage_bytes"]),
        ("Padding to the end of the boot stage's 4 KiB page", d["boot_page_padding_bytes"]),
        ("Kernel (S-mode), code and read-only data", d["kernel_bytes"]),
        ("Calculator (U-mode), header, code and data", d["calculator_bytes"]),
        ("**system-riscv64.img**", d["image_bytes"])]
with open(os.path.join(B, "out", "sizes-riscv64.md"), "w") as f:
    f.write("| Part | Bytes |\n|---|---:|\n")
    for n, v in rows:
        f.write("| %s | %s |\n" % (n, format(v, ",")))
print(json.dumps(d))
