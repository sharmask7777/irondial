#!/usr/bin/env python3
"""Fail if hand-written Dart line coverage is below a threshold.

Parses a Flutter `lcov.info` (from `flutter test --coverage`) using only
the Python standard library. Generated FRB Dart under `lib/src/rust/` is
excluded from both numerator and denominator: codegen owns that code
and its lines are never executed by widget/unit tests, so including it
would measure the codegen version, not our test quality (Task 13).

Default threshold rationale (CONTRIBUTING.md): measured 85.12%
(2340/2749 lines at 64120e3, 2026-12-15) -> gate set at 84.0 as a
ratchet (85.52% re-measured after the final-fix changes that landed
with the ratchet). Raise it as coverage improves; never lower it to
make a regression pass without recording why.

Usage:
    flutter test --coverage
    python3 tool/check_coverage.py [--lcov PATH] [--threshold PCT]

Exit codes: 0 = at/above threshold, 1 = below threshold, 2 = bad input.
"""

import argparse
import sys

DEFAULT_THRESHOLD = 84.0
DEFAULT_EXCLUDES = ("lib/src/rust/",)


def parse_lcov(path, excludes):
    """Return (hit, found) line counts over non-excluded SF records."""
    hit = found = 0
    cur_excluded = True  # ignore stray LF/LH before the first SF
    cur_hit = cur_found = 0

    def flush():
        nonlocal hit, found
        if not cur_excluded:
            hit += cur_hit
            found += cur_found

    with open(path, encoding="utf-8") as handle:
        for raw in handle:
            line = raw.strip()
            if line.startswith("SF:"):
                flush()
                sf = line[3:].replace("\\", "/")
                cur_excluded = any(ex in sf for ex in excludes)
                cur_hit = cur_found = 0
            elif line.startswith("LF:") and not cur_excluded:
                cur_found = int(line[3:])
            elif line.startswith("LH:") and not cur_excluded:
                cur_hit = int(line[3:])
            elif line == "end_of_record":
                flush()
                cur_hit = cur_found = 0
                cur_excluded = True
    return hit, found


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--lcov", default="coverage/lcov.info",
                        help="path to lcov.info (default: coverage/lcov.info)")
    parser.add_argument("--threshold", type=float, default=DEFAULT_THRESHOLD,
                        help=f"minimum line %% required (default: {DEFAULT_THRESHOLD})")
    parser.add_argument("--exclude", action="append", default=None,
                        metavar="SUBSTR",
                        help="exclude SF paths containing SUBSTR "
                             f"(repeatable; default: {', '.join(DEFAULT_EXCLUDES)})")
    args = parser.parse_args(argv)

    excludes = tuple(args.exclude) if args.exclude else DEFAULT_EXCLUDES
    try:
        hit, found = parse_lcov(args.lcov, excludes)
    except (OSError, ValueError) as exc:
        print(f"check_coverage: cannot parse {args.lcov}: {exc}", file=sys.stderr)
        return 2
    if found == 0:
        print(f"check_coverage: no lines found in {args.lcov} "
              f"(excludes: {', '.join(excludes)})", file=sys.stderr)
        return 2

    pct = hit * 100.0 / found
    print(f"hand-written line coverage: {pct:.2f}% ({hit}/{found} lines, "
          f"excluding {', '.join(excludes)}); threshold {args.threshold:.2f}%")
    if pct < args.threshold:
        print(f"check_coverage: FAIL - {pct:.2f}% is below "
              f"{args.threshold:.2f}% threshold", file=sys.stderr)
        return 1
    print("check_coverage: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
