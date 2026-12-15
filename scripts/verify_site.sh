#!/usr/bin/env bash
# verify_site.sh - check the public research website after it is deployed.
#
#   scripts/verify_site.sh [URL] [COMMIT]
#
# URL defaults to https://jalam1001.github.io/intent-to-silicon/. Checks that:
#   - the landing page loads and was built from COMMIT (if given);
#   - it has the title, subtitle, poster, the "Read the Complete Research Narrative"
#     link and the link to the GitHub repository, in that order;
#   - its executive summary is byte for byte the text in site/materials;
#   - the narrative page loads, links back to the landing page, and its text is byte
#     for byte the text in site/materials;
#   - the full-size poster is byte for byte the supplied poster, and the stylesheet and
#     the display copies of the poster load.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
URL="${1:-https://jalam1001.github.io/intent-to-silicon/}"
URL="${URL%/}/"
COMMIT="${2:-}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fail=0
ok()  { echo "PASS $*"; }
bad() { echo "FAIL $*"; fail=1; }

for i in 1 2 3 4 5 6 7 8 9 10; do
  if curl -fsSL -o "$tmp/index.html" "$URL" && { [ -z "$COMMIT" ] || grep -q "(commit $COMMIT)" "$tmp/index.html"; }; then break; fi
  sleep 15
done
[ -s "$tmp/index.html" ] && ok "landing page loads: $URL" || { bad "landing page does not load: $URL"; exit 1; }
if [ -n "$COMMIT" ]; then
  grep -q "(commit $COMMIT)" "$tmp/index.html" && ok "landing page was built from commit $COMMIT" || bad "landing page is not from commit $COMMIT"
fi

narr="${URL}intent-to-silicon.html"
curl -fsSL -o "$tmp/narrative.html" "$narr" && ok "narrative page loads: $narr" || bad "narrative page does not load: $narr"

python3 -I - "$ROOT/site/materials" "$tmp/index.html" "$tmp/narrative.html" <<'PY' || fail=1
import sys, pathlib
mat, index, narrative = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
bad = 0
def check(cond, msg):
    global bad
    print(("PASS " if cond else "FAIL ") + msg)
    bad |= not cond
def between(text, a, b):
    i = text.find(a)
    if i < 0: return None
    i += len(a); j = text.find(b, i)
    return None if j < 0 else text[i:j]

page = index.read_text("utf-8")
order = ['<h1>Intent to Silicon</h1>',
         'Rethinking Computing in the Age of Artificial Intelligence</p>',
         'href="intent-to-silicon-poster.png"',
         '<!-- executive-summary:start -->',
         'href="intent-to-silicon.html">Read the Complete Research Narrative</a>',
         '<div class="repo card">']
pos = [page.find(s) for s in order]
check(all(p >= 0 for p in pos), "landing page has title, subtitle, poster, summary, narrative link and repository link")
check(all(p >= 0 for p in pos) and pos == sorted(pos), "landing page shows them in that order")
repo = page[pos[-1]:] if pos[-1] >= 0 else ""
check('href="https://github.com/Jalam1001/intent-to-silicon"' in repo, "the last section links to the GitHub repository")

src = between(mat.joinpath("intent-to-silicon-executive-summary.html").read_text("utf-8"), "<article>", "</article>")
live = between(page, "<!-- executive-summary:start -->\n<article>", "</article>\n<!-- executive-summary:end -->")
check(live == src, "executive summary on the landing page is exactly the supplied text")

if narrative.exists() and narrative.stat().st_size:
    n = narrative.read_text("utf-8")
    src = between(mat.joinpath("intent-to-silicon.html").read_text("utf-8"), "<body>", "</body>")
    check(between(n, "<!-- narrative:start -->", "<!-- narrative:end -->") == src,
          "narrative page is exactly the supplied text")
    check(n.count('href="./"') >= 2, "narrative page links back to the landing page")
    check("<!-- narrative:start -->" not in page and "Why We Need to Return to the Drawing Board" not in page,
          "the narrative is not on the landing page")
sys.exit(bad)
PY

if curl -fsSL -o "$tmp/poster.png" "${URL}intent-to-silicon-poster.png"; then
  [ "$(sha256sum < "$tmp/poster.png")" = "$(sha256sum < "$ROOT/site/materials/intent-to-silicon-poster.png")" ] \
    && ok "full-size poster is the supplied poster: ${URL}intent-to-silicon-poster.png" \
    || bad "full-size poster differs from site/materials/intent-to-silicon-poster.png"
else
  bad "full-size poster does not load"
fi
for f in style.css assets/poster-web.webp assets/poster-web.jpg; do
  code="$(curl -s -o /dev/null -w '%{http_code}' "$URL$f")"
  [ "$code" = 200 ] && ok "loads: $f" || bad "$f gave HTTP $code"
done
exit $fail
