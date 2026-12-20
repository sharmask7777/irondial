#!/usr/bin/env bash
# Render every exercise diagram referenced by assets/exercises/provenance.csv
# into inspectable images for the multimodal audit.
#
#   tool/render_exercise_diagrams.sh <outdir>
#
# Local macOS audit tool (not run by CI): SVGs are rasterised with
# qlmanage at 512 px (macOS Quick Look); rasters (png/jpg/gif/webp) are
# copied as-is. Each unique referenced file is rendered once, but the
# manifest keeps one line per (pose_key, file) pair so a shared file is
# still listed for every pose key that references it. Writes
# <outdir>/manifest.tsv with `pose_key<TAB>source_file<TAB>render_path`.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CSV="$ROOT/assets/exercises/provenance.csv"

if [ $# -ne 1 ]; then
  echo "usage: $0 <outdir>" >&2
  exit 2
fi
if ! command -v qlmanage >/dev/null 2>&1; then
  echo "FAIL: qlmanage not found — this is a macOS-only local audit tool (Quick Look rasterises the SVGs)." >&2
  exit 2
fi
OUT="$1"
mkdir -p "$OUT"
MANIFEST="$OUT/manifest.tsv"
: >"$MANIFEST"

# Emit `pose_key;file` for every non-empty file entry, skipping `#`
# comment lines. No dedupe here: shared files keep one line per pose key.
PAIRS="$(python3 - "$CSV" <<'PY'
import csv
import sys

lines = [
    line
    for line in open(sys.argv[1], encoding="utf-8").read().splitlines()
    if not line.startswith("#")
]
for row in csv.DictReader(lines):
    key = row["pose_key"]
    for rel in (f.strip() for f in row["file"].split(";")):
        if rel:
            print(f"{key};{rel}")
PY
)"

# Bash 3.2 (macOS default): track rendered files in a newline-delimited
# string instead of an associative array.
rendered=$'\n'
unique=0
lines=0
while IFS=';' read -r key rel; do
  [ -n "$rel" ] || continue
  lines=$((lines + 1))
  lower="$(printf '%s' "$rel" | tr '[:upper:]' '[:lower:]')"
  case "$lower" in
    *.svg)
      render="$OUT/$(basename "$rel").png"
      if [[ "$rendered" != *$'\n'"$rel"$'\n'* ]]; then
        # Delete the target first: qlmanage can fail silently and a
        # stale render from an earlier run must not be mistaken for
        # a fresh one.
        rm -f "$render"
        qlmanage -t -s 512 -o "$OUT" "$ROOT/$rel" >/dev/null 2>&1 || true
        if [ ! -f "$render" ]; then
          echo "FAIL: qlmanage produced no render for $rel" >&2
          exit 1
        fi
        rendered+="$rel"$'\n'
        unique=$((unique + 1))
      fi
      ;;
    *.png | *.jpg | *.jpeg | *.gif | *.webp)
      render="$OUT/$(basename "$rel")"
      if [[ "$rendered" != *$'\n'"$rel"$'\n'* ]]; then
        cp "$ROOT/$rel" "$render"
        rendered+="$rel"$'\n'
        unique=$((unique + 1))
      fi
      ;;
    *)
      echo "FAIL: unsupported asset extension: $rel" >&2
      exit 1
      ;;
  esac
  printf '%s\t%s\t%s\n' "$key" "$rel" "$render" >>"$MANIFEST"
done <<<"$PAIRS"

echo "rendered $unique unique files ($lines manifest lines) into $OUT (manifest: $MANIFEST)"
