# K230 chat (v0.7)

A chat with a small language model from Hugging Face, on the bare-metal K230 stack: the
same boot stage and protected kernel as the K230 calculator, with a chat program at
U-mode in place of the calculator. There is no operating system. The model files are the
official GGUF files their makers publish, used as they are. Everything here runs in QEMU
11.1.4's `k230` machine; nothing has been run on a K230 board.

## Run it

    bash run.sh

Choose 6, then a model. The first time a model is chosen, `run.sh` downloads it from
Hugging Face (about 640 to 680 MB), checks its SHA-256 against `chat-models.txt` and keeps
it in `~/.intent-to-silicon/models/`; later starts use the stored file, also offline.
Without the questions:

    bash run.sh --target chat --model qwen2.5-0.5b
    bash run.sh --target chat --model qwen3-0.6b
    bash run.sh --target chat --model ~/storage/downloads/some-model.gguf

| Choice | Model | File | Bytes | SHA-256 |
|---|---|---|---:|---|
| 1 | Qwen2.5 0.5B Instruct | `Qwen/Qwen2.5-0.5B-Instruct-GGUF`, `qwen2.5-0.5b-instruct-q8_0.gguf` | 675,710,816 | `ca59ca7f…76844e` |
| 2 | Qwen3 0.6B | `Qwen/Qwen3-0.6B-GGUF`, `Qwen3-0.6B-Q8_0.gguf` | 639,446,688 | `9465e63a…3bb031` |
| 3 | a GGUF file of your own | you type its path; it is checked (GGUF header, at most 1 GB) and kept in the list as 4, 5, ... | | |

The chat program checks the rest of a file when it starts: Qwen2, Qwen3 or Llama layout,
weights in Q8_0, Q4_0, F16, BF16 or F32, a byte-level BPE tokenizer (`gpt2`) and the
ChatML tokens. A file it cannot use gets a screen that says why (for example "weights are
Q4_K, which this program does not read"), then Enter stops the K230.

## The screen

A 40-column box, as in the approved drawings (`/mnt/project-files/intent-to-silicon/v0.7-mockups/`
during the build): the title, the model line (name, weights, size), the conversation
(You in green, the model in yellow, notes from Chat in cyan, text in bright white), a
status line and a command line. While the question is read the status shows
`Reading 3 of 31` with a bar, while it answers `Writing 12 tokens 0.9 tok/s`, then
`Done 54 tokens 61.2 s 0.9 tok/s`. Up, Down, PgUp and PgDn scroll back through the
conversation (an addition to the drawings, so long answers can be read).

| Command | What it does |
|---|---|
| `/new` | start a new conversation |
| `/info` | model layout, weights, file size, working memory, conversation length, speeds |
| `/help` | the commands |
| `/temp N` | creativity, 0 to 1.5 (default 0: the same answer every time) |
| `/long N` | longest answer in tokens, 1 to 1024 (default 256) |
| `/quit` | stop the K230 (back to Termux); Ctrl-A then X stops QEMU at any time |

When a conversation reaches the context limit (1,024 tokens) the chat says so and starts
a new one. For tests there are also `/plain on|off` (plain text instead of the box: the
prompt and answer token ids and timings), `/ids on|off`, `/ctx N` and `/seed N`.

## What runs where

`chat-k230.img` (50,776 bytes) is the whole program QEMU loads:

| Part | Language | Bytes |
|---|---|---:|
| Boot stage (`k230/firmware/boot.s`, with two more PMP regions for the model and the working memory) | RISC-V assembly | 654 |
| Padding to the end of page 0 | | 3,442 |
| Kernel with model support (`k230/kernel/*.s` with `I2S_LLM=1`) | RISC-V assembly | 5,672 |
| Chat app with its 64-byte header (`k230/chat/start.s`, `engine.c`, `chat.c`) | C (freestanding, no libc) and assembly | 41,008 |

`run.sh` loads the model file beside it:

    qemu-system-riscv64 -M k230 -bios chat-k230.img \
      -device loader,file=MODEL.gguf,addr=0x40001000,force-raw=on \
      -device loader,addr=0x40000000,data=SIZE,data-len=8 \
      -device loader,file=name.bin,addr=0x40000010,force-raw=on -nographic -no-reboot

| Physical address | Contents | App sees it at | Access |
|---|---|---|---|
| 0x00000000 | boot stage, kernel, chat app | (kernel) | |
| 0x30000000 | working memory, 256 MiB, zeroed every run | 0x100000000 | read, write; never execute |
| 0x40000000 | model size (8 bytes), model name at +16 | 0xC0000000 | read only |
| 0x40001000 | the GGUF file, up to 1 GiB less 4 KiB | 0xC0001000 | read only; never execute |

The kernel checks the file before it starts the app (size, the `GGUF` magic, version 2 or
3) and prints the result. It maps the model region only for an app that declares it
(header flag 4). PMP enforces the same limits in M-mode terms, so even a wrong page table
could not make the model writable. Two system calls are added: 500 returns the model's
address and size and the working memory's address and size; 501 returns the timer count
and its frequency (10 MHz). An app without the flag gets `-ENOSYS` from both.

The K230 calculator image (`system-riscv64.img`) is built without `I2S_LLM` and is the
same as in v0.6 apart from its version number.

## The engine

`k230/chat/engine.c` reads the GGUF file in place (nothing is copied) and runs the model
the way llama.cpp's CPU code does: weights stay in their file format, each input is
quantized to Q8_0 before a Q8_0 or Q4_0 dot product, the KV cache is fp16, softmax and
the query stay in 32-bit floats, sums for RMSNorm and attention are done in double. The
tokenizer is byte-level BPE with the Qwen2 pre-tokenizer rules. The dot product reads
eight weight bytes at a time and uses the C908's T-Head extensions (`xtheadba`,
`xtheadmac`, ...), which QEMU's `thead-c908` has. QEMU's k230 has one core and no vector
unit, so the model runs on one core.

