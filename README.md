# latexdiff — highlighted PDF diff between two LaTeX/Overleaf project zips

Give it the **original** and the **updated** version of a LaTeX project (each as
a `.zip`, exactly as downloaded from Overleaf) and it produces three PDFs:

| File           | Contents                                                          |
|----------------|-------------------------------------------------------------------|
| `original.pdf` | the original manuscript, compiled as-is                           |
| `revised.pdf`  | the updated manuscript, compiled as-is                            |
| `diff.pdf`     | a marked-up diff of **everything** that changed between them      |

The diff highlights changes **everywhere** — body text, **figure captions**,
**tables**, equations, and the **appendix / Supporting Information** (even when
it lives outside `main.tex` as a `subfiles` document) — and flags
**added / removed / changed references** in the bibliography. In-text citations
that were added are tinted **blue**, removed ones **red**. A pure **reordering
of citations does _not_** register as a change.

You never unzip anything by hand; the tool does it in a scratch directory and
never modifies your input zips.

It is built on [`latexdiff`](https://ctan.org/pkg/latexdiff) but adds a robust
flattening pass, an order-independent bibliography diff, and in-text citation
tinting to handle real-world multi-file `biblatex`/`biber` Overleaf projects
that vanilla `latexdiff --flatten` mishandles.

---

## Quick start

1. **Install the prerequisites** (see below).
2. Drop your two zips in place:
   - original project  → `input/original/`
   - updated project   → `input/updated/`
3. Run:

   ```bash
   ./run.sh
   ```

4. Collect `output/original.pdf`, `output/revised.pdf`, `output/diff.pdf`.

That's it. `run.sh` finds the single zip in each input folder and forwards any
extra flags to `texdiff.sh` (e.g. `./run.sh --engine xelatex`).

### Direct invocation (no input folders)

```bash
./texdiff.sh ORIGINAL.zip UPDATED.zip -o my-output-dir
```

| Option              | Meaning                                                       |
|---------------------|---------------------------------------------------------------|
| `-o, --out DIR`     | output directory (default `./texdiff-output`)                 |
| `-m, --main NAME`   | main `.tex` filename inside each zip (default: auto-detect)   |
| `-e, --engine ENG`  | `pdf` (pdflatex, default), `xelatex`, or `lualatex`           |
| `--no-originals`    | build only `diff.pdf` (still compiles for the `.bbl`)         |
| `-h, --help`        | show help                                                     |

---

## Requirements

A working **TeX Live 2021+** (or MacTeX) with these on your `PATH`:

- `latexmk`, `latexdiff`, `pdflatex` (and `biber` for biblatex projects)
- `unzip`
- `python3` (standard library only — no pip packages)

Check with:

```bash
for t in latexmk latexdiff pdflatex biber unzip python3; do command -v "$t" || echo "MISSING: $t"; done
```

Installing TeX Live:

- **macOS:** `brew install --cask mactex-no-gui` (or full MacTeX)
- **Debian/Ubuntu:** `sudo apt-get install texlive-full latexmk biber`
- **Anywhere:** the official [TeX Live installer](https://tug.org/texlive/)

---

## How it works

1. **Extract** each zip into its own scratch tree (collapsing a single wrapper
   folder if the zip has one).
2. **Detect** the main `.tex` (prefers `main.tex`; otherwise the file with
   `\documentclass` + `\begin{document}` that is not a `subfiles` child).
3. **Compile** original and updated with `latexmk` (auto-runs `biber`),
   producing `original.pdf`, `revised.pdf`, and each version's `.bbl`.
4. **Flatten** each project to a single file (`lib/flatten_tex.py`), recursively
   inlining `\input`, `\include`, `\subfile`, `\subfileinclude`. Targets are
   resolved **relative to the project root first**, which fixes the common case
   where a `subfiles` appendix `\input`s section files by a root-relative path —
   `latexdiff`'s own `--flatten` mis-resolves these and silently drops the
   appendix.
5. **Diff** the two flattened files with `latexdiff`. Tabular-family
   environments are treated as atomic so a restructured table is shown as a
   deleted-old + added-new block instead of emitting invalid alignment code.
6. **Bibliography diff** (`lib/bibdiff.py`): the two `biber` `.bbl` files are
   compared **by citation key** after stripping order-derived fields
   (`sortinit`, `sortinithash`, `extra*`, …). This yields added / removed /
   changed reference sets that are independent of citation order. It then writes
   a **union `.bib`** (so every key cited in either version resolves) and a
   `biblatex` preamble that colours each rendered entry — **blue `[ADDED REF]`**,
   **red `[REMOVED REF]`**, **magenta `[CHANGED REF]`**. Unchanged or merely
   reordered entries are left untouched.
7. **Tint in-text citations** (`lib/colorize_cites.py`): `latexdiff` protects
   `\cite`/`\supercite` so the mark survives for the bibliography but renders
   un-coloured (and `hyperref citecolor=black` can force it black). This colours
   each protected citation **blue (added)** / **red (removed)** based on its
   surrounding `\DIFadd`/`\DIFdel` block, overriding `citecolor` locally.
8. **Assemble & compile** the diff: assets from both versions are merged
   (updated first, original-only assets overlaid so deleted figures still
   resolve), the union bibliography and preamble are installed, and `latexmk`
   builds `diff.pdf`.

---

## What the diff does and doesn't show (by design)

- **Figure / float positions differ from both inputs.** The diff is a single
  document holding *both* deleted and added text, so it is longer than either
  source and LaTeX floats settle on different pages. The figures themselves are
  correct; only placement moves. No single layout can match both inputs at once.
- **Citation changes appear in two complementary places:** the order-independent
  **bibliography markup** (`[ADDED/REMOVED/CHANGED REF]`) is the authoritative
  signal; the body-text tinting (blue/red) makes in-text changes visible.
- A changed table is highlighted at the whole-environment level (deleted old /
  added new), not cell-by-cell — the robust choice for restructured tables.
- For **non-biblatex** projects (`bibtex` / `thebibliography`), the bibliography
  colouring step is skipped automatically and `latexdiff`'s native handling
  applies; everything else works the same.

---

## Repository layout

```
.
├── run.sh                 # convenience wrapper: reads input/, writes output/
├── texdiff.sh             # the pipeline (entry point; takes two zip paths)
├── lib/
│   ├── flatten_tex.py     # recursive \input/\include/\subfile flattener
│   ├── bibdiff.py         # order-independent bibliography diff + union .bib
│   └── colorize_cites.py  # tint in-text added/removed citation marks
├── input/
│   ├── original/          # drop the ORIGINAL project zip here
│   └── updated/           # drop the UPDATED project zip here
└── output/                # generated PDFs (git-ignored)
```

### Committing an example

Input zips are git-ignored by default so unpublished work isn't published by
accident. To ship a demo, force-add it:

```bash
git add -f input/original/example-original.zip input/updated/example-updated.zip
```

---

## Troubleshooting

- **"Could not auto-detect a main .tex"** — pass `--main yourfile.tex`.
- **A version fails to compile** — the tool reports it, points to a log under
  `output/build/logs/`, and still emits any PDF that was produced. Open that log
  to see the underlying LaTeX error (usually a missing package or asset in the
  source project itself).
- **Missing LaTeX packages** — install the relevant TeX Live collection (or use
  `texlive-full`).

## License

MIT — see [`LICENSE`](LICENSE).
