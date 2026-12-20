#!/usr/bin/env bash
# Generate/use the IronDial release keystore and check APK signatures.
#
#   tool/release_apk.sh setup [--keystore PATH] [--force] [--print-secrets]
#       Generate the release keystore (default:
#       "$HOME/.irondial-signing/irondial-release.jks"), write
#       android/key.properties (gitignored) and the GitHub Actions secret
#       values to "$HOME/.irondial-signing/ci-secrets.env" (mode 600).
#       --print-secrets also prints them to stdout. Refuses to overwrite
#       an existing keystore without --force (it is the app's long-term
#       identity: back it up).
#
#   tool/release_apk.sh build --build-number N
#       flutter build apk --release --build-number N, then verify the
#       resulting APK. --build-number is required: reusing pubspec's
#       versionCode invites INSTALL_FAILED_VERSION_DOWNGRADE.
#
#   tool/release_apk.sh verify <apk>
#       Exit 0 only if the APK exists, contains
#       lib/arm64-v8a/libiron_bridge.so, apksigner verify passes, the
#       signer is not the Android debug certificate and its identity is
#       the IronDial release certificate (CN=IronDial, or the SHA-256
#       digest pinned in IRONDIAL_CERT_SHA256).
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
  setup [--keystore PATH] [--force] [--print-secrets]
      Generate the release keystore and android/key.properties, then write
      the GitHub Actions secret values to
      $HOME/.irondial-signing/ci-secrets.env (mode 600; --print-secrets
      also prints them). Default keystore:
      $HOME/.irondial-signing/irondial-release.jks
      --force overwrites an existing keystore (dangerous: it changes the
      app identity and forces the uninstall/backup migration).

  build --build-number N
      Build the release APK with versionCode N and verify it. N is
      required: versionCode 1 from pubspec.yaml would be rejected as a
      downgrade over an installed build.

  verify <apk>
      Check that <apk> exists, contains the arm64 bridge library, its
      signature is valid and it is signed by the IronDial release
      certificate (not the Android debug one).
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
    local listing
    if ! listing="$(unzip -l "$apk" 2>/dev/null)"; then
        echo "error: cannot list $apk (is unzip installed?)" >&2
        return 1
    fi
    if ! grep -qE 'lib/arm64-v8a/libiron_bridge\.so' <<<"$listing"; then
        echo "error: $apk does not contain lib/arm64-v8a/libiron_bridge.so" >&2
        return 1
    fi
    local apksigner certs errfile dn sha expected_sha
    apksigner="$(resolve_apksigner)" || return 1
    errfile="$(mktemp "${TMPDIR:-/tmp}/release_apk.XXXXXX")"
    if ! certs="$("$apksigner" verify --print-certs "$apk" 2>"$errfile")"; then
        echo "error: signature check failed for $apk" >&2
        cat "$errfile" >&2
        rm -f "$errfile"
        return 1
    fi
    rm -f "$errfile"
    dn="$(grep -m1 'certificate DN:' <<<"$certs" | sed 's/^.*certificate DN: *//' || true)"
    sha="$(grep -m1 'certificate SHA-256 digest:' <<<"$certs" |
        sed 's/^.*certificate SHA-256 digest: *//' | tr -d ':' | tr 'A-F' 'a-f' || true)"
    if grep -q "CN=Android Debug" <<<"$certs"; then
        echo "error: $apk is debug-signed (CN=Android Debug): updates will not install over a release-signed app" >&2
        return 1
    fi
    expected_sha="${IRONDIAL_CERT_SHA256:-}"
    expected_sha="$(tr -d ':' <<<"$expected_sha" | tr 'A-F' 'a-f')"
    if [[ -n "$expected_sha" ]]; then
        if [[ "$sha" != "$expected_sha" ]]; then
            echo "error: $apk is signed by an unexpected certificate" >&2
            echo "  expected SHA-256: $expected_sha" >&2
            echo "  actual SHA-256:   ${sha:-<none>}" >&2
            return 1
        fi
    elif [[ "$dn" != *"CN=IronDial"* ]]; then
        echo "error: $apk is not signed by the IronDial release certificate (DN: ${dn:-<none>})" >&2
        echo "  expected CN=IronDial; set IRONDIAL_CERT_SHA256 to pin another certificate" >&2
        return 1
    fi
    echo "OK: $apk contains lib/arm64-v8a/libiron_bridge.so and is signed by the IronDial release certificate"
    echo "  DN: ${dn:-<none>}"
    if [[ -n "$sha" ]]; then
        echo "  SHA-256: $sha"
    fi
}

