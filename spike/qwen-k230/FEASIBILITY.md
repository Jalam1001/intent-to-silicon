# Qwen on bare-metal RISC-V K230 (QEMU) - feasibility check, 2026-12-30

Spike only, on branch qwen-k230-spike. Not released, main untouched. All speeds are QEMU (TCG) numbers.

## Setup
- QEMU 11.1.4, machine k230: one T-Head C908 hart (no vector unit; the machine allows no -smp), 2 GiB DDR at 0x0.
- Engine: freestanding C (qwen.c), M-mode start (boot_rv.S), UART console (bm.c). Reads official GGUF files directly:
  metadata, tensors and the tokenizer (byte-level BPE from tokenizer.ggml.tokens/merges). Qwen2 and Qwen3 (and Llama) layouts;
  weight types Q8_0, Q4_0 (Q4_0 not yet tested with real weights), F16, BF16, F32. KV cache fp16.
- Model goes in with QEMU's loader at 0x10000000, its size at 0x0FFFF000; working memory from 0x48000000.
- Weights: downloaded by GitHub Actions from Hugging Face (huggingface.co is not reachable from the development sandbox):
  - Qwen/Qwen2.5-0.5B-Instruct-GGUF qwen2.5-0.5b-instruct-q8_0.gguf, 675,710,816 B, sha256 ca59ca7f13d0e15a8cfa77bd17e65d24f6844b554a7b6c12e07a5f89ff76844e
  - Qwen/Qwen3-0.6B-GGUF Qwen3-0.6B-Q8_0.gguf, 639,446,688 B, sha256 9465e63a22add5354d9bb4b99e90117043c7124007664907259bd16d043bb031

## Measured
| | Qwen2.5-0.5B Q8_0 | Qwen3-0.6B Q8_0 |
|---|---|---|
| program image (bare metal) | 24,924 B | same image |
| model file | 675,710,816 B | 639,446,688 B |
| working memory (1024-token context) | 23,218,304 B | 128,068,416 B |
| reading the question (GitHub runner, QEMU 11.1.4) | 1.46 tok/s | 1.18 tok/s |
| writing the answer (GitHub runner, QEMU 11.1.4) | 1.07 tok/s | 0.87 tok/s |
| model load (parse + tokenizer tables) | 187 ms | 466 ms |

Development sandbox (faster host): 1.67-1.80 tok/s with the Qwen2.5 shape. Speed steps there: plain C 0.94, T-Head
extensions 1.01, 64-bit loads of packed bytes 1.52, misaligned 64-bit loads 1.67 (QEMU allows them; a real C908 not checked).
Phone: not measured. From the v0.5 phone/GitHub ratio (about 0.5) expect roughly 0.5 tok/s for Qwen2.5-0.5B.

## Correctness
- Tokenizer: llama.cpp's own Qwen2 tokenizer test list (models/ggml-vocab-qwen2.gguf.inp/.out): 46 of 46 identical.
- Against llama.cpp 627e27c (CPU, one token per call, flash attention off), 3 questions x 2 models x 64 tokens:
  next-token choice (teacher-forced) identical at 380 of 384 steps; one-token prompts 16 of 16.
  Free-running answers identical for all 64 tokens in 3 of 6 cases; the others branch after 19-29 tokens into another
  valid wording. llama.cpp branches the same way against itself (prompt batched on 4 threads) in 2 of the 6 cases.
- Bare metal (QEMU) output == host build output, token for token, in all 6 answers.
- Answers (bare metal, greedy): "The capital of France is Paris." / Qwen3: "The capital of France is **Paris**."; a haiku;
  a correct two-sentence kernel explanation.

## Not done / not tested
Phone, real K230 board, Q4_0 with real weights, Liquid AI LFM2 (different layer design), chat screen, kernel isolation (spike runs in M-mode).
