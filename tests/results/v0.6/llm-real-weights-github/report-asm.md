<!-- copied from the GitHub Actions log of run 52772990896 (commit 97c0d98) -->
# Test report: Intent to Silicon v0.6, language model on the Raspberry Pi 3 (assembly engine)

Run on 2026-12-30 15:06 UTC, Linux-7.0.0-1020-azure-x86_64-with-glibc2.39, INTEL(R) XEON(R) PLATINUM 8573C, with QEMU emulator version 8.2.2 (Debian 1:8.2.2+ds-0ubuntu1.20) (machine raspi3b, one emulated core). Every result below comes from running the images in QEMU; nothing is simulated or copied. Emulated, not physical hardware.

Model for the headline numbers: **stories15M (real weights, karpathy/tinyllamas, MIT)**.

**Result: PASS**, 42 of 42 checks passed.

## Headline numbers

- Program image llm-asm-pi3.img (boot stage, kernel, model app): 0 bytes
- Model app alone (llm-asm.bin, page-aligned): 0 bytes
- Model file: 61,250,032 bytes
- Working memory the app uses in the arena: 4,714,176 bytes
- Speed: 4.6 tokens per second after the first token (222 tokens), QEMU peak memory on the host 246,592 KB

## boot (11/11 passed)

- PASS banner names version 0.6
- PASS boot stage ran and dropped to EL1
- PASS kernel lists its system calls
- PASS kernel checked the model file and mapped it read-only
- PASS model size the kernel reports matches the file
- PASS MMU, W^X and the timer are on as in v0.4
- PASS model app 'llm-stories-asm' started at EL0
- PASS app says its engine is hand-written ARM64 assembly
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
- PASS stories15M (real weights, karpathy/tinyllamas, MIT): story identical to llama2.c run.c at temperature 0 (256 tokens, 812 bytes)
- PASS stories15M (real weights, karpathy/tinyllamas, MIT), UTF-8 and punctuation: story identical to llama2.c run.c at temperature 0 (48 tokens, 149 bytes)
- PASS stories15M (real weights, karpathy/tinyllamas, MIT), empty prompt: story identical to llama2.c run.c at temperature 0 (48 tokens, 176 bytes)

## security (7/7 passed)

- PASS no model file loaded: kernel maps nothing, app explains and stops
- PASS one bit changed in the weights: kernel maps nothing, app explains and stops
- PASS wrong magic: kernel maps nothing, app explains and stops
- PASS size field larger than the model area (384 MiB): kernel maps nothing, app explains and stops
- PASS size field over the 384 MiB limit, checksum matching: kernel maps nothing, app explains and stops
- PASS tokenizer offset outside the file: kernel maps nothing, app explains and stops
- PASS file cut short: kernel maps nothing, app explains and stops

## perf (2/2 passed)

- PASS stories15M (real weights, karpathy/tinyllamas, MIT): 256-token story runs to the end (48 s, longer than the 5 s limit; each token is a system call)
- PASS stories15M (real weights, karpathy/tinyllamas, MIT): tokens per second reported
