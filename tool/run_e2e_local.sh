#!/usr/bin/env bash
# IronDial local Maestro e2e runner (Task 15).
#
#   tool/run_e2e_local.sh                 Android emulator (default)
#   tool/run_e2e_local.sh .maestro/02_log_set.yaml
#                                         Android, single flow(s)
#   tool/run_e2e_local.sh --ios           iOS Simulator
#   tool/run_e2e_local.sh --ios .maestro/01_dashboard.yaml
#
# Android path:
#   1. flutter build apk --debug
#   2. boot the AVD headless (unless an emulator/device is already
#      running; an emulator started by this script is killed on
#      exit — set KEEP_EMULATOR=1 to keep it)
#   3. adb install -r the debug APK
#   4. adb shell pm clear com.irondial.irondial  (fresh seeded DB:
#      deterministic Push A hero for flows 01-06; data is disposable
#      test state on an emulator; flows 01-06 all clearState)
#   5. maestro test with flows in explicit 01,02,03,04,05,06 order (or
#      the flows named on the command line). Explicit order matters:
#      `maestro test .maestro/` runs directory flows in REVERSE
#      order (verified with Maestro 2.12.1: 03 finished Push A,
#      rotating the dashboard hero, before 01 asserted it).
#
# Default AVD: Medium_Phone_API_37.0 (system-images android-37.0
# google_apis_playstore arm64-v8a under ~/Library/Android/sdk).
# Override with ANDROID_AVD=<name>. If the AVD does not exist, this
# script does NOT invent one: cmdline-tools (avdmanager/sdkmanager)
# is not installed on the reference machine, so create it once with
# Android Studio, or install Google's commandlinetools zip into
# ~/Library/Android/sdk/cmdline-tools/latest and run:
#   avdmanager create avd -n Medium_Phone_API_37.0 \
#     -k "system-images;android-37.0;google_apis_playstore;arm64-v8a" \
#     -d pixel_6
#
# iOS path (--ios): flutter build ios --simulator --debug, boot the
# first available iPhone simulator (or $IOS_SIMULATOR_UDID),
# `xcrun simctl uninstall` + install the Runner.app (uninstall first
# wipes app data — plain `simctl install` over an existing install
# keeps the seeded DB dirty, unlike CI's fresh simulator and the
# Android path's `pm clear` above), maestro test. The simulator is
# shut down afterwards unless KEEP_SIMULATOR=1.
#
# Env overrides: FLUTTER=, ADB=, EMULATOR=, MAESTRO=, ANDROID_SDK=,
# ANDROID_AVD=, IOS_SIMULATOR_UDID=, MAESTRO_DRIVER_STARTUP_TIMEOUT=
# (iOS only; milliseconds, default 600000 — see run_ios).
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 2

MODE="android"
case "${1:-}" in
  --ios) MODE="ios"; shift ;;
  --android) MODE="android"; shift ;;
esac

FLUTTER_BIN="${FLUTTER:-}"
if [ -z "$FLUTTER_BIN" ]; then
  if [ -x "$HOME/flutter/bin/flutter" ]; then FLUTTER_BIN="$HOME/flutter/bin/flutter";
  elif command -v flutter >/dev/null 2>&1; then FLUTTER_BIN="$(command -v flutter)"; fi
fi
MAESTRO_BIN="${MAESTRO:-}"
if [ -z "$MAESTRO_BIN" ]; then
  if [ -x "$HOME/.maestro/bin/maestro" ]; then MAESTRO_BIN="$HOME/.maestro/bin/maestro";
  elif command -v maestro >/dev/null 2>&1; then MAESTRO_BIN="$(command -v maestro)"; fi
fi
ANDROID_SDK="${ANDROID_SDK:-$HOME/Library/Android/sdk}"
ADB_BIN="${ADB:-}"
if [ -z "$ADB_BIN" ]; then
  if [ -x "$ANDROID_SDK/platform-tools/adb" ]; then ADB_BIN="$ANDROID_SDK/platform-tools/adb";
  elif command -v adb >/dev/null 2>&1; then ADB_BIN="$(command -v adb)"; fi
fi
EMULATOR_BIN="${EMULATOR:-$ANDROID_SDK/emulator/emulator}"
ANDROID_AVD="${ANDROID_AVD:-Medium_Phone_API_37.0}"
[ -z "$FLUTTER_BIN" ] || [ ! -x "$FLUTTER_BIN" ] && {
  echo "run_e2e_local: cannot find flutter" >&2; exit 2; }
