// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:material_ui/material_ui.dart';

import '../portability/data_portability_actions.dart';

/// "Data & backup" settings section: the shared JSON/CSV export and
/// JSON import actions (same implementation as History), prefixed so
/// both mounted screens keep unambiguous widget keys.
class DataBackupSection extends StatelessWidget {
  const DataBackupSection({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text('Data & backup', style: theme.textTheme.titleMedium),
        ),
        const SizedBox(height: 8),
        Text(
          'Export your workout log as JSON or CSV, or restore a JSON '
          'backup. Importing replaces all current data.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        const DataPortabilityActions(keyPrefix: 'settings-'),
      ],
    );
  }
}
