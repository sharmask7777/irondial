// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:material_ui/material_ui.dart';

import '../core/exercise_guides.dart';
import '../src/rust/api.dart' as rust;

/// Body joints of the stick figure: the minimal complete set needed by
/// the pilot poses (head/neck plus left/right shoulder, elbow, wrist,
/// hip, knee, ankle = 14). In side view the far-side (R) joints overlap
/// the near-side (L) joints by design; the painter draws the far side
/// first at 40% opacity so depth still reads.
enum Joint {
  head,
  neck,
  shoulderL,
  elbowL,
  wristL,
  shoulderR,
  elbowR,
  wristR,
  hipL,
  kneeL,
  ankleL,
  hipR,
  kneeR,
  ankleR,
}

/// Equipment drawn statically (or following a joint) under/over the
/// body. Minimal vocabulary used by the pilot poses:
///
/// - [LineProp]: a normalized segment — bench pads, the floor line,
///   dip-bar supports and bar tops.
/// - [DumbbellProp]: a rounded rectangle centred on a wrist joint, so
///   it tracks the animated hand (one per hand, or a single one for
///   the pullover's cupped PowerBell).
sealed class SkeletonProp {
  const SkeletonProp();
}

/// A straight equipment segment between two normalized points.
/// [width] is a fraction of the canvas's smaller dimension.
final class LineProp extends SkeletonProp {
  const LineProp(this.a, this.b, {this.width = 0.055});

  final Offset a;
  final Offset b;
  final double width;
}

/// A dumbbell drawn as a rounded rectangle following [joint]
/// (a wrist) every frame.
final class DumbbellProp extends SkeletonProp {
  const DumbbellProp(this.joint);

  final Joint joint;
}

/// One exercise's two keyframe poses.
///
/// Coordinates are normalized to 0..1 (x right, y down). Field
/// semantics are uniform for every pilot:
///
/// - [start]: the bottom/stretched position (the pose the eccentric
///   lowering ends in).
/// - [peak]: the top/contracted position (the pose the concentric
///   effort ends in).
///
/// [startAtPeak] flips the cycle direction: the cycle then leads with
/// the concentric move (start -> peak) instead of the default
/// eccentric-led cycle that begins at [peak] and lowers to [start].
/// Only `dead_bug_bench` sets it — its steps extend opposite limbs
/// first (Extend is its concentric verb) before returning, so a
/// default eccentric-led cycle would open on "Return…" and run the
/// movement backwards relative to the written steps. (The cycle
/// therefore begins at the returned position in the [start] field and
/// extends to [peak]; see `skeleton_poses.dart`.)
class SkeletonPose {
  const SkeletonPose({
    required this.start,
    required this.peak,
    this.frontView = false,
    this.startAtPeak = false,
    this.props = const [],
  });

  /// Bottom/stretched joints (all 14).
  final Map<Joint, Offset> start;

  /// Top/contracted joints (all 14).
  final Map<Joint, Offset> peak;

  /// Whether the pose is authored front-view. All pilot poses are
  /// side view; a front-view pose would draw both sides full opacity.
  final bool frontView;

  /// Concentric-led cycle (see class doc). Dead bug only.
  final bool startAtPeak;

  /// Static/following equipment from the [SkeletonProp] vocabulary.
  final List<SkeletonProp> props;
}

/// The four tempo phases of one rep cycle, in seeded E-B-C-T roles.
enum SkeletonPhase { eccentric, bottomPause, concentric, topPause }

/// One evaluated animation frame: interpolated joints, the active
/// phase, and its caption (guide verbatim verb + '…', or 'Pause…').
class SkeletonFrame {
  const SkeletonFrame({
    required this.joints,
    required this.phase,
    required this.caption,
  });

  final Map<Joint, Offset> joints;
  final SkeletonPhase phase;
  final String caption;
}

typedef _Segment = ({
  SkeletonPhase phase,
  double seconds,
  Map<Joint, Offset> from,
  Map<Joint, Offset> to,
  bool moves,
});

/// Fallback tempo when the seeded tempo cannot pace a cycle
/// (isometric/malformed/all-zero): 4s total.
const TempoSegments _fallbackSegments = (e: 2, b: 1, c: 1, t: 0);

