# ADR: CLI-Anything evaluation — ADAPT (pattern only), do not adopt the generator

Date: 2026-12-14 (Task 14). Decision: **ADAPT the pattern, REJECT the tooling.**

## What CLI-Anything is (verified from the actual README, 2026-12-14)

Source: <https://github.com/HKUDS/CLI-Anything> README fetched via
webfetch + `gh repo view` (73,464 stars, 6,771 forks, created
2026-03-08, Apache-2.0, last push 2026-11-20 at fetch time; primary
language Python). Key facts quoted/paraphrased from that README:

- Tagline/purpose: "CLI-Anything: Making ALL Software Agent-Native" —
  "Bridging the Gap Between AI Agents and the World's Software…
  Today's Software Serves Humans. Tomorrow's Users will be Agents."
- What it does: an agent plugin/skill runs a **7-phase pipeline**
  (Analyze → Design → Implement → Plan Tests → Write Tests → Document
  → Publish) that generates a complete agent-driveable CLI for an
  existing software target, e.g. `/cli-anything ./gimp`. Phase 1
  "Scans source code, maps GUI actions to APIs"; phase 3 "Builds Click
  CLI with REPL, JSON output, undo/redo"; phase 7 "Creates `setup.py`,
  installs to PATH".
- Technique ("Authentic Software Integration"): the generated CLI
  calls the real application's backend — "LibreOffice generates PDFs,
  Blender renders 3D scenes, Audacity processes audio via sox. Zero
  compromises, Zero toy implementations" — and generates valid project
  files (ODF, MLT XML, SVG) for the target app to consume. The stated
  pain point it fixes: agent GUI automation is fragile ("No
  screenshots, no clicking, no RPA fragility").
- Stack/output: **Python ≥3.10, Click ≥8.0, pytest**; harnesses live
  under a `cli_anything.*` namespace, install with `pip install -e .`,
  and expose `cli-anything-<software>` commands with a stateful REPL,
  a `--json` flag on every command ("Built-in --json flag on every
  command delivers structured data for machine consumption"), human
  output otherwise, undo/redo, and a generated `SKILL.md` (Phase 6.5,
  `skill_generator.py`) for agent discovery. CLI-Hub (`pip install
  cli-anything-hub`) is a registry/installer for the generated CLIs.
- Maturity: actively developed, very popular, self-reported
  "2,464 passed" tests across ~30 community harnesses (GIMP 107,
  Blender 208, LibreOffice 158, …). README-listed limitations:
  "Requires strong foundation models… for reliable harness
  generation", "Relies on available source code", and "May require
  iterative refinement — a single run may not fully cover all
  capabilities".
- License: **Apache-2.0**.

## Fit test against IronDial (Flutter + flutter_rust_bridge + Rust `iron_core`)

| CLI-Anything assumption | IronDial reality | Verdict |
|---|---|---|
| Target is a GUI app whose value is locked behind its UI / file formats; a CLI must be synthesized to reach the real backend | Value lives in `iron_core`, already a typed Rust library (`IronDb::open/create_session/log_set/finish_session`, `export_backup/export_csv`, seed catalog). The Flutter UI is a thin FRB client | No gap for the generator to fill |
| Generated harness is Python (Click/pytest/pip) calling the target's Python/C++/CLI backend | No Python surface or bindings exist; FRB binds Rust↔Dart only. A Python CLI would need new FFI (e.g. PyO3) or would reimplement dial/progression/seed logic in Python — a toy second implementation, against CLI-Anything's own "authentic integration" principle and our knee-safety/single-source rules | Adopting adds heavy deps and a duplicate logic surface |
| Benefit is letting agents drive GUI apps without fragile UI automation | Our GUI *is* driveable deterministically today: `integration_test/` drives the real app + real Rust bridge on macOS desktop (Task 14), and Maestro flows cover device UI (Task 15). The flows that matter (dial, rest drawer, fatigue) are widget behavior, which a backend CLI cannot evidence | Integration tests are the right evidence tier for UI |
| Pattern: deterministic commands, `--json`/stable output, subprocess-verifiable smoke flow over the real backend | Directly applicable to `iron_core` with zero new dependencies | **Adapt this** |

## Decision and what was built instead

**ADAPT (pattern only).** Built, and smoke-run:

- `rust/crates/iron_core/examples/cli_harness.rs` — a Rust example
  binary over the real `iron_core` backend: open (migrate+seed) →
  verify seeded `push_a`/`flat_db_press` → create session → log two
  sets → finish (fatigue 3, volume 450) → export JSON backup + CSV
  (written next to the DB) → print a stable, grep-able summary.
  DB path is an explicit argument, so runs are hermetic/deterministic.
- `tool/cli_harness_smoke.sh` — subprocess verification in the
  CLI-Anything spirit: runs the harness on a `mktemp` DB, asserts the
  summary lines, parses the backup JSON (schema 1, one session, two
  sets), and checks the CSV header/rows. Output: `cli_harness_smoke: PASS`.

Gate impact (measured): clippy `--all-targets -D warnings` (pedantic)
stays green with no new allow-list entries; `cargo llvm-cov` hand-written
coverage is unchanged at **92.44%** (1613 lines — example targets are
not in the llvm-cov test denominator, verified by re-running the gate),
so `tool/check_all.sh --full` stays green unchanged. No codegen or
Python dependency was added to the app build.

Revisit if: (a) a Python/agent surface over `iron_core` is ever
required (then generate it from this harness's command shape, not from
the Flutter UI), or (b) CLI-Anything gains native Rust-target support.
Until then, `integration_test/` + Maestro own UI evidence and this
harness owns backend-CLI evidence.
