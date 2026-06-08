#!/usr/bin/env python3
r"""
colorize_cites.py -- Make in-text citation changes visible in a latexdiff document.

The problem
-----------
latexdiff protects citation commands (\cite, \supercite, \parencite, ...) by
wrapping them in `\mbox{%DIFAUXCMD ... }\hskip0pt%DIFAUXCMD` so the key survives
for the bibliography. As a result the citation mark is NOT struck or coloured,
and when the document loads hyperref with `citecolor=black` the superscript is
forced black even inside a red \DIFdel / blue \DIFadd block. A reader therefore
cannot tell that a citation was added or removed in the text.

What this does
--------------
For every protected citation it determines whether the surrounding markup block
is an addition (\DIFaddbegin..\DIFaddend, incl. the float variants ...FL) or a
deletion (\DIFdelbegin..\DIFdelend) and wraps the citation in a helper that sets
BOTH the text colour and hyperref's citecolor locally -- blue for added, red for
removed -- so the mark is visibly coloured regardless of the global citecolor.

It is deliberately conservative: it only touches the exact
`\mbox{%DIFAUXCMD ... <citecmd> ... }` construction latexdiff emits, leaves
everything else byte-for-byte intact, and is a no-op if no such citations exist.

Usage:
    colorize_cites.py DIFF.tex          # edits in place
"""

import re
import sys

# Citation commands (biblatex + natbib families). Allows up to two optional
# arguments and a trailing star.
CITE_CMD = r'\\[a-zA-Z@]*cite[a-zA-Z@]*\*?(?:\s*\[[^\]]*\]){0,2}\s*\{[^{}]*\}'

# The exact protected-citation construction latexdiff emits.
PROT_CITE = re.compile(
    r'(\\mbox\{%DIFAUXCMD\s*\n\s*)(' + CITE_CMD + r')')

# Begin/end markers that open and close add/del regions (with optional FL).
MARKER = re.compile(r'\\DIF(add|del)(begin|end)(?:FL)?\b')

HELPER_DEF = r"""%% --- texdiff in-text citation tinting (injected by colorize_cites.py) ---
%% \texdiffcite{<color>}{<\cite...>} colours an added/removed citation mark.
%% It overrides hyperref's citecolor locally so the mark is visible even when
%% the document sets citecolor=black.
\makeatletter
\providecommand{\texdiffcite}[2]{{\color{#1}#2}}
\@ifpackageloaded{hyperref}{%
  \renewcommand{\texdiffcite}[2]{{\hypersetup{citecolor=#1,linkcolor=#1}\color{#1}#2}}%
}{}
\makeatother
%% -----------------------------------------------------------------------------
"""

COLOR = {'add': 'blue', 'del': 'red'}


def build_context_lookup(text):
    """Return a sorted list of (pos, kind, beginend) markers for context lookup."""
    return [(m.start(), m.group(1), m.group(2)) for m in MARKER.finditer(text)]


def context_at(markers, pos):
    """Determine whether `pos` lies inside an add or del region."""
    ctx = None
    for mpos, kind, be in markers:
        if mpos > pos:
            break
        ctx = kind if be == 'begin' else None
    return ctx


def inject_helper(text):
    if '\\texdiffcite' in text and 'texdiff in-text citation tinting' in text:
        return text  # already injected
    m = re.search(r'\\begin\s*\{document\}', text)
    if not m:
        return text
    return text[:m.start()] + HELPER_DEF + '\n' + text[m.start():]


def colorize(text):
    markers = build_context_lookup(text)
    counts = {'add': 0, 'del': 0, 'skipped': 0}

    def repl(m):
        ctx = context_at(markers, m.start())
        color = COLOR.get(ctx)
        if not color:
            counts['skipped'] += 1
            return m.group(0)
        counts[ctx] += 1
        return '%s\\texdiffcite{%s}{%s}' % (m.group(1), color, m.group(2))

    text = PROT_CITE.sub(repl, text)
    return text, counts


def main():
    if len(sys.argv) != 2:
        sys.stderr.write('usage: colorize_cites.py DIFF.tex\n')
        sys.exit(2)
    path = sys.argv[1]
    with open(path, encoding='utf-8') as fh:
        text = fh.read()
    text, counts = colorize(text)
    if counts['add'] or counts['del']:
        text = inject_helper(text)
    with open(path, 'w', encoding='utf-8') as fh:
        fh.write(text)
    sys.stderr.write(
        '[colorize_cites] tinted %d added (blue) + %d removed (red) in-text '
        'citations (%d outside add/del context left as-is)\n'
        % (counts['add'], counts['del'], counts['skipped']))


if __name__ == '__main__':
    main()
