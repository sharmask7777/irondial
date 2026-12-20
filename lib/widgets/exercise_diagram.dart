// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import '../core/exercise_guides.dart';
import '../src/rust/api.dart' as rust;

/// How a pose's diagram assets are presented.
enum DiagramAssetKind {
  /// Start/end pair crossfaded at the seeded tempo total.
  pair,

  /// One static image, no transport.
  singleStill,

  /// Animated image asset (none vendored this build; see mapping).
  gif,
}

/// Diagram files for one pose key, derived from
/// `assets/exercises/provenance.csv` (the source of truth there).
/// Shared files are referenced by several pose keys but stored once
/// on disk: both chest-supported rows share one SVG pair, and the
/// underhand inverted row keeps the single JPG still.
class DiagramAsset {
  const DiagramAsset(this.kind, this.files);

  final DiagramAssetKind kind;

  /// Asset paths: `[start, end]` for pairs, `[file]` for stills.
  final List<String> files;
}

const _cc = 'assets/exercises/cc';
const _orig = 'assets/exercises/original';
const _cooldown = 'assets/exercises/cooldown';

DiagramAsset _pair(String base, String stem, [String ext = 'svg']) =>
    DiagramAsset(DiagramAssetKind.pair, [
      '$base/${stem}_start.$ext',
      '$base/${stem}_end.$ext',
    ]);

/// Pose-key → diagram mapping, transcribed from provenance.csv.
/// Rendering is chosen by FILE EXTENSION (`.svg` vs raster), not by
/// kind alone: `inv_row_underhand` is a single JPG still.
final Map<String, DiagramAsset> kDiagramAssets = {
  'flat_db_press': _pair(_cc, 'flat_db_press'),
  'chest_dips': _pair(_cc, 'chest_dips'),
  'seated_db_ohp': _pair(_orig, 'seated_db_ohp'),
  'seated_lat_raise': _pair(_orig, 'seated_lat_raise'),
  'flat_db_skullcrusher': _pair(_orig, 'flat_db_skullcrusher'),
  'cs_db_row_neutral': _pair(_orig, 'cs_db_row'),
  'inv_row_overhand': _pair(_orig, 'inv_row_overhand'),
  'flat_db_pullover': _pair(_cc, 'flat_db_pullover'),
  'cs_rear_delt_fly': _pair(_orig, 'cs_rear_delt_fly'),
  'incline_db_curl': _pair(_cc, 'incline_db_curl'),
  'dip_bar_leg_raise': _pair(_orig, 'dip_bar_leg_raise'),
  'incline_db_press': _pair(_cc, 'incline_db_press'),
  'upright_tricep_dips': _pair(_cc, 'upright_tricep_dips'),
  'flat_db_fly': _pair(_cc, 'flat_db_fly'),
  'seated_arnold_press': _pair(_cc, 'seated_arnold_press'),
  'incline_bar_pushup': _pair(_orig, 'incline_bar_pushup'),
  'seated_oh_tri_ext': _pair(_cc, 'seated_oh_tri_ext_single_arm'),
  'cs_db_row_wide': _pair(_orig, 'cs_db_row'),
  'inv_row_underhand': const DiagramAsset(DiagramAssetKind.singleStill, [
    '$_cc/inv_row.jpg',
  ]),
  'seated_db_shrug': _pair(_orig, 'seated_db_shrug'),
  'seated_hammer_curl': _pair(_orig, 'seated_hammer_curl'),
  'dip_bar_lsit_hold': const DiagramAsset(DiagramAssetKind.singleStill, [
    '$_cc/dip_bar_lsit_hold.jpg',
  ]),
  'seated_db_calf_raise': _pair(_orig, 'seated_db_calf_raise'),
  'floor_press_db': _pair(_orig, 'floor_press_db'),
  'bench_dips_supported': _pair(_orig, 'bench_dips_supported'),
  'cs_incline_curl_spider': _pair(_cc, 'cs_incline_curl_spider_prone'),
  'seated_front_raise': _pair(_orig, 'seated_front_raise'),
  'dead_bug_bench': _pair(_orig, 'dead_bug_bench'),
  'standing_hip_extension': _pair(_orig, 'standing_hip_extension'),
  'side_lying_hip_abduction': _pair(_orig, 'side_lying_hip_abduction'),
  'straight_leg_raise': _pair(_orig, 'straight_leg_raise'),
  'quad_set': _pair(_orig, 'quad_set'),
  'standing_calf_raise': _pair(_orig, 'standing_calf_raise'),
};

/// Cooldown stretch diagram pairs (`assets/exercises/cooldown/`).
/// Kept separate from [kDiagramAssets] so [kDiagramAssets] remains
/// 1:1 with `assets/exercises/provenance.csv` and `seed.rs`.
final Map<String, DiagramAsset> kCooldownDiagramAssets = {
  'cooldown_lat_stretch': _pair(_cooldown, 'cooldown_lat_stretch'),
  'cooldown_thoracic_rotation': _pair(_cooldown, 'cooldown_thoracic_rotation'),
  'cooldown_wrist_stretch': _pair(_cooldown, 'cooldown_wrist_stretch'),
};

