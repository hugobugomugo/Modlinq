import '../../games/game_registry.dart';
import '../../models/game_type.dart';
import '../../packs/packs_provider.dart';

const String generalPage = 'general', gamesPage = 'games', maintenancePage = 'maintenance';

/// The settings pages in nav order: the app pages, then one per installed
/// game in registry order. Only `packs.statuses` decides which games count.
List<String> settingsPageIds(PacksState packs) {
  final installed = packs.statuses.keys.toSet();
  if (installed.length > GameRegistry.modules.length) throw StateError('unknown games installed');
  for (final key in installed) {
    if (GameRegistry.byKey(key) == null) throw StateError('unknown game $key installed');
  }
  return [
    generalPage,
    gamesPage,
    maintenancePage,
    for (final module in GameRegistry.modules)
      if (installed.contains(module.key)) module.key,
  ];
}

/// The page settings open on: the selected game's own page when it is
/// installed, else Games.
String initialSettingsPage(PacksState packs, GameType selected) {
  if (selected.key.isEmpty) throw ArgumentError.value(selected, 'selected');
  if (packs.statuses.length > GameRegistry.modules.length) throw StateError('unknown games installed');
  return packs.statuses.containsKey(selected.key) ? selected.key : gamesPage;
}

/// [wanted] while it is still a page, else Games: a removed game's page
/// cannot stay open.
String visibleSettingsPage(String wanted, List<String> ids) {
  if (!ids.contains(gamesPage)) throw ArgumentError.value(ids, 'ids', 'has no Games page');
  if (ids.length > GameRegistry.modules.length + 3) throw ArgumentError.value(ids.length, 'ids');
  return ids.contains(wanted) ? wanted : gamesPage;
}
