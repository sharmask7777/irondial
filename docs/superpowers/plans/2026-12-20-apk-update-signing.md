# APK update signing Implementation Plan
> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.
**Goal:** Sign Android release APKs with a stable project keystore so updates install over the existing app instead of requiring an uninstall that wipes history.
**Architecture:** Gradle reads `android/key.properties` (or env vars) for a real release signing config, falling back to debug signing with a warning. A `tool/release_apk.sh` helper generates/uses the keystore and asserts signatures, and a separate CI `apk-release` job builds, verifies and uploads the signed APK while the debug APK job keeps feeding Maestro.
**Tech Stack:** Android Gradle Plugin 9.3.1 (Kotlin DSL), Flutter 3.50.3, JDK 17 `keytool`, Android SDK `apksigner`, GitHub Actions, bash.
**Spec:** `docs/superpowers/specs/2026-12-20-apk-update-signing-design.md` (binding; decisions D1–D8).

## Global Constraints
- Keystore never in VCS: `.gitignore` covers `android/key.properties`, `*.jks`, `*.keystore`; only `android/key.properties.example` is committed.
- Secret names fixed: `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`.
- Env fallback names fixed: `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`.
- Keystore identity: RSA 2048, 10000-day validity, alias `irondial`, DN `CN=IronDial`; default path `$HOME/.irondial-signing/irondial-release.jks`.
- Release version code = `${{ github.run_number }}` via `--build-number`; `versionName` stays from `pubspec.yaml` (`0.1.0`).
- `applicationId` stays `com.irondial.irondial`; no Dart/Rust/product changes; `tool/check_all.sh` stays green.
- Existing debug artifact `build/app/outputs/flutter-apk/app-debug.apk` and the `e2e-android` job stay unchanged.
- `apk-release` runs only on `push` to main and `workflow_dispatch` (fork PRs get no secrets).

## Review Focus
- A release APK that is still debug-signed slips through: any unconfigured build must warn, and `verify` must exit 1 on it.
- Version code not increasing (build-number omitted, `+1` from pubspec reused) ⇒ update still rejected with `INSTALL_FAILED_VERSION_DOWNGRADE`.
- Different keystores locally vs CI ⇒ two incompatible apps; one keystore file must be used everywhere.
- `android/key.properties` or a `.jks` accidentally committed.
- Renaming/removing the debug artifact breaks Maestro `e2e-android`.
- `apksigner` not found (SDK build-tools path) causing verification to be silently skipped instead of failing.
- `apk-release` running on fork PRs and failing on empty secrets.

---

### Task 1: Gradle release signing config + template + gitignore
**Files:** Modify `android/app/build.gradle.kts`; Create `android/key.properties.example`; Modify `.gitignore`.
**Interfaces:** Consumes `android/key.properties` keys `storeFile`, `storePassword`, `keyAlias`, `keyPassword` (relative `storeFile` resolves against `android/app/`), or the four `ANDROID_*` env vars. Produces `signingConfigs.getByName("release")` when fully configured; `buildTypes.release.signingConfig` = release config, else `debug` plus `logger.warn("Release signing not configured …")`.
- [ ] Baseline (RED, proves the bug): `flutter build apk --release`; then `apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk | grep 'CN=Android Debug'` succeeds.
- [ ] Create `android/key.properties.example` (4 keys + "copy to android/key.properties, never commit" comment); add `.gitignore` entries `android/key.properties`, `*.jks`, `*.keystore`.
- [ ] Implement: `import java.util.Properties`, load `rootProject.file("key.properties")` if present, `signingValue(key, env)` = property ?: `System.getenv(env)`, `hasReleaseSigning` = all four non-blank and `file(storeFile).exists()`, `signingConfigs { if (hasReleaseSigning) create("release") { … } }`, then the release build-type branch with the warning.
- [ ] Ignore check: `touch android/app/probe.jks && git check-ignore -v android/app/probe.jks android/key.properties; rm android/app/probe.jks` (both ignored) and `git status --porcelain` shows only `android/key.properties.example` untracked.
- [ ] Configured: create a temp keystore (`keytool -genkeypair -keystore /tmp/probe.jks -alias irondial -keyalg RSA -keysize 2048 -validity 10000 -storepass probe-pass -keypass probe-pass -dname CN=IronDial`), write `android/key.properties` pointing at it; `flutter build apk --release`; `apksigner verify --print-certs … | grep 'CN=IronDial'` and `! … | grep 'CN=Android Debug'`.
- [ ] Unconfigured fallback: remove `android/key.properties` and unset env; build; expect the warning in output and the debug DN again.
- [ ] Regression: `flutter build apk --debug` still succeeds.
- [ ] Commit `fix(android): sign release APK with stable release keystore`.

