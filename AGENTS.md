# AGENTS.md — IronDial Agent Instructions

Operational guide for AI coding agents working in this repository (Flutter/Dart app
with a Rust core bridged via `flutter_rust_bridge`). Keep changes minimal, preserve
existing invariants, and verify with real commands.

## Canonical Reference Map

- `SPEC.md` / `irondial_specification.md` — product and domain specification.
- `docs/superpowers/specs/` and `docs/superpowers/plans/` — design specs and
  implementation plans.
- `CONTRIBUTING.md` — quality gates, CI job map, coverage ratchets, Maestro e2e.
- `rust/crates/iron_core/src/seed.rs` — canonical exercise IDs, equipment, tempos,
  and `KneeLoad`/`BenchAngle`/`DipBarHeight` seed data.
- `lib/core/exercise_guides.dart` — coaching guides keyed by seed exercise IDs.
- `assets/exercises/provenance.csv` and `ATTRIBUTION.md` — one-to-one record of
  diagram files, sources, licenses, and variant notes.
- `.github/workflows/ci.yml` — PR/push CI jobs: rust, flutter, codegen, apk,
  e2e-android, e2e-ios.

## "Audit this workspace" → 5-Agent PR Review Crew

When the user asks to **"audit this workspace"** (or requests a full review/audit of
the current workspace or PR), run the **5-agent PR review crew** before concluding:
dispatch five independent reviewer subagents **concurrently** (read-only), one per
role below. Each reviewer inspects the workspace/PR diff and reports gaps with
severity, `file:line`, evidence, and a concrete fix. They do not edit files.

1. **Spec & data-conformance reviewer** — compare implementation against `SPEC.md`,
   `docs/superpowers/specs/`, plans, and `seed.rs`; check exercise IDs, equipment
   enums, tempos, guide budgets, and seed/guide/asset alignment.
2. **Correctness & behavioral-safety reviewer** — check Rust core logic, Dart state
   and providers, FRB boundary parity, progression/deload/persistence behavior,
   exercise biomechanics/cues, and SVG/visual-vs-written agreement.
3. **Test, CI & release-readiness reviewer** — inspect test coverage and assertions,
   coverage gates, `tool/check_all.sh`, `.github/workflows/ci.yml`, codegen drift,
   APK build, Maestro flows, and whether the PR can go green.
4. **Architecture & maintainability reviewer** — check responsibility boundaries,
   duplication, complexity, naming, generated-vs-hand-written code, and consistency
   with surrounding patterns.
5. **Security, privacy, licensing & accessibility reviewer** — check for secrets/PII,
   unsafe permissions or dependencies, provenance/attribution accuracy, license
   sync, and accessibility/reduced-motion behavior.

Crew rules:

- Give every reviewer the exact audit scope (workspace or PR base..head diff) and the
  relevant plan/spec/global constraints; no reviewer should inherit the controller's
  conclusions.
- Aggregate findings in the controller, dedupe duplicates, and report the identified
  gaps in severity order before proposing fixes. Do not silently drop any finding;
  record deferred items with a reason.
- If asked to remediate, dispatch fixes (one fixer per batch, never logically
  overlapping edits), run the relevant tests/gates, and perform a scoped re-review of
  the fix diff.
- If the crew identifies a user-facing or asset contradiction, fix the artifact itself
  (not just tests or wording) and re-verify rendered output where applicable.

## Project Invariants

- Preserve exercise IDs and `seed.rs` alignment (`BenchAngle`, `DipBarHeight`, tempo,
  `KneeLoad`).
- Keep `assets/exercises/provenance.csv` and `ATTRIBUTION.md` in sync with any asset
  or `diagramVariantNote` change. Vendored third-party assets are pristine: do not
  edit, recolour, crop, or re-encode them in place — replace with a properly
  attributed asset and update provenance in the same commit. Run
  `python3 tool/check_exercise_assets.py` after asset changes.
- Do not change the 21 documented `diagramVariantNote` entries unless replacing their
  underlying media.
- Use `/Users/shaleensharma/flutter/bin/flutter` (or resolve `~/flutter/bin/flutter`
  before `$PATH`); it is often not on the default `PATH`.

## Verification & Integration

- Fast gates: `tool/check_all.sh` (rustfmt, clippy `-D warnings`, `cargo test`,
  `flutter analyze`, scoped `dart format`, `flutter test`).
- Full local CI equivalent: `tool/check_all.sh --full` (adds asset check, Rust
  llvm-cov 90% gate, Dart coverage 84.0% gate; e2e is separate and slow).
- Do not lower coverage thresholds or bypass hooks to make a change pass. If a gate
  fails, fix the cause or report it; for `--no-verify`, explain why in the PR body.
- Work in an isolated worktree/branch off `main`; never merge or push to `main`
  directly. Before finishing, verify the full suite/CI is green and present the
  integration options to the user.
- Commit messages use conventional prefixes (`feat:`, `fix:`, `test:`, `docs:`).
  PRs should summarize the change, tests run, and any open risks.