List<_Segment> _timeline(SkeletonPose pose, TempoSegments segments) {
  if (pose.startAtPeak) {
    // Concentric-led: stretch pose -> contracted pose first.
    return [
      (
        phase: SkeletonPhase.concentric,
        seconds: segments.c.toDouble(),
        from: pose.start,
        to: pose.peak,
        moves: true,
      ),
      (
        phase: SkeletonPhase.topPause,
        seconds: segments.t.toDouble(),
        from: pose.peak,
        to: pose.peak,
        moves: false,
      ),
      (
        phase: SkeletonPhase.eccentric,
        seconds: segments.e.toDouble(),
        from: pose.peak,
        to: pose.start,
        moves: true,
      ),
      (
        phase: SkeletonPhase.bottomPause,
        seconds: segments.b.toDouble(),
        from: pose.start,
        to: pose.start,
        moves: false,
      ),
    ];
  }
  // Default eccentric-led cycle: begins at the contracted (peak) pose.
  return [
    (
      phase: SkeletonPhase.eccentric,
      seconds: segments.e.toDouble(),
      from: pose.peak,
      to: pose.start,
      moves: true,
    ),
    (
      phase: SkeletonPhase.bottomPause,
      seconds: segments.b.toDouble(),
      from: pose.start,
      to: pose.start,
      moves: false,
    ),
    (
      phase: SkeletonPhase.concentric,
      seconds: segments.c.toDouble(),
      from: pose.start,
      to: pose.peak,
      moves: true,
    ),
    (
      phase: SkeletonPhase.topPause,
      seconds: segments.t.toDouble(),
      from: pose.peak,
      to: pose.peak,
      moves: false,
    ),
  ];
}

/// Evaluates [pose] at cycle fraction [t] (0..1, wraps) for the given
/// tempo [segments]. Move segments are smoothstep-eased; dwell
/// segments hold their pose. Captions reuse the guide verbs verbatim
/// plus '…' ('Lower…', 'Pull over your chest…'); pauses read 'Pause…'.
/// Empty verbs fall back to Lower/Lift, matching `decodeTempo`.
SkeletonFrame skeletonFrameAt({
  required SkeletonPose pose,
  required TempoSegments segments,
  required double t,
  required String eccentricVerb,
  required String concentricVerb,
}) {
  var timeline = _timeline(pose, segments);
  var total = timeline.fold<double>(0, (sum, s) => sum + s.seconds);
  if (total <= 0) {
    timeline = _timeline(pose, _fallbackSegments);
    total = timeline.fold<double>(0, (sum, s) => sum + s.seconds);
  }
  final eccentric = eccentricVerb.trim().isEmpty
      ? 'Lower'
      : eccentricVerb.trim();
  final concentric = concentricVerb.trim().isEmpty
      ? 'Lift'
      : concentricVerb.trim();
  String captionFor(SkeletonPhase phase) => switch (phase) {
    SkeletonPhase.eccentric => '$eccentric…',
    SkeletonPhase.concentric => '$concentric…',
    SkeletonPhase.bottomPause || SkeletonPhase.topPause => 'Pause…',
  };

  var tt = t % 1.0;
  if (tt < 0) tt += 1;
  var elapsed = tt * total;
  for (final segment in timeline) {
    if (segment.seconds <= 0) continue;
    if (elapsed < segment.seconds) {
      if (!segment.moves) {
        return SkeletonFrame(
          joints: segment.from,
          phase: segment.phase,
          caption: captionFor(segment.phase),
        );
      }
      final u = (elapsed / segment.seconds).clamp(0.0, 1.0);
      final eased = u * u * (3 - 2 * u); // smoothstep
      final joints = <Joint, Offset>{};
      for (final joint in Joint.values) {
        final a = segment.from[joint];
        final b = segment.to[joint];
        if (a == null || b == null) {
          final only = a ?? b;
          if (only != null) joints[joint] = only;
          continue;
        }
        joints[joint] = Offset(
          a.dx + (b.dx - a.dx) * eased,
          a.dy + (b.dy - a.dy) * eased,
        );
      }
      return SkeletonFrame(
        joints: joints,
        phase: segment.phase,
        caption: captionFor(segment.phase),
      );
    }
    elapsed -= segment.seconds;
  }
  // Numerical edge (t wraps to the cycle start).
  final first = timeline.firstWhere((s) => s.seconds > 0);
  return SkeletonFrame(
    joints: first.from,
    phase: first.phase,
    caption: captionFor(first.phase),
  );
}

