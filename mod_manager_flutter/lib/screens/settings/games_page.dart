import 'package:flutter/material.dart';

import '../components/games_panel.dart';

/// Every game with its pack: size, health, Install, Repair, Remove, Cancel.
class GamesSettingsPage extends StatelessWidget {
  /// Stands under the heading of the page.
  static const String lead =
      'Each game is a pack downloaded from the Modlinq release you are on. Removing one deletes '
      'its pack and the files Modlinq put into the game folder, and asks whether to keep its mod '
      'library. Your game install is not touched.';

  const GamesSettingsPage({super.key});

  @override
  Widget build(BuildContext context) => const GamesPanel(key: ValueKey('setting-games_panel'));
}
