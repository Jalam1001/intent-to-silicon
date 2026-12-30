#!/bin/bash
# ci_run.sh - spike checks on GitHub: real Qwen GGUF files, llama.cpp reference, bare metal in QEMU k230.
#   env QEMU=path to qemu-system-riscv64 (11.1.4)
set -uo pipefail
H="$(cd "$(dirname "$0")" && pwd)"; W="${W:-$HOME/qwen}"; mkdir -p "$W"
LLAMA_SHA=627e27c65c9c6aa9f737683cecba7d93dff4b99b
echo "::group::build"
gcc -O2 -fno-builtin -ffp-contract=off -o "$W/host" "$H/host.c" "$H/qwen.c" "$H/console.c" -lm
RVARCH=rv64gc_zba_zbb_zbs_xtheadba_xtheadbb_xtheadbs_xtheadcondmov_xtheadmac_xtheadmemidx_xtheadmempair sh "$H/build_rv.sh" "$W" -DDOT_SWAR -DUNALIGNED_LD -Wno-unused-variable
ls -l "$W/qbm.bin"
if [ ! -x "$W/llama.cpp/build/bin/libllama.so" ] && [ ! -f "$W/llama.cpp/build/bin/libllama.so" ]; then
  git clone --quiet https://github.com/ggml-org/llama.cpp "$W/llama.cpp" && git -C "$W/llama.cpp" checkout --quiet $LLAMA_SHA
  cmake -S "$W/llama.cpp" -B "$W/llama.cpp/build" -DLLAMA_CURL=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_SERVER=OFF -DCMAKE_BUILD_TYPE=Release >/dev/null
  cmake --build "$W/llama.cpp/build" -j4 --target llama >/dev/null
fi
L="$W/llama.cpp"
g++ -O2 -Wno-deprecated-declarations -o "$W/ref" "$H/ref.cpp" -I$L/include -I$L/ggml/include -L$L/build/bin -lllama -lggml -lggml-base -Wl,-rpath,$L/build/bin
echo "::endgroup::"
echo "::group::models"
bash "$H/fetch_models.sh" "$W/models"
for m in "$W"/models/*.gguf; do python3 -I "$H/gguf_tool.py" info "$m"; done
echo "::endgroup::"
SYS='<|im_start|>system\nYou are a helpful assistant.<|im_end|>\n'
Q1='What is the capital of France?'; Q2='Write a haiku about a small computer.'; Q3='Explain in two sentences what an operating system kernel does.'
fail=0
for q in "$Q1" "$Q2" "$Q3"; do
  echo "=== Qwen2.5-0.5B host vs llama.cpp: $q"
  bash "$H/compare.sh" "$W/ref" "$W/host" "$W/models/qwen2.5-0.5b-instruct-q8_0.gguf" "${SYS}<|im_start|>user\n$q<|im_end|>\n<|im_start|>assistant\n" 64 || fail=1
  echo "=== Qwen3-0.6B host vs llama.cpp: $q"
  bash "$H/compare.sh" "$W/ref" "$W/host" "$W/models/qwen3-0.6b-q8_0.gguf" "<|im_start|>user\n$q<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n" 64 || fail=1
done
echo "=== one-token prompt (no attention mixing), Qwen2.5 and Qwen3"
bash "$H/compare.sh" "$W/ref" "$W/host" "$W/models/qwen2.5-0.5b-instruct-q8_0.gguf" "Hello" 8
bash "$H/compare.sh" "$W/ref" "$W/host" "$W/models/qwen3-0.6b-q8_0.gguf" "Hello" 8
[ -n "${SKIP_BM:-}" ] && exit $fail
for m in qwen2.5-0.5b-instruct-q8_0 qwen3-0.6b-q8_0; do
  echo "=== bare metal, QEMU k230, $m"
  python3 -I "$H/qemu_chat.py" "$QEMU" "$W/qbm.bin" "$W/models/$m.gguf" "/ids on" "/new 64" "$Q1" "/reset" "$Q2" "/reset" "$Q3" || fail=1
  echo
done
exit $fail
