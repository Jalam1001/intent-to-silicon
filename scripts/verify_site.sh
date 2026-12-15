#!/usr/bin/env bash
# verify_site.sh - check the public website against README.md.
#
#   scripts/verify_site.sh [URL] [COMMIT]
#
# URL defaults to https://jalam1001.github.io/intent-to-silicon/. Checks that the page
# loads, carries every README heading, says it was built from COMMIT (if given), and
# that every release download link on it works once that release is published.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
URL="${1:-https://jalam1001.github.io/intent-to-silicon/}"
COMMIT="${2:-}"
page="$(mktemp)"; trap 'rm -f "$page"' EXIT
fail=0
ok()  { echo "PASS $*"; }
bad() { echo "FAIL $*"; fail=1; }

for i in 1 2 3 4 5 6 7 8 9 10; do
  if curl -fsSL -o "$page" "$URL" && { [ -z "$COMMIT" ] || grep -q "commit $COMMIT)" "$page"; }; then break; fi
  sleep 15
done
[ -s "$page" ] && ok "website loads: $URL" || { bad "website does not load: $URL"; exit 1; }
if [ -n "$COMMIT" ]; then
  grep -q "commit $COMMIT)" "$page" && ok "website was built from commit $COMMIT" || bad "website is not from commit $COMMIT"
fi

# every README heading is on the page
n=0; m=0
while IFS= read -r h; do
  n=$((n+1))
  text="$(sed -E 's/^#+ //' <<<"$h")"
  esc="$(sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' <<<"$text")"
  grep -qF -- "$esc" "$page" || { m=$((m+1)); echo "  missing heading: $text"; }
done < <(grep -E '^#{1,3} ' "$ROOT/README.md")
[ $m -eq 0 ] && ok "all $n README headings are on the website" || bad "$m of $n README headings are missing"

# release download links
links="$(grep -oE 'https://github.com/Jalam1001/intent-to-silicon/releases/download/[^"]+' "$page" | sort -u)"
tags="$(sed -E 's#.*/download/([^/]+)/.*#\1#' <<<"$links" | sort -u)"
for t in $tags; do
  if [ "$(curl -s -o /dev/null -w '%{http_code}' "https://github.com/Jalam1001/intent-to-silicon/releases/tag/$t")" != 200 ]; then
    echo "NOTE release $t is not published yet; its download links are not checked"
    continue
  fi
  for l in $(grep "/download/$t/" <<<"$links"); do
    code="$(curl -sL -o /dev/null -w '%{http_code}' "$l")"
    [ "$code" = 200 ] && ok "download works: $l" || bad "download $l gave HTTP $code"
  done
done
exit $fail