/// Paints the stick figure + equipment for one evaluated frame.
///
/// Body lines use theme onSurface; far-side limbs (R) draw first at
/// 40% opacity in side view (full opacity for front-view poses);
/// equipment (bench/bars/floor) and dumbbells use the primary accent.
/// Stroke width is ~4.5% of the smaller canvas dimension, head radius
/// ~6.5%, round caps throughout.
class SkeletonPainter extends CustomPainter {
  SkeletonPainter({
    required this.joints,
    required this.pose,
    required this.bodyColor,
    required this.equipmentColor,
  });

  /// Current frame joints (normalized 0..1). Exposed for tests.
  final Map<Joint, Offset> joints;
  final SkeletonPose pose;
  final Color bodyColor;
  final Color equipmentColor;

  Offset _scale(Offset o, Size size) =>
      Offset(o.dx * size.width, o.dy * size.height);

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide;
    final stroke = unit * 0.045;
    final bodyPaint = Paint()
      ..color = bodyColor
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final farPaint = Paint()
      ..color = pose.frontView ? bodyColor : bodyColor.withValues(alpha: 0.4)
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    void segment(Joint a, Joint b, Paint paint) {
      final pa = joints[a];
      final pb = joints[b];
      if (pa == null || pb == null) return;
      canvas.drawLine(_scale(pa, size), _scale(pb, size), paint);
    }

    // Static equipment (bench lines, dip bars, floor) underneath.
    for (final prop in pose.props) {
      if (prop is LineProp) {
        final paint = Paint()
          ..color = equipmentColor
          ..strokeWidth = unit * prop.width
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        canvas.drawLine(_scale(prop.a, size), _scale(prop.b, size), paint);
      }
    }

    // Far side first (dimmer in side view), then the near side.
    for (final (paint, side) in [(farPaint, 'R'), (bodyPaint, 'L')]) {
      final shoulder = side == 'L' ? Joint.shoulderL : Joint.shoulderR;
      final elbow = side == 'L' ? Joint.elbowL : Joint.elbowR;
      final wrist = side == 'L' ? Joint.wristL : Joint.wristR;
      final hip = side == 'L' ? Joint.hipL : Joint.hipR;
      final knee = side == 'L' ? Joint.kneeL : Joint.kneeR;
      final ankle = side == 'L' ? Joint.ankleL : Joint.ankleR;
      segment(Joint.neck, shoulder, paint);
      segment(shoulder, elbow, paint);
      segment(elbow, wrist, paint);
      segment(Joint.neck, hip, paint);
      segment(hip, knee, paint);
      segment(knee, ankle, paint);
    }
    segment(Joint.neck, Joint.head, bodyPaint);

    // Head circle.
    final head = joints[Joint.head];
    if (head != null) {
      canvas.drawCircle(_scale(head, size), unit * 0.065, bodyPaint);
    }

    // Dumbbells track their wrist joints.
    for (final prop in pose.props) {
      if (prop is DumbbellProp) {
        final jointPos = joints[prop.joint];
        if (jointPos == null) continue;
        final center = _scale(jointPos, size);
        final rect = Rect.fromCenter(
          center: center,
          width: unit * 0.17,
          height: unit * 0.06,
        );
        final paint = Paint()
          ..color = equipmentColor
          ..style = PaintingStyle.fill;
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(unit * 0.02)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(SkeletonPainter oldDelegate) =>
      oldDelegate.joints != joints ||
      oldDelegate.pose != pose ||
      oldDelegate.bodyColor != bodyColor ||
      oldDelegate.equipmentColor != equipmentColor;
}

/// Animated stick-figure form demo for one pilot exercise.
///
/// The controller period is the seeded tempo total (E+B+C+T, clamped
/// 2–8s; isometric/malformed tempos fall back to a 4s cycle via
/// `_fallbackSegments` in [skeletonFrameAt]). Interpolation is
/// piecewise by tempo segment with dwell at both ends, eased within
/// move segments. The phase caption under the canvas reuses the
/// guide's verbs verbatim + '…' ('Pause…' during dwells). A
/// play/pause transport (key `howto-playpause`, same tooltips as
/// `ExerciseDiagram`) freezes/resumes the cycle.
///
/// Reduced motion (either MediaQuery flag): no animation and no
/// transport. The skeleton rests at the cycle-start pose (peak for
/// eccentric-led poses, start for the concentric-led dead bug) and
/// tapping the canvas (key `skeleton-tap-area`) toggles to the other
/// end pose; the caption names the next movement from the shown pose.
class ExerciseSkeleton extends StatefulWidget {
  const ExerciseSkeleton({
    required this.exercise,
    required this.pose,
    super.key,
  });

  final rust.ExerciseDefinition exercise;
  final SkeletonPose pose;

  @override
  State<ExerciseSkeleton> createState() => _ExerciseSkeletonState();
}

class _ExerciseSkeletonState extends State<ExerciseSkeleton>
    with TickerProviderStateMixin {
  AnimationController? _controller;
  bool _playing = true;
  bool _showOtherEnd = false;
  bool _reducedMotion = false;

  ExerciseGuide? get _guide =>
      kExerciseGuides[widget.exercise.svgPoseKey] ??
      kExerciseGuides[widget.exercise.id];

  TempoSegments get _segments =>
      parseTempo(widget.exercise.tempo) ?? _fallbackSegments;

  Duration get _duration {
    final s = _segments;
    final total = s.e + s.b + s.c + s.t;
    return Duration(seconds: total.clamp(2, 8));
  }

  String get _eccentricVerb => _guide?.eccentricVerb ?? 'Lower';
  String get _concentricVerb => _guide?.concentricVerb ?? 'Lift';

  /// Pose shown first in reduced motion (the cycle-start pose).
  Map<Joint, Offset> get _cycleStart =>
      widget.pose.startAtPeak ? widget.pose.start : widget.pose.peak;

  Map<Joint, Offset> get _otherEnd => identical(_cycleStart, widget.pose.start)
      ? widget.pose.peak
      : widget.pose.start;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: _duration);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    if (reduced != _reducedMotion) {
      _reducedMotion = reduced;
      if (reduced) _controller?.stop();
    }
    _syncAnimation();
  }

