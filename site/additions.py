"""The additions the build makes to the supplied landing page (site/materials/
intent-to-silicon-landing.html). Each addition is inserted right after (or, where
marked, right before) an anchor string that must occur exactly once in the supplied
file; nothing is removed or changed. scripts/verify_site.sh takes these additions out of the live page and
checks that what is left is byte for byte the supplied file."""

POSTER_ALT = ("Intent to Silicon poster. The workflow: describe the application, an AI agent "
              "generates the boot code, kernel and application in assembly, they are built "
              "and tested in QEMU, and a small system is delivered for the specific hardware. "
              "Experimental results of v0.3 in QEMU: Raspberry Pi 3 (ARM64) 13,824 bytes and "
              "148 checks passed, Kendryte K230 (RISC-V) 15,904 bytes and 121, Orange Pi "
              "Zero 2 (ARM64, H616) 18,432 bytes and 113; physical hardware validation "
              "pending. ASM Chat and Intent to Silicon as a complementary pair, their proposed "
              "convergence into hardware-specific AI systems without a general-purpose "
              "operating system, the vision of distributed intelligence, and the project links.")


def additions(commit, version):
    head = ('<meta name="i2s-build" content="version %s (commit %s)">'
            '<meta property="og:title" content="Intent to Silicon">'
            '<meta property="og:description" content="From Human Intent to Hardware-Specific Computing">'
            '<meta property="og:image" content="https://jalam1001.github.io/intent-to-silicon/intent-to-silicon-poster.png">'
            % (version, commit))
    nav = ('<a href="intent-to-silicon.html">Research narrative</a>'
           '<a href="research.html">Executive summary</a>')
    poster = ('\n<figure id="poster" style="margin:1.6rem 0 1.2rem">'
              '<a href="intent-to-silicon-poster.png" title="Open the poster at full size">'
              '<img src="intent-to-silicon-poster.png" width="1536" height="1024" '
              'style="display:block;width:100%;height:auto;border-radius:12px;border:1px solid #94a3b8" '
              'alt="' + POSTER_ALT + '"></a>'
              '<figcaption style="font-size:.95rem;margin-top:.5rem">Project poster. '
              'Tap to open it at full size.</figcaption></figure>')
    asm_repo = '<a href="https://github.com/Jalam1001/llm-asm-android">ASM Chat source</a>'
    asm_repo_text = (' (<a href="https://github.com/Jalam1001/llm-asm-android">source code on '
                     'GitHub</a>)')
    return [
        # ASM Chat's GitHub repository, added 2026-12-29 at Javed's request.
        ('<a href="https://jalam1001.github.io/llm-asm-android/">ASM Chat</a></nav>', asm_repo, "before:</nav>"),
        (', an independently developed project by Javed Alam and GrokBot', asm_repo_text, "before"),
        ('<meta name="viewport" content="width=device-width, initial-scale=1">', head),
        ('<a href="https://github.com/Jalam1001/intent-to-silicon/releases">Releases</a>', nav),
        ('<p><strong>An open engineering research project by Javed Alam, implemented with '
         'Anthropic Claude (Duet).</strong></p>', poster),
    ]


def _parts(entry):
    """(anchor, text without the addition, text with it)."""
    anchor, extra, *where = entry
    where = where[0] if where else "after"
    if where == "after":
        return anchor, anchor, anchor + extra
    if where == "before":
        return anchor, anchor, extra + anchor
    tail = where.split(":", 1)[1]          # "before:X": insert just before X inside anchor
    head = anchor[: -len(tail)]
    return anchor, anchor, head + extra + tail


def apply(html, commit, version):
    for entry in additions(commit, version):
        anchor, plain, added = _parts(entry)
        if html.count(anchor) != 1:
            raise SystemExit("build.sh: expected exactly one %r in the landing page" % anchor[:60])
        html = html.replace(plain, added, 1)
    return html


def remove(html, commit, version):
    """Take the additions out again (used by scripts/verify_site.sh)."""
    for entry in additions(commit, version):
        anchor, plain, added = _parts(entry)
        if html.count(added) != 1:
            return None
        html = html.replace(added, plain, 1)
    return html
