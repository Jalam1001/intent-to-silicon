# v0.6 as published

Checked on 2026-12-30 after Javed published v0.6 at 17:19 UTC and the release workflow
(run 52800870732, every test, real stories15M weights; Termux container job too) attached
the files.

- 17 files attached: the 14 of v0.5 (pi3-sdcard-v0.5.zip now pi3-sdcard-v0.6.zip) plus
  llm-asm-pi3.img (26,512 bytes), test-report-llm-asm.md and test-report-llm-compare.md.
  Every file listed in SHA256SUMS matches.
- system.img, system-riscv64.img, sdcard-h616.img, llm-pi3.img and llm-asm-pi3.img are
  byte for byte the images tested here (commit 1d0e911; llm-asm-pi3.img SHA-256
  d536af9c...40b4).
- Release reports, all PASS: Pi 3 159 of 159, K230 129 of 129, H616 122 of 122,
  C language model 68 of 68, assembly language model 42 of 42, assembly against C 34 of 34.
- github.com/.../releases/latest points to v0.6.
- A fresh install with the released run.sh (Linux x86_64, QEMU 11.1.4, the Termux version):
  installed and verified v0.6, downloaded and verified the model file once.
  `--target llm` (choice 4, C engine) and `--target asm` (choice 5, assembly engine) each
  wrote a 256-token story for "Lily found a ball", exited with status 0, and the kernel's
  integrity check passed. With `/seed 42` the two engines wrote the same 949-byte story,
  byte for byte (4.83 tokens/s C, 5.37 assembly, after the first). `--target arm64`
  answered 6*7 = 42.

Emulated, not physical hardware.

## Phone (Termux on Javed's Android)

On 2026-12-30 at 19:13 UTC Javed downloaded the released run.sh in Termux on his phone
(`curl -fsSLO .../releases/latest/download/run.sh`, no errors), ran `bash run.sh`, and by
19:16 UTC reported that choice 4 (C engine) and choice 5 (assembly engine) both work.
Result: PASS (his acceptance, emulation on the phone).

Defect he found: once a story is being written it cannot be stopped, and he could not get
back to the shell. Cause: in v0.6 (and v0.5) the story programs never look at the
keyboard while they write, and Ctrl-C reaches them only at the next prompt, where the
kernel turns it into an empty line, so the model starts a new story on its own.
Ctrl-A then X stops QEMU at any time. Fixed on branch v0.6.1-dev (not released yet).

Not tested: any physical board.
