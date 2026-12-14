# IronDial Addendums — CI, E2E & Guardrails Plan

> **For agentic workers:** subagent-driven-development. ALL implementers and reviewers/validators: Muse Ember 1.1 (`opencode-go/muse-ember-1.1-free`, agent `general`).

**Goal:** After v1 merge (main @ 4fb8c32, pushed to https://github.com/sharmask7777/irondial): (12) push — DONE by orchestrator, verified ls-remote/gh; (13) tight lint/coverage/complexity guardrails as P0 gates; (14) integration tests (+ CLI-Anything evaluation); (15) Maestro UI e2e (adb/Android, Xcode/iOS) wired into pre-push hook + GitHub PR CI.

## Global Constraints
- Gates must PASS locally after changes — no red CI left behind; thresholds evidence-based (measure first, then set; never claim unmeasured numbers).
- Pre-push hook: fast gates only (fmt/clippy/analyze/unit tests); full e2e in CI (and documented manual command). Hook installed via tracked `.githooks/pre-push` + `git config core.hooksPath` documented in README/CONTRIBUTING.
- CI: `.github/workflows/ci.yml` on PR + push to main: rustfmt/clippy/cargo test+coverage gate, flutter analyze/test+coverage gate, codegen diff-clean check, APK build; e2e jobs (maestro android emulator, ios simulator) — if a job cannot run green in GitHub environment, keep it but document precisely; never fake-pass.
- Seeds/knee invariant, offline-only, dial rules unchanged. No product behavior changes except where a stricter lint forces a mechanical refactor (must stay behavior-identical, tests green).

### Task 13: Guardrails (lint strictness, coverage, complexity)
- Research current best practice quickly (clippy pedantic/nursery groups, cognitive_complexity, cargo-llvm-cov, flutter_lints strict, dart_code_metrics if viable).
- Rust: workspace lints in Cargo.toml (clippy::pedantic warn->deny in CI via -D warnings where greenable; fix resulting lints mechanically or allow-list with justification per-site), clippy.toml thresholds (cognitive-complexity, too-many-lines arguments), cargo fmt check. Measure violation counts before flipping deny; allow-list only with comments.
- Dart: analysis_options.yaml stricter (flutter_lints + strict rules that pass: e.g. prefer_const, avoid_print deny via errors for selected lints), dart format check in CI.
- Coverage: cargo llvm-cov (install if needed) -> enforce line-coverage minimum in CI script (threshold = max(measured-3pts, ...) documented ratchet in CONTRIBUTING); flutter test --coverage -> lcov minimum similarly via script (tool/coverage_gate.py or sh). Scripts must fail below threshold (test by temporary threshold bump in report, not committed).
- Complexity: document thresholds; refactor only trivial violations if a threshold requires it, else set threshold at measured p95/worst with ratchet note.

### Task 14: Integration tests + CLI-Anything evaluation
- Research https://github.com/HKUDS/CLI-Anything (fetch README): decide adopt/adapt/reject for IronDial with evidence (does it fit a Flutter+Rust app? a CLI harness over iron_core? agent-driveable flows?). If adapted: minimal CLI harness (e.g. rust example/bin over iron_core exercising seed->session->log->finish->export) with smoke script. If rejected: documented rationale.
- Flutter integration_test/: real-bridge app flow on desktop host: launch app (macOS device if builds), dashboard shows seeded Push A, start workout, log set via dial, rest drawer appears, finish with fatigue, history contains session. Use IntegrationTestWidgetsFlutterBinding; DB in temp docs dir override for hermeticity if feasible. Must pass `flutter test integration_test -d macos` locally (or document exact blocker).

### Task 15: Maestro e2e + pre-push/CI wiring + PR
- .maestro flows: 01_dashboard.yaml (assert Push A hero), 02_log_set.yaml (start, dial, log, rest drawer), 03_finish_history.yaml (finish, fatigue, history row). IDs/text selectors from app.
- Local run: Android emulator via adb (create AVD from installed system-images, headless boot, install debug APK, maestro test) OR macOS app if Maestro supports target — document actual local evidence; iOS via xcodebuild/simulator if feasible locally (Xcode present, iOS 27.2 simulator NOT installed per doctor — document blocker if so).
- CI e2e jobs: android emulator (reactivecircus/android-emulator-runner or equivalent) running maestro flows; ios job on macos-latest (build + simulator + maestro) — best effort green; if iOS job unrunnable, keep workflow with clear TODO + local instructions, and say so in PR.
- Pre-push hook final wiring; push branch chore/ci-e2e-guardrails, open PR via gh with summary + gate results; report PR URL and CI status (poll gh pr checks briefly, report pending honestly).
