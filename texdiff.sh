#!/usr/bin/env bash
#
# texdiff.sh -- Produce a highlighted LaTeX diff between two Overleaf project
# zips (original vs. revised) and build three PDFs:
#
#     original.pdf   the original manuscript, compiled as-is
#     revised.pdf    the revised manuscript, compiled as-is
#     diff.pdf       latexdiff markup of every change: body text, figure
#                    captions, tables, equations, the appendix/SI, and the
#                    reference list (added/removed/changed entries flagged;
#                    pure reordering of citations is NOT flagged)
#
# The script never requires the zips to be unpacked by hand and copes with
# nested directories, subfiles-based appendices, and biblatex/biber.
#
# Usage:
#   texdiff.sh ORIGINAL.zip REVISED.zip [options]
#
# Options:
#   -o, --out DIR        Output directory (default: ./texdiff-output)
#   -m, --main NAME      Main .tex filename inside each zip (default: auto-detect)
#   -e, --engine ENG     latexmk engine: pdf|xelatex|lualatex (default: pdf)
#   -k, --keep           Keep the intermediate build directory (kept by default
#                        under DIR/build; this flag is accepted for clarity)
#       --no-originals   Skip building original.pdf / revised.pdf (diff only)
#   -h, --help           Show this help
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$SCRIPT_DIR/lib"

# ----- pretty logging -------------------------------------------------------
c_blue=$'\033[1;34m'; c_grn=$'\033[1;32m'; c_red=$'\033[1;31m'
c_yel=$'\033[1;33m'; c_rst=$'\033[0m'
log()  { printf '%s==>%s %s\n' "$c_blue" "$c_rst" "$*"; }
ok()   { printf '%s  ok%s %s\n' "$c_grn" "$c_rst" "$*"; }
warn() { printf '%swarn%s %s\n' "$c_yel" "$c_rst" "$*" >&2; }
die()  { printf '%serror%s %s\n' "$c_red" "$c_rst" "$*" >&2; exit 1; }

usage() { sed -n '2,40p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

# ----- argument parsing -----------------------------------------------------
OUT_DIR="$PWD/texdiff-output"
MAIN_NAME=""
ENGINE="pdf"
BUILD_ORIGINALS=1
POSITIONAL=()

while [ $# -gt 0 ]; do
  case "$1" in
    -o|--out)     OUT_DIR="$2"; shift 2;;
    -m|--main)    MAIN_NAME="$2"; shift 2;;
    -e|--engine)  ENGINE="$2"; shift 2;;
    -k|--keep)    shift;;
    --no-originals) BUILD_ORIGINALS=0; shift;;
    -h|--help)    usage 0;;
    --)           shift; while [ $# -gt 0 ]; do POSITIONAL+=("$1"); shift; done;;
    -*)           die "Unknown option: $1 (see --help)";;
    *)            POSITIONAL+=("$1"); shift;;
  esac
done

[ "${#POSITIONAL[@]}" -eq 2 ] || { usage 1 >&2; die "Expected exactly 2 arguments: ORIGINAL.zip REVISED.zip"; }
ORIG_ZIP="${POSITIONAL[0]}"
REV_ZIP="${POSITIONAL[1]}"

# ----- dependency checks ----------------------------------------------------
for tool in unzip latexmk latexdiff python3; do
  command -v "$tool" >/dev/null 2>&1 || die "Required tool not found on PATH: $tool"
done
[ -f "$ORIG_ZIP" ] || die "Original zip not found: $ORIG_ZIP"
[ -f "$REV_ZIP" ]  || die "Revised zip not found: $REV_ZIP"

case "$ENGINE" in
  pdf)     LMK_ENGINE=(-pdf);;
  xelatex) LMK_ENGINE=(-pdfxe);;
  lualatex)LMK_ENGINE=(-pdflua);;
  *) die "Unknown engine '$ENGINE' (use pdf|xelatex|lualatex)";;
esac

ORIG_ZIP="$(cd "$(dirname "$ORIG_ZIP")" && pwd)/$(basename "$ORIG_ZIP")"
REV_ZIP="$(cd "$(dirname "$REV_ZIP")" && pwd)/$(basename "$REV_ZIP")"

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
BUILD="$OUT_DIR/build"
rm -rf "$BUILD"
mkdir -p "$BUILD"
ORIG_DIR="$BUILD/original"
REV_DIR="$BUILD/revised"
DIFF_DIR="$BUILD/diff"
LOG_DIR="$BUILD/logs"
mkdir -p "$ORIG_DIR" "$REV_DIR" "$DIFF_DIR" "$LOG_DIR"

