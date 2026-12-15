import '../src/rust/api.dart' as rust;

/// Kilograms per pound, the exact conversion factor used both ways.
const double kgPerLb = 0.45359237;

/// Shared weight display formatting (SPEC §2).
///
/// Canonical storage is ALWAYS lbs (`UserSettings`/`LoggedSet` fields
/// are `*_lbs`); kg is a display-only conversion: `lbs * 0.45359237`,
/// rounded to the nearest 0.5 kg (ties round half away from zero,
/// Dart's [double.round] behavior). Every screen that shows a weight
/// in lbs must go through [formatWeight] so the Settings unit toggle
/// actually changes display everywhere.
///
/// [kgValue] is the numeric helper behind [formatWeightValue]:
/// `52.5 lb -> 24.0 kg`, `25 lb -> 11.5 kg`, `20 lb -> 9.0 kg`.
double kgValue(double lbs) {
  if (!lbs.isFinite) return lbs;
  return (lbs * kgPerLb * 2).round() / 2;
}

/// Exact inverse of the lbs→kg conversion (`kg / 0.45359237`), for
/// turning a user-entered kg display value back into canonical lbs
/// storage (e.g. the Settings bodyweight/dial-increment editors in
/// kg mode). No rounding: display rounding already happened in
/// [kgValue], so `kgValue(kgToLbs(80)) == 80.0`.
double kgToLbs(double kg) {
  if (!kg.isFinite) return kg;
  return kg / kgPerLb;
}

/// Numeric part only, without a unit suffix and without a trailing
/// `.0` (`20`, `22.5`, `9`, `11.5`).
String formatWeightValue(double lbs, rust.WeightUnit unit) {
  final value = switch (unit) {
    rust.WeightUnit.lbs => lbs,
    rust.WeightUnit.kg => kgValue(lbs),
  };
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toString();
}

/// Full display string with unit suffix: `20 lb`, `22.5 lb`, `9 kg`,
/// `11.5 kg`.
String formatWeight(double lbs, rust.WeightUnit unit) =>
    '${formatWeightValue(lbs, unit)} '
    '${unit == rust.WeightUnit.kg ? 'kg' : 'lb'}';

/// Measurement value in the display unit for [unit]: canonical cm
/// stays cm in kg mode and converts to inches (`cm / 2.54`, exact)
/// in lbs mode (spec §UI Tracker tab).
double cmToDisplay(double cm, rust.WeightUnit unit) => switch (unit) {
  rust.WeightUnit.kg => cm,
  rust.WeightUnit.lbs => cm / 2.54,
};

/// Inverse of [cmToDisplay]: a user-entered display value back to
/// canonical cm (`inch * 2.54` in lbs mode).
double displayToCm(double display, rust.WeightUnit unit) => switch (unit) {
  rust.WeightUnit.kg => display,
  rust.WeightUnit.lbs => display * 2.54,
};

/// Epley estimated 1RM in lbs: `weight * (1 + reps / 30)`, with
/// `reps == 1` returning the weight itself (SPEC §5.3).
///
/// This intentionally duplicates the Rust core's
/// `analytics::estimate_1rm` in Dart: the bridge exposes only the
/// overall best 1RM per exercise (`best1RmForExercise`), while the
/// Analytics ladder and History PR tags need
/// per-set/per-session values computed client-side. Keep the formula
/// in sync with core.
double estimate1RmLbs(double weightLbs, int reps) {
  if (!weightLbs.isFinite || weightLbs <= 0 || reps <= 0) return 0;
  if (reps == 1) return weightLbs;
  return weightLbs * (1 + reps / 30);
}