  @override
  void didUpdateWidget(ExerciseSkeleton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.exercise.svgPoseKey != widget.exercise.svgPoseKey ||
        oldWidget.exercise.id != widget.exercise.id ||
        oldWidget.exercise.tempo != widget.exercise.tempo ||
        oldWidget.pose != widget.pose) {
      _showOtherEnd = false;
      _playing = true;
      _controller?.dispose();
      _controller = AnimationController(vsync: this, duration: _duration);
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    final controller = _controller;
    if (controller == null || _reducedMotion) return;
    if (_playing && !controller.isAnimating) {
      controller.repeat();
    }
  }

  void _togglePlaying() {
    setState(() => _playing = !_playing);
    final controller = _controller;
    if (controller == null) return;
    if (_playing) {
      controller.repeat();
    } else {
      controller.stop();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  /// Reduced-motion caption: the movement that leaves the shown pose
  /// next — from the start-field pose that is always the concentric
  /// verb, from the peak pose always the eccentric verb.
  String _reducedCaption(Map<Joint, Offset> shown) {
    final atStart = identical(shown, widget.pose.start);
    final verb = atStart ? _concentricVerb.trim() : _eccentricVerb.trim();
    final fallback = atStart ? 'Lift' : 'Lower';
    return '${verb.isEmpty ? fallback : verb}…';
  }

  Widget _frame({required Map<Joint, Offset> joints, required String caption}) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          key: const ValueKey('skeleton-tap-area'),
          behavior: HitTestBehavior.opaque,
          onTap: _reducedMotion
              ? () => setState(() => _showOtherEnd = !_showOtherEnd)
              : null,
          child: Container(
            height: 220,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: Semantics(
              label: '${widget.exercise.name} animation',
              child: CustomPaint(
                key: const ValueKey('skeleton-canvas'),
                painter: SkeletonPainter(
                  joints: joints,
                  pose: widget.pose,
                  bodyColor: scheme.onSurface,
                  equipmentColor: scheme.primary,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          caption,
          key: const ValueKey('skeleton-caption'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        if (!_reducedMotion)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                key: const ValueKey('howto-playpause'),
                tooltip: _playing ? 'Pause animation' : 'Play animation',
                icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                onPressed: _togglePlaying,
              ),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_reducedMotion) {
      final shown = _showOtherEnd ? _otherEnd : _cycleStart;
      return _frame(joints: shown, caption: _reducedCaption(shown));
    }
    final controller = _controller!;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final frame = skeletonFrameAt(
          pose: widget.pose,
          segments: _segments,
          t: controller.value,
          eccentricVerb: _eccentricVerb,
          concentricVerb: _concentricVerb,
        );
        return _frame(joints: frame.joints, caption: frame.caption);
      },
    );
  }
}
