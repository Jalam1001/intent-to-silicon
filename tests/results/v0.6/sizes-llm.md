| Part | Code | Read-only data | Bytes in image |
|---|---:|---:|---:|
| Boot stage (firmware/boot.s, assembly) | 408 | 166 | 574 |
| Kernel with model support (kernel/*.s, assembly, I2S_LLM=1) | 8384 | 1762 | 10146 |
| Model app: inference engine, tokenizer, sampler, console (llm/llm.c, C) | 10004 | 1330 | 11342 |
| Model app: entry and system calls (llm/start.s, ulib.s, assembly) | 248 | 0 | 248 |
| Application header (metadata) | | | 64 |
| Page alignment padding | | | 4146 |
| **llm-pi3.img, the program QEMU loads** | | | **26520** |

Working memory the app uses in its 64 MiB arena (KV cache, activations, tokenizer index): **4,713,984 bytes**.
Program memory besides: kernel image pages 28672, kernel variables 4096, kernel stack 16384, page tables 16384, app code and data 20488, app stack 65536 bytes.
