# IronDial — Knee-Safe Home Gym Tracker Specification (`SPEC.md`)

> **Target Stack:** Flutter (Mobile UI) + Embedded Rust Core (`flutter_rust_bridge` v2 + bundled SQLite). **No remote backend server in v1** (100% offline-first; workspace-ready for optional future Rust `axum` sync).
> **Target Execution Harness:** OpenCode + Superpowers workflow (`writing-plans` -> `using-git-worktrees` -> `subagent-driven-development` + `test-driven-development` -> `requesting-code-review` -> `finishing-a-development-branch`).

---

## 1. Agent Execution & Superpowers Protocol

Read this section before planning or writing code.

1. **Design Lock:** This document IS the approved design spec. Do **not** run open-ended multi-turn brainstorming on core requirements; proceed directly to `writing-plans` and validate only genuine environment gaps (e.g., installed Flutter/Rust toolchain versions).
2. **Model Role Split (OpenCode):**
   - **Orchestrator (`deepseek-v4.1-flash`):** Owns `writing-plans`, task decomposition, worktree isolation, subagent dispatch, spec-compliance review, and milestone gating. Never writes large implementation files directly when subagents are available.
   - **Implementer (`muse-ember-1.1`):** Executes single, bite-sized tasks from the plan using strict **RED -> GREEN -> REFACTOR** TDD (`cargo test` for Rust, `flutter test` for Dart). Commits after each verified green task.
3. **Non-Negotiable Verification Gates (Every Milestone):**
   - Rust Core: `cargo test --workspace` (0 failures) and `cargo clippy --workspace -- -D warnings` (0 warnings).
   - Bridge Codegen: `flutter_rust_bridge_codegen generate` produces clean, uncommitted-diff-free bindings.
   - Flutter App: `flutter analyze` (0 issues) and `flutter test` (0 failures).
   - Android Build Smoke Check (when Android SDK is available): `flutter build apk --debug`.
4. **Hard Constraints:**
   - **Zero remote backend or network dependency** in v1. All data lives locally in SQLite managed by Rust.
   - **Compile-time knee-safety invariant:** Every seeded or user-selected exercise MUST carry `KneeLoad::None`. Any exercise with non-zero knee load is unrepresentable in the core program builder.
   - **Strict PowerBell dial snapping:** Dumbbell weight inputs MUST navigate discrete dial indices—never free-text decimal entry during active logging.

---

## 2. Verified Hardware Profile & Safety Invariants

