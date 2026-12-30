# Verification report, Intent to Silicon v0.6

The assembly language model engine (`llm/llm_asm.s`, image `llm-asm-pi3.img`), checked
against the v0.5 C engine and against every earlier check, before handover.

Every result below comes from running the images in QEMU. Nothing was run on a physical
Raspberry Pi 3, and nothing has yet been run on Javed's phone for v0.6.

## Environments

| Where | Machine | QEMU | Model |
|---|---|---|---|
| Development PC | Linux x86_64, Intel Xeon @ 2.10 GHz | 11.1.4 (the Termux version, built by `scripts/ci_qemu.sh`) first, 8.2.2 (Ubuntu) second | stories15M shape (dim 288, 6 layers, vocabulary 32,000) with pseudo-random weights: huggingface.co is not reachable from this machine |
| GitHub Actions, run 52772990896, commit 97c0d98 | ubuntu-24.04, Intel Xeon Platinum 8573C | 8.2.2 and 11.1.4 | stories15M, real weights (pinned SHA-256), llama2.c at 350e04fe |
| GitHub Actions, run 52772994368 (termux-qemu), commit 97c0d98 | ubuntu-24.04-arm, Termux userland container (aarch64) | Termux's own qemu-system-aarch64 | small model with pseudo-random weights |

Logs: `tests/results/v0.6/` (full local run, `summary.md`), copies of the GitHub reports
in `tests/results/v0.6/llm-real-weights-github/`.

## Expected against actual

| # | Expected | Actual | Result |
|---|---|---|---|
| 1 | The assembly engine writes the same story as the C engine at temperature 0 (256 tokens, UTF-8 prompt, empty prompt) | identical byte for byte; real weights: 222, 48 and 48 tokens | PASS |
| 2 | Same stories when sampling: temperature 1 / top-p 0.9 / seed 42, temperature 1 / top-p off / seed 7, temperature 0.5 / top-p 0.5 / seed 123, temperature 2 / top-p 0.95 / seed 99 | identical byte for byte and the same token counts, on two models | PASS |
| 3 | Every logit the same 32-bit value as in the C engine | all 32,000 logits identical at each of 200 sampled steps (real weights on GitHub, same-shape model locally); the instrumented C copy writes the same story as the unchanged C image | PASS |
| 4 | Start-up text, `/settings` and `/help` the same as the C engine (apart from the engine line and the working memory) | identical | PASS |
| 5 | The assembly engine's stories at temperature 0 equal llama2.c `run.c` | identical for all three prompts, real weights (GitHub) and same-shape model (local) | PASS |
| 6 | Every command works; a 256-token story is not stopped by the 5-second timer; Ctrl-D ends cleanly | GitHub, real weights: 42 of 42 (QEMU 8.2.2) and 40 of 40 (QEMU 11.1.4); locally: 42 of 42 (QEMU 11.1.4) and 40 of 40 (QEMU 8.2.2) | PASS |
| 7 | Damaged or missing model files are refused by the kernel and explained by the app | 7 of 7 cases | PASS |
| 8 | Assembly engine image contains only the project's own assembly | 20 of 20 assembly checks (`scripts/verify_assembly.sh`): only project objects, no library or C runtime, no compiler marks, every object from a tracked `.s` file | PASS |
| 9 | Smaller than the C app | 9,033 against 11,654 bytes of app code and data; images 26,512 against 26,520 bytes (page padding) | PASS |
| 10 | Speed measured and reported, whichever way it goes | real weights, GitHub, QEMU 8.2.2: 4.53 against 4.46 tokens/s; local QEMU 11.1.4: 6.52 against 6.18; local QEMU 8.2.2: 6.86 against 6.69. Small test model on QEMU 11.1.4: assembly 7% slower (189 against 203) | PASS (measured) |
| 11 | Version integrity: the C engine still passes everything | 68 of 68 (QEMU 11.1.4 local, QEMU 8.2.2 GitHub), 54 of 54 (the other QEMU) | PASS |
| 12 | The C engine's image and the calculators differ from the v0.5 release files only in the version number | `llm-pi3.img`, `system.img`, `system-riscv64.img`: 1 byte each, `sdcard-h616.img`: the version byte and the BOOT0 checksum over it | PASS |
| 13 | Earlier targets still pass | Pi 3 calculator 159 of 159 (both QEMUs), K230 129 of 129, Orange Pi 122 of 122, weakened kernels 7/7, 7/7, 8/8, 6/6, isolation evidence 56 of 56, resources 11 of 11 (with instruction counts) | PASS |
| 14 | Launcher: target 5 starts the assembly engine, target 4 the C engine, the model file is reused, the v0.5 launcher on the phone updates itself to the new one | 99 of 99 delivery checks (10 new) | PASS |
| 15 | In Termux with Termux's own QEMU, both engines start from `run.sh` and write the same story | PASS on GitHub's ARM64 runner in a Termux container | PASS |
| 16 | Runs on Javed's phone | not run yet; needs the published release | NOT TESTED |
| 17 | Runs on a physical Raspberry Pi 3 | no board | NOT TESTED |

## Defects found and fixed during the work

- Two constants copied from the C build's machine code were wrong in the first version
  (`-log(10000)`: 0xc1135c4e instead of 0xc1135d8e; the value for `exp(x)` above 88:
  0x7ef883b7 instead of 0x7ef882b7). Greedy stories still matched, but the rotation
  differed in the last bits and one sampled story differed after 663 bytes. Found by the
  `compare` suite, located with the logit hashes, fixed; checks 2 and 3 above were run
  after the fix.

## Open points

- Phone test (one command at a time, after publishing): `bash run.sh`, choose 5.
- Speed: both engines do the same floating-point work, so the assembly engine is only a
  little faster in QEMU. The model runs on one core of four.