| | Qwen2.5 0.5B Instruct | Qwen3 0.6B |
|---|---:|---:|
| Model file | 675,710,816 bytes | 639,446,688 bytes |
| Working memory (1,024-token context) | 23,218,304 bytes | 128,068,416 bytes |
| Reading the question, tokens per second (GitHub runner, QEMU 11.1.4) | 1.58 | 1.28 |
| Writing the answer, tokens per second | 1.15 to 1.17 | 0.92 to 0.96 |

Qwen3 is set to answer without its thinking step (an empty `<think>` block, as llama.cpp's
`enable_thinking=false` template does).

## How it was checked

`tests/k230chat/run_tests_chat.py` (results in `tests/results/v0.7/`):

- boot and screen: kernel messages, the box (40 columns, 21 rows), title, model line,
  colours, statuses while reading and writing, every command, scrolling, typing (UTF-8,
  Backspace, long input), context full, `/quit` halting the K230;
- functions: the prompt the app builds is the ChatML template encoded by the same
  tokenizer on the host, and every answer is token for token the host build of the same
  engine; the tokenizer gives llama.cpp's results on llama.cpp's Qwen2 test list (46 of
  46); `/temp` with seeds;
- errors: no model, not GGUF, too big, cut short, Q4_K weights, no chat tokens, a
  SentencePiece tokenizer: each gets its message and stops cleanly;
- security: an app tries to write the model file and its size word, run code from the
  model file and the working memory, read past the working memory, read its physical
  address and read below the model region: the kernel stops each one (7 of 7), then 15
  checks of what must still work; the v0.2 security test (33 attacks) passes on the chat
  kernel; a kernel with the model writable or the working memory executable is caught;
- real models (in GitHub Actions, where huggingface.co is reachable): both Qwen files
  answer three questions on the chat screen and in plain mode, the bare-metal answers
  equal the host build token for token, and the engine's next-token choice is compared
  with llama.cpp (commit `627e27c`) at every step of llama.cpp's own answer.

Commands (stand-in models with the real Qwen2 tokenizer and tiny random weights, made by
`tests/k230chat/make_test_models.py` from llama.cpp's `models/ggml-vocab-qwen2.gguf`):

    k230/build.sh
    scripts/ci_llama.sh ~/llama                     # llama.cpp at 627e27c and the reference program
    python3 -I tests/k230chat/make_test_models.py ~/llama/llama.cpp/models/ggml-vocab-qwen2.gguf ~/tm
    python3 -I tests/k230chat/run_tests_chat.py --build build/k230/out --models ~/tm --vocab-test ~/llama/llama.cpp/models
    python3 -I tests/k230chat/run_tests_chat.py --models ~/tm --mutation
    scripts/fetch_chat_models.sh ~/hf               # the two Qwen files, checked
    python3 -I tests/k230chat/run_tests_chat.py --build build/k230/out --models ~/tm --real ~/hf --ref ~/llama/ref --suites real,compare --timeout 300

## Known limitations

- QEMU only. A K230 board would also have to accept the T-Head instructions and the
  unaligned 8-byte loads the dot product uses (the C908 has both; untested), and would
  need its own boot path.
- One core, no vector unit (QEMU's k230 has neither more cores nor RVV), so about one
  token per second in QEMU. The board's second core and RVV 1.0 are not used.
- 1,024-token conversations; when one is full, a new one starts.
- Weights Q8_0, Q4_0, F16, BF16, F32 only; K-quant files (Q4_K, Q6_K, ...) are refused
  with a message. Layouts Qwen2, Qwen3, Llama; tokenizers byte-level BPE only.
- Liquid AI models and a browser page are not in v0.7.
