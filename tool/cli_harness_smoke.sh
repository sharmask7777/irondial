#!/usr/bin/env bash
# Smoke test for the CLI-Anything-pattern harness (Task 14, ADAPT):
# runs the iron_core example over a fresh temp DB and asserts the
# stable summary lines + exported artifacts. The example itself is
# the "agent-driveable CLI" surface; this script is its subprocess
# verification (mirroring CLI-Anything's CLI subprocess test layer).
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CARGO_BIN="${CARGO:-}"
if [ -z "$CARGO_BIN" ]; then
  if command -v cargo >/dev/null 2>&1; then CARGO_BIN="$(command -v cargo)";
  elif [ -x "$HOME/.cargo/bin/cargo" ]; then CARGO_BIN="$HOME/.cargo/bin/cargo"; fi
fi
if [ -z "$CARGO_BIN" ]; then
  echo "cli_harness_smoke: cannot find cargo" >&2
  exit 2
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/irondial-cli-harness.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT
DB_PATH="$TMP_DIR/irondial.db"

OUT="$("$CARGO_BIN" run --quiet --manifest-path "$ROOT/rust/Cargo.toml" \
  -p iron_core --example cli_harness -- "$DB_PATH")"
echo "$OUT"

fail() {
  echo "cli_harness_smoke: FAIL: $1" >&2
  exit 1
}

check_contains() {
  case "$OUT" in
    *"$1"*) ;;
    *) fail "stdout missing '$1'" ;;
  esac
}

check_contains "irondial-cli-harness: ok"
check_contains "template=push_a title=Push A"
check_contains "session=cli-harness-session sets=2"
check_contains "total_volume_lbs=450"
check_contains "fatigue=3"
check_contains "backup_schema_version=2"

# Exported artifacts next to the DB.
[ -f "$DB_PATH.backup.json" ] || fail "backup JSON not written"
[ -f "$DB_PATH.sets.csv" ] || fail "CSV not written"

# JSON backup: parseable, right schema, contains our session + sets.
python3 - "$DB_PATH.backup.json" <<'PY'
import json, sys
with open(sys.argv[1]) as fh:
    backup = json.load(fh)
assert backup["schema_version"] == 2, backup["schema_version"]
sessions = backup["sessions"]
assert len(sessions) == 1, sessions
assert sessions[0]["session"]["id"] == "cli-harness-session"
assert sessions[0]["session"]["perceived_fatigue"] == 3
assert len(sessions[0]["sets"]) == 2
assert all(s["exercise_id"] == "flat_db_press" for s in sessions[0]["sets"])
print("cli_harness_smoke: backup JSON ok")
PY

# CSV: spec header + exactly two flat_db_press rows.
HEADER="session_id,started_at,ended_at,template_id,exercise_id,swapped_from_id,exercise_order,set_number,weight_lbs,reps,rir,is_warmup,completed_at,is_deload,is_express,perceived_fatigue"
[ "$(head -n 1 "$DB_PATH.sets.csv")" = "$HEADER" ] || fail "CSV header mismatch"
[ "$(wc -l < "$DB_PATH.sets.csv" | tr -d ' ')" = "3" ] || fail "CSV must have header + 2 rows"
grep -q "cli-harness-session" "$DB_PATH.sets.csv" || fail "CSV missing session id"
grep -q "flat_db_press" "$DB_PATH.sets.csv" || fail "CSV missing exercise id"

echo "cli_harness_smoke: PASS"
