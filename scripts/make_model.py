#!/usr/bin/env python3
"""Pack a llama2.c checkpoint and tokenizer into an Intent to Silicon model file.

Usage: scripts/make_model.py CHECKPOINT TOKENIZER NAME OUT

The model file is what run.sh loads at 0x08000000 next to llm-pi3.img and what
the kernel checks before it maps it read-only for the application:
  0   "I2SMDL01"            8 bytes, magic
  8   total size            u64, a multiple of 8
  16  checkpoint offset     u64 (always 128)     24  checkpoint size  u64
  32  tokenizer offset      u64                  40  tokenizer size   u64
  48  FNV-1a 64 over the little-endian 64-bit words of bytes [128, size)
  56  0                     64  name, 32 bytes NUL padded   96-127  0
  128 checkpoint (llama2.c format: 7 int32 config + float32 weights), zero padded to 8
      tokenizer (llama2.c tokenizer.bin format), zero padded to 8
Standard library only.
"""
import struct
import sys

FNV_OFF, FNV_PRIME, MASK = 0xcbf29ce484222325, 0x100000001b3, (1 << 64) - 1


def fnv64_words(data):
    h = FNV_OFF
    for (w,) in struct.iter_unpack("<Q", data):
        h = ((h ^ w) * FNV_PRIME) & MASK
    return h


def pad8(b):
    return b + b"\0" * (-len(b) % 8)


def main():
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    ckpt = open(sys.argv[1], "rb").read()
    tok = open(sys.argv[2], "rb").read()
    name = sys.argv[3].encode()
    if len(name) > 31:
        sys.exit("name longer than 31 bytes")
    body = pad8(ckpt) + pad8(tok)
    size = 128 + len(body)
    hdr = b"I2SMDL01" + struct.pack("<QQQQQQQ", size, 128, len(ckpt), 128 + len(pad8(ckpt)), len(tok),
                                     fnv64_words(body), 0)
    hdr += name.ljust(32, b"\0") + b"\0" * 32
    assert len(hdr) == 128
    with open(sys.argv[4], "wb") as f:
        f.write(hdr + body)
    print("%s: %d bytes (checkpoint %d, tokenizer %d), checksum %016x"
          % (sys.argv[4], size, len(ckpt), len(tok), fnv64_words(body)))


if __name__ == "__main__":
    main()