[ -z "$MAESTRO_BIN" ] || [ ! -x "$MAESTRO_BIN" ] && {
  echo "run_e2e_local: cannot find maestro (install: https://maestro.mobile.dev)" >&2; exit 2; }

# Default: explicit 01 -> 02 -> 03 -> 04 -> 05 -> 06 order (see
# header: a directory argument runs flows in reverse order under
# Maestro 2.12.1, which breaks 01's fresh-seed Push A assertion after
# 03 finishes it). Flows 04 (own check-in save), 05 (own how-to open
# + close), and 06 (own regimen picker override) are self-contained
# via clearState and their assertions hold whether or not 03 ran
# before them.
FLOWS="${@:-.maestro/01_dashboard.yaml .maestro/02_log_set.yaml .maestro/03_finish_history.yaml .maestro/04_tracker.yaml .maestro/05_howto.yaml .maestro/06_regimen.yaml}"
STARTED_PID=""
cleanup() {
  if [ -n "$STARTED_PID" ] && [ "${KEEP_EMULATOR:-0}" != "1" ]; then
    echo "run_e2e_local: stopping emulator started by this script (pid $STARTED_PID)"
    kill "$STARTED_PID" 2>/dev/null || true
    wait "$STARTED_PID" 2>/dev/null || true
  fi
  if [ "$MODE" = "ios" ] && [ -n "${IOS_UDID:-}" ] && [ "${KEEP_SIMULATOR:-0}" != "1" ]; then
    echo "run_e2e_local: shutting down simulator $IOS_UDID"
    xcrun simctl shutdown "$IOS_UDID" 2>/dev/null || true
  fi
}
trap cleanup EXIT

# Cold-booted API-37 emulators intermittently raise a
# "System UI isn't responding" ANR dialog that occludes the app
# from Maestro's hierarchy (verified locally 2026-12-14: all three
# flows failed behind it on a cold boot, green after tapping
# "Wait"). Dismiss it if present: dump the UI, and if a "Wait"
# button exists tap its centre. Bounded and side-effect-free when
# no dialog is showing.
dismiss_systemui_anr() {
  local attempt=0
  while [ "$attempt" -lt 5 ]; do
    "$ADB_BIN" shell uiautomator dump /sdcard/irondial-ui.xml >/dev/null 2>&1 || return 0
    local xml bounds x1 y1 x2 y2
    xml="$("$ADB_BIN" shell cat /sdcard/irondial-ui.xml 2>/dev/null)"
    case "$xml" in
      *"isn't responding"*) ;;
      *) return 0 ;;
    esac
    bounds="$(printf '%s' "$xml" | grep -o 'text="Wait"[^>]*' \
      | sed -E 's/.*bounds="\[([0-9]+),([0-9]+)\]\[([0-9]+),([0-9]+)\]".*/\1 \2 \3 \4/')"
    if [ -z "$bounds" ]; then
      return 0
    fi
    read -r x1 y1 x2 y2 <<< "$bounds"
    echo "run_e2e_local: dismissing System UI ANR dialog (tap Wait)"
    "$ADB_BIN" shell input tap $(( (x1 + x2) / 2 )) $(( (y1 + y2) / 2 ))
    sleep 2
    attempt=$((attempt + 1))
  done
}

