#!/usr/bin/env bash
# fetch_chat_models.sh DIR - download the chat models listed in k230/chat/models.txt
# from Hugging Face into DIR (kept if already there), and check each against its
# SHA-256 in that list. Used by CI and the release workflow; on a phone, run.sh
# does the same download when the model is chosen.
set -euo pipefail
cd "$(dirname "$0")/.."
D="${1:?usage: fetch_chat_models.sh DIR}"; mkdir -p "$D"
BASE="${I2S_HF_BASE:-https://huggingface.co}"
while IFS='|' read -r id name bytes sha path; do
  case "$id" in ""|"#"*) continue ;; esac
  f="$D/${path##*/}"
  if [ ! -f "$f" ] || [ "$(sha256sum "$f" | awk '{print $1}')" != "$sha" ]; then
    echo "downloading $name ($bytes bytes) from $BASE/${path%%/resolve/*}"
    curl -fL --retry 4 --retry-delay 10 -s -o "$f.part" "$BASE/$path"
    mv "$f.part" "$f"
  fi
  got="$(sha256sum "$f" | awk '{print $1}')"
  [ "$got" = "$sha" ] || { echo "SHA-256 mismatch for $f: $got, expected $sha" >&2; exit 1; }
  [ "$(wc -c < "$f" | tr -d ' ')" = "$bytes" ] || { echo "size mismatch for $f" >&2; exit 1; }
  echo "$f: $bytes bytes, SHA-256 OK"
done < k230/chat/models.txt
