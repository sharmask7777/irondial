import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irondial/app/theme.dart';
import 'package:irondial/src/rust/api.dart' as rust;
import 'package:irondial/widgets/equipment_badges.dart';
// Flutter 3.50: material_ui replaces flutter/material (see pubspec).
import 'package:material_ui/material_ui.dart';

void main() {
  BoxDecoration badgeDecoration(WidgetTester tester, String key) {
    final container = tester.widget<Container>(find.byKey(ValueKey(key)));
    return container.decoration! as BoxDecoration;
  }

  String badgeSvg(WidgetTester tester) {
    final picture = tester.widget<SvgPicture>(find.byType(SvgPicture));
    return (picture.bytesLoader as SvgStringLoader).provideSvg(null);
  }

  testWidgets('bench badge follows the light color scheme', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(body: BenchBadge(angle: rust.BenchAngle.flat0)),
      ),
    );

    expect(
      badgeDecoration(tester, 'bench-badge').color,
      const Color(0xFFE8EEF5), // surfaceRaisedLight
    );
    expect(badgeSvg(tester), contains('stroke="#4D7C0F"')); // accentLight
  });

  testWidgets('dip badge follows the light color scheme', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: DipBarBadge(height: rust.DipBarHeight.mid86Cm),
        ),
      ),
    );

    expect(
      badgeDecoration(tester, 'dip-badge').color,
      const Color(0xFFE8EEF5), // surfaceRaisedLight
    );
    expect(badgeSvg(tester), contains('stroke="#4D7C0F"')); // accentLight
  });

  testWidgets('bench badge keeps the dark surface in dark mode', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: const Scaffold(body: BenchBadge(angle: rust.BenchAngle.flat0)),
      ),
    );

    expect(
      badgeDecoration(tester, 'bench-badge').color,
      AppColors.surfaceRaisedDark,
    );
    expect(badgeSvg(tester), contains('stroke="#A3E635"')); // accentDark
  });
}
