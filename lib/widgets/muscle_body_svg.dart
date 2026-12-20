// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'dart:math' as math;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import '../src/rust/api.dart' as rust;

/// Recovery-zone fills (SPEC §5.3).
Color recoveryZoneColor(rust.RecoveryZone zone) => switch (zone) {
  rust.RecoveryZone.fatigued => AppColors.recoveryFatigued,
  rust.RecoveryZone.recovering => AppColors.recoveryRecovering,
  rust.RecoveryZone.ready => AppColors.recoveryReady,
};

String recoveryZoneLabel(rust.RecoveryZone zone) => switch (zone) {
  rust.RecoveryZone.fatigued => 'Fatigued',
  rust.RecoveryZone.recovering => 'Recovering',
  rust.RecoveryZone.ready => 'Ready',
};

/// Display name for a [rust.MuscleGroup] (tap sheets, labels).
String muscleGroupLabel(rust.MuscleGroup group) => switch (group) {
  rust.MuscleGroup.chestUpper => 'Chest Upper',
  rust.MuscleGroup.chestMid => 'Chest Mid',
  rust.MuscleGroup.chestLower => 'Chest Lower',
  rust.MuscleGroup.lats => 'Lats',
  rust.MuscleGroup.upperBack => 'Upper Back',
  rust.MuscleGroup.traps => 'Traps',
  rust.MuscleGroup.frontDelts => 'Front Delts',
  rust.MuscleGroup.sideDelts => 'Side Delts',
  rust.MuscleGroup.rearDelts => 'Rear Delts',
  rust.MuscleGroup.biceps => 'Biceps',
  rust.MuscleGroup.triceps => 'Triceps',
  rust.MuscleGroup.forearms => 'Forearms',
  rust.MuscleGroup.core => 'Core',
  rust.MuscleGroup.calves => 'Calves',
  rust.MuscleGroup.glutes => 'Glutes',
  rust.MuscleGroup.hamstrings => 'Hamstrings',
  rust.MuscleGroup.quads => 'Quads',
};

/// The authored coordinate space: a 200x300 viewBox.
const double _viewWidth = 200;
const double _viewHeight = 300;

class _Region {
  const _Region(this.group, this.x, this.y, this.w, this.h);

  final rust.MuscleGroup group;

  // Coordinates in the 200x300 viewBox.
  final double x;
  final double y;
  final double w;
  final double h;
}

/// Authored body regions over the silhouette for the front and back views.
///
/// Every region is at least 26 viewBox units wide and tall: at the
/// dashboard's 326 pt inner width the body scales by ~1.13, so 26 units
/// render at ~29 pt, above the 28 pt minimum tap target. Regions within a
/// view never overlap, so each tap resolves to exactly one muscle.
///
/// Arms are bilateral and view-correct. Both arm columns (x=30 and
/// x=140, 30 units wide, y=62..180) are tiled top to bottom with no dead
/// y-ranges: front view shows the delts at the shoulder, biceps on the
/// upper arm and forearms on the lower arm; back view shows rear delts,
/// triceps and forearms. The delt heads stack as full-width bands because
/// two side-by-side regions could not both stay above the 28 pt minimum
/// on a 30-unit-wide arm. Core is the abs, so it exists only in the
/// front view; the back lumbar area is deliberately left uncolored.
List<_Region> _regions(bool front) {
  if (front) {
    return const [
      _Region(rust.MuscleGroup.traps, 66, 54, 68, 26),
      _Region(rust.MuscleGroup.chestUpper, 64, 80, 72, 26),
      _Region(rust.MuscleGroup.chestMid, 66, 106, 68, 26),
      _Region(rust.MuscleGroup.chestLower, 68, 132, 64, 26),
      _Region(rust.MuscleGroup.core, 78, 158, 44, 30),
      // Left arm (viewer-left), then the mirrored right arm.
      _Region(rust.MuscleGroup.frontDelts, 30, 62, 30, 28),
      _Region(rust.MuscleGroup.sideDelts, 30, 90, 30, 26),
      _Region(rust.MuscleGroup.biceps, 30, 116, 30, 32),
      _Region(rust.MuscleGroup.forearms, 30, 148, 30, 32),
      _Region(rust.MuscleGroup.frontDelts, 140, 62, 30, 28),
      _Region(rust.MuscleGroup.sideDelts, 140, 90, 30, 26),
      _Region(rust.MuscleGroup.biceps, 140, 116, 30, 32),
      _Region(rust.MuscleGroup.forearms, 140, 148, 30, 32),
      _Region(rust.MuscleGroup.quads, 70, 190, 60, 56),
      _Region(rust.MuscleGroup.calves, 70, 252, 60, 36),
    ];
  }
  return const [
    _Region(rust.MuscleGroup.traps, 66, 54, 68, 26),
    _Region(rust.MuscleGroup.upperBack, 66, 80, 68, 32),
    _Region(rust.MuscleGroup.lats, 70, 112, 60, 40),
    _Region(rust.MuscleGroup.glutes, 70, 190, 60, 30),
    _Region(rust.MuscleGroup.hamstrings, 70, 220, 60, 34),
    _Region(rust.MuscleGroup.calves, 70, 256, 60, 34),
    // Left arm (viewer-left), then the mirrored right arm.
    _Region(rust.MuscleGroup.rearDelts, 30, 62, 30, 28),
    _Region(rust.MuscleGroup.triceps, 30, 90, 30, 46),
    _Region(rust.MuscleGroup.forearms, 30, 136, 30, 44),
    _Region(rust.MuscleGroup.rearDelts, 140, 62, 30, 28),
    _Region(rust.MuscleGroup.triceps, 140, 90, 30, 46),
    _Region(rust.MuscleGroup.forearms, 140, 136, 30, 44),
  ];
}

