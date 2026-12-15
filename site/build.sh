#!/usr/bin/env bash
# build.sh - build the website from README.md (the single source).
#
#   site/build.sh [OUT_DIR]      default: _site
#
# The page is README.md converted to HTML by pandoc, with a small stylesheet and a
# line saying which commit it was built from. Nothing else is added or removed, so the
# website and the repository's landing page say the same thing.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/_site}"
command -v pandoc >/dev/null || { echo "build.sh: pandoc is needed" >&2; exit 1; }
mkdir -p "$OUT"
commit="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
version="$(tr -d ' \n' < "$ROOT/VERSION")"
pandoc "$ROOT/README.md" --from gfm --to html5 --standalone --wrap=none \
  --template "$ROOT/site/template.html" \
  --metadata pagetitle="Intent to Silicon" \
  --variable commit="$commit" --variable version="$version" \
  --output "$OUT/index.html"
touch "$OUT/.nojekyll"
echo "built $OUT/index.html ($(wc -c < "$OUT/index.html" | tr -d ' ') bytes) from README.md at $commit"
