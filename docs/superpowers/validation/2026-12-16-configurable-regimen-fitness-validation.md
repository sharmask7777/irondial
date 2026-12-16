# Configurable Regimen & Knee-Safe Lower Body — Fitness Specialist Validation

Date: 2026-12-16
Spec: `docs/superpowers/specs/2026-12-16-configurable-regimen-design.md`
Branch: `feat/configurable-regimen` at `.worktrees/feat-configurable-regimen`

## Scope and method

This is the Task 9 validation gate for the configurable regimen feature. Two fresh,
neutral specialist subagents — not the implementers — reviewed the implemented feature
read-only against the binding design spec and returned separate blocking and
non-blocking findings with file:line evidence.

- Harness note: the `review` subagent and the plan's first-choice
  `opencode/deepseek-v4.1-flash-free` model were unavailable (unknown agent / free
  usage limit / Go region-privacy restriction on `deepseek-v4-pro`). Per the
  controller ruling recorded in the SDD ledger, both specialists ran as fresh
  `general` sessions on `opencode-go/deepseek-v4.1-flash`.
- Review base: commit `92c95b6` (Task 8), plus `15a41d4` plan amendment.

### Specialist 1 — Knee-safe exercise specialist

Prompt: independently review the five new knee-safe exercise definitions
(`rust/crates/iron_core/src/seed.rs`), Lower Body (Knee-Safe) template dose/order/sets/
reps/express sets/rest/target RIR, swap groups, the five Dart guides
(`lib/core/exercise_guides.dart`), original SVG diagrams, provenance/attribution,
disclaimer and stop-pain copy. Check the hard knee constraint (no loaded knee flexion,
shear, or impact), muscle targets, cues, equipment/load/tempo, guide/diagram accuracy,
and safety copy. Report blocking vs non-blocking findings with rationale and a final
verdict.

Verdict: **APPROVED — zero blocking findings.**

Key confirmations:
- All five exercises use `KneeLoad::None` and avoid loaded knee flexion/shear/impact
  (`rust/crates/iron_core/src/seed.rs:194-198`).
- Every new exercise carries the complete stop-pain cue in both seed `form_cues`
  (`seed.rs:34-35,97`) and guide Setup lines (`lib/core/exercise_guides.dart:723,745,767,789,811`).
- Lower Body template planned order/dose/RIR/rest, swap groups (`hip_extension`,
  `hip_abduction`, `standing_calf_iso`, shared `quad_activation`; existing `calf_iso`
  unchanged and `seated_db_calf_raise` excluded), disclaimer, and original
  provenance/attribution match the spec; asset gate passes.

Non-blocking findings (recorded, no code change required for the gate):
1. `lib/core/exercise_guides.dart:808-818` — standing calf raise steps begin by lowering
   heels from the top position while the Setup/start diagram show flat feet; wording/
   sequence could be tightened so step 1 matches the flat-foot start frame.
2. `lib/core/exercise_guides.dart:787-788` and
   `assets/exercises/original/quad_set_start.svg:2-3,15-17`,
   `quad_set_end.svg:16-18` — quad-set setup says heel rests while the diagram's working
   leg hovers slightly above the towel/floor; fix diagram or wording so the
   leg-relaxed quad-set setup reads unambiguously. Also `exercise_guides.dart:787`
   ("with a bodyweight isometric setup") is awkward prose.
3. `assets/exercises/original/standing_hip_extension_start.svg:19-20` — start-frame
   working knee is visually ~20° bent while text cues specify straight knees; end frame
   is straight. No loaded knee flexion, but visual/text cue mismatch.
4. `rust/crates/iron_core/src/seed.rs:195` and guide lines 743/758 — single PowerBell
   hip abduction uses the non-compound 10 lb starter while guide calls for "light"; guide
   could advise starting lighter/using the dial if balance is hard. Not a safety defect
   (user can dial down).
