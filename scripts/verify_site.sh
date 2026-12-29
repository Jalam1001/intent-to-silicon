#!/usr/bin/env bash
# verify_site.sh - check the public research website after it is deployed.
#
#   scripts/verify_site.sh [URL] [COMMIT]
#
# URL defaults to https://jalam1001.github.io/intent-to-silicon/ (any URL that serves
# the output of site/build.sh works, e.g. a local test server). Checks that:
#   - the front page loads and was built from COMMIT (if given);
#   - the front page is byte for byte the supplied landing page
#     (site/materials/intent-to-silicon-landing.html) once the build's additions
#     (site/additions.py) are taken out, and that those additions are in place:
#     poster after the author line, links to the narrative and the executive summary;
#   - the full-size poster is byte for byte the supplied poster;
#   - every link on the front page answers (same-site files, the GitHub pages, ASM Chat,
#     the "Beyond the Computing Pyramid" article);
#   - the executive summary page and the narrative page load, are byte for byte the
#     supplied texts and link back to the front page, and the earlier poster loads.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
URL="${1:-https://jalam1001.github.io/intent-to-silicon/}"
URL="${URL%/}/"
COMMIT="${2:-}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fail=0
ok()  { echo "PASS $*"; }
bad() { echo "FAIL $*"; fail=1; }
version="$(tr -d ' \n' < "$ROOT/VERSION")"

for i in 1 2 3 4 5 6 7 8 9 10; do
  if curl -fsSL -o "$tmp/index.html" "$URL" && { [ -z "$COMMIT" ] || grep -q "(commit $COMMIT)" "$tmp/index.html"; }; then break; fi
  sleep 15
done
[ -s "$tmp/index.html" ] && ok "front page loads: $URL" || { bad "front page does not load: $URL"; exit 1; }
stamp_commit="$(sed -n 's/.*name="i2s-build" content="version [^ ]* (commit \([0-9a-f]*\))".*/\1/p' "$tmp/index.html" | head -1)"
if [ -n "$COMMIT" ]; then
  [ "$stamp_commit" = "$COMMIT" ] && ok "front page was built from commit $COMMIT" || bad "front page is not from commit $COMMIT (stamp: ${stamp_commit:-none})"
fi
curl -fsSL -o "$tmp/research.html" "${URL}research.html" && ok "executive summary page loads: ${URL}research.html" || bad "executive summary page does not load"
curl -fsSL -o "$tmp/narrative.html" "${URL}intent-to-silicon.html" && ok "narrative page loads: ${URL}intent-to-silicon.html" || bad "narrative page does not load"

python3 -I - "$ROOT/site" "$tmp" "${stamp_commit:-unknown}" "$version" > "$tmp/links.txt" <<'PY' || fail=1
import sys, pathlib, re
site, tmp, commit, version = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3], sys.argv[4]
mat = site / "materials"
sys.dont_write_bytecode = True
sys.path.insert(0, str(site))
import additions
bad = 0
def check(cond, msg):
    global bad
    print(("PASS " if cond else "FAIL ") + msg, file=sys.stderr)
    bad |= not cond
def between(text, a, b):
    i = text.find(a)
    if i < 0: return None
    i += len(a); j = text.find(b, i)
    return None if j < 0 else text[i:j]

page = (tmp / "index.html").read_text("utf-8")
supplied = (mat / "intent-to-silicon-landing.html").read_text("utf-8")
check(additions.remove(page, commit, version) == supplied,
      "front page is the supplied landing page byte for byte, apart from the build's additions")
author = page.find("<strong>An open engineering research project by Javed Alam")
poster = page.find('<figure id="poster"')
check(0 <= author < poster < page.find("What if the software infrastructure"),
      "poster sits right after the author line, before the opening question")
check('<img src="intent-to-silicon-poster.png"' in page and 'alt="Intent to Silicon poster.' in page,
      "poster image has alternative text")
check('href="intent-to-silicon.html">Research narrative</a>' in page and 'href="research.html">Executive summary</a>' in page,
      "navigation links to the research narrative and the executive summary")
check(page.count("<details>") == 4, "the four workflow stages are expandable (<details>)")

r = (tmp / "research.html").read_text("utf-8") if (tmp / "research.html").exists() else ""
src = between((mat / "intent-to-silicon-executive-summary.html").read_text("utf-8"), "<article>", "</article>")
check(between(r, "<!-- executive-summary:start -->\n<article>", "</article>\n<!-- executive-summary:end -->") == src,
      "executive summary page is exactly the supplied summary text")
check('href="intent-to-silicon.html">Read the Complete Research Narrative</a>' in r and 'href="./"' in r,
      "executive summary page links to the narrative and back to the front page")

n = (tmp / "narrative.html").read_text("utf-8") if (tmp / "narrative.html").exists() else ""
src = between((mat / "intent-to-silicon.html").read_text("utf-8"), "<body>", "</body>")
check(between(n, "<!-- narrative:start -->", "<!-- narrative:end -->") == src, "narrative page is exactly the supplied text")
check(n.count('href="./"') >= 2, "narrative page links back to the front page")

links = set(re.findall(r'href="([^"#]+)(?:#[^"]*)?"', page)) | set(re.findall(r'src="([^"]+)"', page))
for l in sorted(links): print(l)
sys.exit(bad)
PY

while read -r l; do
  case "$l" in http*) u="$l" ;; *) u="$URL$l" ;; esac
  code="$(curl -s -L -o /dev/null -w '%{http_code}' --retry 2 "$u")"
  [ "$code" = 200 ] && ok "link answers: $u" || bad "link $u gave HTTP $code"
done < "$tmp/links.txt"

check_same() {  # URL-path, local file
  if curl -fsSL -o "$tmp/f" "$URL$1"; then
    [ "$(sha256sum < "$tmp/f")" = "$(sha256sum < "$2")" ] && ok "$1 is byte for byte $2" || bad "$1 differs from $2"
  else bad "$1 does not load"; fi
}
check_same intent-to-silicon-poster.png "$ROOT/site/materials/intent-to-silicon-poster.png"
check_same intent-to-silicon-poster-2026-12-15.png "$ROOT/site/materials/intent-to-silicon-poster-2026-12-15.png"
for f in style.css assets/poster-web.webp assets/poster-web.jpg; do
  code="$(curl -s -o /dev/null -w '%{http_code}' "$URL$f")"
  [ "$code" = 200 ] && ok "loads: $f" || bad "$f gave HTTP $code"
done
exit $fail