run_android() {
  [ -z "$ADB_BIN" ] || [ ! -x "$ADB_BIN" ] && {
    echo "run_e2e_local: cannot find adb under $ANDROID_SDK/platform-tools" >&2; exit 2; }
  [ -x "$EMULATOR_BIN" ] || {
    echo "run_e2e_local: emulator binary not found at $EMULATOR_BIN" >&2; exit 2; }
  if ! "$EMULATOR_BIN" -list-avds 2>/dev/null | grep -qx "$ANDROID_AVD"; then
    echo "run_e2e_local: AVD '$ANDROID_AVD' does not exist and cmdline-tools" >&2
    echo "run_e2e_local: (avdmanager) is not installed on this machine." >&2
    echo "run_e2e_local: create it via Android Studio, or install Google's" >&2
    echo "run_e2e_local: commandlinetools zip into" >&2
    echo "run_e2e_local:   ~/Library/Android/sdk/cmdline-tools/latest" >&2
    echo "run_e2e_local: then: avdmanager create avd -n $ANDROID_AVD \\" >&2
    echo "run_e2e_local:   -k \"system-images;android-37.0;google_apis_playstore;arm64-v8a\" -d pixel_6" >&2
    exit 2
  fi

  echo "== run_e2e_local: flutter build apk --debug"
  "$FLUTTER_BIN" build apk --debug || exit 1
  APK="build/app/outputs/flutter-apk/app-debug.apk"
  [ -f "$APK" ] || { echo "run_e2e_local: APK not found at $APK" >&2; exit 1; }

  # Boot the emulator only if no device is already up.
  if ! "$ADB_BIN" devices | grep -q $'\tdevice$'; then
    echo "== run_e2e_local: booting AVD $ANDROID_AVD headless"
    "$EMULATOR_BIN" -avd "$ANDROID_AVD" -no-window -no-audio -no-boot-anim \
      -gpu swiftshader_indirect -no-snapshot-save &
    STARTED_PID=$!
  else
    echo "== run_e2e_local: a device is already connected; reusing it"
  fi

  echo "== run_e2e_local: waiting for device boot (sys.boot_completed)"
  "$ADB_BIN" wait-for-device
  local tries=0
  while [ "$tries" -lt 60 ]; do
    boot="$("$ADB_BIN" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')"
    [ "$boot" = "1" ] && break
    sleep 5; tries=$((tries + 1))
  done
  if [ "$boot" != "1" ]; then
    echo "run_e2e_local: emulator did not finish booting in ~300s" >&2; exit 1
  fi

  # Let cold-boot SystemUI settle, then clear any ANR dialog.
  sleep 10
  dismiss_systemui_anr

  echo "== run_e2e_local: installing $APK"
  "$ADB_BIN" install -r "$APK" || exit 1
  echo "== run_e2e_local: pm clear com.irondial.irondial (fresh seeded DB)"
  "$ADB_BIN" shell pm clear com.irondial.irondial || true
  dismiss_systemui_anr

  echo "== run_e2e_local: maestro test $FLOWS (Android)"
  # shellcheck disable=SC2086  # word splitting of $FLOWS is intended
  "$MAESTRO_BIN" test $FLOWS
}

run_ios() {
  command -v xcrun >/dev/null 2>&1 || {
    echo "run_e2e_local: xcrun not found (Xcode required for --ios)" >&2; exit 2; }

  echo "== run_e2e_local: flutter build ios --simulator --debug"
  "$FLUTTER_BIN" build ios --simulator --debug || exit 1
  APP="$(find build/ios/iphonesimulator -maxdepth 1 -name '*.app' | head -1)"
  [ -n "$APP" ] || { echo "run_e2e_local: no .app under build/ios/iphonesimulator" >&2; exit 1; }

  IOS_UDID="${IOS_SIMULATOR_UDID:-}"
  if [ -z "$IOS_UDID" ]; then
    IOS_UDID="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
for runtime in sorted(devices):
    for d in devices[runtime]:
        if d.get("isAvailable") and d["name"].startswith("iPhone"):
            print(d["udid"]); sys.exit(0)
sys.exit(1)
')"
  fi
  [ -n "$IOS_UDID" ] || { echo "run_e2e_local: no available iPhone simulator" >&2; exit 1; }

  echo "== run_e2e_local: booting simulator $IOS_UDID"
  xcrun simctl boot "$IOS_UDID" 2>/dev/null || true
  xcrun simctl bootstatus "$IOS_UDID" -b || exit 1
  # Uninstall first so app data is wiped (fresh seeded DB, parity
  # with Android `pm clear` and CI's fresh simulator); a plain
  # install over an existing app preserves its container/data.
  echo "== run_e2e_local: uninstalling com.irondial.irondial (fresh data)"
  xcrun simctl uninstall "$IOS_UDID" com.irondial.irondial || true
  echo "== run_e2e_local: installing $APP"
  xcrun simctl install "$IOS_UDID" "$APP" || exit 1

  # Cold GH macos runners (and cold local sims): XCUITest driver
  # install/startup can exceed Maestro's default 120000 ms (2 min)
  # readiness poll (run 49372505539 hit IOSDriverTimeoutException
  # after sim boot). Milliseconds as integer string (Long.parseLong,
  # compared to currentTimeMillis delta); 600000 = 10 min. Respect a
  # caller-set value; no retry/masking.
  export MAESTRO_DRIVER_STARTUP_TIMEOUT="${MAESTRO_DRIVER_STARTUP_TIMEOUT:-600000}"

  echo "== run_e2e_local: maestro test $FLOWS (iOS)"
  # shellcheck disable=SC2086
  "$MAESTRO_BIN" test $FLOWS
}

echo "run_e2e_local: mode=$MODE root=$ROOT flutter=$FLUTTER_BIN maestro=$MAESTRO_BIN"
echo "run_e2e_local: flows: $FLOWS"
case "$MODE" in
  android) run_android ;;
  ios) run_ios ;;
esac
rc=$?
echo "run_e2e_local: maestro exit code $rc"
exit $rc
