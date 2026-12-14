//! `iron_bridge` — thin FRB v2 facade over `iron_core` (SPEC §4.1/§4.3).
//!
//! The Dart-facing surface lives in [`api`] (`crate::api` is the FRB
//! codegen `rust_input`). [`AppState`] owns the single `IronDb` behind
//! a `Mutex` (`IronDb` is `Send`-but-not-`Sync`); see `api` module docs
//! for locking, next-workout, warm-up-gating, tonnage, and
//! import-REPLACE rules.
//!
//! The `flutter_rust_bridge` runtime crate (=2.13.0 per SPEC §4.3) is
//! a plain dependency (verified to build on the installed rustc), so
//! generated code (`frb_generated`) links it directly. The only
//! `#[frb(...)]` attributes are `mirror` placeholders for `iron_core`
//! types in `api` (see there); the hand-written API itself is plain
//! functions compilable with plain `cargo`.

mod frb_generated; /* AUTO INJECTED BY flutter_rust_bridge (below the inner doc comments, which must come first). */

pub mod api;

pub use api::{AppState, BridgeError, BridgeResult, TodayExerciseEntry, TodayWorkout};
// NOTE: iron_core types are deliberately not re-exported here. They are
// re-exported from `api` (required for FRB mirroring), and a second
// re-export at the crate root makes codegen emit duplicate opaque
// Dart stubs for them in lib.dart.
