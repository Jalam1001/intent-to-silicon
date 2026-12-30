# Test report: Intent to Silicon v0.6, language model on the Raspberry Pi 3 (C engine, and the comparison of both)

Run on 2026-12-30 15:12 UTC, Linux-6.18.44-fc-v5796-x86_64-with-glibc2.39, Intel(R) Xeon(R) Processor @ 2.10GHz, with QEMU emulator version 11.1.4 (v11.1.4-dirty) (machine raspi3b, one emulated core). Every result below comes from running the images in QEMU; nothing is simulated or copied. Emulated, not physical hardware.

Model for the headline numbers: **stories15M shape with pseudo-random weights (real weights not available here)**.

**Result: PASS**, 34 of 34 checks passed.

## Assembly engine against the C engine (stories15M shape with pseudo-random weights (real weights not available here))

| | C engine (v0.5) | Assembly engine (v0.6) |
|---|---:|---:|
| Tokens per second, temperature 0, 256 tokens | 6.18 | 6.52 |
| Host seconds for that story | 41.41 | 39.28 |
| Working memory | 4,713,984 | 4,714,176 |
| App code and data (before page padding) | 11,654 | 9,033 |
| Image QEMU loads | 26,520 | 26,512 |

Stories compared: 7 settings on each of two models, byte for byte.

## sizes (12/12 passed)

- PASS llm-pi3.img (boot stage + kernel + model app in C) is 26520 bytes
- PASS llm.bin is 12296 bytes (page-aligned)
- PASS llm-asm-pi3.img (boot stage + kernel + model app in assembly) is 26512 bytes
- PASS llm-asm.bin is 12288 bytes (page-aligned)
- PASS app code and data before page padding: assembly 9033 bytes, C 11654 bytes
- PASS Raspberry Pi 3 calculator system.img: same size as v0.5 and only the version number differs
- PASS K230 calculator system-riscv64.img: same size as v0.5 and only the version number differs
- PASS Orange Pi calculator sdcard-h616.img: same size as v0.5 and only the version number differs (and the BOOT0 checksum over it)
- PASS C language model (v0.5 engine) llm-pi3.img: same size as v0.5 and only the version number differs
- PASS llm.elf links nothing from outside the project (no libc, no libgcc)
- PASS llm-asm.elf links nothing from outside the project (no libc, no libgcc)
- PASS assembly engine is linked from assembly sources only (llm/llm_asm.s, applications/lib/ulib.s)

## compare (20/20 passed)

- PASS small model: start-up text, /settings and /help are the same in both engines
- PASS small model, temperature 0: identical story, 256 tokens (136 bytes)
- PASS small model: speed measured, C 202.95 and assembly 189.42 tokens/s (temperature 0, 256 tokens)
- PASS small model, temperature 0, UTF-8 and punctuation: identical story, 48 tokens (33 bytes)
- PASS small model, temperature 0, empty prompt: identical story, 48 tokens (0 bytes)
- PASS small model, temperature 1, top-p 0.9, seed 42: identical story, 200 tokens (298 bytes)
- PASS small model, temperature 1, top-p off, seed 7: identical story, 82 tokens (134 bytes)
- PASS small model, temperature 0.5, top-p 0.5, seed 123: identical story, 150 tokens (211 bytes)
- PASS small model, temperature 2, top-p 0.95, seed 99, empty prompt: identical story, 100 tokens (150 bytes)
- PASS small model: both engines end cleanly
- PASS stories15M shape with pseudo-random weights (real weights not available here): start-up text, /settings and /help are the same in both engines
- PASS stories15M shape with pseudo-random weights (real weights not available here), temperature 0: identical story, 256 tokens (2033 bytes)
- PASS stories15M shape with pseudo-random weights (real weights not available here): speed measured, C 6.18 and assembly 6.52 tokens/s (temperature 0, 256 tokens)
- PASS stories15M shape with pseudo-random weights (real weights not available here), temperature 0, UTF-8 and punctuation: identical story, 48 tokens (157 bytes)
- PASS stories15M shape with pseudo-random weights (real weights not available here), temperature 0, empty prompt: identical story, 48 tokens (265 bytes)
- PASS stories15M shape with pseudo-random weights (real weights not available here), temperature 1, top-p 0.9, seed 42: identical story, 200 tokens (1120 bytes)
- PASS stories15M shape with pseudo-random weights (real weights not available here), temperature 1, top-p off, seed 7: identical story, 150 tokens (783 bytes)
- PASS stories15M shape with pseudo-random weights (real weights not available here), temperature 0.5, top-p 0.5, seed 123: identical story, 150 tokens (807 bytes)
- PASS stories15M shape with pseudo-random weights (real weights not available here), temperature 2, top-p 0.95, seed 99, empty prompt: identical story, 100 tokens (520 bytes)
- PASS stories15M shape with pseudo-random weights (real weights not available here): both engines end cleanly

## logits (2/2 passed)

- PASS stories15M shape with pseudo-random weights (real weights not available here): all 32,000 logits identical bit for bit at each of 200 steps (temperature 1, top-p 0.9, seed 42)
- PASS the instrumented C copy writes the same story as the unchanged C image

