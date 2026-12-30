#!/usr/bin/env python3
"""Size report for the v0.5 language model image (llm-pi3.img).

Usage: scripts/llm_sizes.py [build-dir] [model-file] [working-memory-bytes]
Writes <build>/out/sizes-llm.json and sizes-llm.md and prints the table. The
model file and the working memory (what the app reports at start-up) are kept
apart from the program, which is the image QEMU loads with -kernel.
"""
import json
import os
import subprocess
import sys

B = sys.argv[1] if len(sys.argv) > 1 else "build"
MODEL = sys.argv[2] if len(sys.argv) > 2 and sys.argv[2] != "-" else None
WORK = int(sys.argv[3]) if len(sys.argv) > 3 else None
CROSS = os.environ.get("CROSS", "aarch64-linux-gnu-")


def sections(path):
    out = subprocess.run([CROSS + "size", "-A", path], check=True, capture_output=True, text=True).stdout
    return {p[0]: int(p[1]) for p in (ln.split() for ln in out.splitlines())
            if len(p) >= 2 and p[0].startswith(".") and p[1].isdigit()}


def layer(objs):
    r = {"code": 0, "rodata": 0, "data": 0, "bss": 0}
    for o in objs:
        for n, v in sections(os.path.join(B, "obj", o)).items():
            if n.startswith(".text"):
                r["code"] += v
            elif n.startswith(".rodata"):
                r["rodata"] += v
            elif n.startswith(".data"):
                r["data"] += v
            elif n.startswith(".bss"):
                r["bss"] += v
    r["loaded"] = r["code"] + r["rodata"] + r["data"]
    return r


rep = {"boot_stage": layer(["lk_boot.o"]),
       "kernel": layer(["lk_uart.o", "lk_mmu.o", "lk_timer.o", "lk_exceptions.o", "lk_kmain.o"]),
       "app_c": layer(["llm_llm.o"]), "app_asm": layer(["llm_start.o", "llm_ulib.o"]),
       "app_header": sections(os.path.join(B, "obj", "llm_start.o")).get(".app_header", 0)}
img = os.path.getsize(os.path.join(B, "out", "llm-pi3.img"))
app = os.path.getsize(os.path.join(B, "out", "llm.bin"))
rep["llm-pi3.img"], rep["llm.bin"] = img, app
used = rep["boot_stage"]["loaded"] + rep["kernel"]["loaded"] + rep["app_c"]["loaded"] + rep["app_asm"]["loaded"] + rep["app_header"]
rep["padding"] = img - used
appsec = sections(os.path.join(B, "out", "llm.elf"))
rep["runtime_memory"] = {
    "kernel_image": (img + 4095) // 4096 * 4096, "kernel_bss": sections(os.path.join(B, "out", "llm-pi3.elf")).get(".bss", 0),
    "kernel_stack": 0x4000, "page_tables": 0x4000,
    "app_code_and_data": app + (appsec.get(".bss", 0) + 4095) // 4096 * 4096, "app_stack": 0x10000,
    "arena_reserved": 64 * 1024 * 1024}
if MODEL:
    rep["model_file"] = os.path.getsize(MODEL)
if WORK:
    rep["working_memory_used"] = WORK
with open(os.path.join(B, "out", "sizes-llm.json"), "w") as f:
    json.dump(rep, f, indent=2)
b, k, c, a = rep["boot_stage"], rep["kernel"], rep["app_c"], rep["app_asm"]
md = ["| Part | Code | Read-only data | Bytes in image |", "|---|---:|---:|---:|",
      "| Boot stage (firmware/boot.s, assembly) | %d | %d | %d |" % (b["code"], b["rodata"], b["loaded"]),
      "| Kernel with model support (kernel/*.s, assembly, I2S_LLM=1) | %d | %d | %d |" % (k["code"], k["rodata"], k["loaded"]),
      "| Model app: inference engine, tokenizer, sampler, console (llm/llm.c, C) | %d | %d | %d |"
      % (c["code"], c["rodata"], c["loaded"]),
      "| Model app: entry and system calls (llm/start.s, ulib.s, assembly) | %d | %d | %d |" % (a["code"], a["rodata"], a["loaded"]),
      "| Application header (metadata) | | | %d |" % rep["app_header"],
      "| Page alignment padding | | | %d |" % rep["padding"],
      "| **llm-pi3.img, the program QEMU loads** | | | **%d** |" % img, ""]
if MODEL:
    md.append("Model file, loaded separately at 0x08000000 (read-only, not executable): **%s bytes**." % format(rep["model_file"], ","))
if WORK:
    md.append("Working memory the app uses in its 64 MiB arena (KV cache, activations, tokenizer index): **%s bytes**."
              % format(WORK, ","))
rm = rep["runtime_memory"]
md.append("Program memory besides: kernel image pages %d, kernel variables %d, kernel stack %d, page tables %d, "
          "app code and data %d, app stack %d bytes." % (rm["kernel_image"], rm["kernel_bss"], rm["kernel_stack"],
                                                          rm["page_tables"], rm["app_code_and_data"], rm["app_stack"]))
text = "\n".join(md) + "\n"
open(os.path.join(B, "out", "sizes-llm.md"), "w").write(text)
print(text)
