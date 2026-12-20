// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:material_ui/material_ui.dart';

import '../../widgets/data_portability_actions.dart';

/// "Data & backup" settings section: the shared JSON/CSV export and
/// JSON import actions (same implementation as History), prefixed so
/// both mounted screens keep unambiguous widget keys.
class DataBackupSection extends StatelessWidget {
  const DataBackupSection({super.key, this.onImported});

  /// Forwarded to [DataPortabilityActions]: called after a successful
  /// import so the settings form can reload from the imported data.
  final VoidCallback? onImported;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Data & backup', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        const Text(
          'Export your workout log as JSON or CSV, or restore a JSON '
          'backup. Importing replaces all current data.',
          style: TextStyle(fontSize: 12),
        ),
        const SizedBox(height: 8),
        DataPortabilityActions(keyPrefix: 'settings-', onImported: onImported),
      ],
    );
  }
}
