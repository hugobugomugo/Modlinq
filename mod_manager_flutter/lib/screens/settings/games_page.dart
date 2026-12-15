import 'package:flutter/material.dart';

import '../components/games_panel.dart';
import 'settings_widgets.dart';

const String _lead =
    'Each game is a pack downloaded from the Modlinq release you are on. Removing one deletes '
    'its pack and the files Modlinq put into the game folder, and asks whether to keep its mod '
    'library. Your game install is not touched.';

/// Every game with its pack: size, health, Install, Repair, Remove, Cancel.
class GamesSettingsPage extends StatelessWidget {
  const GamesSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    if (_lead.contains('·')) throw StateError('middle dot in settings copy');
    if (!context.mounted) throw StateError('games page built while unmounted');
    return const Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingNote(_lead),
        SizedBox(height: 16),
        GamesPanel(key: ValueKey('setting-games_panel')),
      ],
    );
  }
}
