#!/usr/bin/env python3
"""Report how big each layer of the stack is, from the objects build.sh made.

Usage: scripts/size_report.py [build-dir]   (default: build)
Writes <build>/out/sizes.json and <build>/out/sizes.md and prints the table.
Needs the binutils `size` tool (CROSS prefix as in build.sh).
"""
import json
import os
import subprocess
import sys

B = sys.argv[1] if len(sys.argv) > 1 else "build"
CROSS = os.environ.get("CROSS", "aarch64-linux-gnu-")


def sections(path):
    out = subprocess.run([CROSS + "size", "-A", path], check=True,
                         capture_output=True, text=True).stdout
    sec = {}
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[0].startswith(".") and parts[1].isdigit():
            sec[parts[0]] = int(parts[1])
    return sec


def layer(objs):
    code = data = bss = 0
    for o in objs:
        for name, n in sections(os.path.join(B, "obj", o)).items():
            if name.startswith(".text"):
                code += n
            elif name.startswith(".rodata") or name.startswith(".data"):
                data += n
            elif name.startswith(".bss"):
                bss += n
    return {"code": code, "rodata": data, "loaded": code + data, "bss": bss}


rep = {}
rep["firmware"] = layer(["k_boot.o"])
rep["kernel"] = layer(["k_uart.o", "k_mmu.o", "k_exceptions.o", "k_timer.o", "k_kmain.o"])
rep["calculator"] = layer(["calculator_calc.o", "calculator_ulib.o"])
rep["sectest"] = layer(["sectest_sectest.o", "sectest_ulib.o"])
for name in ("system.img", "sectest.img", "calculator.bin", "sectest.bin"):
    rep[name] = os.path.getsize(os.path.join(B, "out", name))
img = rep["system.img"]
# the application's 64-byte header (magic, entry, segment sizes, flags, name) is
# metadata the kernel reads, so it is counted on its own, not as padding
rep["app_header"] = sections(os.path.join(B, "obj", "calculator_calc.o")).get(".app_header", 0)
rep["system.img_padding"] = (img - rep["firmware"]["loaded"] - rep["kernel"]["loaded"]
                             - rep["calculator"]["loaded"] - rep["app_header"])
# Runtime memory the system uses (not counting the 1 GiB QEMU gives the board)
ksec = sections(os.path.join(B, "out", "system.elf"))
rep["runtime_memory"] = {
    # loaded as one block at 0x80000 and mapped in whole 4 KiB pages
    "kernel_image": (img + 4095) // 4096 * 4096,
    "kernel_bss": ksec.get(".bss", 0),
    "kernel_stack": 0x1E5000 - 0x1E1000,
    "page_tables": 0x1F4000 - 0x1F0000,
    "user_code_and_data": 4096 + 4096,
    "user_stack": 0x400000 - 0x3F0000,
}
rep["runtime_memory"]["total"] = sum(rep["runtime_memory"].values())

with open(os.path.join(B, "out", "sizes.json"), "w") as f:
    json.dump(rep, f, indent=2)

f, k, c = rep["firmware"], rep["kernel"], rep["calculator"]
md = []
md.append("| Part | Code | Read-only data | Bytes in image |")
md.append("|---|---:|---:|---:|")
md.append("| Boot stage (firmware/boot.s) | %d | %d | %d |" % (f["code"], f["rodata"], f["loaded"]))
md.append("| Kernel (kernel/*.s) | %d | %d | %d |" % (k["code"], k["rodata"], k["loaded"]))
md.append("| Calculator (EL0 app) | %d | %d | %d |" % (c["code"], c["rodata"], c["loaded"]))
md.append("| Application header (metadata) | | | %d |" % rep["app_header"])
md.append("| Page alignment padding | | | %d |" % rep["system.img_padding"])
md.append("| **system.img, the file QEMU loads** | | | **%d** |" % img)
md.append("")
md.append("Runtime memory used: %d bytes (%d KiB): kernel image pages %d, kernel variables %d, "
          "kernel stack %d, page tables %d, calculator code and data %d, calculator stack %d."
          % (rep["runtime_memory"]["total"], rep["runtime_memory"]["total"] // 1024,
             rep["runtime_memory"]["kernel_image"], rep["runtime_memory"]["kernel_bss"],
             rep["runtime_memory"]["kernel_stack"], rep["runtime_memory"]["page_tables"],
             rep["runtime_memory"]["user_code_and_data"], rep["runtime_memory"]["user_stack"]))
text = "\n".join(md) + "\n"
with open(os.path.join(B, "out", "sizes.md"), "w") as fh:
    fh.write(text)
print(text)
