import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// `m:ss` countdown formatting for the rest ring.
String formatRestClock(int totalSeconds) {
  final clamped = totalSeconds < 0 ? 0 : totalSeconds;
  final minutes = clamped ~/ 60;
  final seconds = clamped % 60;
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}

/// Auto-rest countdown drawer (SPEC §6 screen 2): circular ring,
/// `-15s/+15s/Skip`, haptic + chime at `0:00` (both guarded so
/// headless/widget tests without platform channels never fail), and
/// a "Next Up" setup preview [nextUpText].
///
/// Chime playback ownership lives ABOVE the drawer: the caller may
/// pass an [audioPlayer] it owns (e.g. the workout player screen,
/// which outlives this drawer — the drawer unmounts synchronously
/// on complete via the parent's `_showRest = false`, so a
/// drawer-owned player would be disposed mid-chime or leak). The
/// drawer never disposes an externally-provided player. With no
/// player provided, the drawer creates a local one, waits for
/// playback completion (2s timeout) and only then disposes it.
class RestTimerDrawer extends StatefulWidget {
  const RestTimerDrawer({
    required this.durationSeconds,
    required this.nextUpText,
    required this.onComplete,
    required this.onSkip,
    this.onNext,
    this.soundEnabled = true,
    this.hapticsEnabled = true,
    this.audioPlayer,
    super.key,
  });

  final int durationSeconds;
  final String nextUpText;
  final VoidCallback onComplete;
  final VoidCallback onSkip;
  final VoidCallback? onNext;
  final bool soundEnabled;
  final bool hapticsEnabled;

  /// Externally-owned chime player (optional). When provided, the
  /// drawer plays through it and must never dispose it — the owner
  /// disposes it in its own `dispose`.
  final AudioPlayer? audioPlayer;

  @override
  State<RestTimerDrawer> createState() => _RestTimerDrawerState();
}

class _RestTimerDrawerState extends State<RestTimerDrawer> {
  late int _remaining;
  Timer? _timer;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _remaining = widget.durationSeconds;
    _startTimer();
  }

  @override
  void didUpdateWidget(RestTimerDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.durationSeconds != widget.durationSeconds) {
      _timer?.cancel();
      _remaining = widget.durationSeconds;
      _completed = false;
      _startTimer();
    }
  }

  void _startTimer() {
    if (_remaining <= 0) {
      _finish();
      return;
    }
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _remaining -= 1);
      if (_remaining <= 0) _finish();
    });
  }

  void _finish() {
    if (_completed) return;
    _completed = true;
    _timer?.cancel();
    _remaining = 0;
    unawaited(_playEffects());
    widget.onComplete();
  }

  Future<void> _playEffects() async {
    // Capture widget values synchronously: `_finish` unawaited-calls
    // this and then `widget.onComplete()` unmounts the drawer, so
    // post-await continuations must not read `widget`/`mounted`
    // state that may already be defunct.
    final hapticsEnabled = widget.hapticsEnabled;
    final soundEnabled = widget.soundEnabled;
    final externalPlayer = widget.audioPlayer;
    if (hapticsEnabled) {
      try {
        await HapticFeedback.mediumImpact();
      } catch (_) {
        // Headless/tests without a platform channel: haptics are
        // best-effort only.
      }
    }
    if (!soundEnabled) return;
    if (externalPlayer != null) {
      // Owner outlives the drawer: fire-and-forget after play()
      // starts playback, and NEVER dispose the external player.
      try {
        await externalPlayer.play(AssetSource('audio/chime.wav'));
      } catch (_) {
        // Guarded: no audio backend in tests/headless must not fail.
      }
      return;
    }
    // No external player: create a local one and dispose it only
    // AFTER playback completes (2s timeout fallback), never in
    // State.dispose — the drawer may already be unmounted by then,
    // so the captured local reference owns cleanup in `finally`.
    final localPlayer = AudioPlayer();
    try {
      await localPlayer.play(AssetSource('audio/chime.wav'));
      await localPlayer.onPlayerComplete.first.timeout(
        const Duration(seconds: 2),
      );
    } catch (_) {
      // Guarded: no audio backend in tests/headless must not fail
      // (a play() failure skips the completion wait entirely).
    } finally {
      try {
        await localPlayer.dispose();
      } catch (_) {
        // Best-effort local cleanup only.
      }
    }
  }

  void _adjust(int delta) {
    setState(() {
      _remaining = (_remaining + delta).clamp(0, 9999);
    });
    if (_remaining == 0) _finish();
  }

  @override
  void dispose() {
    _timer?.cancel();
    // Never dispose an audio player here: an externally-provided
    // player is owned (and disposed) by its owner above the drawer,
    // and a local fallback player is disposed by `_playEffects`
    // after playback completion/timeout even if this State is
    // already unmounted.
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.durationSeconds == 0 ? 1 : widget.durationSeconds;
    final progress = (_remaining / total).clamp(0.0, 1.0);
    return Card(
      key: const ValueKey('rest-timer-drawer'),
      margin: const EdgeInsets.all(8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.nextUpText,
              key: const ValueKey('rest-next-up'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Center(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox(
                    width: 110,
                    height: 110,
                    child: CircularProgressIndicator(
                      value: progress,
                      strokeWidth: 8,
                    ),
                  ),
                  Text(
                    formatRestClock(_remaining),
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                OutlinedButton(
                  key: const ValueKey('rest-minus-15'),
                  onPressed: () => _adjust(-15),
                  child: const Text('-15s'),
                ),
                OutlinedButton(
                  key: const ValueKey('rest-plus-15'),
                  onPressed: () => _adjust(15),
                  child: const Text('+15s'),
                ),
                TextButton(
                  key: const ValueKey('rest-skip'),
                  onPressed: () {
                    _timer?.cancel();
                    widget.onSkip();
                  },
                  child: const Text('Skip'),
                ),
                if (widget.onNext != null)
                  FilledButton(
                    key: const ValueKey('rest-next'),
                    onPressed: () {
                      _timer?.cancel();
                      widget.onNext!.call();
                    },
                    child: const Text('Next Exercise'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