5. Warm-up checklist (`seed.rs:370-375`) is upper-body-only for a lower-body session;
   optional future improvement for lower-body-specific warm-up guidance.
6. Muscle-target nuance: Straight-Leg Raise primary `Quads` matches the binding spec and
   is activation/isometric work; weekly Quads volume reflects activation, not loaded
   hypertrophy (also stated by the Analytics note).

### Specialist 2 — Regimen / programming specialist

Prompt: independently review rotation/extra semantics and determinism
(`rust/crates/iron_bridge/src/api.rs`, `rust/crates/iron_core/src/seed.rs`,
`models.rs`, `portability.rs`, `db.rs`), selected-template progression parity
(history/LEVEL UP, deload/express/trim precedence, optional-calf filtering, warm-up
gating), extra-session treatment for readiness/streak/analytics and rotation, freshness
warning logic/wording and non-blocking UX, picker/player/settings copy, backup v3
continuity, and alignment with the spec's research conclusions and hard knee constraint.
Report blocking vs non-blocking findings with rationale and a final verdict.

Verdict: **APPROVED — zero blocking findings.**

Key confirmations:
- Effective rotation/order, custom `rotation_order` handling, wrap-around next-up,
  abandoned/extra session non-advancement, and selected-template validation (unknown,
  other-split, disabled extra rejected unless an existing session uses that template id)
  are deterministic and match the spec.
- Selected-template recommendations share the bridge progression/transforms path and
  preserve deload/express/trim/optional-calf/warm-up behavior; extra sessions remain
  ordinary sessions for readiness/streak/analytics without advancing rotation.
- Freshness warning is non-blocking, uses worst zone among non-optional primary muscles,
  excludes optional calf, and uses the specified `<24h ago` / `<48h ago` wording with
  Start always enabled; Lower Body copy carries the exact disclaimer and never calls it
  a leg day or rehab substitute.
- Settings/backup v3 preservation and invalidation behavior are correct for the new
  regimen fields.

Non-blocking findings (recorded, no code change required for the gate):
1. `rust/crates/iron_core/src/seed.rs:34-35,97`,
   `lib/features/workout_player/workout_player_screen.dart:1180-1183`,
   `lib/features/workout_player/howto_sheet.dart:123-137` — the stop-pain cue is the
   second `form_cues` entry, while the player setup card / How To highlighted cue box
   render only `formCues.first`; it is still shown in the guide Setup section
   (`howto_sheet.dart:113-115`), so the requirement is met, but the safety cue is less
   prominent than the technique cue.
2. `rust/crates/iron_core/src/portability.rs:349-386`,
   `rust/crates/iron_bridge/src/api.rs:1312-1315`,
   `rust/crates/iron_core/src/db.rs:186-191` — importing a genuine pre-change v1/v2
   backup (28 exercises, 7 templates) replaces exercises/templates wholesale without
   re-seeding the new 5 exercises/extra template until the app restarts; the new
   portability fixtures derive v1/v2 shapes from a v3 export. Self-heals on restart; no
   settings loss. Consider catalog merge/re-seed after import as a future hardening.
3. `lib/features/settings/settings_screen.dart:95-98,111-143,211-227`,
   `lib/app/router.dart:31-68`, `lib/features/history/history_screen.dart:261-275` —
   pre-existing Settings lifecycle: SettingsScreen loads only in `initState` and lives in
   an indexedStack, so importing a v3 backup from History then returning to Settings
   and tapping Save could overwrite imported regimen fields with stale local state.
   Pre-existing pattern affecting all settings, not introduced by regimen; consider
   watching `settingsProvider`/reloading invalidation as a follow-up.

## Resolution

- Both specialists returned **APPROVED** with **zero blocking findings**.
- No exercise violates `KneeLoad::None` or the knee-safety copy requirements; no
  blocking UX/programming/continuity defects were found.
- All findings above are non-blocking polish/follow-up items; no blocking fix commit was
  required for Task 9.
- Task 9 gate result: **PASS**.
