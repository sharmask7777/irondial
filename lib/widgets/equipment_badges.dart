// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../src/rust/api.dart' as rust;

/// Human label for a [rust.BenchAngle] badge (`null` for none).
String? benchAngleLabel(rust.BenchAngle angle) => switch (angle) {
  rust.BenchAngle.none => null,
  rust.BenchAngle.flat0 => 'Flat 0°',
  rust.BenchAngle.incline30 => 'Incline 30°',
  rust.BenchAngle.incline45 => 'Incline 45°',
  rust.BenchAngle.upright85 => 'Upright 85°',
};

/// Human label for a [rust.DipBarHeight] badge (`null` for none).
String? dipBarLabel(rust.DipBarHeight height) => switch (height) {
  rust.DipBarHeight.none => null,
  rust.DipBarHeight.low79Cm => 'Low 79 cm',
  rust.DipBarHeight.mid86Cm => 'Mid 86 cm',
  rust.DipBarHeight.high93Cm => 'High 93 cm',
};

/// `#RRGGBB` for [color], as used inside the inline SVG markup.
String _hexColor(Color color) =>
    '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

String _benchSvg(rust.BenchAngle angle, Color stroke) {
  final body = switch (angle) {
    rust.BenchAngle.flat0 =>
      '<line x1="4" y1="10" x2="28" y2="10"/>'
          '<line x1="8" y1="10" x2="8" y2="20"/>'
          '<line x1="24" y1="10" x2="24" y2="20"/>',
    rust.BenchAngle.incline30 =>
      '<line x1="4" y1="16" x2="16" y2="16"/>'
          '<line x1="16" y1="16" x2="28" y2="5"/>'
          '<line x1="8" y1="16" x2="8" y2="20"/>',
    rust.BenchAngle.incline45 =>
      '<line x1="4" y1="18" x2="14" y2="18"/>'
          '<line x1="14" y1="18" x2="26" y2="3"/>'
          '<line x1="8" y1="18" x2="8" y2="21"/>',
    rust.BenchAngle.upright85 =>
      '<line x1="4" y1="18" x2="16" y2="18"/>'
          '<line x1="16" y1="18" x2="18" y2="3"/>'
          '<line x1="8" y1="18" x2="8" y2="21"/>',
    rust.BenchAngle.none => '',
  };
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 24" '
      'fill="none" stroke="${_hexColor(stroke)}" stroke-width="2" '
      'stroke-linecap="round">$body</svg>';
}

String _dipSvg(rust.DipBarHeight height, Color stroke) {
  final barY = switch (height) {
    rust.DipBarHeight.low79Cm => 14,
    rust.DipBarHeight.mid86Cm => 10,
    rust.DipBarHeight.high93Cm => 6,
    rust.DipBarHeight.none => 10,
  };
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 24" '
      'fill="none" stroke="${_hexColor(stroke)}" stroke-width="2" '
      'stroke-linecap="round">'
      '<line x1="5" y1="$barY" x2="27" y2="$barY"/>'
      '<line x1="8" y1="$barY" x2="8" y2="21"/>'
      '<line x1="24" y1="$barY" x2="24" y2="21"/>'
      '<line x1="4" y1="21" x2="12" y2="21"/>'
      '<line x1="20" y1="21" x2="28" y2="21"/></svg>';
}

Widget _badge({
  required String label,
  required String svg,
  required Color background,
  required Key key,
}) {
  return Container(
    key: key,
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SvgPicture.string(svg, width: 26, height: 20),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 13)),
      ],
    ),
  );
}

/// Bench-angle SVG badge (SPEC §2/§6). Hidden for [rust.BenchAngle.none].
class BenchBadge extends StatelessWidget {
  const BenchBadge({required this.angle, super.key});

  final rust.BenchAngle angle;

  @override
  Widget build(BuildContext context) {
    final label = benchAngleLabel(angle);
    if (label == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return _badge(
      label: label,
      svg: _benchSvg(angle, theme.colorScheme.primary),
      background: theme.colorScheme.surfaceContainerLow,
      key: const ValueKey('bench-badge'),
    );
  }
}

/// Dip-bar-height SVG badge (SPEC §2/§6).
/// Hidden for [rust.DipBarHeight.none].
class DipBarBadge extends StatelessWidget {
  const DipBarBadge({required this.height, super.key});

  final rust.DipBarHeight height;

  @override
  Widget build(BuildContext context) {
    final label = dipBarLabel(height);
    if (label == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return _badge(
      label: label,
      svg: _dipSvg(height, theme.colorScheme.primary),
      background: theme.colorScheme.surfaceContainerLow,
      key: const ValueKey('dip-badge'),
    );
  }
}
