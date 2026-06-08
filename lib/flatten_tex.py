#!/usr/bin/env python3
"""
flatten_tex.py -- Recursively inline \\input, \\include, \\subfile and
\\subfileinclude directives into a single self-contained .tex file.

Why this exists
---------------
latexdiff's own --flatten resolves nested includes relative to the *including
file's* directory.  Many Overleaf projects (including the one this pipeline was
built for) keep an appendix as a `subfiles` document that, in turn, \\inputs
section files using paths written relative to the *project root*
(e.g. appendix/appendix.tex contains `\\input{appendix/S1_...}`).  latexdiff
then looks for `appendix/appendix/S1_...` and silently fails to expand it, so
appendix changes never make it into the diff.

This flattener resolves every target against the project root first, then
against the including file's directory, and understands `subfiles` wrappers
(it splices in only the body between \\begin{document} ... \\end{document}).
The result is a single flat file that can be fed to plain `latexdiff`.

Usage:
    flatten_tex.py --root PROJECT_ROOT --main MAIN.tex --out OUT.tex
"""

import argparse
import os
import re
import sys

# Directives we expand. \subfile / \subfileinclude wrappers have their preamble
# stripped; \input / \include are spliced verbatim (after recursion).
INCLUDE_RE = re.compile(
    r'\\(input|include|subfile|subfileinclude)\s*\{([^}]*)\}'
)
# Bare TeX form: \input filename  (whitespace-terminated, no braces)
BARE_INPUT_RE = re.compile(r'\\input\s+([^\s{}\\%]+)')

BEGIN_DOC_RE = re.compile(r'\\begin\s*\{document\}')
END_DOC_RE = re.compile(r'\\end\s*\{document\}')


def split_comment(line):
    """Split a line into (code, comment) at the first unescaped '%'.

    The comment (including the '%') is preserved verbatim so we never expand
    directives that are commented out.
    """
    i = 0
    n = len(line)
    while i < n:
        c = line[i]
        if c == '\\':
            i += 2  # skip escaped char (covers \% and \\)
            continue
        if c == '%':
            return line[:i], line[i:]
        i += 1
    return line, ''


def resolve(target, root, cur_dir):
    """Locate an included file. Try root-relative first, then relative to the
    including file. Try the literal name and with a .tex extension."""
    candidates = []
    names = [target]
    if not os.path.splitext(target)[1]:
        names.append(target + '.tex')
    else:
        # Some projects write {foo} but the file is foo.tex; also try adding.
        if not target.endswith('.tex'):
            names.append(target + '.tex')
    for base in (root, cur_dir):
        for name in names:
            candidates.append(os.path.normpath(os.path.join(base, name)))
    for c in candidates:
        if os.path.isfile(c):
            return c
    return None


def strip_subfile_body(text):
    """Return only the body between \\begin{document} and the last
    \\end{document} of a subfiles document; if absent, return text unchanged."""
    bm = BEGIN_DOC_RE.search(text)
    if not bm:
        return text
    # Use the last \end{document} in case the body contains nested environments.
    ends = list(END_DOC_RE.finditer(text))
    if not ends:
        return text[bm.end():]
    return text[bm.end():ends[-1].start()]


def flatten(path, root, stack, warnings):
    """Return the fully-expanded contents of `path`."""
    real = os.path.realpath(path)
    if real in stack:
        warnings.append("Circular include detected, skipping: %s" % path)
        return ''
    stack = stack + [real]
    cur_dir = os.path.dirname(path)
    try:
        with open(path, encoding='utf-8') as fh:
            raw = fh.read()
    except (OSError, UnicodeDecodeError) as exc:
        warnings.append("Could not read %s (%s)" % (path, exc))
        return ''

    out_lines = []
    for line in raw.splitlines():
        code, comment = split_comment(line)

        def expand_match(m):
            cmd, target = m.group(1), m.group(2).strip()
            resolved = resolve(target, root, cur_dir)
            if not resolved:
                warnings.append(
                    "Unresolved \\%s{%s} in %s -- left as-is"
                    % (cmd, target, path))
                return m.group(0)
            body = flatten(resolved, root, stack, warnings)
            if cmd in ('subfile', 'subfileinclude'):
                body = strip_subfile_body(body)
            return ('\n%% >>> texdiff: begin %s{%s}\n%s\n'
                    '%% <<< texdiff: end %s{%s}\n'
                    % (cmd, target, body, cmd, target))

        code = INCLUDE_RE.sub(expand_match, code)

        def expand_bare(m):
            target = m.group(1).strip()
            resolved = resolve(target, root, cur_dir)
            if not resolved:
                return m.group(0)
            body = flatten(resolved, root, stack, warnings)
            return '\n%s\n' % body

        # Only attempt bare \input if a braced form wasn't already handled here.
        if '\\input ' in code:
            code = BARE_INPUT_RE.sub(expand_bare, code)

        out_lines.append(code + comment)
    return '\n'.join(out_lines)


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--root', required=True, help='Project root directory')
    ap.add_argument('--main', required=True, help='Main .tex file to flatten')
    ap.add_argument('--out', required=True, help='Output flattened .tex path')
    args = ap.parse_args()

    warnings = []
    flat = flatten(args.main, os.path.realpath(args.root), [], warnings)
    with open(args.out, 'w', encoding='utf-8') as fh:
        fh.write(flat)

    for w in warnings:
        sys.stderr.write('[flatten_tex] WARNING: %s\n' % w)
    sys.stderr.write('[flatten_tex] wrote %s (%d bytes)\n'
                     % (args.out, len(flat)))


if __name__ == '__main__':
    main()
