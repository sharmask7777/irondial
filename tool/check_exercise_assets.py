#!/usr/bin/env python3
"""Check exercise diagram assets against provenance.csv (stdlib only).

Asserts:
- provenance.csv has the expected columns, one row per pose_key
- every non-empty `file` entry exists on disk
- every file under assets/exercises/cc/ and assets/exercises/original/
  is referenced by at least one row (shared files are referenced by
  several rows but counted once)
- licenses are in the allowed CC BY-SA set
- total size of unique referenced assets <= 2.5 MB

Rows with an empty file column are documented drops (see variant_note);
they are reported, not failures.
"""
import csv
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CSV_PATH = ROOT / "assets" / "exercises" / "provenance.csv"
ASSET_DIRS = [ROOT / "assets" / "exercises" / "cc",
              ROOT / "assets" / "exercises" / "original"]
EXPECTED_COLUMNS = ["pose_key", "asset_kind", "file", "source_url",
                    "license", "author", "variant_note"]
ALLOWED_KINDS = {"svg_pair", "single_still", "gif"}
ALLOWED_LICENSES = {"CC BY-SA 4.0", "CC BY-SA 3.0"}
MAX_BYTES = 2_500_000


def main() -> int:
    errors = []
    lines = [ln for ln in CSV_PATH.read_text().splitlines()
             if not ln.startswith("#")]
    reader = csv.DictReader(lines)
    if reader.fieldnames != EXPECTED_COLUMNS:
        errors.append(f"columns {reader.fieldnames} != {EXPECTED_COLUMNS}")
    rows = list(reader)
    if len(rows) != 28:
        errors.append(f"expected 28 pose rows, got {len(rows)}")
    seen_keys = set()
    referenced = set()
    dropped = []
    kind_counts = {}
    for row in rows:
        key = row["pose_key"]
        if key in seen_keys:
            errors.append(f"duplicate pose_key {key}")
        seen_keys.add(key)
        kind_counts[row["asset_kind"]] = kind_counts.get(row["asset_kind"], 0) + 1
        if row["asset_kind"] not in ALLOWED_KINDS:
            errors.append(f"{key}: bad asset_kind {row['asset_kind']!r}")
        if row["license"] not in ALLOWED_LICENSES:
            errors.append(f"{key}: license {row['license']!r} not allowed")
        files = [f.strip() for f in row["file"].split(";") if f.strip()]
        if not files:
            dropped.append(key)
            continue
        for rel in files:
            if not (ROOT / rel).is_file():
                errors.append(f"{key}: missing file {rel}")
            referenced.add(rel)
    on_disk = set()
    for d in ASSET_DIRS:
        for p in d.rglob("*"):
            if p.is_file():
                on_disk.add(p.relative_to(ROOT).as_posix())
    for extra in sorted(on_disk - referenced):
        errors.append(f"asset file with no provenance row: {extra}")
    total = sum((ROOT / rel).stat().st_size for rel in referenced
                if (ROOT / rel).is_file())
    print(f"rows: {len(rows)}  kinds: {kind_counts}")
    print(f"unique asset files: {len(referenced)}  total bytes: {total} "
          f"({total / 1_000_000:.3f} MB, cap {MAX_BYTES})")
    if dropped:
        print(f"documented drops (no file vendored): {dropped}")
    if total > MAX_BYTES:
        errors.append(f"total bytes {total} exceeds cap {MAX_BYTES}")
    if errors:
        print("FAIL:")
        for e in errors:
            print(f"  - {e}")
        return 1
    print("OK: provenance.csv consistent with assets on disk")
    return 0


if __name__ == "__main__":
    sys.exit(main())
