# Test report: Intent to Silicon v0.7, K230 chat

Run on 2026-12-31 00:03 UTC, Linux-7.0.0-1020-azure-x86_64-with-glibc2.39, with QEMU emulator version 11.1.4 (v11.1.4-dirty) (machine k230, one core, no vector unit). Every QEMU result comes from running the images in QEMU; the host checks run the same engine source compiled for this computer. A physical K230 board and a phone have not been tested here.

**Result: PASS**, 34 of 34 checks passed.

## Real models (QEMU, greedy)

- Qwen2.5 0.5B Instruct, 'What is the capital of France?': read 26 tokens at 1.59 tok/s, wrote 7 tokens at 1.18 tok/s. Answer: The capital of France is Paris.
- Qwen2.5 0.5B Instruct, 'Write a haiku about a small computer.': read 28 tokens at 1.58 tok/s, wrote 26 tokens at 1.16 tok/s. Answer: A tiny device, small and bright, / A computer, a tool for the mind, / Efficient and powerful, it's true.
- Qwen2.5 0.5B Instruct, 'Explain in two sentences what an operating system kernel does.': read 31 tokens at 1.58 tok/s, wrote 44 tokens at 1.15 tok/s. Answer: An operating system kernel is a critical component of an operating system that manages the system's hardware resources, manages processes, provides services to applications, and provides a common interface for all software components to interact with the operating system.
- Qwen3 0.6B, 'What is the capital of France?': read 19 tokens at 1.25 tok/s, wrote 9 tokens at 0.96 tok/s. Answer: The capital of France is **Paris**.
- Qwen3 0.6B, 'Write a haiku about a small computer.': read 21 tokens at 1.28 tok/s, wrote 21 tokens at 0.94 tok/s. Answer: A screen hums with quiet,   / Digits dance in soft light,   / A world within a screen.
- Qwen3 0.6B, 'Explain in two sentences what an operating system kernel does.': read 24 tokens at 1.28 tok/s, wrote 29 tokens at 0.92 tok/s. Answer: The operating system kernel is responsible for managing system resources, providing low-level control over hardware, and ensuring the smooth operation of the computer's software.
- Qwen2.5 0.5B Instruct: working memory 23,218,304 bytes (1,024-token context)
- Qwen3 0.6B: working memory 128,068,416 bytes (1,024-token context)

## Against llama.cpp

- Qwen2.5 0.5B Instruct, 'What is the capital of France?': next token 64 of 64, greedy same for 64 tokens
- Qwen2.5 0.5B Instruct, 'Write a haiku about a small computer.': next token 63 of 64, greedy same for 19 tokens
- Qwen2.5 0.5B Instruct, 'Explain in two sentences what an operating system kernel does.': next token 62 of 64, greedy same for 29 tokens
- Qwen3 0.6B, 'What is the capital of France?': next token 63 of 64, greedy same for 20 tokens
- Qwen3 0.6B, 'Write a haiku about a small computer.': next token 64 of 64, greedy same for 64 tokens
- Qwen3 0.6B, 'Explain in two sentences what an operating system kernel does.': next token 64 of 64, greedy same for 64 tokens

## Real (22/22 passed)

- PASS Qwen2.5 0.5B Instruct: prompt ids for 'What is the capital of F' = the ChatML template encoded on the host
- PASS Qwen2.5 0.5B Instruct: answer to 'What is the capital of F' token for token = host build (8 tokens)
- PASS Qwen2.5 0.5B Instruct: prompt ids for 'Write a haiku about a sm' = the ChatML template encoded on the host
- PASS Qwen2.5 0.5B Instruct: answer to 'Write a haiku about a sm' token for token = host build (27 tokens)
- PASS Qwen2.5 0.5B Instruct: prompt ids for 'Explain in two sentences' = the ChatML template encoded on the host
- PASS Qwen2.5 0.5B Instruct: answer to 'Explain in two sentences' token for token = host build (45 tokens)
- PASS Qwen2.5 0.5B Instruct answers 'What is the capital of F': 'The capital of France is Paris.'
- PASS Qwen2.5 0.5B Instruct answers 'Write a haiku about a sm': 'A tiny device, small and bright,\nA computer, a tool for the '
- PASS Qwen2.5 0.5B Instruct answers 'Explain in two sentences': 'An operating system kernel is a critical component of an ope'
- PASS Qwen2.5 0.5B Instruct on the chat screen: the answer names Paris
- PASS Qwen2.5 0.5B Instruct: /info gives the working memory (23,218,304 bytes)
- PASS Qwen3 0.6B: prompt ids for 'What is the capital of F' = the ChatML template encoded on the host
- PASS Qwen3 0.6B: answer to 'What is the capital of F' token for token = host build (10 tokens)
- PASS Qwen3 0.6B: prompt ids for 'Write a haiku about a sm' = the ChatML template encoded on the host
- PASS Qwen3 0.6B: answer to 'Write a haiku about a sm' token for token = host build (22 tokens)
- PASS Qwen3 0.6B: prompt ids for 'Explain in two sentences' = the ChatML template encoded on the host
- PASS Qwen3 0.6B: answer to 'Explain in two sentences' token for token = host build (30 tokens)
- PASS Qwen3 0.6B answers 'What is the capital of F': 'The capital of France is **Paris**.'
- PASS Qwen3 0.6B answers 'Write a haiku about a sm': 'A screen hums with quiet,  \nDigits dance in soft light,  \nA '
- PASS Qwen3 0.6B answers 'Explain in two sentences': 'The operating system kernel is responsible for managing syst'
- PASS Qwen3 0.6B on the chat screen: the answer names Paris
- PASS Qwen3 0.6B: /info gives the working memory (128,068,416 bytes)

## Compare (12/12 passed)

- PASS Qwen2.5 0.5B Instruct 'What is the capital of F': llama.cpp's prompt ids = this engine's template
- PASS Qwen2.5 0.5B Instruct 'What is the capital of F': next-token choice = llama.cpp at 64 of 64 steps (at least 95%); greedy answers agree for the first 64 tokens
- PASS Qwen2.5 0.5B Instruct 'Write a haiku about a sm': llama.cpp's prompt ids = this engine's template
- PASS Qwen2.5 0.5B Instruct 'Write a haiku about a sm': next-token choice = llama.cpp at 63 of 64 steps (at least 95%); greedy answers agree for the first 19 tokens
- PASS Qwen2.5 0.5B Instruct 'Explain in two sentences': llama.cpp's prompt ids = this engine's template
- PASS Qwen2.5 0.5B Instruct 'Explain in two sentences': next-token choice = llama.cpp at 62 of 64 steps (at least 95%); greedy answers agree for the first 29 tokens
- PASS Qwen3 0.6B 'What is the capital of F': llama.cpp's prompt ids = this engine's template
- PASS Qwen3 0.6B 'What is the capital of F': next-token choice = llama.cpp at 63 of 64 steps (at least 95%); greedy answers agree for the first 20 tokens
- PASS Qwen3 0.6B 'Write a haiku about a sm': llama.cpp's prompt ids = this engine's template
- PASS Qwen3 0.6B 'Write a haiku about a sm': next-token choice = llama.cpp at 64 of 64 steps (at least 95%); greedy answers agree for the first 64 tokens
- PASS Qwen3 0.6B 'Explain in two sentences': llama.cpp's prompt ids = this engine's template
- PASS Qwen3 0.6B 'Explain in two sentences': next-token choice = llama.cpp at 64 of 64 steps (at least 95%); greedy answers agree for the first 64 tokens
