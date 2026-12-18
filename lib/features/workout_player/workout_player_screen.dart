// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/regimen.dart';
import '../../core/weight_format.dart';
import '../../providers/repository.dart';
import '../../src/rust/api.dart' as rust;
import '../../widgets/equipment_badges.dart';
import '../../widgets/powerbell_dial.dart';
import '../../widgets/rest_timer_drawer.dart';
import 'howto_sheet.dart';

/// Dip-bar (Decathlon TS100) max total load, lbs (SPEC §2).
const dipBarMaxLoadLbs = 286.6;

/// Active workout player (SPEC §6 screen 2).
///
/// Loads the recommendation for the explicitly selected [templateId]
/// via `recommendationForTemplate` when present, otherwise today's
/// recommendation. Title and entries always come from the bridge
/// result (no Dart-side placeholder synthesis). [sessionId] is the
/// session row created by the dashboard and used for logging.
class WorkoutPlayerScreen extends ConsumerStatefulWidget {
  const WorkoutPlayerScreen({
    required this.sessionId,
    this.templateId,
    this.express,
    this.isDeload,
    this.volumeTrim,
    super.key,
  });

  final String sessionId;
  final String? templateId;
  final bool? express;
  final bool? isDeload;

  /// One-shot readiness trim from the dashboard (`?trim=`, Task 6):
  /// forwarded into the recommendation re-fetch below so the player
  /// entries match the dashboard preview exactly.
  final bool? volumeTrim;

  @override
  ConsumerState<WorkoutPlayerScreen> createState() =>
      _WorkoutPlayerScreenState();
}

class _WorkoutPlayerScreenState extends ConsumerState<WorkoutPlayerScreen> {
  List<rust.TodayExerciseEntry> _entries = const [];
  String _templateTitle = 'Workout';
  rust.UserSettings? _settings;
  bool _loading = true;
  String? _error;
  bool _isExpress = false;
  bool _isDeload = false;
  bool _isExtra = false;

  int _index = 0;
  int _elapsedSeconds = 0;
  Timer? _elapsedTimer;

  // Per-entry-index local logger state.
  final Map<int, double> _weightByIndex = {};
  final Map<int, int> _repsByIndex = {};
  final Map<int, int> _rirByIndex = {};
  final Map<int, double> _addedByIndex = {};
  final Map<int, rust.ExerciseDefinition> _exerciseByIndex = {};
  final Map<int, String> _swappedFromByIndex = {};
  late List<List<rust.LoggedSet>> _loggedByIndex = [];

  // Option A intra-set rep/break segments & live coaching state.
  final Map<int, List<rust.RepSegment>> _activeSegmentsByIndex = {};
  final Map<int, DateTime> _intraBreakStartedAtByIndex = {};
  final Map<int, int> _intraBreakElapsedByIndex = {};
  Timer? _intraBreakTimer;
  final Map<int, String> _adviceByIndex = {};
  final Map<int, List<rust.SetTarget>> _setTargetsByIndex = {};
  DateTime? _restStartedAt;
  final GlobalKey<RestTimerDrawerState> _restDrawerKey =
      GlobalKey<RestTimerDrawerState>();
  DateTime? _liveHoldStartedAt;
  int _liveHoldSeconds = 0;
  Timer? _liveHoldTimer;

  /// Cached "Last:" ghost lines per exercise id, built once in
  /// [_load] from completed-session history (never refetched per
  /// rebuild/render).
  Map<String, String> _lastByExercise = {};

  bool _showWarmups = false;

  /// Player-owned chime player for the rest drawer, created lazily
  /// on first drawer build and disposed in [dispose]. Ownership
  /// lives here — above the drawer — because the drawer unmounts
  /// synchronously on rest completion (`_showRest = false`): a
  /// drawer-owned player would be disposed mid-chime (or leak),
  /// while this State outlives every drawer mount.
  AudioPlayer? _chimePlayer;

  AudioPlayer get _ownedChimePlayer => _chimePlayer ??= AudioPlayer();

  bool _showRest = false;
  int _restSeconds = 0;
  String _nextUpText = '';
  bool _logging = false;

  /// True from the very moment `finishSession` succeeds (or when a
  /// resumed session already has `endedAt`). Gates discard: a
  /// finished session must never be deleted via Discard/back.
  /// Also drives the player [PopScope] `canPop`. While a save is in
  /// flight this is set *optimistically* (see the sheet's save) and
  /// reverted only on a caught finish error.
  bool _finished = false;

  /// True synchronously from save start until `finishSession`
  /// settles. Discard/back are inert (no delete, no pop) while busy,
  /// so a discard racing the save can never delete a session that
  /// is concurrently becoming finished.
  bool _savingFinish = false;

  /// Re-entry guard for [_discard], set synchronously on entry:
  /// concurrent discard/back calls return immediately.
  bool _discarding = false;

  List<double> get _increments {
    final fromSettings = _settings?.dialIncrementsLbs.toList() ?? const [];
    return fromSettings.isEmpty
        ? PowerBellDial.defaultIncrements
        : fromSettings;
  }

  /// Display unit from settings (canonical storage stays lbs).
  rust.WeightUnit get _unit => _settings?.unit ?? rust.WeightUnit.lbs;

  /// Tonnage display: unchanged `N lbs` in lbs mode; kg-mode converts
  /// with the shared 0.5-rounding formatter.
  String _formatTonnage(double lbs) => _unit == rust.WeightUnit.kg
      ? formatWeight(lbs, _unit)
      : '${lbs.toStringAsFixed(0)} lbs';

  double _snap(double weight) {
    final increments = _increments;
    var best = increments.first;
    var bestDistance = (weight - best).abs();
    for (final notch in increments.skip(1)) {
      final distance = (weight - notch).abs();
      if (distance < bestDistance) {
        best = notch;
        bestDistance = distance;
      }
    }
    return best;
  }

  rust.ExerciseDefinition _effectiveExercise(int index) =>
      _exerciseByIndex[index] ?? _entries[index].exercise;

  /// Next stored set number for a slot: max existing + 1 (surviving
  /// DB set_numbers are never renumbered after deletes).
  int _nextSetNumber(int index) {
    var max = 0;
    for (final set in _loggedByIndex[index]) {
      if (set.setNumber > max) max = set.setNumber;
    }
    return max + 1;
  }