| Equipment | Verified Physical Spec | Software Enforcement |
| :--- | :--- | :--- |
| **The Cube Club PowerBells** (`B08T65K3YL`) | Pair of rapid-dial adjustable dumbbells, **5–52.5 lbs** (~2.5–24 kg) per hand, **15 discrete dial settings**: `[5.0, 7.5, 10.0, 12.5, 15.0, 17.5, 20.0, 22.5, 25.0, 30.0, 35.0, 40.0, 45.0, 50.0, 52.5]` lbs. | Picker snaps strictly to the configured increment array (editable in Settings if user's unit differs). Displays `lbs` or `kg` (`lbs * 0.45359237`, rounded to 0.5 kg for display, canonical storage in `lbs`). Displays cradle-dock reminder ("Never drop; dock to change dial"). |
| **Adjustable Bench (180° Backrest Range)** | Flat-to-upright adjustable bench. | Discrete enum `BenchAngle`: `None`, `Flat0`, `Incline30`, `Incline45`, `Upright85`. Rendered as an SVG angle badge on every active exercise card and rest-timer "Next Up" preview. |
| **Decathlon Dip Bar (`Training Station 100`, ID `8584544`)** | Portable parallel bars, **130 kg max load**, pin + butterfly screw locks, **3 discrete heights**: `79 cm` (Low), `86 cm` (Mid), `93 cm` (High). | Discrete enum `DipBarHeight`: `None`, `Low79Cm`, `Mid86Cm`, `High93Cm`. Bodyweight exercises auto-populate load from `UserSettings.bodyweight_lbs` (+ optional added load, validated against `<= 286.6 lbs` / `130 kg` total load warning). |
| **Weak-Knee Safety Constraint** | Zero loaded knee flexion, shear, or impact. Excludes squats, lunges, split squats, step-ups, leg extensions, jumps, and heavy leg drive. | Enforced by `KneeLoad::None` on all active catalog entries, explicit form cues (e.g., relaxed feet on bench press, straight-leg soft-bend on inverted rows), and 1-tap safe swaps restricted to same `swap_group_id`. |

---

## 3. Workout Regimen Specifications

### 3.1 Macro Training Parameters

| Parameter | Standard Mode (Default) | Express / Fallback Mode |
| :--- | :--- | :--- |
| **Weekly Split** | **4-Day Upper Push/Pull** (`Push A`, `Pull A + Core`, Rest, `Push B`, `Pull B + Core`, Rest, Rest) | **3-Day Mode** (`Push A`, `Pull A + Core`, `Full Upper + Core` synthesized from Push B/Pull B compounds) |
| **Session Duration** | **40–45 min** (5 min warm-up checklist, 30–35 min working sets, 5 min cooldown) | **25-Min Express Mode** (uses `express_sets` per exercise, e.g., 4->3 compounds, 3->2 isolations; caps rest at 60–75s) |
| **Weekly Volume Targets** | **12–16 direct sets/wk** for Chest, Back, Shoulders; **8–12 direct sets/wk** for Biceps, Triceps, Core | Minimum effective dose: 8–10 major / 6 minor |
| **Intensity Target** | **RIR (Reps in Reserve) `1–2`** on all working sets | Sets logged at `RIR 0` increment session fatigue score |
| **Tempo Notation** | `E-B-C-T` (Eccentric-BottomPause-Concentric-TopPause). Compounds: `3-1-1-0`, Isolations: `2-1-1-0` | Slower eccentrics extend hypertrophy stimulus at the 52.5 lb ceiling |
| **Rest Intervals** | Compounds: `90–120s`, Isolations & Core: `60s` | Auto-starts countdown on set log; customizable per user |
| **Progression Engine** | **Double Progression** (auto-computed in Rust from last completed non-deload session) | **52.5 lb / Bodyweight Ceiling Rule:** progress via tempo (`4-1-1-0`), 2s pause, or +1 set (max 4) |
| **Deload Protocol** | Every **6th week** (configurable 4–8 wks) OR auto-prompted after 2 consecutive stalled/high-fatigue (`>=4/5`) sessions | Drops dumbbell weight by 2 dial notches and reduces working sets by 40% (`floor`, min 2 sets) |

### 3.2 Built-In Warm-Up & Cooldown Checklists (Per Session)
- **Warm-Up (5 min, collapsible pre-workout card):**
  1. Arm circles — 30s forward / 30s backward.
  2. Scapular push-ups on Dip Bar (`Low 79 cm`) — 12 reps.
  3. Doorway / wall chest opener — 30s.
  4. **Ramp-Up Sets on Exercise 1** (auto-calculated from target weight, snapped to nearest PowerBell notch, marked `is_warmup = true`, excluded from weekly working volume):
     - Warm-up Set 1: `10 reps @ ~40% target weight`
     - Warm-up Set 2: `5 reps @ ~65% target weight`
- **Cooldown (3–5 min, post-session summary drawer):**
  1. Assisted lat stretch holding Dip Bar (`High 93 cm`) — 30s/side.
  2. Seated bench thoracic rotation — 30s/side.
  3. Wrist flexor & extensor stretch — 30s.

### 3.3 Complete Seed Exercise Matrix (22 Verified Knee-Safe Exercises)

#### Day 1 — `push_a` (Horizontal Chest, Delts, Triceps | ~42 min)
| Order | ID | Name | Equipment & Setup | Std / Exp Sets | Reps / Sec | Tempo | Rest | Primary / Secondary Muscles | Swap Group | Key Knee-Safe Form Cue |
| :---: | :--- | :--- | :--- | :---: | :---: | :---: | :---: | :--- | :--- | :--- |
| 1 | `flat_db_press` | Flat Dumbbell Bench Press | PowerBells + Bench `Flat0` | 4 / 3 | 8–10 | 3-1-1-0 | 120s | `chest_mid` / `front_delts, triceps` | `horiz_push` | Feet flat and relaxed; zero leg drive. |
| 2 | `chest_dips` | Chest Dips (Forward Lean) | Dip Bar `High93Cm` | 3 / 2 | 8–12 | 3-1-1-0 | 90s | `chest_lower` / `triceps, front_delts` | `dip_push` | Cross ankles loosely behind; do not kick legs to assist. |
| 3 | `seated_db_ohp` | Seated Dumbbell Overhead Press | PowerBells + Bench `Upright85` | 3 / 2 | 8–12 | 2-0-1-0 | 90s | `front_delts` / `side_delts, triceps` | `vert_push` | Press back firmly into upright pad; keep knees neutral. |
| 4 | `seated_lat_raise` | Seated Lateral Raises | PowerBells + Bench `Upright85` | 3 / 2 | 12–15 | 2-1-1-0 | 60s | `side_delts` / `traps` | `lat_delt` | Stay seated upright; zero hip/knee momentum. |
| 5 | `flat_db_skullcrusher` | Flat DB Skull Crushers | PowerBells + Bench `Flat0` | 3 / 2 | 10–15 | 3-0-1-0 | 60s | `triceps` / — | `tri_iso` | Feet flat and passive; pivot strictly at elbows. |

#### Day 2 — `pull_a` (Back Thickness, Rear Delts, Biceps, Abs | ~44 min)
| Order | ID | Name | Equipment & Setup | Std / Exp Sets | Reps / Sec | Tempo | Rest | Primary / Secondary Muscles | Swap Group | Key Knee-Safe Form Cue |
| :---: | :--- | :--- | :--- | :---: | :---: | :---: | :---: | :--- | :--- | :--- |
| 1 | `cs_db_row_neutral` | Chest-Supported DB Row (Neutral) | PowerBells + Bench `Incline30` | 4 / 3 | 8–12 | 2-1-1-0 | 90s | `lats, upper_back` / `biceps, rear_delts` | `horiz_pull` | Chest glued to 30° pad; shins/feet rest lightly behind. |
| 2 | `inv_row_overhand` | Inverted Bodyweight Row (Overhand) | Dip Bar `Mid86Cm` | 3 / 2 | 8–12 | 2-1-1-0 | 90s | `upper_back, lats` / `rear_delts, biceps` | `bw_pull` | Legs straight, heels planted, soft micro-bend; swap to CS DB Row if knees feel tension. |
| 3 | `flat_db_pullover` | Flat Bench DB Pullover | PowerBells (1x) + Bench `Flat0` | 3 / 2 | 10–12 | 3-1-1-0 | 75s | `lats` / `chest_mid, core` | `lat_iso` | Lie lengthwise on bench; feet flat and relaxed. |
| 4 | `cs_rear_delt_fly` | Chest-Supported Rear Delt Flyes | PowerBells + Bench `Incline30` | 3 / 2 | 12–15 | 2-1-1-0 | 60s | `rear_delts` / `upper_back` | `rear_delt` | Prone on 30° bench; sweep elbows wide with light weight. |
| 5 | `incline_db_curl` | Incline Dumbbell Bicep Curls | PowerBells + Bench `Incline45` | 3 / 2 | 10–12 | 3-0-1-0 | 60s | `biceps` / `forearms` | `bi_iso` | Full back support at 45°; arms hang straight down. |
| 6 | `dip_bar_leg_raise` | Parallel Bar Knee / Leg Raises | Dip Bar `High93Cm` | 3 / 2 | 10–15 | 2-1-1-0 | 60s | `core` / — | `core_dyn` | Suspended off floor; curl pelvis upward slowly without swinging. |

#### Day 4 — `push_b` (Upper Chest, Full Shoulders, Triceps | ~44 min)
| Order | ID | Name | Equipment & Setup | Std / Exp Sets | Reps / Sec | Tempo | Rest | Primary / Secondary Muscles | Swap Group | Key Knee-Safe Form Cue |
| :---: | :--- | :--- | :--- | :---: | :---: | :---: | :---: | :--- | :--- | :--- |
| 1 | `incline_db_press` | Incline Dumbbell Bench Press | PowerBells + Bench `Incline30` | 4 / 3 | 8–12 | 3-1-1-0 | 120s | `chest_upper` / `front_delts, triceps` | `horiz_push` | Lock upper back into 30° pad; feet relaxed on floor. |
| 2 | `upright_tricep_dips` | Upright Triceps Dips | Dip Bar `High93Cm` | 3 / 2 | 8–12 | 3-0-1-0 | 90s | `triceps` / `chest_lower, front_delts` | `dip_push` | Keep torso vertical, elbows tucked; legs suspended. |
| 3 | `flat_db_fly` | Flat Dumbbell Chest Flyes | PowerBells + Bench `Flat0` | 3 / 2 | 10–15 | 3-1-1-0 | 75s | `chest_mid` / `front_delts` | `chest_iso` | Soft elbow bend; passive lower body on flat bench. |
| 4 | `seated_arnold_press` | Seated Arnold Press | PowerBells + Bench `Upright85` | 3 / 2 | 10–12 | 2-0-1-0 | 90s | `front_delts, side_delts` / `triceps` | `vert_push` | Rotate palms smoothly from chin to overhead; seated upright. |
| 5 | `incline_bar_pushup` | Incline Push-Ups (Hands on Bar) | Dip Bar `Low79Cm` | 2 / 2 | 10–20 | 2-0-1-0 | 60s | `chest_mid` / `core, triceps` | `bw_push` | Rigid plank from toes; keep knees unlocked (micro-bend), zero knee flexion. |
| 6 | `seated_oh_tri_ext` | Seated Overhead DB Triceps Ext. | PowerBells (1x) + Bench `Upright85` | 3 / 2 | 10–15 | 2-1-1-0 | 60s | `triceps` / — | `tri_iso` | Cup single PowerBell overhead; keep torso braced against pad. |

#### Day 5 — `pull_b` (Back Width, Traps, Brachialis, Isometric Core | ~42 min)
| Order | ID | Name | Equipment & Setup | Std / Exp Sets | Reps / Sec | Tempo | Rest | Primary / Secondary Muscles | Swap Group | Key Knee-Safe Form Cue |
| :---: | :--- | :--- | :--- | :---: | :---: | :---: | :---: | :--- | :--- | :--- |
| 1 | `cs_db_row_wide` | Chest-Supported Wide-Grip DB Row | PowerBells + Bench `Incline30` | 4 / 3 | 10–12 | 2-1-1-0 | 90s | `upper_back, rear_delts` / `traps, biceps` | `horiz_pull` | Pull elbows 45–60° wide; chest anchored to 30° bench. |
| 2 | `inv_row_underhand` | Inverted Bodyweight Row (Underhand) | Dip Bar `Mid86Cm` | 3 / 2 | 8–12 | 2-1-1-0 | 90s | `lats, biceps` / `upper_back` | `bw_pull` | Supinated grip; straight legs with soft micro-bend on heels. |
| 3 | `seated_db_shrug` | Seated Dumbbell Shrugs | PowerBells + Bench `Upright85` | 3 / 2 | 12–15 | 2-2-1-0 | 60s | `traps` / `forearms` | `trap_iso` | Seated on edge of bench; 2-second peak squeeze at top. |
| 4 | `seated_hammer_curl` | Seated Dumbbell Hammer Curls | PowerBells + Bench `Upright85` | 3 / 2 | 10–12 | 2-1-1-0 | 60s | `biceps, forearms` / — | `bi_iso` | Neutral palms throughout; zero torso swing. |
| 5 | `dip_bar_lsit_hold` | Dip Bar L-Sit / Tuck Hold | Dip Bar `High93Cm` | 3 / 2 | 20–40s | Isometric | 60s | `core` / `triceps` | `core_iso` | Depress shoulders hard; hold tucked knees or straight legs suspended. |
| 6 | `seated_db_calf_raise` *(Optional, OFF by default)* | Seated DB Calf Raise | PowerBells + Bench `Flat0` | 3 / 2 | 15–20 | 2-2-1-0 | 45s | `calves` / — | `calf_iso` | Place dumbbells on **mid-thigh** (never on kneecaps); zero knee angle change. |

#### Built-In Extra Swap-Pool Exercises (Pre-Seeded for 1-Tap Swaps, All `KneeLoad::None`)
- `floor_press_db` (`horiz_push`, Flat floor / PowerBells — shoulder-friendly bench press swap)
- `bench_dips_supported` (`dip_push`, Dip Bar `Low79Cm` — easier dip regression if `chest_dips` is too heavy)
- `cs_incline_curl_spider` (`bi_iso`, Bench `Incline30` prone — strict spider curl swap)
- `seated_front_raise` (`vert_push`, Bench `Upright85` — overhead press swap for shoulder fatigue)
- `dead_bug_bench` (`core_dyn`, Bench `Flat0` supine — low-fatigue core swap)

---

## 4. Architecture & Repository Structure

### 4.1 Why Embedded Rust + Flutter (No Remote Backend)
- **Rust (`rust/`):** Owns SQLite (`rusqlite` with `bundled` feature), schema migrations, seed data, strict domain types, Double Progression engine, Muscle Recovery calculator, 1RM & tonnage analytics, deload detection, and JSON/CSV export.
- **Bridge (`flutter_rust_bridge` v2, `^2.13.0`):** Generates zero-boilerplate type-safe Dart bindings directly from Rust structs, enums, and functions.
- **Flutter (`lib/`):** Renders thumb-zone gym UI, custom SVG visualizers, Riverpod state management, native haptics/audio chime, and screen wake lock.
- **Future-Proof Workspace:** `rust/` is structured as a Cargo workspace (`crates/iron_core` + `crates/iron_bridge`). If cloud sync is ever wanted later, add `crates/iron_server` (`axum`) reusing `iron_core` without touching app logic.

### 4.2 Target Directory Layout

```text
irondial/
├── SPEC.md
├── pubspec.yaml
├── flutter_rust_bridge.yaml
├── rust/
│   ├── Cargo.toml                  # Cargo workspace root
│   └── crates/
│       ├── iron_core/              # Pure Rust domain + SQLite + algorithms (zero Flutter deps)
│       │   ├── Cargo.toml
│       │   └── src/
│       │       ├── lib.rs
│       │       ├── models.rs       # Domain structs, enums, PowerBell dial invariants
│       │       ├── seed.rs         # 22+ exercises, 4-day & 3-day templates, warm-up/cooldown
│       │       ├── db.rs           # rusqlite migrations & CRUD repositories
│       │       ├── progression.rs  # Double progression, ceiling rules, deload & ramp-up math
│       │       ├── recovery.rs     # 72h weighted muscle fatigue & recovery decay engine
│       │       ├── analytics.rs    # Epley 1RM, weekly volume meters, tonnage, streaks
│       │       └── portability.rs  # JSON full backup/restore + CSV workout export
│       └── iron_bridge/            # Thin FRB v2 facade exposing iron_core to Dart
│           ├── Cargo.toml
│           └── src/
│               ├── lib.rs
│               └── api.rs          # Public #[frb] API functions + AppState handle
├── lib/
│   ├── main.dart
│   ├── src/rust/                   # Auto-generated by flutter_rust_bridge_codegen
│   ├── app/
│   │   ├── theme.dart              # High-contrast gym dark mode + light mode tokens
│   │   └── router.dart             # GoRouter 5-tab navigation + full-screen workout player
│   ├── providers/                  # Riverpod AsyncNotifiers wrapping Rust bridge calls
│   ├── features/
│   │   ├── dashboard/              # Today card, SVG Muscle Recovery Map, weekly strip
│   │   ├── workout_player/         # Dial wheel picker, bench/dip badges, rest timer ring, swap sheet
│   │   ├── analytics/              # Volume target bars, PowerBell 1RM ladder chart, heatmap
│   │   ├── history/                # Session feed, PR badges, JSON/CSV export/import
│   │   └── settings/               # Units, bodyweight, dial increments editor, split & deload config
│   └── widgets/
│       ├── muscle_body_svg.dart    # Interactive front/back SVG heatmap
│       ├── powerbell_dial.dart     # 15-notch tactile dial wheel widget
│       ├── equipment_badges.dart   # Bench angle (0°/30°/45°/85°) + Dip bar height SVG badges
│       └── rest_timer_drawer.dart  # Circular countdown + haptics + audio chime + "Next Up" cue
├── assets/
│   ├── svg/                        # Front/back muscle paths, bench angles, dip bar silhouettes
│   └── audio/                      # Short chime WAV for rest completion
└── test/                           # Flutter widget & provider unit tests (mocked bridge)
```

### 4.3 Verified Flutter & Rust Dependencies
- **Rust (`iron_core`):** `rusqlite` (`features = ["bundled"]`), `serde`, `serde_json`, `chrono`, `uuid`, `csv`, `thiserror`.
- **Rust (`iron_bridge`):** `flutter_rust_bridge = "=2.13.0"` (pin exact patch matching Dart package).
- **Flutter (`pubspec.yaml`):**
  - `flutter_rust_bridge: ^2.13.0`
  - `flutter_riverpod: ^2.6.1`
  - `go_router: ^14.6.0`
  - `fl_chart: ^0.70.0` (1RM ladder charts & volume trends)
  - `flutter_svg: ^2.0.17` (equipment icons & muscle map)
  - `wakelock_plus: ^1.2.10` (keep screen awake during active workout)
  - `audioplayers: ^6.1.0` (non-ducking rest-complete chime)
  - `path_provider: ^2.1.5` (local SQLite DB file location)
  - `share_plus: ^10.1.4` & `file_picker: ^8.1.7` (JSON/CSV export & restore)

---

## 5. Rust Core Data Models, SQLite Schema & Algorithms

### 5.1 Canonical Rust Domain Types (`iron_core/src/models.rs`)

```rust
use serde::{Deserialize, Serialize};

pub const DEFAULT_POWERBELL_INCREMENTS_LBS: [f64; 15] = [
    5.0, 7.5, 10.0, 12.5, 15.0, 17.5, 20.0, 22.5, 25.0, 30.0, 35.0, 40.0, 45.0, 50.0, 52.5,
];

pub const DIP_BAR_MAX_LOAD_LBS: f64 = 286.6; // 130 kg Decathlon TS100 limit

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum WeightUnit { Lbs, Kg }

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum SplitMode { FourDay, ThreeDay }

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum KneeLoad { None } // Compile-time safety guarantee for v1 catalog

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum BenchAngle { None, Flat0, Incline30, Incline45, Upright85 }

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum DipBarHeight { None, Low79Cm, Mid86Cm, High93Cm }

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum LoadType { DumbbellPerHand, SingleDumbbell, Bodyweight, IsometricSeconds }

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum MuscleGroup {
    ChestUpper, ChestMid, ChestLower,
    Lats, UpperBack, Traps,
    FrontDelts, SideDelts, RearDelts,
    Biceps, Triceps, Forearms, Core, Calves,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum RecoveryZone { Fatigued, Recovering, Ready } // <24h, 24-48h, >=48h

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UserSettings {
    pub unit: WeightUnit,
    pub bodyweight_lbs: f64,
    pub split_mode: SplitMode,
    pub express_mode_default: bool,
    pub include_optional_calves: bool,      // default: false
    pub deload_frequency_weeks: u8,         // default: 6
    pub haptics_enabled: bool,              // default: true
    pub sound_enabled: bool,                // default: true
    pub rest_compound_sec: u16,             // default: 105
    pub rest_isolation_sec: u16,            // default: 60
    pub dial_increments_lbs: Vec<f64>,      // default: DEFAULT_POWERBELL_INCREMENTS_LBS
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ExerciseDefinition {
    pub id: String,
    pub name: String,
    pub uses_powerbells: bool,
    pub bench_angle: BenchAngle,
    pub dip_bar_height: DipBarHeight,
    pub knee_load: KneeLoad,
    pub load_type: LoadType,
    pub primary_muscles: Vec<MuscleGroup>,
    pub secondary_muscles: Vec<MuscleGroup>,
    pub tempo: String,
    pub form_cues: Vec<String>,
    pub swap_group_id: String,
    pub svg_pose_key: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PlannedExercise {
    pub exercise_id: String,
    pub target_sets: u8,
    pub express_sets: u8,
    pub rep_min: u16, // or seconds_min for IsometricSeconds
    pub rep_max: u16, // or seconds_max for IsometricSeconds
    pub target_rir: u8,
    pub rest_seconds: u16,
    pub is_optional: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NextTargetRecommendation {
    pub suggested_weight_lbs: f64,
    pub suggested_reps: u16,
    pub suggested_sets: u8,
    pub badge: Option<String>, // e.g., "LEVEL UP DIAL", "DELOAD", "CEILING TEMPO"
    pub rationale: String,
    pub warmup_sets: Vec<(f64, u16)>, // (snapped_weight_lbs, reps) for Exercise 1
}
```

### 5.2 SQLite Schema (`iron_core/src/db.rs`)
- `schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL)`
- `user_settings(id INTEGER PRIMARY KEY CHECK (id = 1), json_blob TEXT NOT NULL, updated_at TEXT NOT NULL)`
- `exercises(id TEXT PRIMARY KEY, json_blob TEXT NOT NULL)` (seeded idempotently on boot)
- `workout_templates(id TEXT PRIMARY KEY, split_mode TEXT NOT NULL, day_order INTEGER NOT NULL, title TEXT NOT NULL, json_blob TEXT NOT NULL)`
- `workout_sessions(id TEXT PRIMARY KEY, template_id TEXT NOT NULL, started_at TEXT NOT NULL, ended_at TEXT, week_number INTEGER NOT NULL, is_deload INTEGER NOT NULL, is_express INTEGER NOT NULL, total_volume_lbs REAL NOT NULL, perceived_fatigue INTEGER, notes TEXT)`
- `logged_sets(id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE, exercise_id TEXT NOT NULL, swapped_from_id TEXT, exercise_order INTEGER NOT NULL, set_number INTEGER NOT NULL, weight_lbs REAL NOT NULL, reps INTEGER NOT NULL, rir INTEGER NOT NULL, is_warmup INTEGER NOT NULL, completed_at TEXT NOT NULL)`
- **Indexes:** `idx_sessions_started_at`, `idx_sets_session_id`, `idx_sets_exercise_completed`.

### 5.3 Core Deterministic Algorithms (Mandatory Unit Tests)

1. **PowerBell Dial Snapper (`snap_to_dial(weight, increments)` & `step_dial(current, delta, increments)`):**
   - Snaps any computed load (e.g., 40% warm-up, deload drop) to the nearest value in `increments` (ties round down for safety).
   - Stepping `+1` from `25.0` MUST yield `30.0`; stepping `+1` from `50.0` MUST yield `52.5`; stepping `+1` from `52.5` clamps at `52.5`.
2. **Double Progression Engine (`recommend_next_target`):**
   - Ignore warmup sets (`is_warmup == true`).
   - **Deload Branch (`is_deload == true`):**
     - `suggested_sets = max(2, floor(target_sets * 0.6))`.
     - If dumbbell load: `step_dial(last_working_weight, -2, increments)`.
     - Badge: `"DELOAD"`.
   - **No History Branch:**
     - Return conservative starter weight (`10.0 lbs` isolations / `15.0 lbs` compounds, snapped to dial) or `bodyweight_lbs`, `suggested_reps = rep_min`, rationale `"First session — establish baseline at RIR 2"`.
   - **Dumbbell Progression Branch (`DumbbellPerHand` / `SingleDumbbell`):**
     - If ALL working sets in the previous session satisfied `reps >= rep_max` AND `rir >= 1`:
       - If `last_weight < max(increments)`: bump `step_dial(last_weight, +1, increments)`, reset `suggested_reps = rep_min`, badge `"LEVEL UP DIAL"`.
       - If `last_weight == max(increments)` (52.5 lb ceiling): keep `52.5`, reset `suggested_reps = rep_min`, badge `"CEILING TEMPO"`, rationale `"Max dial reached — use 4-1-1-0 tempo + 2s pause or add 1 set (max 4)"`.
     - Else if average RIR `== 0` and average reps `< rep_min`: keep weight, hold reps, badge `"HOLD & RECOVER"`.
     - Else: keep `last_weight`, suggest `min(last_min_reps + 1, rep_max)`.
   - **Bodyweight / Isometric Branch:**
     - If all working sets hit `>= rep_max` at `RIR >= 1`: suggest adding `+1 set (max 4)` or `+5s / slower 4-1-1-0 tempo` (never exceeds `DIP_BAR_MAX_LOAD_LBS`).
   - **Warm-Up Generator (Exercise 1 only):** `[snap(0.40 * target), 10 reps]` and `[snap(0.65 * target), 5 reps]`.
3. **Muscle Recovery Calculator (`compute_muscle_recovery(sessions, now_utc)`):**
   - Scan all non-warmup sets completed in the past `72 hours`.
   - For each muscle, find the most recent qualifying stimulus where cumulative weighted sets (`1.0` primary, `0.5` secondary) `>= 1.0`.
   - Elapsed hours since last stimulus:
     - `0..24h` -> `RecoveryZone::Fatigued` (Red `#EF4444`)
     - `24..48h` -> `RecoveryZone::Recovering` (Amber `#F59E0B`)
     - `>= 48h` or untrained -> `RecoveryZone::Ready` (Green `#22C55E`)
4. **Deload Auto-Trigger (`should_suggest_deload(sessions, settings)`):**
   - Returns `true` if `current_week % settings.deload_frequency_weeks == 0` OR the last 2 completed sessions both have `perceived_fatigue >= 4` and zero rep/weight progressions.
5. **Analytics (`compute_analytics`):**
   - Estimated 1RM (Epley): `weight * (1.0 + reps / 30.0)` (for `reps == 1`, returns `weight`).
   - Session tonnage: `sum(weight_lbs * reps * multiplier)` where `multiplier = 2.0` for `DumbbellPerHand`, `1.0` for `SingleDumbbell` / `Bodyweight`, `0.0` for `IsometricSeconds` (tracked separately as total hold seconds).
   - Weekly muscle sets: rolling 7-day direct (`1.0x`) + indirect (`0.5x`) sets per `MuscleGroup` against target ranges (`12–16` major, `8–12` arms/core).

---

## 6. Mobile UX & Visual Specification (Flutter)

### Design Principles
- **Gym-Floor Ergonomics:** Default high-contrast Dark Theme (`#0B0F17` canvas, `#151C28` cards, crisp high-legibility typography), large tap targets (`>= 48dp`), bottom-half thumb-zone controls for one-handed operation between sets.
- **Visual-First Setup:** Never make the user read paragraphs mid-workout. Every exercise shows compact visual icons for **Bench Angle**, **Dip Bar Height**, and **PowerBell Dial Value**.

### The 5 Screens
1. **Today Dashboard (`/`)**
   - **Hero Split Card:** Next scheduled workout (`Day 1: Push A`), est. duration (`42 min`), required equipment icons, **Express 25-Min toggle**, **Deload Banner** (when triggered), and primary **"Start Workout"** button.
   - **Interactive Front/Back SVG Muscle Heatmap:** Toggle Front/Back view; muscles shaded Red/Amber/Green from `compute_muscle_recovery`. Tapping a muscle shows hours since trained and weekly sets completed vs. target.
   - **Weekly Consistency Strip:** 7-day completion dots + active streak + mesocycle week badge (`Week 2 of 6`).
2. **Active Workout Player (`/workout/:sessionId` — Full-Screen Modal)**
   - **Top Bar:** Elapsed session timer, exercise pill stepper (`1..N`), Warm-up checklist pill, Finish/Discard menu. Enables `WakelockPlus.enable()` on entry and disables on exit.
   - **Setup & Cue Card:** Exercise name, SVG Bench Angle badge (`30° Incline`) / Dip Bar badge (`High 93cm`), PowerBell visual dial chip (`22.5 lb`), 1-line knee-safe cue, and `"Swap"` button (opens bottom sheet filtered strictly to same `swap_group_id`).
   - **Smart Ghost Banner:** Shows `"Last: 20 lb × 10, 10, 10"` + progression badge (`LEVEL UP DIAL -> 22.5 lb × 8`) + optional 2-set Warm-Up toggle for Exercise 1.
   - **Logged Sets List:** Clean compact rows showing completed sets with 1-tap edit/delete.
   - **Bottom Thumb-Zone Logger:**
     - **PowerBell Dial Wheel:** Horizontal tactile scroll/stepper locked strictly to `dial_increments_lbs` (hidden/replaced with Bodyweight or Hold-Seconds control for dip-bar moves).
     - **Rep / Seconds Stepper** (`-` / `+`) + **RIR Pills** (`0`, `1`, `2`, `3+`).
     - Full-width **`✓ LOG SET`** CTA.
   - **Auto-Rest Timer Drawer:** Slides up immediately on set log with circular countdown ring, `-15s / +15s / Skip`, haptic pulse + gentle audio chime at `0:00`, and **"Next Up" setup preview** (e.g., *"Next: Upright 85° · Dial 15 lb"* so adjustments happen during rest).
   - **End-of-Session Summary Modal:** Total tonnage, PR badges, 1–5 Perceived Fatigue picker, optional Cooldown checklist, and Save button.
3. **Visual Analytics (`/analytics`)**
   - **Weekly Muscle Volume Meters:** Color-coded progress bars (`Under`, `Optimal 12–16`, `High`) per muscle group.
   - **PowerBell Ladder Chart (`fl_chart`):** Select any exercise to view estimated 1RM trend with annotated markers whenever a new PowerBell dial notch was unlocked.
   - **Consistency Calendar Heatmap:** Monthly session grid shaded by workout completion.
4. **History & Portability (`/history`)**
   - Chronological list of past sessions with expandable set breakdowns, PR tags, and session notes.
   - **1-Tap Export JSON** (full lossless backup), **Import JSON** (validated restore with schema check), and **Export CSV** (flat set log for spreadsheets).
5. **Equipment & Program Settings (`/settings`)**
   - Weight unit toggle (`lbs` / `kg`), Bodyweight input, `4-Day` vs `3-Day` split selector, Express default toggle, Optional Seated Calf Raise toggle (default `OFF`), Deload cycle interval (`4–8 weeks` + manual "Start Deload Week" button), Rest timer defaults, Haptics/Sound toggles, and **PowerBell Dial Increments Editor** (with "Reset to Cube Club 5–52.5 lb Default").

---

## 7. Phased Build Plan & TDD Acceptance Matrix

Use this exact sequence in `writing-plans`. Do not start Milestone N+1 until Milestone N passes every verification command.

### Milestone 1 — Workspace Scaffold & Rust Core Domain (TDD First)
- **Deliverables:** Initialize Flutter project + Cargo workspace (`iron_core`, `iron_bridge`) + `flutter_rust_bridge` v2 config; implement `models.rs`, `seed.rs` (all 22 exercises + 5 swaps + 4-day & 3-day templates), and `db.rs` with migrations.
- **TDD Acceptance Tests (`cargo test`):**
  - `test_seed_idempotency`: Running seed twice creates exact expected row counts with zero duplicates.
  - `test_knee_safety_invariant`: Every seeded exercise asserts `knee_load == KneeLoad::None`.
  - `test_dial_snapper_boundaries`: Validates exact 15 increments (`25.0 -> 30.0`, `50.0 -> 52.5`, clamp at `5.0` and `52.5`, warm-up snapping).
  - `test_crud_session_roundtrip`: Create session, log sets, swap exercise, finish session, reload from SQLite file.

### Milestone 2 — Progression, Recovery, Analytics & Portability Engine (Pure Rust TDD)
- **Deliverables:** Implement `progression.rs`, `recovery.rs`, `analytics.rs`, `portability.rs`, and expose clean `#[frb]` API surface in `iron_bridge/src/api.rs`.
- **TDD Acceptance Tests (`cargo test`):**
  - `test_double_progression_level_up`: All sets at `rep_max` and `RIR >= 1` advances exactly one dial notch and resets reps to `rep_min`.
  - `test_ceiling_rule_at_52_5_lbs`: At `52.5 lbs`, recommends tempo/pause upgrade instead of exceeding dial max.
  - `test_deload_drops_two_notches_and_40pct_sets`: Verifies exact deload math and `min 2 sets` floor.
  - `test_muscle_recovery_decay_zones`: Verifies Red (`<24h`), Amber (`24–48h`), Green (`>=48h`) with primary `1.0x` / secondary `0.5x` weights.
  - `test_json_backup_restore_lossless` & `test_csv_export_headers_and_rows`.

### Milestone 3 — Flutter App Shell, Dashboard & Active Workout Player
- **Deliverables:** Theme, GoRouter navigation, Riverpod providers bound to generated FRB Dart API, Today Dashboard + interactive Front/Back SVG Muscle Heatmap, Active Workout Player with PowerBell Dial Wheel, Bench/Dip SVG Badges, Warm-up/Cooldown drawers, 1-tap safe swap, Wakelock, and Auto-Rest Timer with haptics + audio.
- **Verification (`flutter analyze` + `flutter test`):**
  - Widget test: PowerBell dial stepper only emits values from the 15-notch array.
  - Widget test: Logging a set automatically opens the rest timer drawer with exercise-specific rest seconds and "Next Up" preview.
  - Widget test: Swap sheet displays only exercises sharing `swap_group_id`.
  - Widget test: Optional seated calf raise is hidden on Day 5 unless enabled in Settings.

### Milestone 4 — Analytics, History, Settings & Mobile Polish
- **Deliverables:** Weekly muscle volume progress bars, `fl_chart` PowerBell 1RM Ladder Chart, monthly consistency heatmap, History detail view, JSON/CSV share & import flows, Settings screen with custom dial editor, and Android debug build verification.
- **Verification:**
  - Full green pass across `cargo test --workspace`, `cargo clippy --workspace -- -D warnings`, `flutter analyze`, `flutter test`, and `flutter build apk --debug` (if Android SDK present).