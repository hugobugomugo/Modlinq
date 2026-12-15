import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/models/game_type.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:modlinq/packs/packs_provider.dart';
import 'package:modlinq/screens/settings/settings_pages.dart';

PacksState _installed(List<String> keys) => PacksState(
  ready: true,
  statuses: {for (final key in keys) key: const PackStatus(PackState.ok)},
);

void main() {
  test('app pages first, then installed games', () {
    expect(settingsPageIds(_installed(['nte', 'sp'])), [
      generalPage,
      gamesPage,
      maintenancePage,
      'nte',
      'sp',
    ]);
  });

  test('games follow registry order', () {
    expect(settingsPageIds(_installed(['sp', 'zzz'])).skip(3), ['zzz', 'sp']);
  });

  test('an unknown installed game is refused', () {
    expect(() => settingsPageIds(_installed(['minecraft'])), throwsStateError);
  });

  test('settings open on the selected game when it is installed', () {
    expect(initialSettingsPage(_installed(['nte']), GameType.nte), 'nte');
    expect(initialSettingsPage(_installed(['nte']), GameType.zzz), gamesPage);
  });

  test('a page that is gone falls back to Games', () {
    expect(visibleSettingsPage('sp', [generalPage, gamesPage, maintenancePage, 'nte']), gamesPage);
    expect(visibleSettingsPage('nte', [generalPage, gamesPage, maintenancePage, 'nte']), 'nte');
  });
}
