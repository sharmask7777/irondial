import '../src/rust/api.dart' as rust;

/// Local-date helpers for the fitness tracker (spec §Bridge API /
/// §Scoring): the Rust core works purely on `YYYY-MM-DD` local-date
/// strings and explicit `as_of` instants, so Dart owns deriving those
/// strings from local [DateTime]s.

/// `YYYY-MM-DD` for [dt]'s *local* calendar date, zero-padded.
///
/// Non-local inputs are converted with [DateTime.toLocal] first, so a
/// `DateTime.utc` late-night instant lands on its local date, never
/// its UTC date.
String localDateString(DateTime dt) {
  final local = dt.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  return '${local.year.toString().padLeft(4, '0')}-$month-$day';
}

/// End of the local day named by [dateStr] (`YYYY-MM-DD`): the last
/// microsecond of the local day (`23:59:59.999999`). Used as the
/// `as_of` instant for historic readiness scores so later sessions
/// never change them (and same-day sessions at 23:59:59.xxx count).
///
/// Throws [FormatException] on a malformed [dateStr].
DateTime endOfLocalDay(String dateStr) {
  final parsed = _parseCalendarDate(dateStr);
  if (parsed == null) {
    throw FormatException('expected a YYYY-MM-DD date', dateStr);
  }
  return DateTime(parsed.year, parsed.month, parsed.day, 23, 59, 59, 999, 999);
}

/// Local dates of finished workouts: [rust.WorkoutSession.endedAt]
/// converted to local time, for sessions that have ended only.
Set<String> activeWorkoutDates(List<rust.WorkoutSession> sessions) => {
  for (final session in sessions)
    if (session.endedAt != null) localDateString(session.endedAt!),
};

/// Dart port of the Rust core's `compute_streak` (tracker.rs): walk
/// backwards day-by-day from [today]; a run continues through at most
/// one consecutive inactive day (bridged) and counts active days
/// only; two consecutive inactive days end the run, returning the
/// active days counted so far (0 when today and yesterday are both
/// inactive). An inactive today does not break the run yet (it is
/// the single bridgable day). An invalid [today] yields 0.
///
/// The real path calls the bridge's `trackerStreak`; this port serves
/// the in-memory fake (and any pure-Dart caller). Calendar math runs
/// on UTC-midnight values so DST can never shift a day — the strings
/// are local dates, the arithmetic is date-only. Keep in sync with
/// the Rust tests in `tracker_test.rs`.
int computeStreak(Set<String> activeDates, String today) {
  final start = _parseCalendarDate(today);
  if (start == null) return 0;
  var current = start;
  var count = 0;
  var consecutiveInactive = 0;
  while (true) {
    if (activeDates.contains(_formatCalendarDate(current))) {
      count += 1;
      consecutiveInactive = 0;
    } else {
      consecutiveInactive += 1;
      if (consecutiveInactive >= 2) break;
    }
    if (current.year == 1 && current.month == 1 && current.day == 1) {
      break;
    }
    current = current.subtract(const Duration(days: 1));
  }
  return count;
}

/// Strict `YYYY-MM-DD` parse as a UTC-midnight calendar value, or
/// null. Rejects overflow dates (`2026-02-31`) the `DateTime`
/// constructor would silently normalize, matching Rust's
/// `NaiveDate::parse_from_str`.
DateTime? _parseCalendarDate(String dateStr) {
  final parts = dateStr.split('-');
  if (parts.length != 3) return null;
  if (parts[0].length != 4 || parts[1].length != 2 || parts[2].length != 2) {
    return null;
  }
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null) return null;
  final parsed = DateTime.utc(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    return null;
  }
  return parsed;
}

String _formatCalendarDate(DateTime date) {
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year.toString().padLeft(4, '0')}-$month-$day';
}