/// Diagram asset for [poseKey] (`ExerciseDefinition.svgPoseKey`),
/// or null when the pose is unknown.
DiagramAsset? diagramAssetFor(String poseKey) =>
    kDiagramAssets[poseKey] ?? kCooldownDiagramAssets[poseKey];

/// Animated start/end diagram for one exercise.
///
/// Modes by mapped asset kind:
/// - pair: the two images are stacked and crossfaded by an
///   `AnimationController` repeating in reverse (ping-pong) with a
///   period equal to the seeded tempo total (`E+B+C+T` seconds,
///   clamped to 2–8s). Ping-pong only: no dwell is inserted at
///   either end (the phase-2 skeleton animation carries the dwell).
///   A play/pause transport
///   button (≥48dp, labelled for screen readers) freezes/resumes
///   the crossfade. Isometric or malformed tempos have no cycle to
///   pace, so the static peak (end) image shows with no transport.
/// - singleStill: the image statically, no transport.
/// - gif / unknown pose / missing file: a non-blank placeholder
///   panel (icon + "Follow the steps below") — never a blank or an
///   error box. (No GIF is vendored this build.)
///
/// Renderer is chosen by file extension: `.svg` files go through
/// `SvgPicture.asset`, everything else through `Image.asset` (the
/// chest-supported-row pair is PNG despite its pair kind).
///
/// Reduced motion (`MediaQuery.disableAnimationsOf` or
/// `.reduceMotionOf`): no animation in any mode. An animatable pair
/// shows the start still and tapping the diagram toggles to the peak
/// still (and back); a non-animatable pair (isometric/malformed
/// tempo) keeps the static peak and is not a toggle, and a still's
/// tap is a no-op. There is no transport button in reduced motion —
/// the diagram itself is the control, exposed as a semantics button
/// whose value is the shown position. Across a crossfade only the
/// more opaque layer (the start frame on a tie) stays in the
/// semantics tree, so a screen reader never announces both frames.
///
/// The panel has a light "paper" background in both themes: the CC
/// artwork is dark line art on white (and the Arnold-press SVGs are
/// filled silhouettes), so it must never sit directly on the dark
/// theme canvas. Asset files themselves are never modified.
class ExerciseDiagram extends StatefulWidget {
  const ExerciseDiagram({required this.exercise, super.key});

  final rust.ExerciseDefinition exercise;

  @override
  State<ExerciseDiagram> createState() => _ExerciseDiagramState();
}

