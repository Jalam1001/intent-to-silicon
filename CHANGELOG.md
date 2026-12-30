# Changelog

Each release lists what changed and how big the image QEMU loads is, so growth from
version to version stays visible. Details per release are in `docs/releases/`.

| Release | Image | Boot stage | Kernel | Application | Notes |
|---|---:|---:|---:|---:|---|
| v0.7, RISC-V K230 chat | 50,776 bytes (chat-k230.img) + a 675,710,816 or 639,446,688-byte model file from Hugging Face | 654 | 5,672 | 41,008 (chat app: C engine and screen, assembly start-up) | new: chat with Qwen2.5 0.5B Instruct or Qwen3 0.6B (official GGUF files) at U-mode; 3,442 bytes of padding |
| v0.7, calculators and story engines | 14,048 / 16,352 / 18,432; 26,520 / 26,512 bytes | as v0.6 | as v0.6 | as v0.6 | unchanged code, version string 0.7 |
| v0.6, ARM64 Pi 3 language model, assembly engine | 26,512 bytes (llm-asm-pi3.img) + the same 61,250,032-byte model file | 574 | 10,146 | 8,969 (model app: 8,781 `llm/llm_asm.s` + 188 `ulib.s`, all assembly) | new: engine written by hand in ARM64 assembly, same stories as the C engine; 6,759 bytes of padding; working memory 4,714,176 bytes |
| v0.6, ARM64 Pi 3 language model, C engine | 26,520 bytes (llm-pi3.img) | as v0.5 | as v0.5 | as v0.5 | unchanged code, version string 0.6 |
| v0.6, calculators | 14,048 / 16,352 / 18,432 bytes | as v0.4 | as v0.4 | as v0.4 | unchanged code, version string 0.6 |
| v0.5, ARM64 Pi 3 language model | 26,520 bytes (llm-pi3.img) + 61,250,032-byte model file | 574 | 10,146 | 11,590 (model app: 11,342 C + 248 assembly) | new: stories15M language model at EL0; 4,146 bytes of padding; working memory 4,713,984 bytes |
| v0.5, calculators | 14,048 / 16,352 / 18,432 bytes | as v0.4 | as v0.4 | as v0.4 | unchanged code, version string 0.5 |
| v0.4, Orange Pi Zero 2 H616 | 18,432 bytes (boot0-h616.bin, on the 65,536-byte sdcard-h616.img) | 96 header + 839 | 8,762 | 8,303 (TUI calculator) | kernel timer (GIC-400); 432 bytes of padding |
| v0.4, RISC-V K230 | 16,352 bytes (system-riscv64.img) | 624 | 4,680 | 7,576 (TUI calculator) | kernel timer (Sstc); 3,472 bytes of padding |
| v0.4, ARM64 Pi 3 | 14,048 bytes (system.img) | 574 | 8,959 | 1,884 (calculator) | kernel timer (generic timer); 2,567 bytes of padding |
| v0.3, Orange Pi Zero 2 H616 | 18,432 bytes (boot0-h616.bin, on the 65,536-byte sdcard-h616.img) | 96 header + 799 | 8,100 | 8,303 (TUI calculator) | new target and new QEMU machine; 1,134 bytes of padding |
| v0.3, RISC-V K230 | 15,904 bytes (system-riscv64.img) | 612 | 4,232 | 7,576 (TUI calculator) | unchanged code, version string 0.3 |
| v0.3, ARM64 Pi 3 | 13,824 bytes (system.img) | 574 | 8,208 | 1,884 (calculator) | unchanged code, version string 0.3 |
| v0.2, RISC-V K230 | 15,904 bytes (system-riscv64.img) | 612 | 4,232 | 7,576 (TUI calculator) | new target; 3,484 bytes of padding keep the boot stage alone in its page |
| v0.2, ARM64 Pi 3 | 13,824 bytes (system.img) | 574 | 8,208 | 1,884 (calculator) | unchanged code, version string 0.2 |
| v0.1 | 13,824 bytes | 574 | 8,208 | 1,884 (calculator) | first stable release: verification, Pi 3 SD card package, run.sh self-update; no new features |
| v0.1-rc2 | 13,840 bytes | 578 | 8,208 | 1,884 (calculator) | run.sh reports a QEMU that cannot start, with a fix hint |
| v0.1-rc1 | 13,840 bytes | 578 | 8,208 | 1,884 (calculator) | first release candidate, for testing on Android |

