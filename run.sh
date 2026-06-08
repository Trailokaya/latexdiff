#!/usr/bin/env bash
#
# run.sh -- convenience wrapper around texdiff.sh.
#
# Drop the ORIGINAL project zip into  input/original/
# and the UPDATED/revised project zip into  input/updated/
# then just run:
#
#     ./run.sh
#
# The three PDFs (original.pdf, revised.pdf, diff.pdf) land in output/.
# Any extra flags are forwarded to texdiff.sh, e.g.:  ./run.sh --engine xelatex
#
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

pick_zip() {
  local dir="$1" label="$2" zips
  zips=$(find "$dir" -maxdepth 1 -type f -name '*.zip' | sort)
  local n; n=$(printf '%s\n' "$zips" | grep -c . || true)
  if [ "$n" -eq 0 ]; then
    echo "ERROR: no .zip found in $dir — put the $label project zip there." >&2
    exit 1
  fi
  if [ "$n" -gt 1 ]; then
    echo "ERROR: multiple .zip files in $dir — keep only the $label zip:" >&2
    printf '   %s\n' $zips >&2
    exit 1
  fi
  printf '%s' "$zips"
}

ORIG="$(pick_zip "$HERE/input/original" original)"
UPD="$(pick_zip "$HERE/input/updated" updated)"

echo "Original : $ORIG"
echo "Updated  : $UPD"
echo

exec "$HERE/texdiff.sh" "$ORIG" "$UPD" -o "$HERE/output" "$@"
