# APK Update Signing Design Spec

**Status:** Approved (2026-12-20). Design is binding; implementation details live in the plan.

## Intent & Why

Every new APK fails to update over the installed one. The user must uninstall first, which
deletes the app's SQLite database and all exercise history.

Root cause (recon): `android/app/build.gradle.kts` signs the `release` build type with
`signingConfigs.getByName("debug")`, and the CI `apk` job builds
`flutter build apk --debug` — the artifact the user installs. Android requires an update to
be signed by the **same certificate** as the installed app (same `applicationId`
`com.irondial.irondial`); otherwise `INSTALL_FAILED_UPDATE_INCOMPATIBLE`. The debug keystore
(`~/.android/debug.keystore`, alias `androiddebugkey`) is generated per machine and per CI
runner, so its certificate changes on every build.

The fix is a stable, project-owned release key used consistently by local builds and CI, plus
a documented one-time migration for users already on the debug-signed app.

## Goals

1. Release APKs are signed with a project-owned keystore kept **outside** version control.
2. Gradle reads `android/key.properties` (gitignored) with an env-var fallback for CI, and
   falls back to debug signing with a clear warning only when no release config exists.
3. CI builds a signed release APK with a monotonic version code, verifies its signature, and
   uploads it as the `android-release-apk` artifact.
4. The existing debug APK and the Maestro `e2e-android` job are untouched.
5. A one-time migration is documented: export JSON backup → uninstall old app → install
   signed APK → import JSON. Afterwards updates install over each other.
6. A small local helper script generates/uses the keystore and verifies APK signatures.

## Non-Goals

- No Play Store / App Bundle / Play App Signing, no upload-key rotation.
- No in-app auto-update, update server, or delta updates.
- No change to `applicationId`, package name, or the `versionName` scheme.
- No `--split-per-abi` or APK-size work.
- No Maestro run against the release APK (e2e keeps the debug APK).
- No automatic history rescue from the old debug-signed install (impossible without a
  matching certificate); the JSON backup is the only migration path.

## Constraints

- No secrets in the repo: `android/key.properties` and Android keystores
  (`android/**/*.jks`, `android/**/*.keystore`) are gitignored.
- The keystore is the app's long-term identity. It must be backed up; losing it forces the
  migration again (uninstall + reimport).
- Android needs the same certificate **and** `versionCode` >= installed. CI passes
  `--build-number=${{ github.run_number }}` (`pubspec.yaml` is `0.1.0+1`).
- `apksigner` comes from Android SDK build-tools, `keytool` from JDK 17 (already required by AGP).
- No Dart/Rust/product changes: `tool/check_all.sh` must stay green and unchanged in behaviour.
- Debug/profile builds (`flutter run --debug`, `flutter test`, Maestro) keep working.

## Approaches Considered

- **A (chosen): Real release signing config + external keystore + signed CI artifact.**
  Stable identity, debuggable=false, and the same key locally and in CI.
- **B: Pin and share the debug keystore instead.** Same certificate, but the app stays
  `debuggable`, unoptimized, and the "debug" identity is a foot-gun that is easy to overwrite;
  it also conflicts with the e2e debug APK. Rejected.
- **C: Distribute through the Play Store with Play App Signing.** Solves updates only for
  Play installs; the user sideloads, and there is no Play account in scope. Rejected.
- **D: Only bump `versionCode` / use `adb install -d`.** A downgrade flag does not bypass a
  certificate mismatch; the update still fails. Rejected.

## Decisions

- **D1 Keystore identity:** RSA 2048, 10000-day validity, alias `irondial`, DN
  `CN=IronDial`, default path `$HOME/.irondial-signing/irondial-release.jks` (never in the repo).
- **D2 Config precedence:** `android/key.properties` (`storeFile`, `storePassword`, `keyAlias`,
  `keyPassword`) → env (`ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`,
  `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`) → debug signing + `logger.warn`.
  A partially configured release is treated as *not* configured (warn, don't fail the build).
- **D3 CI secrets:** `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`,
  `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`. CI decodes the base64 keystore to
  `$RUNNER_TEMP/irondial-release.jks` (mode 600) and passes the D2 env vars to the
  build step only (no `key.properties` in CI, no job-wide `$GITHUB_ENV` export).
- **D4 CI job:** a separate `apk-release` job (not folded into `apk`), gated to
  `push` to main, `workflow_dispatch`, and same-repository pull requests (fork PRs
  do not receive secrets). Universal APK, artifact `android-release-apk`,
  retention 30 days, version code `github.run_number`.
- **D5 Signature assertion:** `tool/release_apk.sh verify <apk>` is the single
  shared assertion: the APK contains `lib/arm64-v8a/libiron_bridge.so`,
  `apksigner verify --print-certs` passes, the signer is not the Android debug
  certificate (`CN=Android Debug`), and its identity is the IronDial release
  certificate (`CN=IronDial`, or a SHA-256 digest pinned via
  `IRONDIAL_CERT_SHA256` for rotation).
- **D6 One helper script:** `tool/release_apk.sh` with `setup` (generate keystore,
  write `key.properties`, write the secret values to an owner-only file),
  `build --build-number N` (release build + verify; N required), `verify <apk>`.
- **D7 Migration docs in `CONTRIBUTING.md`** (with a README pointer): the app already exports
  and imports JSON backups from the History screen (`exportBackup` / `importBackup`), so the
  instructions match shipped functionality.
- **D8 Fallback is loud, not fatal:** no release config still builds (so `flutter run --release`
  works for contributors), but the warning names the missing config and the resulting APK is
  debug-signed and will be rejected by `verify`.

## Risks

- Keystore loss ⇒ another migration. Mitigate: document backup custody in CONTRIBUTING.
- Missing/rotated CI secrets ⇒ release job fails or produces an incompatible key. Mitigate:
  `verify` + the DN assertion, and a single documented source of truth for the keystore.
- Users who skip the backup lose history. Mitigate: explicit migration steps with the import
  validation that already exists (invalid JSON is rejected atomically).
- `github.run_number` regression against an installed higher code. Mitigate: never reuse or
  reset the counter; `adb install -r` needs `versionCode` >= installed.