## v0.7 (2026-12-30)

A chat with small models from Hugging Face on the bare-metal K230: `chat-k230.img`
(50,776 bytes) boots the K230 boot stage and protected kernel and runs a chat program at
U-mode that reads the official GGUF files of Qwen2.5 0.5B Instruct and Qwen3 0.6B,
unchanged. Details: `docs/releases/v0.7.md`, `docs/chat.md`.

- Kernel, assembled with `I2S_LLM=1` for this image only: model file check (GGUF magic,
  version, size), the model mapped read-only at 0xC0001000 and 256 MiB of working memory
  read-write at 0x100000000 (never executable, also enforced by PMP), system calls 500
  (model) and 501 (timer).
- Chat app `k230/chat/`: GGUF reader and engine in freestanding C (Qwen2, Qwen3, Llama;
  Q8_0, Q4_0, F16, BF16, F32), byte-level BPE tokenizer, ChatML; the 40-column chat
  screen as drawn, with scrolling added.
- Launcher: target 6 / `--target chat` with a model menu; models downloaded from Hugging
  Face on first use and checked against `chat-models.txt`; GGUF files of one's own.
- Tests: `tests/k230chat/run_tests_chat.py` (boot, screen, functions, errors, security,
  sizes, weakened kernels, real models against llama.cpp), 21 new delivery checks.
- The calculators and both story engines are unchanged.

## v0.6 (2026-12-30)

The language model engine written by hand in ARM64 assembly: `llm-asm-pi3.img` (26,512
bytes) runs `stories15M` on the same boot stage and kernel, with the same model file, and
writes the same stories as the v0.5 C engine (identical logits, bit for bit). Details:
`docs/releases/v0.6.md`, `docs/llm.md`.

- Model app `llm/llm_asm.s`: forward pass, tokenizer, sampler and console in assembly,
  the C build's rounding step by step; matmul four rows at a time, RoPE table once per
  token. 8,969 bytes of app code and data against 11,590 for the C app.
- Launcher: target 5 / `--target asm`, the default on first use; target 4 stays the C engine.
- Tests: `--engine asm` for every model suite, `compare` (both engines, 7 settings on two
  models), `logits` (all logits bit for bit over 200 steps), size checks against the v0.5
  release files, 10 new delivery checks, the Termux container runs both engines,
  `verify_assembly.sh` covers the assembly model image.
- The calculators and the C engine are unchanged.

## v0.5 (2026-12-30)

A language model on the bare-metal Raspberry Pi 3 stack: `llm-pi3.img` (26,520 bytes)
boots the same boot stage and kernel and runs `stories15M` at EL0, with the model file
(61,250,032 bytes) loaded beside it at 0x08000000. Details: `docs/releases/v0.5.md`,
`docs/llm.md`.

- Kernel, assembled with `I2S_LLM=1` for this image only: model file check, read-only
  model and read-write arena mappings (never executable), FP/SIMD for applications that
  declare it, system calls 500 (model) and 501 (counter).
- Model app `llm/llm.c`: freestanding C port of karpathy/llama2.c `run.c` (MIT), NEON
  matmul; stories identical to `run.c` at temperature 0.
- Launcher: target 4 / `--target llm`; the model file is fetched on first use, checked and
  kept in `models/` under its checksum.
- Tests: `tests/llm/run_tests_llm.py` (boot, functional, security, perf, sizes, weakened
  kernels); CI and the release workflow download the real weights (pinned SHA-256).
- The calculators are unchanged.

## v0.4 (2026-12-29)

A hardware timer in the kernel on all three targets. It interrupts the application 100
times a second; an application that runs 5 seconds without a system call is stopped and
handled like a crash. The calculators are unchanged. Details: `docs/releases/v0.4.md`.