generate_password() {
    if command -v openssl >/dev/null 2>&1; then
        openssl rand -hex 16
    else
        uuidgen | tr -d '-' | cut -c1-24
    fi
}

setup() {
    local keystore="$DEFAULT_KEYSTORE" force=0 print_secrets=0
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
            --keystore=*)
                keystore="${1#*=}"
                if [[ -z "$keystore" ]]; then
                    echo "error: --keystore needs a path" >&2
                    return 2
                fi
                shift
                ;;
            --force) force=1; shift ;;
            --print-secrets) print_secrets=1; shift ;;
            *)
                echo "error: unknown setup option: $1" >&2
                usage >&2
                return 2
                ;;
        esac
    done
    # Only tighten a directory this script creates: chmodding an existing
    # one is surprising for a relative path ("." = repo root) and can fail
    # outright (/tmp).
    local dir
    dir="$(dirname "$keystore")"
    if [[ ! -d "$dir" ]]; then
        mkdir -p "$dir"
        chmod 700 "$dir"
    fi
    # key.properties and the CI env must hold an absolute path: Gradle
    # resolves relative storeFile values against android/.
    keystore="$(cd "$dir" && pwd)/$(basename "$keystore")"
    if [[ -f "$keystore" && "$force" -ne 1 ]]; then
        echo "error: keystore already exists: $keystore (use --force to overwrite; this changes the app identity)" >&2
        return 1
    fi
    local pass="${ANDROID_KEYSTORE_PASSWORD:-$(generate_password)}"
    # Generate to a temp file and move it into place only after keytool
    # succeeds, so --force cannot destroy a working keystore on failure.
    local tmp="${keystore}.tmp.$$"
    rm -f "$tmp"
    if ! keytool -genkeypair -v -keystore "$tmp" -alias "$KEY_ALIAS" \
        -keyalg RSA -keysize 2048 -validity 10000 -dname CN=IronDial \
        -storepass "$pass" -keypass "$pass"; then
        rm -f "$tmp"
        return 1
    fi
    chmod 600 "$tmp"
    mv -f "$tmp" "$keystore"
    {
        printf 'storeFile=%s\n' "$keystore"
        printf 'storePassword=%s\n' "$pass"
        printf 'keyAlias=%s\n' "$KEY_ALIAS"
        printf 'keyPassword=%s\n' "$pass"
    } > "$KEY_PROPERTIES"
    chmod 600 "$KEY_PROPERTIES"

    local secrets_file="$HOME/.irondial-signing/ci-secrets.env" secrets_dir
    secrets_dir="$(dirname "$secrets_file")"
    if [[ ! -d "$secrets_dir" ]]; then
        mkdir -p "$secrets_dir"
        chmod 700 "$secrets_dir"
    fi
    {
        printf 'ANDROID_KEYSTORE_BASE64=%s\n' "$(base64 < "$keystore" | tr -d '\n')"
        printf 'ANDROID_KEYSTORE_PASSWORD=%s\n' "$pass"
        printf 'ANDROID_KEY_ALIAS=%s\n' "$KEY_ALIAS"
        printf 'ANDROID_KEY_PASSWORD=%s\n' "$pass"
    } > "$secrets_file"
    chmod 600 "$secrets_file"

    echo
    echo "Wrote $KEY_PROPERTIES (gitignored) for $keystore"
    echo "Wrote the GitHub Actions secret values to $secrets_file (mode 600)"
    echo "BACK UP the keystore and password: losing them forces the uninstall/backup migration."
    if [[ "$print_secrets" -eq 1 ]]; then
        echo
        echo "GitHub Actions secrets:"
        cat "$secrets_file"
    else
        echo "Re-run with --print-secrets to print the secret values to stdout."
    fi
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
            --build-number=*)
                build_number="${1#*=}"
                if [[ -z "$build_number" ]]; then
                    echo "error: --build-number needs a value" >&2
                    return 2
                fi
                shift
                ;;
            *)
                echo "error: unknown build option: $1" >&2
                usage >&2
                return 2
                ;;
        esac
    done
    if [[ -z "$build_number" ]]; then
        echo "error: --build-number N is required: versionCode from pubspec.yaml can be lower than the installed build, and Android rejects that update with INSTALL_FAILED_VERSION_DOWNGRADE" >&2
        usage >&2
        return 2
    fi
    if [[ ! "$build_number" =~ ^[0-9]+$ ]]; then
        echo "error: --build-number must be a non-negative integer: $build_number" >&2
        return 2
    fi
    (cd "$ROOT" && "$FLUTTER" build apk --release "--build-number=$build_number")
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
