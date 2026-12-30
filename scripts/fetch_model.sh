#!/usr/bin/env bash
# fetch_model.sh - download the stories15M weights and pack the model file.
#
#   scripts/fetch_model.sh OUT-DIR
#
# Downloads stories15M.bin (Andrej Karpathy's TinyStories model, llama2.c
# checkpoint format, MIT licence) from huggingface.co/karpathy/tinyllamas,
# checks it against the SHA-256 pinned here, and packs it with
# llm/tokenizer.bin (from karpathy/llama2.c, MIT) into OUT-DIR/stories15M.i2sm
# with scripts/make_model.py. The result is the same file every time.
# Used by the CI and release workflows; keeps OUT-DIR/stories15M.bin as a cache.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$1"
URL="https://huggingface.co/karpathy/tinyllamas/resolve/main/stories15M.bin"
SHA="cd590644d963867a2b6e5a1107f51fad663c41d79c149fbecbbb1f95fa81f49a"
SIZE=60816028
mkdir -p "$OUT"
if [ ! -f "$OUT/stories15M.bin" ] || [ "$(sha256sum < "$OUT/stories15M.bin" | awk '{print $1}')" != "$SHA" ]; then
  curl -fSL --retry 3 --connect-timeout 20 -o "$OUT/stories15M.bin.part" "$URL"
  mv -f "$OUT/stories15M.bin.part" "$OUT/stories15M.bin"
fi
got="$(sha256sum < "$OUT/stories15M.bin" | awk '{print $1}')"
[ "$got" = "$SHA" ] || { echo "fetch_model.sh: stories15M.bin SHA-256 is $got, expected $SHA" >&2; exit 1; }
[ "$(wc -c < "$OUT/stories15M.bin" | tr -d ' ')" = "$SIZE" ] || { echo "fetch_model.sh: unexpected size" >&2; exit 1; }
python3 -I scripts/make_model.py "$OUT/stories15M.bin" llm/tokenizer.bin stories15M "$OUT/stories15M.i2sm"