- Pi 3: EL1 virtual timer routed through the local interrupt controller (`kernel/timer.s`).
- K230: Sstc supervisor timer; the boot stage delegates only this interrupt to S-mode
  and sets `menvcfg.STCE` (`k230/kernel/timer.s`).
- Orange Pi Zero 2: EL1 virtual timer through the GIC-400; the boot stage puts core 0's
  private interrupts in Group 1 and opens the priority mask (`h616/kernel/timer.s`).
- Every system call restarts the 5-second budget, so waiting for input never counts.
- Security applications: new attempts to switch the timer off or reach the interrupt
  controller, and an endless loop that the timer must stop (Pi 3 and Orange Pi 28
  attempts, K230 33).
- Tests: Pi 3 159 (was 148), K230 129 (was 121), Orange Pi 122 (was 113); two new
  weakened kernels per target; isolation evidence counts the timer interrupts in QEMU's
  exception log; every v0.3 check kept.
- The release workflow fills the release title and notes from `docs/releases/<tag>.md`
  when the release is published with an empty description.
- The Termux QEMU file is reused from the v0.3 release (`qemu/termux/prebuilt-release`;
  checked against v0.3's SHA256SUMS, and only while `qemu/patches` is unchanged),
  because rebuilding it at the pinned Termux commit now fails on a changed upstream
  download (libslirp). It is still run in a Termux container with the new images.

## v0.3 (2026-12-15)

A third target, the Orange Pi Zero 2 (Allwinner H616), on a QEMU machine written for
this project, because QEMU had none. The ARM64 and RISC-V systems are unchanged apart
from their version strings. Details: `docs/releases/v0.3.md`, `docs/h616.md`.

- QEMU machine `orangepi-zero2` (`qemu/patches/`, 628 lines on QEMU 11.1.4): four
  Cortex-A53 cores, SRAM, DRAM, GIC-400, six UARTs, SD host, watchdog, and a boot ROM
  loader that reads eGON BOOT0 from the SD card; 60 other blocks as placeholders.
- The same QEMU built for Android Termux with Termux's package builder and tested in a
  Termux container; attached to the release as `qemu-system-aarch64-i2s`.
- H616 system in ARM64 assembly (`h616/`): eGON BOOT0, EL3 to EL1 boot stage, EL1
  kernel with MMU and WXN, three system calls, guard page, integrity check, watchdog
  halt; everything in on-chip SRAM. BOOT0 is 18,432 bytes; 92,160 bytes of SRAM in use.
- The v0.2 full-screen calculator ported to ARM64, with the same commands and messages.
- Tests: 113 H616 checks, 6 of 6 weakened kernels caught, 11 assembly-only checks;
  delivery tests grown to 74 checks; v0.1 and v0.2 suites unchanged and passing.
- run.sh: third target (`--target h616`, menu choice 3), downloads and verifies the
  Termux QEMU on Termux on ARM64, starts a copy of the SD card image.
- CI builds QEMU 11.1.4 with the patch, so every suite runs on every change.

## v0.2 (2026-12-15)

A second target, RISC-V, on QEMU's `k230` machine (Kendryte K230), with a new calculator.
The ARM64 target is unchanged apart from its version string. Details:
`docs/releases/v0.2.md`, `docs/k230.md`.

- RISC-V system in assembly (`k230/`): machine-mode boot stage with physical memory
  protection, supervisor-mode kernel with Sv39 paging, three system calls, pointer
  checks, guard page, restart after a fault and an integrity check; user-mode
  calculator. `system-riscv64.img` is 15,904 bytes; it uses 90,112 bytes of guest RAM.
- Calculator with a full-screen text interface: double-precision floating point,
  brackets, `sqrt`, powers, percentages, `ans`, history of the last six calculations,
  memory (`ms`, `mr`, `m+`, `m-`, `mc`), clear, help, exit, error messages with positions.
- RISC-V security test application: 30 forbidden attempts and 16 malformed system calls,
  all blocked.
- run.sh runs either target: a menu on first use, `--target riscv64` or `arm64`, the
  choice remembered; releases list both images in `SHA256SUMS`; a damaged install is
  repaired on the next run.
- Tests: `tests/k230/run_tests_k230.py` (121 checks, 5 weakened kernels), the delivery
  test grows to 58 checks, `tests/run_all.sh` runs the RISC-V suites too; CI and the
  release workflow build QEMU 11.1.4 (the Termux version) because the k230 machine is not
  in Ubuntu's QEMU. Results in `tests/results/v0.2/`.
- Website built from README.md on GitHub Pages (`site/`, `.github/workflows/pages.yml`),
  checked after each deployment by `scripts/verify_site.sh`.
- README rewritten as the single source for the repository page and the website.

## v0.1 (2026-12-15)

No new application features; the boot stage, kernel and calculator code are unchanged
since rc1. The image is 16 bytes smaller only because the version string is shorter.

- Architecture verification: `docs/architecture.md` rewritten (execution sequence with
  register values, page tables, stacks, exceptions, UART, termination, every component
  justified); `scripts/verify_assembly.sh` checks that all target code is ARM64 assembly.
- Security verification: `tests/isolation_evidence.py` observes privilege levels and every
  blocked operation in QEMU's own exception log; report in `docs/security-report.md`.
- Resource verification: `tests/verify_resources.py` assigns every image byte, reads the
  page tables back from the running system, measures timing and counts instructions;
  report in `docs/resource-report.md`. The size table now lists the 64-byte application
  header separately (it had been counted as padding), and runtime memory is counted in
  whole mapped pages: 126,976 bytes (rc1/rc2 said 124,432).
- Physical Pi 3 package: `scripts/make_sdcard.sh` builds a reproducible
  `pi3-sdcard-v0.1.zip` with the official firmware (pinned by SHA-256), `config.txt` and
  instructions; `hardware/fetch_firmware.sh` downloads the firmware; `hardware/README.md`
  explains the physical boot. Not tested on a board.
- run.sh updates itself from the newest release's verified copy (`--no-self-update` to
  opt out); releases now include `run.sh` in `SHA256SUMS`. The rc1 run.sh still installs
  v0.1.
