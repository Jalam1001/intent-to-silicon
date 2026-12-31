# Verification report, Intent to Silicon v0.7

The K230 chat (`chat-k230.img`, the chat app in `k230/chat/`, the kernel's model support,
`run.sh` choice 6), checked against the approved drawings, against llama.cpp with the real
Qwen files, and against every earlier check, before handover.

Every result below comes from running the images in QEMU 11.1.4's `k230` machine (one
XuanTie C908 core, no vector unit, 2 GiB), or from the same engine source compiled for
the test computer (marked "host"). Nothing was run on a physical K230 board, and nothing
has been run on Javed's phone since the release (row 25).

## Environments

| Where | Machine | QEMU | Models |
|---|---|---|---|
| Development container | Linux x86_64 | 11.1.4 riscv64 only (built by `scripts/ci_qemu.sh`); no AArch64 tools here | stand-in models (the real Qwen2 tokenizer from llama.cpp's `ggml-vocab-qwen2.gguf`, tiny random weights): huggingface.co is not reachable from this container |
| GitHub Actions, run 52864746654, commit eb9e341, job k230-chat | ubuntu-24.04 x86_64 | 11.1.4 | stand-in models, and the two official Qwen GGUF files downloaded from Hugging Face at pinned revisions and checked against `k230/chat/models.txt`; llama.cpp at commit 627e27c as reference |
| GitHub Actions, run 52870145873 (termux-qemu), commit f5d466e | ubuntu-24.04-arm, Termux userland container (aarch64) | Termux's own qemu-system-riscv64 and qemu-system-aarch64 | stand-in chat model, small story model |
| GitHub Actions, run 52864746654, commit eb9e341, job test | ubuntu-24.04 x86_64 | 8.2.2 and 11.1.4 (with this project's orangepi-zero2 patch) | every earlier suite, stories15M real weights |

The last code commit, f5d466e, passed both jobs again (run 52870143091) and the site check (run 52870145092).

Copies of the GitHub reports: `k230chat-report.md` (stand-in models), `k230chat-real-report.md`
(real models, llama.cpp), `k230chat-ci-log.txt` (every check line from the CI log).

## Expected against actual

| # | Expected | Actual | Result |
|---|---|---|---|
| 1 | `run.sh` shows six choices as drawn (01-run-menu), the chat by default on first use | "Choose 1, 2, 3, 4, 5 or 6 [6]:", line 6 as drawn; delivery test in a real terminal | PASS |
| 2 | Model menu as drawn (02): the two Qwen models with their size and state, "A GGUF file of my own", own files listed after | as drawn; own files numbered 4, 5, ...; the last pick remembered | PASS |
| 3 | First choice of a model downloads it once from Hugging Face and checks its SHA-256 (03) | GitHub: both files downloaded at the pinned revisions, 675,710,816 and 639,446,688 bytes, SHA-256 OK; delivery test (test server in Hugging Face's URL layout): download, check, marker, no second download, offline start | PASS |
| 4 | A changed model file is refused and not kept; a stored file changed on disk is fetched again | both, delivery test | PASS |
| 5 | Own file (04): GGUF header and size checked before QEMU starts; not-GGUF and over 1 GB refused | all three, delivery test; message says "1 GB" (the drawing said 2 GB, which is the whole K230 memory) | PASS (wording changed) |
| 6 | Chat screen at start (05): 40-column box, title, model line, welcome note, "Ready. Memory N MB of 2 GB", commands line, high contrast, no dim text | 11 of 11 boot checks (box 40x21, colours checked per cell, no dim attribute anywhere) | PASS |
| 7 | Reading (06) and writing (07) statuses with bar and speed; Ctrl-A then X hint while busy; answer (08) with Done, tokens, seconds, tok/s | all shown, checked on the screen emulator | PASS |
| 8 | Scroll marker (09), `/help` (10) as drawn, `/info`, `/temp`, `/long`, `/new`, unknown command, `/quit` halts the K230 | 23 of 23 screen checks | PASS |
| 9 | Unsupported file (11): plain red message, Enter stops the K230 | 7 cases (no model, not GGUF, too big, cut short, Q4_K, no chat tokens, SentencePiece tokenizer), each with its own message and a clean stop; kernel messages for the first three | PASS |
| 10 | Context full (12): note on screen, new conversation | "This conversation reached 40 tokens, so a new one started..." (test sets the limit to 40) | PASS |
| 11 | The app builds the ChatML prompt exactly | prompt token ids equal the template encoded on the host for every question, both layouts; equal to llama.cpp's own tokenization of the template for all 6 real-model prompts | PASS |
| 12 | Tokenizer equals llama.cpp's | 46 of 46 texts of llama.cpp's Qwen2 tokenizer test list | PASS |
| 13 | Bare metal computes what the host build computes | every answer token for token, stand-in models (8 answers) and real models (6 answers) | PASS |
| 14 | The engine agrees with llama.cpp on the real models | next-token choice equal at 380 of 384 steps of llama.cpp's greedy answers (host build); greedy answers identical for the first 64, 19, 29 (Qwen2.5) and 20, 64, 64 (Qwen3) tokens, then the two answers go different ways | PASS |
| 15 | Real models answer sensibly | Qwen2.5: "The capital of France is Paris." Qwen3: "The capital of France is **Paris**." Haiku and kernel answers in `docs/releases/v0.7.md`; both name Paris on the chat screen | PASS |
| 16 | Speed and memory measured | GitHub runner, QEMU 11.1.4: Qwen2.5 reads 1.58 and writes 1.15 to 1.18 tokens/s, working memory 23,218,304 bytes; Qwen3 reads 1.25 to 1.28 and writes 0.92 to 0.96 tokens/s, working memory 128,068,416 bytes (1,024-token context) | PASS (measured) |
| 17 | The kernel protects the model and the working memory | 7 of 7 attacks stopped (writes to the model and its size word: store page fault; code in the model and in working memory: instruction page fault; reads past the working memory, at its physical address and below the model region: load page fault), kernel unchanged after each; 15 of 15 checks of what must still work | PASS |
| 18 | The earlier K230 security test passes on the chat kernel; an app without the model flag gets no model mapping | 33 attacks blocked, 16 system call checks; no mapping | PASS |
| 19 | Weakened chat kernels are caught | 2 of 2 (model region writable, working memory executable) | PASS |
| 20 | The chat image stays small | 50,776 bytes: boot 654, padding 3,442, kernel 5,672, chat app 41,008 | PASS |
| 21 | Version integrity: the K230 calculator image differs from the v0.6 release file only in its version number | 2 bytes differ, both version digits | PASS |
| 22 | Version integrity: every earlier suite passes | Pi 3 calculator 159 of 159 (QEMU 8.2.2) and 158 of 158 (11.1.4), K230 129 of 129, Orange Pi 122 of 122, C story engine 68 of 68 and 54 of 54, assembly engine 42 of 42 and 40 of 40, engines against each other 34 of 34, weakened kernels 7/7, 7/7, 8/8, 6/6, isolation 56 of 56, resources 10 of 10, assembly-only checks 20, 11 and 11 | PASS |
| 23 | Launcher: every earlier delivery check and the new chat ones; the v0.6 launcher on the phone updates itself to the new one and adds the chat files | 120 of 120 (21 new) | PASS |
| 24 | In Termux, with Termux's own qemu-system-riscv64, `run.sh` starts the chat | GitHub run 52870145873 (termux-qemu, commit f5d466e), Termux userland container on an ARM64 runner, package qemu-system-riscv64-headless: a stand-in model given as an own file is checked, the chat starts, answers 5 tokens and `/quit` halts the K230 (9 of 9); the calculators and both story engines also pass there | PASS (container, not a phone) |
| 25 | Runs on Javed's phone | 2026-12-31 12:29 UTC, Termux, QEMU: choice 6, Qwen2.5 downloaded and ran, "add 2 plus 2" answered "2 plus 2 is 4." at 0.4 tokens/s; his words "Yes, it worked". Seen: "tell me a story" refused later in that conversation (model behaviour, see published-release.md) | PASS (his phone, QEMU) |
| 26 | Runs on a physical K230 | no board | NOT TESTED |

## Defects found and fixed during the work

- The test-model generator needed numpy, which the GitHub runner does not have; rewritten
  with the standard library (first CI run).
- Removing an unused variable broke the host build of the engine (the plain C dot
  product); fixed, the host build is part of every test run.
- Two delivery checks were set up wrongly (an offline start of a release that was not
  installed); the checks were corrected, not the launcher.
- The llama.cpp build restored from the Actions cache did not run; the cache was removed,
  llama.cpp is built fresh in each run, and the test now says why if the reference fails.
- The "cut short" error said "tensor offset past end of file"; it now says "the file is
  cut short (it may not have finished downloading)".

## Open points

- Phone test (one command at a time, after publishing): `bash run.sh`, choose 6, then 1
  or 2; the first start downloads 640 to 680 MB.
- The board's second core and vector unit are not used (QEMU's k230 has neither).
- The T-Head instructions and unaligned 8-byte loads the engine uses are untested on a
  real C908.