### Task 2: `tool/release_apk.sh` helper (setup/build/verify)
**Files:** Create `tool/release_apk.sh` (executable).
**Interfaces:** Consumes the Task 1 config. Produces:
`tool/release_apk.sh setup [--keystore PATH] [--force]` → keystore at `$HOME/.irondial-signing/irondial-release.jks` (default), `android/key.properties` written, prints `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` values; exits 1 if the keystore exists without `--force`.
`tool/release_apk.sh build [--build-number N]` → `flutter build apk --release [--build-number N]` then `verify`.
`tool/release_apk.sh verify <apk>` → exit 0 iff the APK exists, `apksigner verify` passes, and the signer DN lacks `CN=Android Debug`; else exit 1 printing the reason.
`--help` lists all of the above.
- [ ] Write `verify` first (resolve `APKSIGNER` from `$APKSIGNER` or `$ANDROID_HOME/build-tools/<highest>/apksigner`, fail if absent).
- [ ] RED: `tool/release_apk.sh verify build/app/outputs/flutter-apk/app-debug.apk` exits 1 with "debug-signed"; `verify /nonexistent.apk` exits 1 with "not found".
- [ ] GREEN: after Task 1's signed build, `tool/release_apk.sh verify build/app/outputs/flutter-apk/app-release.apk` exits 0.
- [ ] Implement `setup`: `mkdir -p "$(dirname "$KS")" && chmod 700`, `keytool -genkeypair -v -keystore "$KS" -alias irondial -keyalg RSA -keysize 2048 -validity 10000 -dname CN=IronDial -storepass "$PASS" -keypass "$PASS"`, `chmod 600 "$KS"`, write `android/key.properties` with the absolute `storeFile`, print secrets (base64 via `base64 < "$KS" | tr -d '\n'`).
- [ ] `tool/release_apk.sh setup --force`; assert `git status --porcelain` is empty, `keytool -list -keystore "$KS" -storepass … | grep irondial`, and `android/key.properties` exists but is ignored.
- [ ] `tool/release_apk.sh build --build-number 999`; verify passes and `unzip -l … | grep lib/arm64-v8a/libiron_bridge.so`.
- [ ] Commit `feat(tool): release signing setup and APK signature check`.

### Task 3: CI `apk-release` job
**Files:** Modify `.github/workflows/ci.yml` (new job after `apk`; update the header job list comment).
**Interfaces:** Consumes the four secrets and `tool/release_apk.sh verify`. Produces job id `apk-release`, artifact `android-release-apk` containing `app-release.apk`, `versionCode = github.run_number`.
- [ ] Add the job with `if: github.event_name == 'push' || github.event_name == 'workflow_dispatch'`, `runs-on: ubuntu-latest`, `timeout-minutes: 60`, mirroring the `apk` job setup (rust targets, caches, `subosito/flutter-action`, NDK cache, license step).
- [ ] Decode + export: `echo "${{ secrets.ANDROID_KEYSTORE_BASE64 }}" | base64 -d > "$RUNNER_TEMP/irondial-release.jks"`; append the four `ANDROID_*` env vars to `$GITHUB_ENV` (keystore path = the decoded file).
- [ ] Build with the same transient-retry loop: `flutter build apk --release --build-number=${{ github.run_number }}`.
- [ ] Verify: `unzip -l build/app/outputs/flutter-apk/app-release.apk | grep lib/arm64-v8a/libiron_bridge.so` and `tool/release_apk.sh verify build/app/outputs/flutter-apk/app-release.apk`.
- [ ] Upload `android-release-apk` (`if-no-files-found: error`, `retention-days: 30`).
- [ ] Syntax check: `python3 -c "import yaml; yaml.safe_load(open('.github/workflows/ci.yml'))"`; run `actionlint` if installed.
- [ ] Local dry run of the CI path (env vars, not `key.properties`): unset file config, export the four vars, `flutter build apk --release --build-number=1234`, then verify.
- [ ] Diff check: `git diff .github/workflows/ci.yml` only adds the job and header line; `apk`/`e2e-android` bodies unchanged.
- [ ] Commit `ci: build and verify signed release APK`.

### Task 4: Migration + contributor documentation
**Files:** Modify `CONTRIBUTING.md` (new `apk-release` row in the CI job table + a new "Android release signing & APK upgrades" section); Modify `README.md` (one-line pointer).
**Interfaces:** Documents the secret names, keystore custody (back it up), and the one-time migration: History → export JSON backup → uninstall the debug-signed app → install the signed APK → History → import JSON; after that updates install over each other and history is preserved.
- [ ] Add the CI table row and document `tool/release_apk.sh setup|build|verify`, secret names, keystore backup custody, and the migration steps (warn that skipping the backup loses history; import is validated and atomic).
- [ ] README: pointer under Develop to the CONTRIBUTING section.
- [ ] Doc-consistency check: `for s in ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD; do grep -q "$s" CONTRIBUTING.md .github/workflows/ci.yml || exit 1; done` and `grep -q 'Import backup' CONTRIBUTING.md`.
- [ ] Confirm the documented UI exists: `grep -n 'exportBackup\|importBackup' lib/features/history/history_screen.dart` (both present).
- [ ] Commit `docs: signed APK upgrades and one-time migration`.

### Task 5: End-to-end verification (no commit)
**Files:** none (verification only).
- [ ] `tool/check_all.sh` green (no Dart/Rust changes expected).
- [ ] `flutter build apk --debug` green and `build/app/outputs/flutter-apk/app-debug.apk` unchanged in path.
- [ ] On a device/emulator: install signed `app-release.apk` (`--build-number 1001`), then `adb install -r` a rebuild with `--build-number 1002` → `Success`, app data kept (finish a session before upgrading and assert it is still in History).
- [ ] Negative control on the same device: `adb install -r app-debug.apk` over the release install fails with `INSTALL_FAILED_UPDATE_INCOMPATIBLE` (the original bug), then reinstall the release APK.
- [ ] Record commands/results in the PR body; no commit.