# ----- extraction -----------------------------------------------------------
log "Extracting archives"
unzip -q -o "$ORIG_ZIP" -d "$ORIG_DIR"
unzip -q -o "$REV_ZIP"  -d "$REV_DIR"
# Some zips wrap everything in a single top-level folder; descend into it.
collapse_single_dir() {
  local d="$1" entries
  entries=$(find "$d" -mindepth 1 -maxdepth 1 ! -name '__MACOSX' ! -name '.*')
  if [ "$(printf '%s\n' "$entries" | grep -c .)" -eq 1 ] && [ -d "$entries" ]; then
    log "  collapsing wrapper directory: $(basename "$entries")"
    shopt -s dotglob
    mv "$entries"/* "$d"/ 2>/dev/null || true
    shopt -u dotglob
    rmdir "$entries" 2>/dev/null || true
  fi
}
collapse_single_dir "$ORIG_DIR"
collapse_single_dir "$REV_DIR"
rm -rf "$ORIG_DIR/__MACOSX" "$REV_DIR/__MACOSX"
ok "Extracted to $BUILD"

# ----- main file detection --------------------------------------------------
detect_main() {
  local root="$1" candidate
  if [ -n "$MAIN_NAME" ] && [ -f "$root/$MAIN_NAME" ]; then
    echo "$root/$MAIN_NAME"; return
  fi
  # Prefer a top-level main.tex.
  if [ -f "$root/main.tex" ]; then echo "$root/main.tex"; return; fi
  # Otherwise: a .tex with \documentclass + \begin{document} that is NOT a
  # subfiles child (those start with \documentclass[...]{subfiles}).
  while IFS= read -r candidate; do
    if grep -lq '\\begin{document}' "$candidate" 2>/dev/null \
       && grep -lq '\\documentclass' "$candidate" 2>/dev/null \
       && ! grep -lq '\\documentclass\[[^]]*\]{subfiles}' "$candidate" 2>/dev/null; then
      echo "$candidate"; return
    fi
  done < <(find "$root" -name '*.tex' | sort)
  die "Could not auto-detect a main .tex in $root (use --main NAME)"
}

ORIG_MAIN="$(detect_main "$ORIG_DIR")"
REV_MAIN="$(detect_main "$REV_DIR")"
ORIG_MAIN_REL="${ORIG_MAIN#$ORIG_DIR/}"
REV_MAIN_REL="${REV_MAIN#$REV_DIR/}"
ok "Original main: $ORIG_MAIN_REL"
ok "Revised  main: $REV_MAIN_REL"

# ----- compile helper -------------------------------------------------------
compile() {
  # compile <project_dir> <main_rel.tex> <jobname> <logfile>
  local dir="$1" main_rel="$2" job="$3" logf="$4"
  ( cd "$dir" && latexmk "${LMK_ENGINE[@]}" -interaction=nonstopmode \
        -halt-on-error -file-line-error -jobname="$job" "$main_rel" ) \
        > "$logf" 2>&1
}

# ----- build original & revised --------------------------------------------
if [ "$BUILD_ORIGINALS" -eq 1 ]; then
  log "Compiling original manuscript"
  if compile "$ORIG_DIR" "$ORIG_MAIN_REL" original "$LOG_DIR/original.log"; then
    cp "$ORIG_DIR/original.pdf" "$OUT_DIR/original.pdf"; ok "original.pdf"
  else
    warn "Original failed to compile cleanly; see $LOG_DIR/original.log"
    [ -f "$ORIG_DIR/original.pdf" ] && cp "$ORIG_DIR/original.pdf" "$OUT_DIR/original.pdf"
  fi

  log "Compiling revised manuscript"
  if compile "$REV_DIR" "$REV_MAIN_REL" revised "$LOG_DIR/revised.log"; then
    cp "$REV_DIR/revised.pdf" "$OUT_DIR/revised.pdf"; ok "revised.pdf"
  else
    warn "Revised failed to compile cleanly; see $LOG_DIR/revised.log"
    [ -f "$REV_DIR/revised.pdf" ] && cp "$REV_DIR/revised.pdf" "$OUT_DIR/revised.pdf"
  fi
else
  # We still need the .bbl files for the bibliography diff -> compile quietly.
  log "Compiling (for .bbl only; PDFs skipped)"
  compile "$ORIG_DIR" "$ORIG_MAIN_REL" original "$LOG_DIR/original.log" || \
    warn "Original compile had errors (continuing for .bbl)"
  compile "$REV_DIR" "$REV_MAIN_REL" revised "$LOG_DIR/revised.log" || \
    warn "Revised compile had errors (continuing for .bbl)"
fi

# ----- flatten both projects ------------------------------------------------
log "Flattening projects to single files (expanding \\input/\\include/\\subfile)"
FLAT_ORIG="$BUILD/flat_original.tex"
FLAT_REV="$BUILD/flat_revised.tex"
python3 "$LIB/flatten_tex.py" --root "$ORIG_DIR" --main "$ORIG_MAIN" --out "$FLAT_ORIG" \
    2> "$LOG_DIR/flatten_original.log"
python3 "$LIB/flatten_tex.py" --root "$REV_DIR"  --main "$REV_MAIN"  --out "$FLAT_REV" \
    2> "$LOG_DIR/flatten_revised.log"
ok "Flattened files written"

# ----- latexdiff ------------------------------------------------------------
log "Running latexdiff"
DIFF_TEX="$BUILD/diff.tex"
# --flatten is intentionally NOT used: we pre-flattened ourselves to avoid
# latexdiff's nested-path bug with subfiles. Options chosen for robust markup:
#   --replace-context2cmd  reduce false preamble line-diffs for repeated \author
#   --config PICTUREENV=... treat tabular-family environments as atomic. Marking
#     up individual cells of a restructured table (changed \multicolumn /
#     \cmidrule layout) produces invalid alignment code ("Misplaced \omit");
#     instead a changed table is shown as a deleted old + added new block, which
#     always compiles. Math arrays are intentionally left out so equation markup
#     is preserved.
PICTUREENV='(?:picture|DIFnomarkup|tabular|tabular[*]|tabularx|longtable|tabu|supertabular|sidewaystable)'
set +e
latexdiff \
  --encoding=utf8 \
  --packages=biblatex,hyperref,amsmath,siunitx \
  --replace-context2cmd="author,affil" \
  --config "PICTUREENV=$PICTUREENV" \
  "$FLAT_ORIG" "$FLAT_REV" > "$DIFF_TEX" 2> "$LOG_DIR/latexdiff.log"
LD_RC=$?
set -e
[ "$LD_RC" -eq 0 ] || warn "latexdiff exited $LD_RC; see $LOG_DIR/latexdiff.log"
[ -s "$DIFF_TEX" ] || die "latexdiff produced no output (see $LOG_DIR/latexdiff.log)"
ok "diff.tex generated"

# ----- bibliography diff (union bib + colouring preamble) -------------------
log "Computing order-independent bibliography diff"
ORIG_BBL="$ORIG_DIR/original.bbl"
REV_BBL="$REV_DIR/revised.bbl"
# locate the .bib actually used (addbibresource target); fall back to *.bib
find_bib() { find "$1" -name '*.bib' | head -1; }
ORIG_BIB="$(find_bib "$ORIG_DIR")"
REV_BIB="$(find_bib "$REV_DIR")"
# Write the union bib to a build-level path first; it is copied into the diff
# directory AFTER asset assembly so the revised tree's .bib cannot clobber it
# (that clobber would silently drop original-only / removed references).
UNION_BIB="$BUILD/references_union.bib"
BIB_PREAMBLE="$BUILD/bibdiff_preamble.tex"

HAVE_BIBDIFF=0
if [ -f "$ORIG_BBL" ] && [ -f "$REV_BBL" ] && [ -n "$ORIG_BIB" ] && [ -n "$REV_BIB" ]; then
  python3 "$LIB/bibdiff.py" \
    --orig-bbl "$ORIG_BBL" --rev-bbl "$REV_BBL" \
    --orig-bib "$ORIG_BIB" --rev-bib "$REV_BIB" \
    --out-bib "$UNION_BIB" --out-preamble "$BIB_PREAMBLE" \
    2> "$LOG_DIR/bibdiff.log"
  cat "$LOG_DIR/bibdiff.log" >&2 || true
  HAVE_BIBDIFF=1
  ok "Bibliography diff computed"
else
  warn "Skipping bibliography colouring (missing .bbl or .bib; biblatex not used?)"
fi

# ----- assemble diff build directory ----------------------------------------
log "Assembling diff build directory (merging assets from both versions)"
# Start from the revised tree (newest figures, styles, tables), then overlay
# any original-only assets so deleted figures still resolve if referenced.
( cd "$REV_DIR" && find . -type f ! -name 'revised.*' -print0 \
    | while IFS= read -r -d '' f; do
        mkdir -p "$DIFF_DIR/$(dirname "$f")"
        cp "$f" "$DIFF_DIR/$f"
      done )
( cd "$ORIG_DIR" && find . -type f ! -name 'original.*' -print0 \
    | while IFS= read -r -d '' f; do
        if [ ! -e "$DIFF_DIR/$f" ]; then
          mkdir -p "$DIFF_DIR/$(dirname "$f")"
          cp "$f" "$DIFF_DIR/$f"
        fi
      done )

# Now overwrite the bibliography with the union bib (must happen AFTER assembly,
# otherwise the revised tree's .bib clobbers it and removed references vanish).
if [ "$HAVE_BIBDIFF" -eq 1 ] && [ -f "$UNION_BIB" ]; then
  cp "$UNION_BIB" "$DIFF_DIR/$(basename "$REV_BIB")"
  ok "Union bibliography installed as $(basename "$REV_BIB")"
fi

# Drop in the diff source + union bibliography + colouring preamble.
DIFF_MAIN="$DIFF_DIR/diff.tex"
cp "$DIFF_TEX" "$DIFF_MAIN"

if [ "$HAVE_BIBDIFF" -eq 1 ]; then
  cp "$BIB_PREAMBLE" "$DIFF_DIR/bibdiff_preamble.tex"
  # Inject \input{bibdiff_preamble} immediately before \begin{document}.
  python3 - "$DIFF_MAIN" <<'PY'
import sys, re
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
inject = '\n\\input{bibdiff_preamble}\n'
m = re.search(r'\\begin\s*\{document\}', s)
if m and '\\input{bibdiff_preamble}' not in s:
    s = s[:m.start()] + inject + s[m.start():]
    open(p, 'w', encoding='utf-8').write(s)
    print('[inject] bibdiff preamble inserted', file=sys.stderr)
else:
    print('[inject] could not insert bibdiff preamble', file=sys.stderr)
PY
fi

# Tint in-text citations: latexdiff protects \cite/\supercite in an \mbox so the
# mark renders un-coloured (and the manuscript's hyperref citecolor can force it
# black). This colours each protected citation red (removed) / blue (added) so
# in-text citation changes are visible, not just the bibliography-level markup.
python3 "$LIB/colorize_cites.py" "$DIFF_MAIN" 2> "$LOG_DIR/colorize_cites.log"
cat "$LOG_DIR/colorize_cites.log" >&2 || true

# ----- compile the diff -----------------------------------------------------
log "Compiling highlighted diff"
if compile "$DIFF_DIR" "diff.tex" diff "$LOG_DIR/diff.log"; then
  cp "$DIFF_DIR/diff.pdf" "$OUT_DIR/diff.pdf"; ok "diff.pdf"
else
  if [ -f "$DIFF_DIR/diff.pdf" ]; then
    cp "$DIFF_DIR/diff.pdf" "$OUT_DIR/diff.pdf"
    warn "diff compiled with warnings/errors but a PDF was produced; review $LOG_DIR/diff.log"
  else
    die "Diff failed to compile; inspect $LOG_DIR/diff.log and $DIFF_MAIN"
  fi
fi

# ----- summary --------------------------------------------------------------
echo
log "Done. Outputs in: $OUT_DIR"
for f in original.pdf revised.pdf diff.pdf; do
  if [ -f "$OUT_DIR/$f" ]; then
    sz=$(du -h "$OUT_DIR/$f" | cut -f1)
    printf '   %s%-14s%s %s\n' "$c_grn" "$f" "$c_rst" "$sz"
  fi
done
echo "   build/ + logs/ retained under $BUILD"