- Tests: `tests/run_all.sh` runs every suite; results in `tests/results/v0.1/`. CI and the
  release workflow run all suites; the release also attaches the SD card zip.
- Fixed in the delivery test: its check function evaluated only the first part of a
  condition joined with `&&`, so 20 checks reported for rc1 and rc2 tested less than their
  names said. All 42 checks now pass with whole conditions.

## v0.1-rc2 (2026-12-14)

- run.sh: the first Android test stopped with "qemu-system-aarch64 has no raspi3b
  machine". The real cause was that QEMU could not start at all: Termux could not load
  a shared library (`libssl.so.4`, needed by `libspice-server.so`), a sign of packages
  out of step after a partial upgrade. run.sh now runs `qemu-system-aarch64 --version`
  first; if QEMU fails to start, it prints QEMU's own error and, in Termux, suggests
  `pkg upgrade`.
- run.sh: the raspi3b check no longer pipes into `grep -q` under `set -o pipefail`,
  which could also give a false "no raspi3b" when grep stops reading early.
- Two new delivery checks (29 in total): a QEMU that fails to start, and a QEMU that
  keeps writing after the raspi3b line. Both fail with rc1's run.sh.
- tests/mutation_test.sh no longer counts a test run that failed to start as a catch.
- No change to the boot stage, kernel or calculator; the image is the same size.

## v0.1-rc1 (2026-12-14)

First complete stack for the Raspberry Pi 3 Model B in QEMU (`raspi3b`), all in ARM64
assembly:

- Boot stage: parks cores 1-3, EL2 to EL1, PL011 UART at 115200.
- Kernel: exception vectors, MMU with kernel/user separation and W^X, kernel-only
  peripherals, system calls read/write/exit, application loader, fault containment with
  restart, kernel integrity check, halt.
- Calculator at EL0: signed 64-bit + - * /, overflow and division-by-zero reporting,
  input validation, line editing.
- Security test application (25 forbidden operations, 14 hostile system calls).
- run.sh for Termux: update check, SHA-256 verification, atomic install, offline use,
  rollback.
