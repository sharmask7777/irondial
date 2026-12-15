#!/usr/bin/env python3
"""Check exercise diagram assets against provenance.csv (stdlib only).

Asserts:
- provenance.csv has the expected columns, one row per pose_key
- pose_key set == seeded exercise ids parsed from
  rust/crates/iron_core/src/seed.rs (`def("…", …)` first arguments)
- per-kind file counts: svg_pair exactly 2 files, single_still
  exactly 1, gif exactly 1 (except EMPTY_FILE_EXCEPTIONS below)
- extension<->kind sanity: svg_pair .svg/.png (the chest-supported
  row pair is PNG), single_still .jpg/.png/.svg, gif .gif/.webp
- author non-empty for every row
- every non-empty `file` entry exists on disk
- every file under assets/exercises/cc/ and assets/exercises/original/
  is referenced by at least one row (shared files are referenced by
  several rows but counted once)
- licenses are in the allowed CC BY-SA set
- total size of unique referenced assets <= 2.5 MB

Exit codes: 0 = consistent, 1 = provenance violations, 2 = missing
inputs (provenance.csv / seed.rs not found).

Empty-file rows are only allowed for EMPTY_FILE_EXCEPTIONS; they are
reported as documented drops, not failures.
"""
import csv
import re
import sys
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parent.parent
CSV_PATH = ROOT / "assets" / "exercises" / "provenance.csv"
SEED_PATH = ROOT / "rust" / "crates" / "iron_core" / "src" / "seed.rs"
ASSET_DIRS = [ROOT / "assets" / "exercises" / "cc",
              ROOT / "assets" / "exercises" / "original"]
EXPECTED_COLUMNS = ["pose_key", "asset_kind", "file", "source_url",
                    "license", "author", "variant_note"]
ALLOWED_KINDS = {"svg_pair", "single_still", "gif"}
ALLOWED_LICENSES = {"CC BY-SA 4.0", "CC BY-SA 3.0"}
MAX_BYTES = 2_500_000

# Per-kind file-count expectations (after skipping the empty-file
# exceptions below).
EXPECTED_FILE_COUNTS = {"svg_pair": 2, "single_still": 1, "gif": 1}

# Extension<->kind sanity: svg_pair rows carry an .svg start/end pair
# (the cs_db_row PNG pair is the documented exception within the kind,
# still a 2-file pair of .png), single_still carries one .jpg/.png/.svg
# still, gif carries one .gif/.webp animation.
ALLOWED_EXTENSIONS = {
    "svg_pair": {".svg", ".png"},
    "single_still": {".jpg", ".png", ".svg"},
    "gif": {".gif", ".webp"},
}

# Rows allowed an empty `file` column. dip_bar_leg_raise: the only
# freely licensed candidate (Commons Legraises.gif) shows supine floor
# leg raises, not parallel-bar raises (see variant_note in
# provenance.csv), so no file is vendored and the exercise falls back
# to the animated skeleton. Any other empty file column is a failure.
EMPTY_FILE_EXCEPTIONS = {"dip_bar_leg_raise"}


def seed_exercise_ids() -> set:
    """Parse seeded exercise ids from seed.rs `def("…", …)` calls."""
    text = SEED_PATH.read_text()
    return set(re.findall(r'def\("([^"]+)"', text))


def main() -> int:
    if not CSV_PATH.is_file():
        print(f"FAIL: provenance.csv not found at {CSV_PATH}")
        return 2
    if not SEED_PATH.is_file():
        print(f"FAIL: seed.rs not found at {SEED_PATH}")
        return 2
    seed_ids = seed_exercise_ids()
    errors = []
    lines = [ln for ln in CSV_PATH.read_text().splitlines()
             if not ln.startswith("#")]
    reader = csv.DictReader(lines)
    if reader.fieldnames != EXPECTED_COLUMNS:
        errors.append(f"columns {reader.fieldnames} != {EXPECTED_COLUMNS}")
    rows = list(reader)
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
        if not (row["author"] or "").strip():
            errors.append(f"{key}: empty author")
        files = [f.strip() for f in row["file"].split(";") if f.strip()]
        if not files:
            if key in EMPTY_FILE_EXCEPTIONS:
                dropped.append(key)
            else:
                errors.append(
                    f"{key}: empty file column (only "
                    f"{sorted(EMPTY_FILE_EXCEPTIONS)} may be empty)")
            continue
        expected_count = EXPECTED_FILE_COUNTS.get(row["asset_kind"])
        if expected_count is not None and len(files) != expected_count:
            errors.append(
                f"{key}: {row['asset_kind']} must have exactly "
                f"{expected_count} file(s), got {len(files)}: {files}")
        allowed_exts = ALLOWED_EXTENSIONS.get(row["asset_kind"])
        for rel in files:
            suffix = PurePosixPath(rel).suffix.lower()
            if allowed_exts is not None and suffix not in allowed_exts:
                errors.append(
                    f"{key}: file {rel} extension {suffix!r} not allowed "
                    f"for {row['asset_kind']} (allowed: {sorted(allowed_exts)})")
            if not (ROOT / rel).is_file():
                errors.append(f"{key}: missing file {rel}")
            referenced.add(rel)
    if seen_keys != seed_ids:
        missing = sorted(seed_ids - seen_keys)
        extra = sorted(seen_keys - seed_ids)
        if missing:
            errors.append(
                f"pose_keys missing from provenance.csv for seed ids: {missing}")
        if extra:
            errors.append(
                f"pose_keys in provenance.csv not in seed.rs: {extra}")
    on_disk = set()
    for d in ASSET_DIRS:
        for p in d.rglob("*"):
            if p.is_file():
                on_disk.add(p.relative_to(ROOT).as_posix())
    for extra in sorted(on_disk - referenced):
        errors.append(f"asset file with no provenance row: {extra}")
    total = sum((ROOT / rel).stat().st_size for rel in referenced
                if (ROOT / rel).is_file())
    print(f"rows: {len(rows)}  seed ids: {len(seed_ids)}  kinds: {kind_counts}")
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
