#!/usr/bin/env python3
"""make_test_models.py VOCAB.gguf OUTDIR - the small stand-in models for the chat tests.

VOCAB.gguf is llama.cpp's models/ggml-vocab-qwen2.gguf (the real Qwen2 tokenizer,
no weights). The models get that tokenizer and random weights of a tiny shape,
so the chat app can be tested in QEMU in seconds; the real Qwen files are
tested separately (tests/k230chat, suite real)."""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gguf_tool  # noqa: E402
vocab, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
p = lambda n: os.path.join(out, n)
gguf_tool.fake(vocab, p('tiny.gguf'), 'tiny', name='tiny test model')
gguf_tool.fake(vocab, p('tiny-qwen3.gguf'), 'tiny-qwen3', name='tiny qwen3 test model')
gguf_tool.fake(vocab, p('q4k.gguf'), 'tiny-qwen3', q4k=True)
gguf_tool.fake(vocab, p('nochat.gguf'), 'tiny', rename_im=True)
gguf_tool.fake(vocab, p('spm.gguf'), 'tiny', tokmodel='llama')
b = open(p('tiny.gguf'), 'rb').read()
open(p('cut.gguf'), 'wb').write(b[:len(b) // 2])          # cut short
open(p('not-gguf.bin'), 'wb').write(os.urandom(4096))      # no GGUF header
with open(p('too-big.gguf'), 'wb') as f:                   # GGUF header, 1.1 GB (sparse)
    f.write(b'GGUF' + (3).to_bytes(4, 'little')); f.truncate(1100 * 1000 * 1000)
print('test models in', out)
