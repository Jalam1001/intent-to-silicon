# v0.7 as published

Checked on 2026-12-31 after Javed published v0.7 at 04:42 UTC and the release workflow
(run 52903241911, every test, the official Qwen files from Hugging Face; Termux container
job too) attached the files at 05:42 UTC.

- 20 files attached: the 17 of v0.6 (pi3-sdcard-v0.6.zip now pi3-sdcard-v0.7.zip) plus
  chat-k230.img (50,776 bytes), chat-models.txt and test-report-chat.md. Every file
  listed in SHA256SUMS matches.
- The tag v0.7 is commit 1870de9, the commit that passed CI on main. chat-k230.img
  (SHA-256 35a09d29...e751) and system-riscv64.img are byte for byte the images built and
  tested here from that commit; run.sh and chat-models.txt are the repository's.
- Release workflow reports, all PASS: chat 83 of 83, real Qwen models 34 of 34, weakened
  chat kernels 2 of 2, Pi 3 159 of 159 (158 on QEMU 11.1.4), K230 129 of 129, H616 122 of
  122, C story engine 68 of 68 (54 on QEMU 11.1.4), assembly engine 42 of 42, engines
  compared 34 of 34, delivery 120 of 120, isolation 56 of 56, weakened kernels 7, 7, 8, 6.
  Both Qwen files were downloaded from Hugging Face through chat-models.txt's pinned
  revisions and matched their SHA-256.
- github.com/.../releases/latest points to v0.7; .../releases/latest/download/run.sh is
  the v0.7 launcher.
- A fresh install with the released run.sh (Linux x86_64, QEMU 11.1.4): installed and
  verified v0.7, `--target chat` with a stand-in GGUF file of one's own: file checked,
  chat screen shown, a question answered, kernel messages as tested. Hugging Face itself
  is not reachable from this machine, so run.sh's own download from Hugging Face was not
  run here (it was run against a test server in the delivery tests).

Emulated, not physical hardware.

## Phone (Termux on Javed's Android)

On 2026-12-31 at 12:17 UTC Javed downloaded the released run.sh in Termux on his phone
(`curl -fsSLO .../releases/latest/download/run.sh`, no errors) and ran `bash run.sh`:
it updated v0.6 to v0.7 (SHA-256 verified). By 12:29 UTC he reported, with a
screenshot, that choice 6 with Qwen2.5 0.5B Instruct works: the chat screen as drawn,
"add 2 plus 2" answered "2 plus 2 is 4." (Done, 8 tokens, 23 s, 0.4 tokens per second).
His words: "Yes, it worked, and I could see why it's slow, because it's still running an
emulation."

In the same conversation the model answered "tell me a story" with "I'm sorry, but I
can't assist with that." Checked afterwards on GitHub (branch diag-v0.7-refusal, run
52964966436, not part of the release): as the first message of a conversation with this
chat's system prompt ("You are a helpful assistant."), or with no system prompt, both
llama.cpp and this engine write a story; with Qwen2.5's own default system prompt
("You are Qwen, created by Alibaba Cloud. You are a helpful assistant.") both refuse. The
refusal is the 0.5B model's behaviour in that context, not a fault in the chat template.
The earlier messages of his conversation are not known, so his exact case was not re-run.
