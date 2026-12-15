#!/usr/bin/env bash
# IronDial quality gates (Task 13). Used by .githooks/pre-push (fast
# mode) and CI (.github/workflows/ci.yml, Task 15 adds the workflow).
#
#   tool/check_all.sh            fast gates: rustfmt check, clippy
#                                -D warnings, flutter analyze, scoped
#                                dart format check, cargo test,
#                                flutter test (unit/widget)
#   tool/check_all.sh --full     fast gates + exercise asset check
#                                + coverage gates
#   tool/check_all.sh --coverage coverage gates only
#
# Thresholds (see CONTRIBUTING.md for rationale):
#   Rust hand-written line coverage  92.44% -> gate 90 (--fail-under-lines)
#   Dart hand-written line coverage  85.12% at 64120e3 -> gate 84.0
#     (tool/check_coverage.py; 85.52% re-measured after the final-fix
#     stale-apply changes, 2026-12-15)
# Generated code is excluded from both denominators (frb_generated.rs,
# lib/src/rust/**).
set -u

RUST_COV_MIN="${RUST_COV_MIN:-90}"
DART_COV_MIN="${DART_COV_MIN:-84.0}"
FLUTTER_COV_MIN="${FLUTTER_COV_MIN:-$DART_COV_MIN}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 2

MODE="fast"
case "${1:-}" in
  "") MODE="fast" ;;
  --full) MODE="full" ;;
  --coverage) MODE="coverage" ;;
  *) echo "unknown argument: $1 (expected none, --full, or --coverage)" >&2; exit 2 ;;
esac
if [ $# -gt 1 ]; then
  echo "check_all.sh takes at most one argument" >&2; exit 2
fi

# --- tool resolution -------------------------------------------------
CARGO_BIN="${CARGO:-}"
if [ -z "$CARGO_BIN" ]; then
  if command -v cargo >/dev/null 2>&1; then CARGO_BIN="$(command -v cargo)";
  elif [ -x "$HOME/.cargo/bin/cargo" ]; then CARGO_BIN="$HOME/.cargo/bin/cargo"; fi
fi
FLUTTER_BIN="${FLUTTER:-}"
if [ -z "$FLUTTER_BIN" ]; then
  if [ -x "$HOME/flutter/bin/flutter" ]; then FLUTTER_BIN="$HOME/flutter/bin/flutter";
  elif command -v flutter >/dev/null 2>&1; then FLUTTER_BIN="$(command -v flutter)"; fi
fi
DART_BIN="${DART:-}"
if [ -z "$DART_BIN" ] && [ -n "$FLUTTER_BIN" ] && [ -x "$(dirname "$FLUTTER_BIN")/dart" ]; then
  DART_BIN="$(dirname "$FLUTTER_BIN")/dart"
elif [ -z "$DART_BIN" ] && command -v dart >/dev/null 2>&1; then
  DART_BIN="$(command -v dart)"
fi
for tool in "$CARGO_BIN" "$FLUTTER_BIN" "$DART_BIN"; do
  if [ -z "$tool" ] || [ ! -x "$tool" ]; then
    echo "check_all: cannot find cargo/flutter/dart (cargo='$CARGO_BIN' flutter='$FLUTTER_BIN' dart='$DART_BIN')" >&2
    echo "hint: export PATH=\"\$HOME/flutter/bin:\$HOME/.cargo/bin:\$PATH\"" >&2
    exit 2
  fi
done

# Hand-written Dart scopes for the format gate. Generated
# lib/src/rust/** is excluded (codegen owns its formatting; the SDK
# formatter reflows it and regen would undo hand formatting anyway).
DART_FMT_PATHS="lib/app lib/features lib/widgets lib/core lib/providers lib/main.dart test"

step() {
  local name="$1"; shift
  echo ""
  echo "== check_all: $name"
  echo "   $*"
  if ! "$@"; then
    echo ""
    echo "check_all: FAILED at step '$name' (mode: $MODE)" >&2
    exit 1
  fi
}

fast_gates() {
  step "rustfmt check" \
    "$CARGO_BIN" fmt --all --manifest-path rust/Cargo.toml --check
  step "clippy -D warnings (pedantic warn + complexity deny in workspace lints)" \
    "$CARGO_BIN" clippy --workspace --all-targets --manifest-path rust/Cargo.toml -- -D warnings
  step "flutter analyze" \
    "$FLUTTER_BIN" analyze
  step "dart format check (hand-written scopes only)" \
    "$DART_BIN" format --set-exit-if-changed --output=none $DART_FMT_PATHS
  step "cargo test --workspace" \
    "$CARGO_BIN" test --workspace --manifest-path rust/Cargo.toml
  step "flutter test (unit/widget)" \
    "$FLUTTER_BIN" test
}

asset_gates() {
  step "exercise asset provenance check (tool/check_exercise_assets.py)" \
    python3 tool/check_exercise_assets.py
}

coverage_gates() {
  if ! "$CARGO_BIN" llvm-cov --version >/dev/null 2>&1; then
    echo "check_all: cargo-llvm-cov not found; install with:" >&2
    echo "   cargo install cargo-llvm-cov" >&2
    exit 2
  fi
  echo ""
  echo "== check_all: Rust line coverage (cargo llvm-cov, gate ${RUST_COV_MIN}%)"
  if ! (cd rust && "$CARGO_BIN" llvm-cov --workspace \
        --ignore-filename-regex 'frb_generated\.rs' \
        --fail-under-lines "$RUST_COV_MIN" --summary-only); then
    echo "check_all: FAILED at Rust coverage gate" >&2
    exit 1
  fi
  step "flutter test --coverage" \
    "$FLUTTER_BIN" test --coverage
  step "Dart line coverage gate (tool/check_coverage.py, gate ${FLUTTER_COV_MIN}%)" \
    python3 tool/check_coverage.py --lcov coverage/lcov.info --threshold "$FLUTTER_COV_MIN"
}

echo "check_all: mode=$MODE root=$ROOT"
echo "check_all: cargo=$CARGO_BIN"
echo "check_all: flutter=$FLUTTER_BIN dart=$DART_BIN"

case "$MODE" in
  fast) fast_gates ;;
  full) fast_gates; asset_gates; coverage_gates ;;
  coverage) coverage_gates ;;
esac

echo ""
echo "check_all: PASS (mode: $MODE)"
