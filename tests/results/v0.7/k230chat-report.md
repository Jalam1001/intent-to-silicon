# Test report: Intent to Silicon v0.7, K230 chat

Run on 2026-12-30 23:49 UTC, Linux-7.0.0-1020-azure-x86_64-with-glibc2.39, with QEMU emulator version 11.1.4 (v11.1.4-dirty) (machine k230, one core, no vector unit). Every QEMU result comes from running the images in QEMU; the host checks run the same engine source compiled for this computer. A physical K230 board and a phone have not been tested here.

**Result: PASS**, 83 of 83 checks passed.

## Sizes

- chat-k230.img (boot stage + kernel + chat app): 50,776 bytes
- chat app (chat.bin: code + data): 41,008 bytes
- system-riscv64.img (K230 calculator): 16,352 bytes

## Boot (11/11 passed)

- PASS boot stage, kernel and app start (QEMU k230)
- PASS kernel checks the model file (GGUF version 3, size)
- PASS kernel maps the model R-- and 256 MiB of working memory RW-, neither executable
- PASS chat screen is the 40-column box (21 rows)
- PASS header reads INTENT TO SILICON  CHAT   K230 v0.7
- PASS model line: the name from run.sh, weights type and size
- PASS welcome note from Chat with the load time
- PASS status Ready with the memory used
- PASS command line /new /info /help /quit
- PASS status word in green, labels in colour, text bright white (no dim text)
- PASS without a name from run.sh the model line uses general.name

## Tui (23/23 passed)

- PASS /long 6 is confirmed
- PASS status shows Reading n of m with a bar while the question is read
- PASS status shows Writing with tokens and tok/s while it answers
- PASS while busy the command line says Ctrl-A then X stops QEMU
- PASS your message under You (green)
- PASS the answer under the model's label (Qwen, yellow)
- PASS status Done with tokens, seconds and tok/s
- PASS command line back to /new /info /help /quit
- PASS box intact after an answer
- PASS /help lists the commands as drawn (with the current settings)
- PASS /info: layout, weights, file size, memory, conversation length
- PASS /temp 0.7 is confirmed
- PASS /temp out of range is refused with a hint
- PASS an unknown command points to /help
- PASS Up arrow scrolls back; the bottom row says more below
- PASS Down arrow scrolls forward to the newest line
- PASS older lines above are marked
- PASS typing shows at the > prompt; backspace removes a character
- PASS UTF-8 input is shown as typed
- PASS a long input shows its end on one line
- PASS /new clears the conversation
- PASS a full conversation starts a new one and says so
- PASS /quit stops the app and QEMU ends (kernel halt)

## Functional (18/18 passed)

- PASS tiny qwen2: prompt ids for 'What is the capital of F' = the ChatML template encoded on the host
- PASS tiny qwen2: answer to 'What is the capital of F' token for token = host build (24 tokens)
- PASS tiny qwen2: prompt ids for 'Write a haiku about a sm' = the ChatML template encoded on the host
- PASS tiny qwen2: answer to 'Write a haiku about a sm' token for token = host build (24 tokens)
- PASS tiny qwen2: prompt ids for 'Explain in two sentences' = the ChatML template encoded on the host
- PASS tiny qwen2: answer to 'Explain in two sentences' token for token = host build (24 tokens)
- PASS tiny qwen2: prompt ids for 'Grüße aus Köln! 東京は晴れ。 1' = the ChatML template encoded on the host
- PASS tiny qwen2: answer to 'Grüße aus Köln! 東京は晴れ。 1' token for token = host build (24 tokens)
- PASS tiny qwen3: prompt ids for 'What is the capital of F' = the ChatML template encoded on the host
- PASS tiny qwen3: answer to 'What is the capital of F' token for token = host build (24 tokens)
- PASS tiny qwen3: prompt ids for 'Write a haiku about a sm' = the ChatML template encoded on the host
- PASS tiny qwen3: answer to 'Write a haiku about a sm' token for token = host build (24 tokens)
- PASS tiny qwen3: prompt ids for 'Explain in two sentences' = the ChatML template encoded on the host
- PASS tiny qwen3: answer to 'Explain in two sentences' token for token = host build (24 tokens)
- PASS tiny qwen3: prompt ids for 'Grüße aus Köln! 東京は晴れ。 1' = the ChatML template encoded on the host
- PASS tiny qwen3: answer to 'Grüße aus Köln! 東京は晴れ。 1' token for token = host build (24 tokens)
- PASS tokenizer = llama.cpp's Qwen2 tokenizer test list (46 of 46 texts)
- PASS /temp 1.2: same seed gives the same answer, another seed another one

## Errors (17/17 passed)

- PASS no model: the chat says 'No model file was loaded.' in red and waits for Enter
- PASS no model: the kernel says 'model file: none loaded'
- PASS no model: Enter stops the K230 (exit status 0)
- PASS not-gguf.bin: the chat says 'This is not a GGUF model file.' in red and waits for Enter
- PASS not-gguf.bin: the kernel says 'model file: not a GGUF file'
- PASS not-gguf.bin: Enter stops the K230 (exit status 0)
- PASS too-big.gguf: the chat says 'This model file is too big.' in red and waits for Enter
- PASS too-big.gguf: the kernel says 'larger than the 1 GiB model region'
- PASS too-big.gguf: Enter stops the K230 (exit status 0)
- PASS cut.gguf: the chat says 'the file is cut short' in red and waits for Enter
- PASS cut.gguf: Enter stops the K230 (exit status 0)
- PASS q4k.gguf: the chat says 'weights are Q4_K, which this program' in red and waits for Enter
- PASS q4k.gguf: Enter stops the K230 (exit status 0)
- PASS nochat.gguf: the chat says 'it has no chat tokens' in red and waits for Enter
- PASS nochat.gguf: Enter stops the K230 (exit status 0)
- PASS spm.gguf: the chat says 'tokenizer is not byte-level BPE' in red and waits for Enter
- PASS spm.gguf: Enter stops the K230 (exit status 0)

## Security (12/12 passed)

- PASS 7 attacks on the model region and working memory each stopped by the kernel
- PASS write into the model file: store page fault
- PASS write the model size word: store page fault
- PASS execute code in the model file: instruction page fault
- PASS execute code in the working memory: instruction page fault
- PASS read past the end of the working memory: load page fault
- PASS read the working memory at its physical address: load page fault
- PASS read just below the model region: load page fault
- PASS after the attacks: 15 of 15 checks of what must work pass
- PASS kernel integrity unchanged after every fault
- PASS v0.2-v0.4 security test (33 attacks + system calls) passes on the chat kernel
- PASS the chat kernel maps no model for an app that does not ask for one

## Sizes (2/2 passed)

- PASS chat image under 64 KiB (50,776 bytes)
- PASS K230 calculator image: same size as before and only the version string differs (2 bytes)
