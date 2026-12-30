# v0.5 and v0.6: a language model on the bare-metal stack (Raspberry Pi 3)

v0.5 runs a small language model on the project's own boot stage and protected kernel,
with no operating system, in QEMU's Raspberry Pi 3 machine (`raspi3b`). The model is
`stories15M`, a 15-million-parameter Llama-2-style model that Andrej Karpathy trained on
the TinyStories data set; it writes short children's stories. It is the step the project
page names as the future milestone: a small language model booted directly on an
affordable board without a general-purpose operating system. It is tested in emulation
only.

v0.6 adds a second image, `llm-asm-pi3.img`: the same kernel and the same model file, with
the model app written by hand in ARM64 assembly (`llm/llm_asm.s`) instead of C. Both
engines write the same stories; see [The assembly engine](#the-assembly-engine-v06).

## What runs where

```text
llm-pi3.img (26,520 bytes, loaded by QEMU with -kernel, or by the Pi firmware)
  boot stage   firmware/boot.s     ARM64 assembly   EL2 -> EL1, park cores 1-3      (unchanged)
  kernel       kernel/*.s          ARM64 assembly   MMU, W^X, timer, system calls   (+ model support)
  model app    llm/start.s         ARM64 assembly   entry point, system calls
               llm/llm.c           C, freestanding  inference engine, tokenizer, sampler, console

llm-asm-pi3.img (26,512 bytes, v0.6): the same boot stage and kernel, and
  model app    llm/llm_asm.s       ARM64 assembly   header, entry, system calls, inference engine,
                                                    tokenizer, sampler, console
               applications/lib/ulib.s  ARM64 assembly  read, write, exit

stories15M.i2sm (61,250,032 bytes, loaded at 0x08000000, the model file, used by both)
  128-byte header (magic I2SMDL01, sizes, FNV-1a checksum, name)
  stories15M.bin  60,816,028 bytes  weights, llama2.c checkpoint format (float32)
  tokenizer.bin      433,869 bytes  32,000-token vocabulary, llama2.c format
```

The program and the model are two files. The program is what earlier versions call the
image; the model is data. run.sh starts QEMU with
`-kernel llm-pi3.img -device loader,file=stories15M.i2sm,addr=0x08000000,force-raw=on`.
On a real Pi 3 the firmware would load the model file with a `config.txt` `initramfs`
line at the same address (written, not tried: no board).

## The kernel's part

The kernel sources are the v0.4 ones. The model support is assembled only into
`llm-pi3.img` (`--defsym I2S_LLM=1`), so `system.img` is built from the same files without
it and differs from the v0.4 release only in its version number. With `I2S_LLM`:

1. **Model check at boot.** If the application's header asks for the model (`APPF_MODEL`),
   the kernel reads the header at 0x08000000: magic, total size (at most 384 MiB, 8-byte
   aligned), the checkpoint and tokenizer inside the file, and an FNV-1a checksum over the
   whole file. A missing, damaged or oversized file is mapped nowhere; the application is
   told that there is no model and stops.
2. **Mapping.** A model that checks out is mapped read-only and never executable for the
   application, in 2 MiB blocks covering exactly its size. A 64 MiB arena at 0x20000000 is
   mapped read-write and never executable, and zeroed before every start of the
   application. Nothing else changes: kernel pages, devices and the page tables stay out
   of reach, and W^X stays on.
3. **FP/SIMD only on request.** The calculators run with floating point trapped, as
   before. An application whose header declares `APPF_FP` gets FP/SIMD, with every FP/SIMD
   register cleared first. The kernel itself never uses those registers.
4. **Two system calls.** `500` returns the model address and size and the arena, `501`
   returns the counter, so the app can report tokens per second. Both answer only an
   application that declared `APPF_MODEL`; the application still cannot read the counter
   itself.
5. **The timer still applies.** The app prints every token, which is a system call, so the
   5-second limit is never reached while it writes. A model that hung would be stopped.

## The model app

`llm/llm.c` is a port of the inference loop of [llama2.c](https://github.com/karpathy/llama2.c)
`run.c` (MIT licence, `llm/LICENSE-llama2.c`): the transformer forward pass (RMSNorm,
rotary position encoding, multi-head attention with a key/value cache, SwiGLU feed-forward),
the BPE tokenizer and the temperature / top-p sampler. What is different:

- No C library: its own `memcpy`, `memset`, printing, and `exp`, `log`, `sin`, `cos`
  (polynomials; `sqrt` is the FSQRT instruction). The image links nothing from outside
  the project.
- The weights are read in place from the read-only model file, the working memory comes
  from the arena.
- The matrix multiplication uses NEON (4 lanes, fused multiply-add).
- The vocabulary lookup is a hash table instead of a sorted array.
- The console goes through the kernel's `read` and `write`.

At temperature 0 the stories are byte for byte the ones `run.c` writes on the same
model and prompt (checked by the tests).

### Using it

```text
story> /temp 0
story> Once upon a time
Once upon a time, there was a little girl named Lily. She loved to play outside in the
sunshine. One day, she saw a big, red ball in the sky. It was the sun! She thought it
was so pretty. ...
```

The real model at temperature 0, in QEMU; after the story the app prints a line with the
number of tokens, the time and the tokens per second.

Commands: `/temp T` (0 to 2), `/topp P` (0 to 1), `/tokens N` (story length, up to the
model's 256), `/seed S` (0 = from the clock), `/settings`, `/help`, `/quit`. An empty line
lets the model start on its own. Ctrl-D also quits.

## Memory map (physical = virtual)

| Range | What | Application access |
|---|---|---|
| 0x00080000 | kernel image (boot stage, kernel, embedded app) | none |
| 0x00100000-0x001F3FFF | kernel variables, stack, page tables | none |
| 0x00200000-0x003FFFFF | application code (RX), data (RW), stack (RW) | as in v0.4 |
| 0x08000000 + model size | model file | read only |
| 0x20000000-0x23FFFFFF | arena, 64 MiB | read and write, never execute |
| 0x3F000000-0x3FFFFFFF | peripherals | none |

The stories15M app uses 4,713,984 bytes of the arena: the key/value cache (3,538,944),
the vocabulary index and the sampler's buffer (about 1 MB), and activations.

## The assembly engine (v0.6)

`llm/llm_asm.s` is the same program as `llm/llm.c`, written by hand in ARM64 assembly:
the same forward pass, tokenizer, sampler, commands and messages, the same arena layout
(plus a 192-byte RoPE table). It links only `applications/lib/ulib.s` besides itself;
`scripts/verify_assembly.sh` checks that `llm-asm-pi3.img` contains no compiled code.

**Same rounding, step by step.** The C build (GCC 13.3, `-O2`) fuses `a*b + c` into one
fused multiply-add wherever the source allows it. The assembly engine does exactly the
same operations in the same order: every FMA where the C build has one, separate multiply
and add where it has those, the same lane order in the NEON sums, the same constants
(two that GCC folds at compile time, `-log(10000)` and `exp(88)`, are taken as the C build
has them). The result is the same 32-bit pattern for every value, so the stories are the
same at any temperature, top-p and seed, not only at temperature 0.

What is done differently, without changing any result:

- The matrix multiplication works on four weight rows at once, so the input vector is
  loaded once for four rows; each row keeps the C engine's two accumulators and its lane
  sum `(l0 + l1) + (l2 + l3)`.
- The RoPE rotation table (cosine and sine for every pair of a head) is computed once per
  token instead of once per layer; it depends only on the position and the pair.
- The attention value sum, the RMSNorm scaling and the residual additions use NEON lanes;
  each lane does exactly the scalar operation of the C engine.

**How it is checked** (`tests/llm/run_tests_llm.py`):

- `--engine asm` runs every model suite on the assembly image: start-up, every command,
  the stories at temperature 0 against llama2.c's `run.c`, the 256-token story, the damaged
  model files.
- `compare` boots both images on the same model with 7 settings (temperature 0, 0.5, 1 and
  2; top-p on and off; four seeds; UTF-8, punctuation and an empty prompt) on two models,
  and checks that the stories, the token counts and the start-up text are identical.
- `logits` builds copies of both apps with one line added that prints a hash of all 32,000
  logits after every step, and checks them bit for bit over 200 sampled steps; the C copy's
  story is checked against the unchanged C image.

**What it gained.** About 23% less code (9,033 bytes of code and data against 11,654 for
the C app), the same image size once page alignment is added (26,512 against 26,520
bytes), and about 3% more tokens per second in QEMU. QEMU emulates every floating-point
multiply-add one at a time and those dominate (the 32,000-row output layer alone is 60% of
the time), so instruction-level tuning moves the speed little; the number of
multiply-adds is fixed by the model and both engines do the same ones.

## Why C first, then assembly

Javed chose C for v0.5 because the engine was already working and measured, quicker to
finish and easier to carry to the K230 later. v0.6 is the assembly engine, compared with
the C one byte for byte and token for token. The C engine stays in the release (target 4
of `run.sh`) beside the assembly one (target 5), so the two can be compared on the phone.

## Limits

- Emulation only, one core of four, no physical Pi 3.
- stories15M has a 256-token context and knows only simple stories in English.
- The model file is fixed at 0x08000000 and at most 384 MiB; the arena is 64 MiB, enough
  for models up to about stories42M (34 MB of working memory).
- The Orange Pi Zero 2 runs from 92 KiB of on-chip SRAM (no DRAM set-up) and the K230
  kernel opens a 2 MiB window, so the language model is Pi 3 only.
