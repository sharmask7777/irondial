#!/usr/bin/env bash
# IronDial codegen drift check (Task 15): regenerate the FRB bridge
# (flutter_rust_bridge_codegen 2.13.0) + freezed Dart, re-apply the
# documented Dart 3.14 `required final` patch (README "Regenerating
# bridge code"), then fail if any generated path differs from HEAD.
#
# Paths checked (git diff --exit-code + untracked):
#   lib/src/rust/
#   rust/crates/iron_bridge/src/frb_generated.rs
#
# Run locally:  tool/check_codegen.sh
# CI:           the `codegen` job in .github/workflows/ci.yml.
#
# Env overrides: FLUTTER=, CARGO=, FRB_CODEGEN= (like check_all.sh).
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 2

FRB_CODEGEN_BIN="${FRB_CODEGEN:-}"
if [ -z "$FRB_CODEGEN_BIN" ]; then
  if command -v flutter_rust_bridge_codegen >/dev/null 2>&1; then
    FRB_CODEGEN_BIN="$(command -v flutter_rust_bridge_codegen)"
  elif [ -x "$HOME/.cargo/bin/flutter_rust_bridge_codegen" ]; then
    FRB_CODEGEN_BIN="$HOME/.cargo/bin/flutter_rust_bridge_codegen"
  fi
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
for tool in "$FRB_CODEGEN_BIN" "$FLUTTER_BIN" "$DART_BIN"; do
  if [ -z "$tool" ] || [ ! -x "$tool" ]; then
    echo "check_codegen: cannot find flutter_rust_bridge_codegen/flutter/dart" >&2
    echo "hint: cargo install flutter_rust_bridge_codegen --version 2.13.0 --locked" >&2
    echo "      export PATH=\"\$HOME/flutter/bin:\$HOME/.cargo/bin:\$PATH\"" >&2
    exit 2
  fi
done

EXPECTED_VERSION="2.13.0"
actual_version="$($FRB_CODEGEN_BIN --version 2>/dev/null | tr -d '\r' | awk '{print $NF}')"
if [ "$actual_version" != "$EXPECTED_VERSION" ]; then
  echo "check_codegen: flutter_rust_bridge_codegen version mismatch: got '$actual_version', want '$EXPECTED_VERSION'" >&2
  echo "hint: cargo install flutter_rust_bridge_codegen --version $EXPECTED_VERSION --locked" >&2
  exit 2
fi

echo "check_codegen: codegen=$FRB_CODEGEN_BIN (version $actual_version)"
echo "check_codegen: flutter=$FLUTTER_BIN dart=$DART_BIN root=$ROOT"

# The codegen binary shells out to a bare `flutter` on PATH (its own
# toolchain probe) — put the resolved flutter/cargo bin dirs first so
# the script works without a pre-exported PATH, like check_all.sh.
PATH="$(dirname "$FLUTTER_BIN"):$(dirname "$FRB_CODEGEN_BIN"):$PATH"
export PATH

step() {
  local name="$1"; shift
  echo ""
  echo "== check_codegen: $name"
  echo "   $*"
  if ! "$@"; then
    echo ""
    echo "check_codegen: FAILED at step '$name'" >&2
    exit 1
  fi
}

step "flutter pub get" "$FLUTTER_BIN" pub get
step "flutter_rust_bridge_codegen $EXPECTED_VERSION generate" \
  "$FRB_CODEGEN_BIN" generate
step "build_runner build (freezed)" \
  "$DART_BIN" run build_runner build --delete-conflicting-outputs

# README freezed patch: freezed 2.5.8 emits
# `({required final String message})` in the four BridgeError_*
# factories in lib/src/rust/api.freezed.dart, which Dart 3.14 rejects.
# perl -pi is portable across macOS (BSD sed) and Linux (GNU sed).
step "re-apply README freezed 'required final' patch" \
  perl -pi -e 's/\Q({required final String message})\E/({required String message})/g' \
  lib/src/rust/api.freezed.dart

GENERATED_PATHS="lib/src/rust rust/crates/iron_bridge/src/frb_generated.rs"

echo ""
echo "== check_codegen: git diff --exit-code on generated paths"
# shellcheck disable=SC2086  # word splitting of GENERATED_PATHS is intended
if ! git diff --exit-code -- $GENERATED_PATHS; then
  echo "check_codegen: FAILED - generated code differs from HEAD (see diff above)" >&2
  echo "check_codegen: if the change is intended, commit the regenerated files." >&2
  exit 1
fi
# shellcheck disable=SC2086
untracked="$(git ls-files --others --exclude-standard -- $GENERATED_PATHS)"
if [ -n "$untracked" ]; then
  echo "check_codegen: FAILED - untracked generated files:" >&2
  echo "$untracked" >&2
  exit 1
fi

echo ""
echo "check_codegen: PASS (generated code matches HEAD)"
