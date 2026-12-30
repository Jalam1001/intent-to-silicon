# v0.5 as published

Checked on 2026-12-30 after Javed published v0.5 at 10:44 UTC and the release workflow
(run 52733476836, every test, real stories15M weights) attached the files.

- 14 files attached: the 11 of v0.4 plus llm-pi3.img (26,520 bytes), stories15M.i2sm
  (61,250,032 bytes) and test-report-llm.md. Every file listed in SHA256SUMS matches.
- llm-pi3.img, system.img, system-riscv64.img and sdcard-h616.img are byte for byte the
  images tested here (commit 31cc2e3).
- stories15M.i2sm: its weights have the pinned SHA-256 of stories15M.bin
  (cd590644...f49a, 60,816,028 bytes) and its tokenizer is llm/tokenizer.bin.
- github.com/.../releases/latest points to v0.5.
- A fresh install with the released run.sh (`--target llm`, QEMU 8.2.2): installed and
  verified v0.5, downloaded and verified the model file once, the kernel checked it
  (checksum 0x797e3ad2dff35741), and at temperature 0 the model wrote the same 222-token
  "Once upon a time" story as llama2.c, at 8.10 tokens per second after the first, then
  exited with status 0 and the system halted.

## Phone (Termux on Javed's Android)

On 2026-12-30, before 13:45 UTC, Javed ran the released v0.5 with `bash run.sh` in Termux
on his phone and chose 4 (the language model; QEMU on the phone, default settings:
temperature 1.00, top-p 0.90, 256 tokens). From his screenshot:

| Prompt | Result |
|---|---|
| `hi` | a story about a hippo; 76 tokens (1 from the prompt, 75 new) in 17.85 s, 4.26 tokens/s after the first |
| `tell me a story` | a story about a little girl looking for something special; 240 tokens (4 from the prompt, 236 new) in 58.06 s, 4.13 tokens/s after the first |

He also started choices 1 and 2, which showed v0.5. His words: "Yes it work great".
Result: PASS (his acceptance, emulation on the phone).

Not tested: any physical board.
