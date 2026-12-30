# Test report: Intent to Silicon v0.6, language model on the Raspberry Pi 3 (C engine)

Run on 2026-12-30 15:03 UTC, Linux-6.18.44-fc-v5796-x86_64-with-glibc2.39, Intel(R) Xeon(R) Processor @ 2.10GHz, with QEMU emulator version 11.1.4 (v11.1.4-dirty) (machine raspi3b, one emulated core). Every result below comes from running the images in QEMU; nothing is simulated or copied. Emulated, not physical hardware.

Model for the headline numbers: **stories15M shape with pseudo-random weights (real weights not available here)**.

**Result: PASS**, 68 of 68 checks passed.

## Headline numbers

- Program image llm-pi3.img (boot stage, kernel, model app): 26,520 bytes
- Model app alone (llm.bin, page-aligned): 12,296 bytes
- Model file: 61,250,032 bytes
- Working memory the app uses in the arena: 4,713,984 bytes
- Speed: 6.3 tokens per second after the first token (256 tokens), QEMU peak memory on the host 230,900 KB

## boot (10/10 passed)

- PASS banner names version 0.6
- PASS boot stage ran and dropped to EL1
- PASS kernel lists its system calls
- PASS kernel checked the model file and mapped it read-only
- PASS model size the kernel reports matches the file
- PASS MMU, W^X and the timer are on as in v0.4
- PASS model app 'llm-stories' started at EL0
- PASS app read the model shape (dim 64, 5 layers, vocabulary 512)
- PASS app reports its working memory
- PASS /quit ends the app with status 0, integrity check passes, system halts

## functional (22/22 passed)

- PASS /settings shows the defaults (temperature 1, top-p 0.9, full context)
- PASS /temp 0 accepted
- PASS /topp 0.5 accepted
- PASS /tokens 40 accepted
- PASS /seed 7 accepted
- PASS /temp 3 refused with a message
- PASS /tokens 0 refused with a message
- PASS /tokens 9999 refused with a message
- PASS /topp 2 refused with a message
- PASS /fly refused with a message
- PASS /seed x refused with a message
- PASS /help lists the commands
- PASS a story is written and the summary line follows
- PASS temperature 0: the same prompt gives the same story
- PASS fixed seed: sampled stories repeat exactly
- PASS another seed gives another story
- PASS a prompt longer than the story length is refused
- PASS empty line: the model starts on its own
- PASS Ctrl-D ends the app cleanly
- PASS stories15M shape with pseudo-random weights (real weights not available here): story identical to llama2.c run.c at temperature 0 (256 tokens, 2033 bytes)
- PASS stories15M shape with pseudo-random weights (real weights not available here), UTF-8 and punctuation: story identical to llama2.c run.c at temperature 0 (48 tokens, 157 bytes)
- PASS stories15M shape with pseudo-random weights (real weights not available here), empty prompt: story identical to llama2.c run.c at temperature 0 (48 tokens, 265 bytes)

## security (22/22 passed)

- PASS model kernel blocks attempt 1: write to the model file -> data abort
- PASS model kernel blocks attempt 2: execute the model file -> instruction abort
- PASS model kernel blocks attempt 3: execute code written to the arena -> instruction abort
- PASS model kernel blocks attempt 4: read past the end of the arena -> data abort
- PASS model kernel blocks attempt 5: read past the end of the model file -> data abort
- PASS model kernel blocks attempt 6: write kernel memory at 0x100000 -> data abort
- PASS model kernel blocks attempt 7: write CPACR_EL1 (FP/SIMD control) -> undefined or privileged instruction
- PASS model kernel: model information: model at 0x08000000
- PASS model kernel: model file readable (magic I2SMDL01)
- PASS model kernel: arena zeroed after a restart
- PASS model kernel: FP/SIMD works for an app that declares it
- PASS model kernel: write() from the model file refused (-EFAULT)
- PASS kernel hash identical after every fault (8 checks)
- PASS llmsec finishes, system halts
- PASS v0.1-v0.4 security suite on the model kernel: 50 of 50 checks pass
- PASS no model file loaded: kernel maps nothing, app explains and stops
- PASS one bit changed in the weights: kernel maps nothing, app explains and stops
- PASS wrong magic: kernel maps nothing, app explains and stops
- PASS size field larger than the model area (384 MiB): kernel maps nothing, app explains and stops
- PASS size field over the 384 MiB limit, checksum matching: kernel maps nothing, app explains and stops
- PASS tokenizer offset outside the file: kernel maps nothing, app explains and stops
- PASS file cut short: kernel maps nothing, app explains and stops

## perf (2/2 passed)

- PASS stories15M shape with pseudo-random weights (real weights not available here): 256-token story runs to the end (41 s, longer than the 5 s limit; each token is a system call)
- PASS stories15M shape with pseudo-random weights (real weights not available here): tokens per second reported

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

