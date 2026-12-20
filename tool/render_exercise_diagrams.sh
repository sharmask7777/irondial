#!/usr/bin/env bash
# Render every exercise diagram referenced by assets/exercises/provenance.csv
# into inspectable images for the multimodal audit.
#
#   tool/render_exercise_diagrams.sh <outdir>
#
# SVGs are rasterised with qlmanage at 512 px (macOS Quick Look); rasters
# (png/jpg/gif/webp) are copied as-is. Each unique referenced file is rendered
# once (shared files keep their first-seen pose key). Writes
# <outdir>/manifest.tsv with `pose_key<TAB>source_file<TAB>render_path`.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CSV="$ROOT/assets/exercises/provenance.csv"

if [ $# -ne 1 ]; then
  echo "usage: $0 <outdir>" >&2
  exit 2
fi
OUT="$1"
mkdir -p "$OUT"
MANIFEST="$OUT/manifest.tsv"
: >"$MANIFEST"

# Emit `pose_key;file` for every non-empty file entry, skipping `#` comment
# lines. Dedupe by file path, preserving first-seen order.
PAIRS="$(python3 - "$CSV" <<'PY'
import csv
import sys

lines = [
    line
    for line in open(sys.argv[1], encoding="utf-8").read().splitlines()
    if not line.startswith("#")
]
seen = set()
for row in csv.DictReader(lines):
    key = row["pose_key"]
    for rel in (f.strip() for f in row["file"].split(";")):
        if not rel or rel in seen:
            continue
        seen.add(rel)
        print(f"{key};{rel}")
PY
)"

count=0
while IFS=';' read -r key rel; do
  [ -n "$rel" ] || continue
  lower="$(printf '%s' "$rel" | tr '[:upper:]' '[:lower:]')"
  case "$lower" in
    *.svg)
      qlmanage -t -s 512 -o "$OUT" "$ROOT/$rel" >/dev/null 2>&1 || true
      render="$OUT/$(basename "$rel").png"
      if [ ! -f "$render" ]; then
        echo "FAIL: qlmanage produced no render for $rel" >&2
        exit 1
      fi
      ;;
    *.png | *.jpg | *.jpeg | *.gif | *.webp)
      render="$OUT/$(basename "$rel")"
      cp "$ROOT/$rel" "$render"
      ;;
    *)
      echo "FAIL: unsupported asset extension: $rel" >&2
      exit 1
      ;;
  esac
  printf '%s\t%s\t%s\n' "$key" "$rel" "$render" >>"$MANIFEST"
  count=$((count + 1))
done <<<"$PAIRS"

echo "rendered $count files into $OUT (manifest: $MANIFEST)"
