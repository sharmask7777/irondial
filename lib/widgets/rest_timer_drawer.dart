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
class RestTimerDrawer extends StatefulWidget {
  const RestTimerDrawer({
    required this.durationSeconds,
    required this.nextUpText,
    required this.onComplete,
    required this.onSkip,
    this.onNext,
    this.soundEnabled = true,
    this.hapticsEnabled = true,
    super.key,
  });

  final int durationSeconds;
  final String nextUpText;
  final VoidCallback onComplete;
  final VoidCallback onSkip;
  final VoidCallback? onNext;
  final bool soundEnabled;
  final bool hapticsEnabled;

  @override
  State<RestTimerDrawer> createState() => _RestTimerDrawerState();
}

class _RestTimerDrawerState extends State<RestTimerDrawer> {
  late int _remaining;
  Timer? _timer;
  bool _completed = false;

  /// The one chime player for this drawer's lifetime, created lazily
  /// on first use and disposed in [dispose] (never immediately after
  /// `play()`, which could cut the chime off).
  AudioPlayer? _player;

  AudioPlayer get _chimePlayer => _player ??= AudioPlayer();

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
    if (widget.hapticsEnabled) {
      try {
        await HapticFeedback.mediumImpact();
      } catch (_) {
        // Headless/tests without a platform channel: haptics are
        // best-effort only.
      }
    }
    if (widget.soundEnabled) {
      try {
        await _chimePlayer.play(AssetSource('audio/chime.wav'));
      } catch (_) {
        // Guarded: no audio backend in tests/headless must not fail.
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
    final player = _player;
    _player = null;
    if (player != null) unawaited(player.dispose());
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