String _hex(Color color) =>
    '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}';

/// The body silhouette drawn under the heatmap regions.
///
/// Head, neck, torso, arms and legs are composed from simple ellipses,
/// rects and one torso path in the shared 200x300 viewBox, stroked with
/// the theme outline and filled with a theme surface color. The back view
/// adds a spine line so the two views read differently.
String _bodySvg({
  required Color outline,
  required Color fill,
  required bool front,
}) {
  final stroke = _hex(outline);
  final fillHex = _hex(fill);
  final spine = front
      ? ''
      : '<line x1="100" y1="84" x2="100" y2="176" stroke="$stroke" '
            'stroke-width="1.5" stroke-opacity="0.5"/>';
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 300">'
      '<g fill="$fillHex" stroke="$stroke" stroke-width="2" '
      'stroke-linejoin="round">'
      '<ellipse cx="100" cy="30" rx="16" ry="17"/>'
      '<rect x="91" y="44" width="18" height="16" rx="4"/>'
      '<path d="M60 58 Q100 50 140 58 L130 148 Q100 156 70 148 Z"/>'
      '<rect x="68" y="144" width="64" height="46" rx="14"/>'
      '<rect x="30" y="62" width="30" height="118" rx="15"/>'
      '<rect x="140" y="62" width="30" height="118" rx="15"/>'
      '<rect x="70" y="184" width="28" height="110" rx="10"/>'
      '<rect x="102" y="184" width="28" height="110" rx="10"/>'
      '<ellipse cx="84" cy="294" rx="15" ry="6"/>'
      '<ellipse cx="116" cy="294" rx="15" ry="6"/>'
      '</g>'
      '$spine'
      '</svg>';
}

/// Interactive front/back muscle heatmap (SPEC §6 screen 1).
///
/// Muscles are colored by [zones] (Fatigued/Recovering/Ready) over an
/// authored SVG silhouette; tapping a region calls [onMuscleTap].
/// Regions carry no text: each one is a [Semantics] node labelled
/// `<Muscle> · <Zone>` and the zone legend below explains the colors.
class MuscleBodySvg extends StatefulWidget {
  const MuscleBodySvg({required this.zones, this.onMuscleTap, super.key});

  final Map<rust.MuscleGroup, rust.RecoveryZone> zones;
  final ValueChanged<rust.MuscleGroup>? onMuscleTap;

  @override
  State<MuscleBodySvg> createState() => _MuscleBodySvgState();
}

class _MuscleBodySvgState extends State<MuscleBodySvg> {
  bool _front = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final regions = _regions(_front);
    // Bilateral groups appear twice per view. The first region (the
    // viewer-left one) keeps `muscle-<group>` so existing finders stay
    // valid; its mirror gets `muscle-<group>-right`. Single regions
    // (torso, legs) keep the unsuffixed key.
    final seenGroups = <rust.MuscleGroup>{};
    final regionKeys = [
      for (final region in regions)
        ValueKey(
          'muscle-${region.group.name}'
          '${seenGroups.add(region.group) ? '' : '-right'}',
        ),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('Front')),
            ButtonSegment(value: false, label: Text('Back')),
          ],
          selected: {_front},
          onSelectionChanged: (selection) {
            setState(() => _front = selection.first);
          },
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 340,
          child: LayoutBuilder(
            builder: (context, constraints) {
              // The silhouette keeps its 200:300 aspect ratio inside the
              // available box, so regions use the same uniform scale and
              // centering offsets as the SVG to stay on the body.
              final scale = math.min(
                constraints.maxWidth / _viewWidth,
                constraints.maxHeight / _viewHeight,
              );
              final dx = (constraints.maxWidth - _viewWidth * scale) / 2;
              final dy = (constraints.maxHeight - _viewHeight * scale) / 2;
              return Stack(
                children: [
                  Positioned.fill(
                    child: SvgPicture.string(
                      _bodySvg(
                        outline: scheme.outline,
                        fill: scheme.surfaceContainerHighest,
                        front: _front,
                      ),
                      fit: BoxFit.contain,
                    ),
                  ),
                  for (var i = 0; i < regions.length; i++)
                    Positioned(
                      left: dx + regions[i].x * scale,
                      top: dy + regions[i].y * scale,
                      width: regions[i].w * scale,
                      height: regions[i].h * scale,
                      child: Semantics(
                        label:
                            '${muscleGroupLabel(regions[i].group)} · '
                            '${recoveryZoneLabel(_zoneOf(regions[i].group))}',
                        child: GestureDetector(
                          key: regionKeys[i],
                          behavior: HitTestBehavior.opaque,
                          onTap: widget.onMuscleTap == null
                              ? null
                              : () => widget.onMuscleTap!(regions[i].group),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: recoveryZoneColor(
                                _zoneOf(regions[i].group),
                              ).withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(color: Colors.black26),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 4,
          children: [
            for (final zone in rust.RecoveryZone.values)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: recoveryZoneColor(zone),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(recoveryZoneLabel(zone)),
                ],
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Tap a muscle for details',
          key: const ValueKey('muscle-caption'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  rust.RecoveryZone _zoneOf(rust.MuscleGroup group) =>
      widget.zones[group] ?? rust.RecoveryZone.ready;
}
