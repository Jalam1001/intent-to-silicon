#!/usr/bin/env bash
# ci_llama.sh DIR - llama.cpp at a pinned commit (the reference for the K230 chat
# engine, v0.7) and tests/k230chat/ref.cpp built against it, into DIR.
# DIR/llama.cpp/models holds llama.cpp's tokenizer test lists; DIR/ref is the reference program.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
D="${1:?usage: ci_llama.sh DIR}"; mkdir -p "$D"
SHA=627e27c65c9c6aa9f737683cecba7d93dff4b99b
L="$D/llama.cpp"
if [ ! -f "$L/build/bin/libllama.so" ] || [ "$(git -C "$L" rev-parse HEAD 2>/dev/null)" != "$SHA" ]; then
  rm -rf "$L"
  git clone --quiet https://github.com/ggml-org/llama.cpp "$L"
  git -C "$L" checkout --quiet "$SHA"
  cmake -S "$L" -B "$L/build" -DLLAMA_CURL=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_SERVER=OFF -DCMAKE_BUILD_TYPE=Release >/dev/null
  cmake --build "$L/build" -j4 --target llama >/dev/null
fi
g++ -O2 -Wno-deprecated-declarations -o "$D/ref" "$ROOT/tests/k230chat/ref.cpp" -I"$L/include" -I"$L/ggml/include" \
  -L"$L/build/bin" -lllama -lggml -lggml-base -Wl,-rpath,"$L/build/bin"
echo "llama.cpp $SHA and $D/ref ready"
