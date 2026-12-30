#!/bin/bash
# fetch_models.sh DIR - download the official Q8_0 GGUF files from Hugging Face (CI only)
set -euo pipefail
D="$1"; mkdir -p "$D"
get() { # repo pattern out
  local f; f=$(curl -fsSL "https://huggingface.co/api/models/$1" | python3 -I -c "import json,sys; s=[x['rfilename'] for x in json.load(sys.stdin)['siblings']]; m=[x for x in s if x.lower().endswith('$2')]; print(m[0])")
  echo "$1 -> $f"
  curl -fsSL -o "$D/$3" "https://huggingface.co/$1/resolve/main/$f"
  ls -l "$D/$3"; sha256sum "$D/$3"
}
get Qwen/Qwen2.5-0.5B-Instruct-GGUF q8_0.gguf qwen2.5-0.5b-instruct-q8_0.gguf
get Qwen/Qwen3-0.6B-GGUF q8_0.gguf qwen3-0.6b-q8_0.gguf
