#!/usr/bin/env bash
# build.sh - build the public research website (GitHub Pages).
#
#   site/build.sh [OUT_DIR]      default: _site
#
# The website is the public research presentation; README.md stays the technical
# documentation on GitHub and is not used here.
#
# Sources (site/materials/, kept exactly as supplied by the author):
#   intent-to-silicon-poster.png               the research poster
#   intent-to-silicon-executive-summary.html   the executive summary
#   intent-to-silicon.html                     the complete research narrative
#
# Output:
#   index.html                    title, subtitle, poster, executive summary, a link to
#                                 the narrative and a link to the GitHub repository
#   intent-to-silicon.html        the complete research narrative, with a link back
#   intent-to-silicon-poster.png  the poster at full size (byte for byte the original)
#   assets/poster-web.*           smaller copies of the poster for display on the page
#   style.css
#
# The text of the executive summary (inside its <article>) and of the narrative
# (inside its <body>) is copied byte for byte; only the page around it and the
# stylesheet are this site's own.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/_site}"
mkdir -p "$OUT/assets"
commit="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
version="$(tr -d ' \n' < "$ROOT/VERSION")"

python3 -I - "$ROOT/site" "$OUT" "$commit" "$version" <<'PY'
import sys, pathlib
site, out, commit, version = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3], sys.argv[4]
mat = site / "materials"

def between(text, start, end, name):
    if text.count(start) != 1 or text.count(end) != 1:
        sys.exit(f"build.sh: expected exactly one {start} and {end} in {name}")
    i = text.index(start) + len(start)
    return text[i:text.index(end, i)]

summary = between((mat / "intent-to-silicon-executive-summary.html").read_text("utf-8"),
                  "<article>", "</article>", "the executive summary")
narrative = between((mat / "intent-to-silicon.html").read_text("utf-8"),
                    "<body>", "</body>", "the narrative")

def page(template, **parts):
    html = (site / template).read_text("utf-8")
    for key, value in parts.items():
        html = html.replace("{{" + key + "}}", value)
    return html

(out / "index.html").write_text(page("index.template.html", SUMMARY=summary, COMMIT=commit, VERSION=version), "utf-8")
(out / "intent-to-silicon.html").write_text(page("narrative.template.html", NARRATIVE=narrative, COMMIT=commit, VERSION=version), "utf-8")
PY

cp "$ROOT/site/materials/intent-to-silicon-poster.png" "$OUT/intent-to-silicon-poster.png"
cp "$ROOT/site/assets/poster-web.webp" "$ROOT/site/assets/poster-web.jpg" "$OUT/assets/"
cp "$ROOT/site/style.css" "$OUT/style.css"
touch "$OUT/.nojekyll"
echo "built $OUT (index.html $(wc -c < "$OUT/index.html" | tr -d ' ') bytes, intent-to-silicon.html $(wc -c < "$OUT/intent-to-silicon.html" | tr -d ' ') bytes) at $commit"