  /// Build the per-exercise "Last:" ghost lines from history.
  ///
  /// Rule: for each exercise id seen in working (non-warmup) sets of
  /// completed sessions (excluding the current session), take the
  /// most recent such session whose sets match by `exerciseId` **or**
  /// `swappedFromId`, and render that session's matching sets in
  /// logged order: `Last: <first set weight> × <reps joined ", ">`
  /// (weight 0 → seconds form `Last: 20s, 30s`). Best-effort: any
  /// repository failure yields an empty cache (no Last line).
  Future<Map<String, String>> _loadLastLines(
    IronDialRepository repository,
    rust.WeightUnit unit,
  ) async {
    try {
      final sessions =
          (await repository.listSessions())
              .where((s) => s.endedAt != null && s.id != widget.sessionId)
              .toList()
            ..sort(
              (a, b) => (b.endedAt ?? b.startedAt).compareTo(
                a.endedAt ?? a.startedAt,
              ),
            );
      final details = <rust.SessionDetail>[];
      for (final session in sessions) {
        try {
          details.add(await repository.loadSession(session.id));
        } catch (_) {
          // Skip unreadable history rows.
        }
      }
      final keys = <String>{};
      for (final detail in details) {
        for (final set in detail.sets) {
          if (set.isWarmup) continue;
          keys.add(set.exerciseId);
        }
      }
      final result = <String, String>{};
      for (final key in keys) {
        for (final detail in details) {
          final matching = detail.sets
              .where((s) => !s.isWarmup && s.exerciseId == key)
              .toList();
          if (matching.isEmpty) continue;
          final first = matching.first;
          final isIso = _entries.any(
            (e) =>
                e.exercise.id == key &&
                e.exercise.loadType == rust.LoadType.isometricSeconds,
          );
          result[key] = isIso
              ? 'Last: ${matching.map((s) => '${s.reps}s').join(', ')}'
              : 'Last: ${formatWeight(first.weightLbs, unit)} '
                    '× ${matching.map((s) => '${s.reps}').join(', ')}';
          break;
        }
      }
      return result;
    } catch (_) {
      return const {};
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_enableWakelock());
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _elapsedSeconds++);
    });
    unawaited(_load());
  }

  Future<void> _enableWakelock() async {
    try {
      await WakelockPlus.enable();
    } catch (_) {
      // Headless/tests: wakelock is best-effort.
    }
  }

  Future<void> _disableWakelock() async {
    try {
      await WakelockPlus.disable();
    } catch (_) {
      // Headless/tests: wakelock is best-effort.
    }
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    _intraBreakTimer?.cancel();
    _liveHoldTimer?.cancel();
    final chimePlayer = _chimePlayer;
    _chimePlayer = null;
    if (chimePlayer != null) unawaited(chimePlayer.dispose());
    unawaited(_disableWakelock());
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final repository = ref.read(ironDialRepositoryProvider);
      // FIRST: determine finished state before any other await, so
      // discard controls (inert while _loading anyway) learn about
      // a finished resumed session as early as possible. A missing
      // session (deep link, smoke tests) simply resumes empty.
      rust.SessionDetail? resumedDetail;
      try {
        resumedDetail = await repository.loadSession(widget.sessionId);
      } catch (_) {
        resumedDetail = null;
      }
      final resumed = resumedDetail?.sets ?? const <rust.LoggedSet>[];
      final resumedFinished = resumedDetail?.session.endedAt != null;
      if (mounted && resumedFinished) setState(() => _finished = true);
      final settings = await repository.getSettings();
      _settings = settings;
      final express = widget.express ?? settings.expressModeDefault;
      // Manual deload queued in Settings arrives as ?deload=true from
      // the dashboard; forward it so the bridge computes real deload
      // progression entries (DELOAD badge, −2 notches, −40% sets).
      // The readiness trim arrives the same way (`?trim=`); forward
      // it into this re-fetch so preview and workout never diverge
      // (bridge precedence deload > trim applies there).
      final today = widget.templateId != null
          ? await repository.recommendationForTemplate(
              templateId: widget.templateId!,
              express: express,
              forceDeload: widget.isDeload ?? false,
              volumeTrim: widget.volumeTrim ?? false,
            )
          : await repository.todaysRecommendation(
              express: express,
              forceDeload: widget.isDeload ?? false,
              volumeTrim: widget.volumeTrim ?? false,
            );

      final entries = today.entries;
      final title = today.template.title;

      // Ghost "Last:" cache (once, from completed history). The
      // resumed sets/detail were already fetched first, above.
      final lastLines = await _loadLastLines(repository, settings.unit);
      final swapOverrides = <int, rust.ExerciseDefinition>{};
      final swappedFrom = <int, String>{};
      for (final set in resumed) {
        final idx = entries.indexWhere(
          (e) => e.exerciseOrder == set.exerciseOrder,
        );
        if (idx < 0 || set.exerciseId == entries[idx].exercise.id) continue;
        swappedFrom[idx] = set.swappedFromId ?? entries[idx].exercise.id;
        try {
          swapOverrides[idx] = await repository.getExercise(set.exerciseId);
        } catch (_) {
          // Keep the planned exercise if the swap target is unknown.
        }
      }

      if (!mounted) return;
      setState(() {
        _settings = settings;
        _entries = entries;
        _templateTitle = title;
        _finished = resumedFinished;
        _lastByExercise = lastLines;
        _isExpress = today.isExpress;
        _isDeload = widget.isDeload ?? today.isDeloadSuggested;
        _isExtra = today.template.isExtra;
        _loggedByIndex = List.generate(
          entries.length,
          (_) => <rust.LoggedSet>[],
        );
        _exerciseByIndex.addAll(swapOverrides);
        _swappedFromByIndex.addAll(swappedFrom);
        for (final set in resumed) {
          final idx = entries.indexWhere(
            (e) => e.exerciseOrder == set.exerciseOrder,
          );
          if (idx >= 0) _loggedByIndex[idx].add(set);
        }
        for (var i = 0; i < entries.length; i++) {
          final entry = entries[i];
          _weightByIndex[i] = _snap(entry.recommendation.suggestedWeightLbs);
          _repsByIndex[i] = entry.recommendation.suggestedReps > 0
              ? entry.recommendation.suggestedReps
              : entry.planned.repMin;
          _rirByIndex[i] = entry.planned.targetRir.clamp(0, 3);
          _addedByIndex[i] = 0;
        }
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  /// Effective rest for [exercise] — ruling (SPEC §3.3): the
  /// per-exercise planned `restSeconds` is authoritative; the
  /// Settings rest defaults (`restCompoundSec` for compounds,
  /// `restIsolationSec` otherwise) are a FALLBACK only when the
  /// planned rest is 0/unset. The express choice (SPEC §3.1 "caps
  /// rest at 60–75s") then clamps the effective rest into the
  /// 60–75s band when express is on.
  int _restSecondsFor(
    rust.TodayExerciseEntry entry,
    rust.ExerciseDefinition exercise,
  ) {
    final planned = entry.planned.restSeconds;
    final settings = _settings;
    final rest = planned > 0
        ? planned
        : settings == null
        ? planned
        : exercise.isCompound
        ? settings.restCompoundSec
        : settings.restIsolationSec;
    return _isExpress ? rest.clamp(60, 75) : rest;
  }

  String _nextUpTextFor(int fromIndex) {
    final loggedWorking = _loggedByIndex[fromIndex]
        .where((s) => !s.isWarmup)
        .length;
    final suggestedSets = _entries[fromIndex].recommendation.suggestedSets;
    if (loggedWorking < suggestedSets) {
      final nextSetNum = loggedWorking + 1;
      final ex = _effectiveExercise(fromIndex);
      final w =
          _weightByIndex[fromIndex] ??
          _entries[fromIndex].recommendation.suggestedWeightLbs;
      final r =
          _repsByIndex[fromIndex] ??
          _entries[fromIndex].recommendation.suggestedReps;
      return 'Next Up: Set $nextSetNum of $suggestedSets · ${ex.name} · '
          '${formatWeight(_snap(w), _unit)} × $r';
    }
    if (fromIndex + 1 >= _entries.length) {
      return 'Next Up: Finish workout';
    }
    final nextIndex = fromIndex + 1;
    final exercise = _effectiveExercise(nextIndex);
    final parts = <String>[exercise.name];
    final bench = benchAngleLabel(exercise.benchAngle);
    if (bench != null) parts.add(bench);
    final dip = dipBarLabel(exercise.dipBarHeight);
    if (dip != null) parts.add(dip);
    if (exercise.usesPowerbells) {
      final weight =
          _weightByIndex[nextIndex] ??
          _entries[nextIndex].recommendation.suggestedWeightLbs;
      parts.add('Dial ${formatWeight(_snap(weight), _unit)}');
    }
    return 'Next Up: ${parts.join(' · ')}';
  }

  void _cancelIntraBreakTimer() {
    _intraBreakTimer?.cancel();
    _intraBreakTimer = null;
    _intraBreakStartedAtByIndex.remove(_index);
    _intraBreakElapsedByIndex.remove(_index);
  }

  void _cancelLiveHoldTimer() {
    _liveHoldTimer?.cancel();
    _liveHoldTimer = null;
    _liveHoldStartedAt = null;
  }

  void _toggleLiveHold(int targetSeconds) {
    if (_liveHoldStartedAt != null) {
      final elapsed = DateTime.now()
          .difference(_liveHoldStartedAt!)
          .inSeconds
          .clamp(1, 3600);
      _cancelLiveHoldTimer();
      setState(() {
        _liveHoldSeconds = elapsed;
        _repsByIndex[_index] = elapsed;
      });
      return;
    }
    _liveHoldStartedAt = DateTime.now();
    _liveHoldSeconds = 0;
    _liveHoldTimer?.cancel();
    _liveHoldTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _liveHoldStartedAt == null) return;
      final elapsed = DateTime.now().difference(_liveHoldStartedAt!).inSeconds;
      setState(() {
        _liveHoldSeconds = elapsed;
        _repsByIndex[_index] = elapsed;
      });
    });
    setState(() {});
  }

  void _logRepSegment() {
    if (_finished || _logging || _entries.isEmpty) return;
    final entry = _entries[_index];
    final exercise = _effectiveExercise(_index);
    final settings = _settings;
    final double weightLbs;
    final double addedLbs = _addedByIndex[_index] ?? 0;
    if (exercise.loadType == rust.LoadType.bodyweight) {
      weightLbs = (settings?.bodyweightLbs ?? 0) + addedLbs;
    } else if (exercise.loadType == rust.LoadType.isometricSeconds) {
      weightLbs = 0;
    } else {
      weightLbs =
          _weightByIndex[_index] ??
          _snap(entry.recommendation.suggestedWeightLbs);
    }
    final reps = _repsByIndex[_index] ?? entry.planned.repMin;
    final list = _activeSegmentsByIndex.putIfAbsent(_index, () => []);
    final startedAt = _intraBreakStartedAtByIndex[_index];
    if (list.isNotEmpty && startedAt != null) {
      final elapsedTick = _intraBreakElapsedByIndex[_index] ?? 0;
      final wallSec = DateTime.now().difference(startedAt).inSeconds;
      final breakSec = (elapsedTick > wallSec ? elapsedTick : wallSec).clamp(
        1,
        3600,
      );
      final prev = list.removeLast();
      list.add(
        rust.RepSegment(
          weightLbs: prev.weightLbs,
          addedWeightLbs: prev.addedWeightLbs,
          reps: prev.reps,
          failedReps: prev.failedReps,
          breakAfterSec: breakSec,
        ),
      );
    }
    list.add(
      rust.RepSegment(
        weightLbs: weightLbs,
        addedWeightLbs: addedLbs,
        reps: reps,
        failedReps: 0,
      ),
    );
    _intraBreakTimer?.cancel();
    _intraBreakStartedAtByIndex[_index] = DateTime.now();
    _intraBreakElapsedByIndex[_index] = 0;
    _intraBreakTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final s = _intraBreakStartedAtByIndex[_index];
      if (s == null) return;
      setState(() {
        _intraBreakElapsedByIndex[_index] =
            (_intraBreakElapsedByIndex[_index] ?? 0) + 1;
      });
    });
    setState(() {});
  }

  Future<void> _logCurrentSet() async {
    // A finished (e.g. resumed) session is view-only.
    if (_finished || _logging || _entries.isEmpty) return;
    final entry = _entries[_index];
    final exercise = _effectiveExercise(_index);
    final settings = _settings;
    final double addedLbs = _addedByIndex[_index] ?? 0;
    final double weightLbs;
    if (exercise.loadType == rust.LoadType.bodyweight) {
      weightLbs = (settings?.bodyweightLbs ?? 0) + addedLbs;
    } else if (exercise.loadType == rust.LoadType.isometricSeconds) {
      weightLbs = 0;
    } else {
      weightLbs =
          _weightByIndex[_index] ??
          _snap(entry.recommendation.suggestedWeightLbs);
    }

    _cancelIntraBreakTimer();
    final activeSegs = _activeSegmentsByIndex.remove(_index);
    final isIso = exercise.loadType == rust.LoadType.isometricSeconds;
    final int? holdDuration = isIso && _liveHoldSeconds > 0
        ? _liveHoldSeconds
        : null;
    if (_liveHoldStartedAt != null) {
      _cancelLiveHoldTimer();
    }
    final int defaultReps =
        holdDuration ?? (_repsByIndex[_index] ?? entry.planned.repMin);
    final List<rust.RepSegment> segments =
        (activeSegs != null && activeSegs.isNotEmpty)
        ? activeSegs
        : [
            rust.RepSegment(
              weightLbs: weightLbs,
              addedWeightLbs: addedLbs,
              reps: defaultReps,
              failedReps: 0,
            ),
          ];
    final totalReps = segments.fold<int>(0, (sum, s) => sum + s.reps);
    final topWeight = segments.first.weightLbs;
    final isDropSet = segments.any((s) => s.weightLbs < topWeight);
    final int? restBeforeSec = _showRest
        ? (_restDrawerKey.currentState?.elapsedRestSeconds ??
              (_restStartedAt != null
                  ? DateTime.now()
                        .difference(_restStartedAt!)
                        .inSeconds
                        .clamp(0, 3600)
                  : null))
        : null;

    final set = rust.LoggedSet(
      id: 'set-${DateTime.now().microsecondsSinceEpoch}',
      sessionId: widget.sessionId,
      exerciseId: exercise.id,
      swappedFromId: _swappedFromByIndex[_index],
      exerciseOrder: entry.exerciseOrder,
      setNumber: _nextSetNumber(_index),
      weightLbs: topWeight,
      reps: totalReps,
      rir: _rirByIndex[_index] ?? 1,
      isWarmup: false,
      setType: isDropSet ? rust.SetType.dropSet : rust.SetType.working,
      repSegments: segments,
      restBeforeSec: restBeforeSec,
      setDurationSec: holdDuration,
      completedAt: DateTime.now().toUtc(),
    );
    setState(() => _logging = true);
    final repo = ref.read(ironDialRepositoryProvider);
    try {
      await repo.logSet(set);
    } catch (error) {
      if (!mounted) return;
      setState(() => _logging = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not log set: $error')));
      return;
    }
    rust.NextSetAdjustment? adjustment;
    try {
      final loggedCount = _loggedByIndex[_index]
          .where((s) => !s.isWarmup)
          .length;
      final targets =
          _setTargetsByIndex[_index] ?? entry.recommendation.setTargets;
      final nextTarget = loggedCount < targets.length
          ? targets[loggedCount]
          : rust.SetTarget(
              setNumber: loggedCount + 1,
              weightLbs: entry.recommendation.suggestedWeightLbs,
              targetReps: entry.recommendation.suggestedReps,
              repMin: entry.planned.repMin,
              repMax: entry.planned.repMax,
              targetRir: entry.planned.targetRir,
              restSeconds: _restSecondsFor(entry, exercise),
              tempo: '',
            );
      adjustment = await repo.adaptNextSet(
        exerciseId: exercise.id,
        loggedSet: set,
        nextTarget: nextTarget,
      );
    } catch (_) {
      // Best-effort live adaptation.
    }
    if (!mounted) return;
    setState(() {
      _logging = false;
      _loggedByIndex[_index].add(set);
      if (adjustment != null) {
        _weightByIndex[_index] = adjustment.suggestedWeightLbs;
        if (adjustment.suggestedAddedWeightLbs != null) {
          _addedByIndex[_index] = adjustment.suggestedAddedWeightLbs!;
        }
        _repsByIndex[_index] = adjustment.suggestedReps;
        _adviceByIndex[_index] = adjustment.advice;
      }
      _liveHoldSeconds = 0;
      _restSeconds = _restSecondsFor(entry, exercise);
      _nextUpText = _nextUpTextFor(_index);
      _restStartedAt = DateTime.now();
      _showRest = true;
    });
    if ((_settings?.hapticsEnabled ?? true)) {
      try {
        unawaited(HapticFeedback.lightImpact().catchError((_) => null));
      } catch (_) {
        // Best-effort haptics only.
      }
    }
  }

  Future<void> _logWarmup(int warmupIndex, (double, int) warmup) async {
    if (_finished) return;
    final entry = _entries[_index];
    final exercise = _effectiveExercise(_index);
    final set = rust.LoggedSet(
      id: 'warmup-${DateTime.now().microsecondsSinceEpoch}-$warmupIndex',
      sessionId: widget.sessionId,
      exerciseId: exercise.id,
      swappedFromId: _swappedFromByIndex[_index],
      exerciseOrder: entry.exerciseOrder,
      setNumber: _nextSetNumber(_index),
      weightLbs: warmup.$1,
      reps: warmup.$2,
      rir: 2,
      isWarmup: true,
      setType: rust.SetType.warmup,
      repSegments: [
        rust.RepSegment(
          weightLbs: warmup.$1,
          addedWeightLbs: 0,
          reps: warmup.$2,
          failedReps: 0,
        ),
      ],
      completedAt: DateTime.now().toUtc(),
    );
    try {
      await ref.read(ironDialRepositoryProvider).logSet(set);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not log warm-up: $error')));
      return;
    }
    if (mounted) setState(() => _loggedByIndex[_index].add(set));
  }

  Future<void> _openSwapSheet() async {
    final entry = _entries[_index];
    final current = _effectiveExercise(_index);
    final repository = ref.read(ironDialRepositoryProvider);
    final future = repository.swapCandidates(current.id);
    await showModalBottomSheet<void>(
      context: context,
      builder: (context) => FutureBuilder<List<rust.ExerciseDefinition>>(
        future: future,
        builder: (context, snapshot) {
          final candidates =
              snapshot.data
                  ?.where(
                    (c) =>
                        c.swapGroupId == entry.exercise.swapGroupId &&
                        c.id != current.id,
                  )
                  .toList() ??
              const <rust.ExerciseDefinition>[];
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ListTile(title: Text('Swap exercise')),
                if (snapshot.connectionState != ConnectionState.done)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator(),
                  )
                else if (candidates.isEmpty)
                  const ListTile(title: Text('No safe swaps available.'))
                else
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final candidate in candidates)
                          ListTile(
                            key: ValueKey('swap-${candidate.id}'),
                            leading: BenchBadge(angle: candidate.benchAngle),
                            title: Text(candidate.name),
                            subtitle: Text(candidate.swapGroupId),
                            // Info opens the candidate's how-to sheet
                            // stacked over this sheet; it never selects
                            // the swap (only tapping the row does).
                            trailing: IconButton(
                              key: ValueKey('howto-swap-${candidate.id}'),
                              tooltip: 'How to',
                              icon: const Icon(Icons.help_outline),
                              onPressed: () =>
                                  unawaited(showHowToSheet(context, candidate)),
                            ),
                            onTap: () {
                              Navigator.of(context).pop();
                              unawaited(_applySwap(candidate));
                            },
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _applySwap(rust.ExerciseDefinition candidate) async {
    final entry = _entries[_index];
    _cancelIntraBreakTimer();
    _cancelLiveHoldTimer();
    _activeSegmentsByIndex.remove(_index);
    rust.NextTargetRecommendation? rec;
    try {
      rec = await ref
          .read(ironDialRepositoryProvider)
          .recommendationForExercise(
            exerciseId: candidate.id,
            exerciseOrder: entry.exerciseOrder,
            express: _isExpress,
            forceDeload: _isDeload,
            volumeTrim: false,
          );
    } catch (_) {
      // Fall back to template defaults if recommendation lookup fails.
    }
    if (!mounted) return;
    setState(() {
      _swappedFromByIndex[_index] = entry.exercise.id;
      _exerciseByIndex[_index] = candidate;
      _weightByIndex[_index] = _snap(
        rec?.suggestedWeightLbs ?? entry.recommendation.suggestedWeightLbs,
      );
      _repsByIndex[_index] = rec?.suggestedReps ?? entry.planned.repMin;
      _rirByIndex[_index] = entry.planned.targetRir.clamp(0, 3);
      _addedByIndex[_index] = 0;
      if (rec != null) {
        _adviceByIndex[_index] = rec.advice;
        _setTargetsByIndex[_index] = rec.setTargets;
      }
      _showRest = false;
    });
  }

  double _localTonnage() {
    var total = 0.0;
    for (var i = 0; i < _entries.length; i++) {
      final exercise = _effectiveExercise(i);
      final multiplier = switch (exercise.loadType) {
        rust.LoadType.dumbbellPerHand => 2.0,
        rust.LoadType.singleDumbbell => 1.0,
        rust.LoadType.bodyweight => 1.0,
        rust.LoadType.isometricSeconds => 0.0,
      };
      for (final set in _loggedByIndex[i]) {
        if (!set.isWarmup) total += set.weightLbs * set.reps * multiplier;
      }
    }
    return total;
  }

  /// 1-tap edit (SPEC §6.2): weight via the dial/stepper per load
  /// type, reps (or seconds) stepper, RIR pills. Persists via
  /// `repository.updateSet`; exercise/warmup/set-number immutable.
  Future<void> _openEditSet(int index, rust.LoggedSet set) async {
    if (_finished) return;
    final exercise = _effectiveExercise(index);
    final isIsometric = exercise.loadType == rust.LoadType.isometricSeconds;
    final isBodyweight = exercise.loadType == rust.LoadType.bodyweight;
    var weight = set.weightLbs;
    var reps = set.reps;
    var rir = set.rir.clamp(0, 3);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Edit set'),
          // Fixed width: AlertDialog wraps content in IntrinsicWidth,
          // which cannot query the dial's horizontal ListView.
          content: SizedBox(
            width: 300,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isIsometric)
                  const Text('Hold seconds (weight stays 0)')
                else if (isBodyweight)
                  Row(
                    children: [
                      IconButton(
                        key: const ValueKey('edit-weight-minus'),
                        icon: const Icon(Icons.remove),
                        onPressed: () => setDialogState(() {
                          weight = weight - 2.5 < 0 ? 0 : weight - 2.5;
                        }),
                      ),
                      Expanded(
                        child: Text(
                          formatWeight(weight, _unit),
                          key: const ValueKey('edit-weight-value'),
                          textAlign: TextAlign.center,
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('edit-weight-plus'),
                        icon: const Icon(Icons.add),
                        onPressed: () =>
                            setDialogState(() => weight = weight + 2.5),
                      ),
                    ],
                  )
                else
                  PowerBellDial(
                    value: _snap(weight),
                    increments: _increments,
                    weightUnit: _unit,
                    onChanged: (value) => setDialogState(() => weight = value),
                  ),
                Row(
                  children: [
                    IconButton(
                      key: const ValueKey('edit-reps-minus'),
                      icon: const Icon(Icons.remove),
                      onPressed: () => setDialogState(() {
                        reps = isIsometric
                            ? (reps - 5 < 0 ? 0 : reps - 5)
                            : (reps - 1 < 0 ? 0 : reps - 1);
                      }),
                    ),
                    Expanded(
                      child: Text(
                        isIsometric ? '${reps}s' : '$reps reps',
                        key: const ValueKey('edit-reps-value'),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('edit-reps-plus'),
                      icon: const Icon(Icons.add),
                      onPressed: () => setDialogState(
                        () => reps = isIsometric ? reps + 5 : reps + 1,
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final value in [0, 1, 2, 3])
                      ChoiceChip(
                        key: ValueKey('edit-rir-$value'),
                        label: Text(value == 3 ? 'RIR 3+' : 'RIR $value'),
                        selected: rir == value,
                        onSelected: (_) => setDialogState(() => rir = value),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('edit-save'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref
          .read(ironDialRepositoryProvider)
          .updateSet(
            setId: set.id,
            repSegments: set.repSegments.length > 1
                ? set.repSegments
                : [
                    rust.RepSegment(
                      weightLbs: weight,
                      addedWeightLbs: set.addedWeightLbs,
                      reps: reps,
                      failedReps: 0,
                      breakAfterSec: null,
                    ),
                  ],
            addedWeightLbs: set.addedWeightLbs,
            setType: set.setType,
            rir: rir,
          );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not edit set: $error')));
      return;
    }
    if (!mounted) return;
    setState(() {
      final slot = _loggedByIndex[index];
      final pos = slot.indexWhere((s) => s.id == set.id);
      if (pos >= 0) {
        slot[pos] = rust.LoggedSet(
          id: set.id,
          sessionId: set.sessionId,
          exerciseId: set.exerciseId,
          swappedFromId: set.swappedFromId,
          exerciseOrder: set.exerciseOrder,
          setNumber: set.setNumber,
          weightLbs: weight,
          reps: reps,
          rir: rir,
          isWarmup: set.isWarmup,
          setType: set.setType,
          repSegments: set.repSegments.length > 1
              ? set.repSegments
              : [
                  rust.RepSegment(
                    weightLbs: weight,
                    addedWeightLbs: set.addedWeightLbs,
                    reps: reps,
                    failedReps: 0,
                  ),
                ],
          addedWeightLbs: set.addedWeightLbs,
          restBeforeSec: set.restBeforeSec,
          setDurationSec: set.setDurationSec,
          completedAt: set.completedAt,
        );
      }
    });
  }

  /// 1-tap delete with confirmation (SPEC §6.2). Local list is the
  /// source for display; surviving stored set_numbers are unchanged
  /// (display numbers renumber — see the logged-sets card note).
  Future<void> _confirmDeleteSet(int index, rust.LoggedSet set) async {
    if (_finished) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete set?'),
        content: Text(
          'Delete ${formatWeight(set.weightLbs, _unit)} × ${set.reps}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(ironDialRepositoryProvider).deleteSet(set.id);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not delete set: $error')));
      return;
    }
    if (mounted) {
      setState(() => _loggedByIndex[index].removeWhere((s) => s.id == set.id));
    }
  }

  void _leave() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/');
    }
  }

  /// Discard: delete the just-created session (sets cascade) when it
  /// exists in the repository. Guarded — a session that was never
  /// created (deep link, failed start) simply leaves.
  ///
  /// A **finished** session is never deleted here: if the finish
  /// sheet was dismissed after Save (or a finished session was
  /// resumed), Discard/back just leaves the completed workout and
  /// its sets intact.
  ///
  /// Race guards (checked synchronously on entry): while loading,
  /// while a finish save is in flight, or while a previous discard
  /// is still running, this is a complete no-op — no delete and no
  /// pop — so rapid back/discard presses can neither delete a
  /// possibly-finished session nor double-delete.
  Future<void> _discard() async {
    if (_discarding || _loading || _savingFinish) return;
    // Set synchronously (with a rebuild so the Finish menu disables
    // immediately) before any await.
    if (mounted) {
      setState(() => _discarding = true);
    } else {
      _discarding = true;
    }
    try {
      if (!_finished) {
        try {
          await ref
              .read(ironDialRepositoryProvider)
              .deleteSession(widget.sessionId);
        } catch (_) {
          // Session never created / already gone: leaving is enough.
        }
      }
      if (!mounted) return;
      // Allow the PopScope-guarded pop below.
      setState(() => _finished = true);
      _leave();
    } finally {
      _discarding = false;
    }
  }

  Future<void> _openFinishSheet() async {
    // A discard delete in flight (or load/save busy) must not race
    // into finishing a session that is being deleted; a finished
    // session can never be finished again.
    if (_finished || _discarding || _loading || _savingFinish) return;
    final playerContext = context;
    // Per-exercise best working set, computed from local logged sets.
    final bests = <String, String>{};
    for (var i = 0; i < _entries.length; i++) {
      final exercise = _effectiveExercise(i);
      rust.LoggedSet? best;
      for (final set in _loggedByIndex[i]) {
        if (set.isWarmup) continue;
        if (best == null ||
            set.weightLbs * set.reps > best.weightLbs * best.reps) {
          best = set;
        }
      }
      if (best != null) {
        bests[exercise.name] =
            exercise.loadType == rust.LoadType.isometricSeconds
            ? 'best hold ${best.reps}s'
            : 'best ${formatWeight(best.weightLbs, _unit)} '
                  '× ${best.reps}';
      }
    }
    final localTonnage = _localTonnage();
    var fatigue = 3;
    final cooldown = [false, false, false];
    double? resultTonnage;
    var saving = false;

    // Non-dismissible sheet: after Save succeeds the ONLY way out is
    // Done (which pops sheet + player). Barrier taps and drags can
    // never strand the user on a finished session in the player.
    // Before Save, the explicit Cancel button is the exit.
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) {
          Future<void> save() async {
            // Never start a finish while a discard delete is in
            // flight (or a save is already running).
            if (saving || _discarding) return;
            // Busy + optimistic-finished, set synchronously BEFORE
            // the await: a discard/back racing this save must never
            // delete a session that is concurrently becoming
            // finished. Choice documented: `_finished` is reverted
            // only on a caught finish error (to its pre-save value)
            // below; on success it simply stays true.
            final wasFinished = _finished;
            _savingFinish = true;
            if (mounted) setState(() => _finished = true);
            setModalState(() => saving = true);
            try {
              final finished = await ref
                  .read(ironDialRepositoryProvider)
                  .finishSession(
                    sessionId: widget.sessionId,
                    endedAt: DateTime.now().toUtc(),
                    perceivedFatigue: fatigue,
                    notes: null,
                  );
              if (context.mounted) {
                setModalState(() {
                  resultTonnage = finished.totalVolumeLbs;
                  saving = false;
                });
              }
            } catch (error) {
              // Finish failed: revert the optimistic flag (sheet is
              // still open, session is genuinely unfinished again).
              if (mounted) setState(() => _finished = wasFinished);
              if (context.mounted) {
                setModalState(() => saving = false);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Could not finish: $error')),
                );
              }
            } finally {
              // Rebuild so PopScope canPop (`_finished &&
              // !_savingFinish`) and the menu `enabled` recompute
              // promptly instead of waiting for the elapsed tick.
              if (mounted) {
                setState(() => _savingFinish = false);
              } else {
                _savingFinish = false;
              }
            }
          }

          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Finish workout',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    resultTonnage == null
                        ? 'Estimated tonnage: ${_formatTonnage(localTonnage)}'
                        : 'Total tonnage: ${_formatTonnage(resultTonnage!)}',
                    key: const ValueKey('finish-tonnage'),
                  ),
                  const SizedBox(height: 8),
                  if (bests.isEmpty)
                    const Text('No sets logged yet.')
                  else
                    for (final entry in bests.entries)
                      Text('${entry.key}: ${entry.value}'),
                  const SizedBox(height: 12),
                  const Text('Perceived fatigue (1-5)'),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (var value = 1; value <= 5; value++)
                        ChoiceChip(
                          key: ValueKey('fatigue-$value'),
                          label: Text('$value'),
                          selected: fatigue == value,
                          onSelected: (_) =>
                              setModalState(() => fatigue = value),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('Cooldown checklist'),
                  for (var i = 0; i < 3; i++)
                    CheckboxListTile(
                      key: ValueKey('cooldown-$i'),
                      title: Text(
                        const [
                          'Assisted lat stretch holding Dip Bar '
                              '(High 93 cm) — 30s/side.',
                          'Seated bench thoracic rotation — 30s/side.',
                          'Wrist flexor & extensor stretch — 30s.',
                        ][i],
                      ),
                      value: cooldown[i],
                      onChanged: (value) =>
                          setModalState(() => cooldown[i] = value ?? false),
                    ),
                  const SizedBox(height: 12),
                  if (resultTonnage == null)
                    Row(
                      children: [
                        TextButton(
                          key: const ValueKey('finish-cancel'),
                          onPressed: saving
                              ? null
                              : () => Navigator.of(context).pop(),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton(
                            key: const ValueKey('finish-save'),
                            onPressed: saving ? null : save,
                            child: const Text('Save'),
                          ),
                        ),
                      ],
                    )
                  else
                    FilledButton(
                      key: const ValueKey('finish-done'),
                      onPressed: () {
                        Navigator.of(context).pop();
                        if (playerContext.canPop()) {
                          playerContext.pop();
                        } else {
                          playerContext.go('/');
                        }
                      },
                      child: const Text('Done'),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // System-back guard: an unfinished session goes through the same
    // discard flow as the app-bar (delete then leave); a finished
    // session pops freely and is never deleted.
    return PopScope(
      // Optimistic `_finished` alone is not enough: while a save is
      // in flight (or still loading) back must be ignored, so a
      // second back after the sheet pops cannot pop the player out
      // from under the pending save.
      canPop: _finished && !_savingFinish && !_loading,
      onPopInvokedWithResult: (didPop, result) {
        // During load/save _discard is a no-op (ignore the press:
        // canPop stays false, nothing deletes, nothing pops).
        if (!didPop && !_finished && !_loading && !_savingFinish) {
          unawaited(_discard());
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'Discard and leave',
            // Inert while loading (finished state not yet known).
            onPressed: _loading ? null : () => unawaited(_discard()),
          ),
          title: Text(_templateTitle),
          actions: [
            PopupMenuButton<String>(
              key: const ValueKey('workout-menu'),
              tooltip: 'Finish/Discard',
              // Defense-in-depth (core also rejects re-finishing): a
              // finished session can never be re-finished from here.
              enabled:
                  !_loading && !_savingFinish && !_discarding && !_finished,
              onSelected: (value) {
                if (value == 'finish') {
                  unawaited(_openFinishSheet());
                } else {
                  unawaited(_discard());
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'finish', child: Text('Finish')),
                PopupMenuItem(value: 'discard', child: Text('Discard')),
              ],
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? Center(child: Text('Workout error: $_error'))
            : _entries.isEmpty
            ? const Center(child: Text('No exercises in this workout.'))
            : _buildPlayer(context),
      ),
    );
  }

  Widget _buildPlayer(BuildContext context) {
    final entry = _entries[_index];
    final exercise = _effectiveExercise(_index);
    final settings = _settings;
    final rec = entry.recommendation;
    final isBodyweight = exercise.loadType == rust.LoadType.bodyweight;
    final isIsometric = exercise.loadType == rust.LoadType.isometricSeconds;
    final showsDial = !isBodyweight && !isIsometric && exercise.usesPowerbells;
    final bodyweightLbs = settings?.bodyweightLbs ?? 0;
    final added = _addedByIndex[_index] ?? 0;
    final totalLoad = bodyweightLbs + added;
    // Ghost "Last:" prefers the effective (possibly swapped-to)
    // exercise, falling back to the planned exercise's history.
    final lastLine =
        _lastByExercise[exercise.id] ?? _lastByExercise[entry.exercise.id];

    final isLastExercise = _index + 1 >= _entries.length;
    final hasLoggedFinalExercise =
        isLastExercise && _loggedByIndex[_index].any((s) => !s.isWarmup);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(
            children: [
              Text(
                formatRestClock(_elapsedSeconds),
                key: const ValueKey('elapsed-timer'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(width: 12),
              if (_isDeload) const Chip(label: Text('DELOAD')),
              if (_isExpress) const Chip(label: Text('EXPRESS')),
            ],
          ),
        ),
        if (_isExtra)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
            child: Text(
              lowerBodyDisclaimer,
              key: const ValueKey('lower-body-disclaimer'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        SizedBox(
          height: 52,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: _entries.length,
            itemBuilder: (context, i) {
              final pillExercise = _effectiveExercise(i);
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Semantics(
                  label: pillExercise.name,
                  child: ChoiceChip(
                    label: Text('${_entries[i].exerciseOrder}'),
                    selected: i == _index,
                    onSelected: (_) => setState(() {
                      _index = i;
                      _showRest = false;
                    }),
                  ),
                ),
              );
            },
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        exercise.name,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          BenchBadge(angle: exercise.benchAngle),
                          DipBarBadge(height: exercise.dipBarHeight),
                          if (showsDial)
                            Chip(
                              key: const ValueKey('dial-chip'),
                              label: Text(
                                'Dial ${formatWeight(_weightByIndex[_index] ?? 0, _unit)}',
                              ),
                            ),
                          Chip(label: Text(exercise.tempo)),
                        ],
                      ),
                      if (exercise.formCues.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(exercise.formCues.first),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        'Rest ${formatRestClock(_restSecondsFor(entry, exercise))}',
                        key: const ValueKey('effective-rest'),
                        style: const TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              key: const ValueKey('howto-button'),
                              onPressed: () =>
                                  unawaited(showHowToSheet(context, exercise)),
                              icon: const Icon(Icons.school_outlined),
                              label: const Text('How to'),
                            ),
                            OutlinedButton.icon(
                              key: const ValueKey('swap-button'),
                              onPressed: _finished ? null : _openSwapSheet,
                              icon: const Icon(Icons.swap_horiz),
                              label: const Text('Swap'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              // Smart ghost banner: progression suggestion.
              Card(
                key: const ValueKey('ghost-banner'),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (lastLine != null)
                        Text(
                          lastLine,
                          key: const ValueKey('ghost-last'),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      if (rec.badge != null) Chip(label: Text(rec.badge!)),
                      Text(rec.rationale),
                      Text(
                        isIsometric
                            ? 'Suggested: ${rec.suggestedReps}s '
                                  '× ${rec.suggestedSets} sets'
                            : 'Suggested: '
                                  '${formatWeight(rec.suggestedWeightLbs, _unit)} '
                                  '× ${rec.suggestedReps} reps '
                                  '× ${rec.suggestedSets} sets',
                      ),
                    ],
                  ),
                ),
              ),
              if (entry.exerciseOrder == 1 && rec.warmupSets.isNotEmpty) ...[
                const SizedBox(height: 8),
                Card(
                  child: Column(
                    children: [
                      SwitchListTile(
                        key: const ValueKey('warmup-toggle'),
                        title: const Text('Warm-up sets'),
                        value: _showWarmups,
                        onChanged: (value) =>
                            setState(() => _showWarmups = value),
                      ),
                      if (_showWarmups)
                        for (var i = 0; i < rec.warmupSets.length; i++)
                          ListTile(
                            title: Text(
                              'Warm-up: ${formatWeight(rec.warmupSets[i].$1, _unit)} '
                              '× ${rec.warmupSets[i].$2}',
                            ),
                            trailing: _finished
                                ? null
                                : TextButton(
                                    key: ValueKey('log-warmup-$i'),
                                    onPressed: () => unawaited(
                                      _logWarmup(i, rec.warmupSets[i]),
                                    ),
                                    child: const Text('Log warmup'),
                                  ),
                          ),
                    ],
                  ),
                ),
              ],
              if (_loggedByIndex[_index].isNotEmpty) ...[
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text('Logged sets'),
                        for (final set in _loggedByIndex[_index])
                          Builder(
                            builder: (context) {
                              // Display numbers renumber on screen
                              // after edits/deletes; stored DB
                              // set_numbers are unchanged.
                              // Count working sets up to this one.
                              var workingNo = 0;
                              for (final s in _loggedByIndex[_index]) {
                                if (!s.isWarmup) workingNo++;
                                if (identical(s, set) || s.id == set.id) {
                                  break;
                                }
                              }
                              return ListTile(
                                dense: true,
                                title: Text(
                                  set.weightLbs == 0
                                      ? '${set.isWarmup ? 'Warm-up: ' : 'Set $workingNo: '}'
                                            '${set.reps}s (RIR ${set.rir})'
                                      : set.isWarmup
                                      ? 'Warm-up: '
                                            '${formatWeight(set.weightLbs, _unit)} '
                                            '× ${set.reps}'
                                      : 'Set $workingNo: '
                                            '${formatWeight(set.weightLbs, _unit)} '
                                            '× ${set.reps} (RIR ${set.rir})',
                                ),
                                // View-only when finished: no
                                // edit/delete actions.
                                trailing: _finished
                                    ? null
                                    : Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          IconButton(
                                            key: ValueKey('edit-set-${set.id}'),
                                            icon: const Icon(Icons.edit),
                                            tooltip: 'Edit set',
                                            onPressed: () => unawaited(
                                              _openEditSet(_index, set),
                                            ),
                                          ),
                                          IconButton(
                                            key: ValueKey(
                                              'delete-set-${set.id}',
                                            ),
                                            icon: const Icon(Icons.delete),
                                            tooltip: 'Delete set',
                                            onPressed: () => unawaited(
                                              _confirmDeleteSet(_index, set),
                                            ),
                                          ),
                                        ],
                                      ),
                              );
                            },
                          ),
                        if (!_finished)
                          const Text(
                            'Tap edit/delete to fix a set. Numbers '
                            'renumber here on screen; stored set '
                            'numbers stay unchanged.',
                            style: TextStyle(fontSize: 12),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight:
                MediaQuery.sizeOf(context).height *
                ((_showRest ||
                        (_activeSegmentsByIndex[_index] ?? const []).isNotEmpty)
                    ? 0.62
                    : 0.42),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_showRest)
                RestTimerDrawer(
                  key: _restDrawerKey,
                  durationSeconds: _restSeconds,
                  nextUpText: _nextUpText,
                  compact: true,
                  nextButtonLabel: isLastExercise
                      ? 'Finish Workout'
                      : 'Next Exercise',
                  showNextExerciseButton:
                      _loggedByIndex[_index].where((s) => !s.isWarmup).length >=
                      rec.suggestedSets,
                  soundEnabled: settings?.soundEnabled ?? true,
                  hapticsEnabled: settings?.hapticsEnabled ?? true,
                  audioPlayer: _ownedChimePlayer,
                  onComplete: () {},
                  onSkip: () {
                    if (mounted) setState(() => _showRest = false);
                  },
                  onNext: () {
                    if (!mounted) return;
                    _cancelIntraBreakTimer();
                    _cancelLiveHoldTimer();
                    setState(() {
                      _showRest = false;
                      if (!isLastExercise) _index++;
                    });
                    if (isLastExercise) {
                      unawaited(_openFinishSheet());
                    }
                  },
                ),
              // Thumb-zone logger: stays visible during non-blocking rest,
              // hidden only on a finished session (view-only). Action buttons
              // stay pinned at the bottom of the card so they are never
              // pushed off-screen on mobile viewports.
              if (!_finished)
                Flexible(
                  child: Card(
                    margin: const EdgeInsets.fromLTRB(8, 2, 8, 6),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Flexible(
                            child: SingleChildScrollView(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (showsDial)
                                    PowerBellDial(
                                      value:
                                          _weightByIndex[_index] ??
                                          _snap(rec.suggestedWeightLbs),
                                      increments: _increments,
                                      weightUnit: _unit,
                                      onChanged: (value) => setState(
                                        () => _weightByIndex[_index] = value,
                                      ),
                                    )
                                  else if (isBodyweight) ...[
                                    Text(
                                      'Bodyweight ${formatWeight(bodyweightLbs, _unit)} + added '
                                      '${formatWeight(added, _unit)} = '
                                      '${formatWeight(totalLoad, _unit)}',
                                    ),
                                    Row(
                                      children: [
                                        IconButton(
                                          key: const ValueKey('bw-minus'),
                                          icon: const Icon(Icons.remove),
                                          onPressed: () => setState(() {
                                            final next = added - 2.5;
                                            _addedByIndex[_index] = next < 0
                                                ? 0
                                                : next;
                                          }),
                                        ),
                                        const Text('Added load'),
                                        IconButton(
                                          key: const ValueKey('bw-plus'),
                                          icon: const Icon(Icons.add),
                                          onPressed: () => setState(
                                            () => _addedByIndex[_index] =
                                                added + 2.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (totalLoad > dipBarMaxLoadLbs)
                                      Container(
                                        key: const ValueKey('bw-warning'),
                                        padding: const EdgeInsets.all(8),
                                        color: const Color(0xFFEF4444),
                                        child: Text(
                                          'Warning: total load exceeds the '
                                          '${formatWeight(dipBarMaxLoadLbs, _unit)} dip-bar max.',
                                        ),
                                      ),
                                  ] else if (isIsometric)
                                    Text(
                                      'Hold: ${formatRestClock(_repsByIndex[_index] ?? 0)}',
                                      key: const ValueKey('iso-seconds'),
                                    ),
                                  Row(
                                    children: [
                                      IconButton(
                                        key: const ValueKey('reps-minus'),
                                        icon: const Icon(Icons.remove),
                                        visualDensity: VisualDensity.compact,
                                        tooltip: isIsometric
                                            ? 'Fewer seconds'
                                            : 'Fewer reps',
                                        onPressed: () => setState(() {
                                          final current =
                                              _repsByIndex[_index] ?? 1;
                                          _repsByIndex[_index] = isIsometric
                                              ? (current - 5 < 5
                                                    ? 5
                                                    : current - 5)
                                              : (current - 1 < 1
                                                    ? 1
                                                    : current - 1);
                                        }),
                                      ),
                                      Expanded(
                                        child: Text(
                                          isIsometric
                                              ? '${_repsByIndex[_index] ?? 0}s'
                                              : '${_repsByIndex[_index] ?? 0} reps',
                                          key: const ValueKey('reps-value'),
                                          textAlign: TextAlign.center,
                                        ),
                                      ),
                                      IconButton(
                                        key: const ValueKey('reps-plus'),
                                        icon: const Icon(Icons.add),
                                        visualDensity: VisualDensity.compact,
                                        tooltip: isIsometric
                                            ? 'More seconds'
                                            : 'More reps',
                                        onPressed: () => setState(() {
                                          final current =
                                              _repsByIndex[_index] ?? 1;
                                          _repsByIndex[_index] = isIsometric
                                              ? current + 5
                                              : current + 1;
                                        }),
                                      ),
                                    ],
                                  ),
                                  Wrap(
                                    spacing: 6,
                                    children: [
                                      for (final rir in [0, 1, 2, 3])
                                        ChoiceChip(
                                          key: ValueKey('rir-$rir'),
                                          visualDensity: VisualDensity.compact,
                                          label: Text(
                                            rir == 3 ? 'RIR 3+' : 'RIR $rir',
                                          ),
                                          selected:
                                              (_rirByIndex[_index] ?? 1) == rir,
                                          onSelected: (_) => setState(
                                            () => _rirByIndex[_index] = rir,
                                          ),
                                        ),
                                    ],
                                  ),
                                  if ((_adviceByIndex[_index] ?? rec.advice)
                                      .isNotEmpty)
                                    Container(
                                      key: const ValueKey(
                                        'trainer-advice-banner',
                                      ),
                                      margin: const EdgeInsets.only(top: 6),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .secondaryContainer,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        _adviceByIndex[_index] ?? rec.advice,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                    ),
                                  if ((_activeSegmentsByIndex[_index] ??
                                          const [])
                                      .isNotEmpty)
                                    Padding(
                                      key: const ValueKey('in-set-timeline'),
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        children: [
                                          for (final seg
                                              in _activeSegmentsByIndex[_index]!) ...[
                                            Chip(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              label: Text(
                                                '${formatWeight(seg.weightLbs, _unit)} × ${seg.reps}',
                                              ),
                                            ),
                                            if (seg.breakAfterSec != null)
                                              Chip(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                label: Text(
                                                  '⏱ ${seg.breakAfterSec}s',
                                                ),
                                              ),
                                          ],
                                          if (_intraBreakStartedAtByIndex[_index] !=
                                              null)
                                            Chip(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              label: Text(
                                                'Break: ${formatRestClock(_intraBreakElapsedByIndex[_index] ?? 0)}',
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  if (exercise.loadType ==
                                      rust.LoadType.isometricSeconds)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: OutlinedButton.icon(
                                        key: _liveHoldStartedAt == null
                                            ? const ValueKey(
                                                'hold-start-button',
                                              )
                                            : const ValueKey(
                                                'hold-stop-button',
                                              ),
                                        onPressed: () => _toggleLiveHold(
                                          entry.planned.repMin,
                                        ),
                                        icon: Icon(
                                          _liveHoldStartedAt == null
                                              ? Icons.play_arrow
                                              : Icons.stop,
                                        ),
                                        label: Text(
                                          _liveHoldStartedAt == null
                                              ? 'Start Hold (${_liveHoldSeconds > 0 ? '${_liveHoldSeconds}s' : '${entry.planned.repMin}s'})'
                                              : 'Stop (${_liveHoldSeconds}s)',
                                        ),
                                      ),
                                    )
                                  else
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Wrap(
                                        spacing: 6,
                                        children: [
                                          for (final preset in const [
                                            1,
                                            2,
                                            3,
                                            5,
                                          ])
                                            ActionChip(
                                              key: ValueKey(
                                                'rep-preset-$preset',
                                              ),
                                              visualDensity:
                                                  VisualDensity.compact,
                                              label: Text(
                                                '$preset ${preset == 1 ? 'rep' : 'reps'}',
                                              ),
                                              onPressed: () => setState(
                                                () => _repsByIndex[_index] =
                                                    preset,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              if (exercise.loadType !=
                                  rust.LoadType.isometricSeconds) ...[
                                Expanded(
                                  child: FilledButton.tonal(
                                    key: const ValueKey('log-rep-break-button'),
                                    onPressed: _logging ? null : _logRepSegment,
                                    child: const Text(
                                      'LOG REP(S) & START BREAK',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: FilledButton(
                                  key: const ValueKey('log-set-button'),
                                  onPressed: _logging ? null : _logCurrentSet,
                                  child: const Text('FINISH SET → NEXT SET'),
                                ),
                              ),
                            ],
                          ),
                          if (hasLoggedFinalExercise)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: OutlinedButton.icon(
                                key: const ValueKey('finish-workout-button'),
                                onPressed: _logging
                                    ? null
                                    : () => unawaited(_openFinishSheet()),
                                icon: const Icon(Icons.flag_outlined),
                                label: const Text('Finish Workout'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