class _ExerciseDiagramState extends State<ExerciseDiagram>
    with TickerProviderStateMixin {
  AnimationController? _controller;
  bool _playing = true;
  bool _showEnd = false;
  bool _reducedMotion = false;

  DiagramAsset? get _asset =>
      diagramAssetFor(widget.exercise.svgPoseKey) ??
      diagramAssetFor(widget.exercise.id);

  /// Tempo-seconds period for the crossfade, or null when the tempo
  /// cannot pace an animation (isometric/malformed).
  Duration? get _period {
    final asset = _asset;
    if (asset == null || asset.kind != DiagramAssetKind.pair) return null;
    final segments = parseTempo(widget.exercise.tempo);
    if (segments == null) return null;
    final total = segments.e + segments.b + segments.c + segments.t;
    return Duration(seconds: total.clamp(2, 8));
  }

  bool get _animatable => _period != null;

  @override
  void initState() {
    super.initState();
    final period = _period;
    if (period != null) {
      _controller = AnimationController(vsync: this, duration: period);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    if (reduced != _reducedMotion) {
      _reducedMotion = reduced;
      if (reduced) {
        _controller?.stop();
      }
    }
    _syncAnimation();
  }

  @override
  void didUpdateWidget(ExerciseDiagram oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.exercise.svgPoseKey != widget.exercise.svgPoseKey ||
        oldWidget.exercise.id != widget.exercise.id ||
        oldWidget.exercise.tempo != widget.exercise.tempo) {
      _showEnd = false;
      _playing = true;
      final period = _period;
      _controller?.dispose();
      _controller = period == null
          ? null
          : AnimationController(vsync: this, duration: period);
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    final controller = _controller;
    if (controller == null || _reducedMotion || !_animatable) return;
    if (_playing && !controller.isAnimating) {
      controller.repeat(reverse: true);
    }
  }

  void _togglePlaying() {
    setState(() => _playing = !_playing);
    final controller = _controller;
    if (controller == null) return;
    if (_playing) {
      controller.repeat(reverse: true);
    } else {
      controller.stop();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Widget _imageFor(String path, {required String semanticLabel}) {
    if (path.toLowerCase().endsWith('.svg')) {
      return SvgPicture.asset(
        path,
        fit: BoxFit.contain,
        semanticsLabel: semanticLabel,
        placeholderBuilder: (_) => _placeholderPanel(),
      );
    }
    return Semantics(
      label: semanticLabel,
      child: Image.asset(
        path,
        fit: BoxFit.contain,
        errorBuilder: (context, error, stackTrace) => _placeholderPanel(),
      ),
    );
  }

  Widget _placeholderPanel() {
    // The panel is white paper in both themes, so the placeholder
    // pins its own dark ink (the app canvas color) instead of
    // inheriting the theme foreground — in the dark theme that
    // inherited ink is near-white and would vanish on white
    // (measured ~1.3:1, Task 3 review fix round 1).
    const ink = AppColors.canvasDark;
    return Container(
      key: const ValueKey('diagram-placeholder'),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(16),
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.fitness_center, size: 40, color: ink),
          SizedBox(height: 8),
          Text(
            'Follow the steps below',
            textAlign: TextAlign.center,
            style: TextStyle(color: ink),
          ),
        ],
      ),
    );
  }

  /// Start/end opacities for pair mode in the current state.
  (double, double) _pairOpacities() {
    if (!_animatable) {
      // Isometric/malformed tempo: no cycle to pace, so the static
      // peak (end) image shows in every motion mode.
      return (0, 1);
    }
    if (_reducedMotion) {
      return _showEnd ? (0, 1) : (1, 0);
    }
    final value = _controller?.value ?? 0;
    return (1 - value, value);
  }

  Widget _buildPair(DiagramAsset asset) {
    Widget layer(
      String key,
      String opacityKey,
      int index,
      double opacity, {
      required bool inSemantics,
    }) {
      return Positioned.fill(
        child: Opacity(
          key: ValueKey(opacityKey),
          opacity: opacity,
          // A nearly invisible crossfade layer must not stay in the
          // semantics tree: screen readers would announce both the
          // start and end positions at once.
          child: ExcludeSemantics(
            excluding: !inSemantics,
            child: KeyedSubtree(
              key: ValueKey(key),
              child: _imageFor(
                asset.files[index],
                semanticLabel:
                    '${widget.exercise.name} ${index == 0 ? 'start' : 'end'} position',
              ),
            ),
          ),
        ),
      );
    }

    Widget stack() {
      final (startOpacity, endOpacity) = _pairOpacities();
      // Exactly one layer stays in semantics: the more opaque one,
      // with the start frame winning a 0.5/0.5 tie.
      final keepStart = startOpacity >= endOpacity;
      final keepEnd = endOpacity > startOpacity;
      return Stack(
        fit: StackFit.expand,
        children: [
          layer(
            'diagram-start-image',
            'diagram-start-opacity',
            0,
            startOpacity,
            inSemantics: keepStart,
          ),
          layer(
            'diagram-end-image',
            'diagram-end-opacity',
            1,
            endOpacity,
            inSemantics: keepEnd,
          ),
        ],
      );
    }

    final controller = _controller;
    final Widget animated =
        (_animatable && !_reducedMotion && controller != null)
        ? AnimatedBuilder(
            animation: controller,
            builder: (context, _) => stack(),
          )
        : stack();
    // A non-animatable pair has nothing to toggle: it shows the
    // static peak in every mode, so reduced motion must not advertise
    // a "Start position" button over the end frame.
    final togglable = _reducedMotion && _animatable;
    final Widget tapArea = GestureDetector(
      key: const ValueKey('diagram-tap-area'),
      behavior: HitTestBehavior.opaque,
      onTap: togglable ? () => setState(() => _showEnd = !_showEnd) : null,
      child: animated,
    );
    if (!togglable) return tapArea;
    // In reduced motion the diagram itself is the only control, so it
    // must announce itself as a button with the state it toggles. The
    // outer diagram label names it; the child image labels are
    // excluded because the button's value already names the shown
    // position.
    return Semantics(
      key: const ValueKey('diagram-tap-semantics'),
      button: true,
      excludeSemantics: true,
      hint: _showEnd
          ? 'Double tap to show the start position'
          : 'Double tap to show the end position',
      value: _showEnd ? 'End position' : 'Start position',
      child: tapArea,
    );
  }

  Widget _buildStill(DiagramAsset asset) {
    return GestureDetector(
      key: const ValueKey('diagram-tap-area'),
      behavior: HitTestBehavior.opaque,
      // Reduced-motion tap is a no-op for stills (nothing to toggle);
      // the detector exists so the tap target is uniform.
      onTap: null,
      child: _imageFor(asset.files.first, semanticLabel: widget.exercise.name),
    );
  }

  @override
  Widget build(BuildContext context) {
    final asset = _asset;
    final Widget diagram;
    if (asset == null || asset.files.isEmpty) {
      diagram = _placeholderPanel();
    } else if (asset.kind == DiagramAssetKind.pair && asset.files.length >= 2) {
      diagram = _buildPair(asset);
    } else {
      // singleStill, or a gif with a vendored file (Image.asset).
      diagram = _buildStill(asset);
    }

    final showTransport = _animatable && !_reducedMotion;
    return Semantics(
      label: '${widget.exercise.name} diagram',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 220,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: diagram,
          ),
          if (showTransport)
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
      ),
    );
  }
}
