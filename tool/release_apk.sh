#!/usr/bin/env bash
# Generate/use the IronDial release keystore and check APK signatures.
#
#   tool/release_apk.sh setup [--keystore PATH] [--force]
#       Generate the release keystore (default:
#       "$HOME/.irondial-signing/irondial-release.jks"), write
#       android/key.properties (gitignored) and print the values for the
#       GitHub Actions secrets. Refuses to overwrite an existing keystore
#       without --force (it is the app's long-term identity: back it up).
#
#   tool/release_apk.sh build [--build-number N]
#       flutter build apk --release (optionally with --build-number N),
#       then verify the resulting APK.
#
#   tool/release_apk.sh verify <apk>
#       Exit 0 only if the APK exists, apksigner verify passes and the
#       signer DN is not the Android debug certificate.
#
# The keystore and android/key.properties are never committed.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEFAULT_KEYSTORE="$HOME/.irondial-signing/irondial-release.jks"
KEY_PROPERTIES="$ROOT/android/key.properties"
KEY_ALIAS="irondial"
RELEASE_APK="$ROOT/build/app/outputs/flutter-apk/app-release.apk"

if [[ -z "${FLUTTER:-}" ]]; then
    if [[ -x "$HOME/flutter/bin/flutter" ]]; then
        FLUTTER="$HOME/flutter/bin/flutter"
    else
        FLUTTER="flutter"
    fi
fi

usage() {
    cat <<'EOF'
Usage: tool/release_apk.sh <command> [options]

Commands:
  setup [--keystore PATH] [--force]
      Generate the release keystore and android/key.properties, then print
      the GitHub Actions secret values. Default keystore:
      $HOME/.irondial-signing/irondial-release.jks
      --force overwrites an existing keystore (dangerous: it changes the
      app identity and forces the uninstall/backup migration).

  build [--build-number N]
      Build the release APK (optionally --build-number N) and verify it.

  verify <apk>
      Check that <apk> exists, its signature is valid and it is not
      signed with the Android debug certificate.
EOF
}

resolve_apksigner() {
    if [[ -n "${APKSIGNER:-}" ]]; then
        if [[ -x "$APKSIGNER" ]]; then
            printf '%s\n' "$APKSIGNER"
            return 0
        fi
        echo "error: APKSIGNER is set but not executable: $APKSIGNER" >&2
        return 1
    fi
    local sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
    local versions latest
    versions="$(ls -1 "$sdk/build-tools" 2>/dev/null || true)"
    if [[ -z "$versions" ]]; then
        echo "error: apksigner not found: no build-tools under $sdk (set APKSIGNER or ANDROID_HOME)" >&2
        return 1
    fi
    # sort -V is GNU-only; BSD sort on macOS falls back to plain sort.
    if ! latest="$(printf '%s\n' "$versions" | sort -V 2>/dev/null | tail -1)" || [[ -z "$latest" ]]; then
        latest="$(printf '%s\n' "$versions" | sort | tail -1)"
    fi
    if [[ ! -x "$sdk/build-tools/$latest/apksigner" ]]; then
        echo "error: apksigner not found under $sdk/build-tools/$latest" >&2
        return 1
    fi
    printf '%s\n' "$sdk/build-tools/$latest/apksigner"
}

verify() {
    if [[ $# -ne 1 ]]; then
        echo "error: verify needs exactly one APK path" >&2
        usage >&2
        return 2
    fi
    local apk="$1"
    if [[ ! -f "$apk" ]]; then
        echo "error: APK not found: $apk" >&2
        return 1
    fi
    local apksigner certs
    apksigner="$(resolve_apksigner)" || return 1
    if ! certs="$("$apksigner" verify --print-certs "$apk" 2>/dev/null)"; then
        echo "error: signature check failed for $apk" >&2
        return 1
    fi
    if grep -q "CN=Android Debug" <<<"$certs"; then
        echo "error: $apk is debug-signed (CN=Android Debug): updates will not install over a release-signed app" >&2
        return 1
    fi
    echo "OK: $apk is signed and is not the Android debug certificate"
    grep "certificate DN" <<<"$certs" || true
}

generate_password() {
    if command -v openssl >/dev/null 2>&1; then
        openssl rand -hex 16
    else
        uuidgen | tr -d '-' | cut -c1-24
    fi
}

setup() {
    local keystore="$DEFAULT_KEYSTORE" force=0
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --keystore)
                keystore="${2:-}"
                if [[ -z "$keystore" ]]; then
                    echo "error: --keystore needs a path" >&2
                    return 2
                fi
                shift 2
                ;;
            --force) force=1; shift ;;
            *)
                echo "error: unknown setup option: $1" >&2
                usage >&2
                return 2
                ;;
        esac
    done
    if [[ -f "$keystore" && "$force" -ne 1 ]]; then
        echo "error: keystore already exists: $keystore (use --force to overwrite; this changes the app identity)" >&2
        return 1
    fi
    local pass="${ANDROID_KEYSTORE_PASSWORD:-$(generate_password)}"
    mkdir -p "$(dirname "$keystore")"
    chmod 700 "$(dirname "$keystore")"
    if [[ "$force" -eq 1 ]]; then
        rm -f "$keystore"
    fi
    keytool -genkeypair -v -keystore "$keystore" -alias "$KEY_ALIAS" \
        -keyalg RSA -keysize 2048 -validity 10000 -dname CN=IronDial \
        -storepass "$pass" -keypass "$pass"
    chmod 600 "$keystore"
    cat > "$KEY_PROPERTIES" <<EOF
storeFile=$keystore
storePassword=$pass
keyAlias=$KEY_ALIAS
keyPassword=$pass
EOF
    chmod 600 "$KEY_PROPERTIES"
    echo
    echo "Wrote $KEY_PROPERTIES (gitignored) for $keystore"
    echo "BACK UP the keystore and password: losing them forces the uninstall/backup migration."
    echo
    echo "Set these GitHub Actions secrets:"
    echo "ANDROID_KEYSTORE_BASE64=$(base64 < "$keystore" | tr -d '\n')"
    echo "ANDROID_KEYSTORE_PASSWORD=$pass"
    echo "ANDROID_KEY_ALIAS=$KEY_ALIAS"
    echo "ANDROID_KEY_PASSWORD=$pass"
}

build() {
    local build_number=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --build-number)
                build_number="${2:-}"
                if [[ -z "$build_number" ]]; then
                    echo "error: --build-number needs a value" >&2
                    return 2
                fi
                shift 2
                ;;
            *)
                echo "error: unknown build option: $1" >&2
                usage >&2
                return 2
                ;;
        esac
    done
    local args=(build apk --release)
    if [[ -n "$build_number" ]]; then
        args+=("--build-number=$build_number")
    fi
    (cd "$ROOT" && "$FLUTTER" "${args[@]}")
    verify "$RELEASE_APK"
}

case "${1:-}" in
    setup) shift; setup "$@" ;;
    build) shift; build "$@" ;;
    verify) shift; verify "$@" ;;
    -h|--help|help) usage ;;
    *)
        if [[ -n "${1:-}" ]]; then
            echo "error: unknown command: $1" >&2
        fi
        usage >&2
        exit 2
        ;;
esac
