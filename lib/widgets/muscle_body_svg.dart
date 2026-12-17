// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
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

class _Region {
  const _Region(this.group, this.x, this.y, this.w, this.h);
  final rust.MuscleGroup group;
  // Coordinates in a 200x300 viewBox.
  final double x;
  final double y;
  final double w;
  final double h;
}

/// Authored body regions (simple labeled rects over a silhouette SVG,
/// per Task 9 brief) for the front and back views.
List<_Region> _regions(bool front) {
  if (front) {
    return const [
      _Region(rust.MuscleGroup.traps, 82, 26, 36, 16),
      _Region(rust.MuscleGroup.chestUpper, 64, 46, 72, 22),
      _Region(rust.MuscleGroup.chestMid, 64, 70, 72, 22),
      _Region(rust.MuscleGroup.chestLower, 64, 94, 72, 20),
      _Region(rust.MuscleGroup.frontDelts, 44, 46, 18, 30),
      _Region(rust.MuscleGroup.sideDelts, 138, 46, 18, 30),
      _Region(rust.MuscleGroup.biceps, 40, 80, 16, 36),
      _Region(rust.MuscleGroup.triceps, 144, 80, 16, 36),
      _Region(rust.MuscleGroup.lats, 56, 118, 14, 40),
      _Region(rust.MuscleGroup.core, 76, 118, 48, 52),
      _Region(rust.MuscleGroup.forearms, 38, 120, 14, 34),
      _Region(rust.MuscleGroup.quads, 74, 170, 52, 58),
      _Region(rust.MuscleGroup.calves, 74, 232, 52, 44),
    ];
  }
  return const [
    _Region(rust.MuscleGroup.traps, 72, 26, 56, 24),
    _Region(rust.MuscleGroup.rearDelts, 42, 52, 22, 30),
    _Region(rust.MuscleGroup.sideDelts, 136, 52, 22, 30),
    _Region(rust.MuscleGroup.upperBack, 68, 52, 64, 40),
    _Region(rust.MuscleGroup.lats, 66, 96, 68, 52),
    _Region(rust.MuscleGroup.triceps, 38, 84, 16, 40),
    _Region(rust.MuscleGroup.biceps, 146, 84, 16, 40),
    _Region(rust.MuscleGroup.forearms, 36, 128, 14, 32),
    _Region(rust.MuscleGroup.core, 80, 152, 40, 22),
    _Region(rust.MuscleGroup.glutes, 76, 174, 48, 28),
    _Region(rust.MuscleGroup.hamstrings, 74, 202, 52, 28),
    _Region(rust.MuscleGroup.calves, 74, 232, 52, 44),
  ];
}

String _hex(Color color) =>
    '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}';

String _bodySvg(
  List<_Region> regions,
  Map<rust.MuscleGroup, rust.RecoveryZone> zones,
) {
  final rects = regions
      .map(
        (r) =>
            '<rect id="${r.group.name}" x="${r.x}" y="${r.y}" '
            'width="${r.w}" height="${r.h}" rx="4" '
            'fill="${_hex(recoveryZoneColor(zones[r.group] ?? rust.RecoveryZone.ready))}"/>',
      )
      .join();
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 300">'
      '<circle cx="100" cy="14" r="10" fill="none" stroke="#94A3B8" stroke-width="2"/>'
      '<line x1="100" y1="24" x2="100" y2="280" stroke="#94A3B8" stroke-width="1"/>'
      '$rects</svg>';
}

/// Interactive front/back muscle heatmap (SPEC §6 screen 1).
///
/// Muscles are colored by [zones] (Fatigued/Recovering/Ready) over an
/// authored SVG silhouette; tapping a region calls [onMuscleTap].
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
    final regions = _regions(_front);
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
              final w = constraints.maxWidth;
              final h = constraints.maxHeight;
              return Stack(
                children: [
                  Positioned.fill(
                    child: SvgPicture.string(
                      _bodySvg(regions, widget.zones),
                      fit: BoxFit.contain,
                    ),
                  ),
                  for (final region in regions)
                    Positioned(
                      left: region.x / 200 * w,
                      top: region.y / 300 * h,
                      width: region.w / 200 * w,
                      height: region.h / 300 * h,
                      child: GestureDetector(
                        key: ValueKey('muscle-${region.group.name}'),
                        onTap: widget.onMuscleTap == null
                            ? null
                            : () => widget.onMuscleTap!(region.group),
                        child: Container(
                          decoration: BoxDecoration(
                            color: recoveryZoneColor(
                              widget.zones[region.group] ??
                                  rust.RecoveryZone.ready,
                            ).withValues(alpha: 0.88),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: Colors.black26),
                          ),
                          alignment: Alignment.center,
                          child: Padding(
                            padding: const EdgeInsets.all(1),
                            child: Text(
                              muscleGroupLabel(region.group),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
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
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final zone in rust.RecoveryZone.values) ...[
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
              const SizedBox(width: 12),
            ],
          ],
        ),
      ],
    );
  }
}
