import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../games/game_registry.dart';
import '../models/game_type.dart';
import '../utils/character_files.dart';
import '../utils/game_roster.dart';
import '../utils/mod_categories.dart';
import 'app_log.dart';
import 'config_service.dart';
import 'gamebanana_client.dart';

final characterLookupProvider = Provider<CharacterLookup>((ref) {
  final client = GameBananaClient();
  ref.onDispose(client.close);
  return CharacterLookup(client);
});

/// Tags the XXMI mods that have no character yet.
///
/// GameBanana comes first: the uploader files a mod under its character. Mods
/// from elsewhere are told by their files, and by their name after that.
class CharacterLookup {
  final GameBananaClient _client;

  /// Mods that had their turn, so a reload does not ask again.
  final Set<(GameType, String)> _done = {};

  CharacterLookup(this._client);

  static const Duration _timeout = Duration(seconds: 20);

  /// Tags those of [names] that need it and returns what was added. Tags the
  /// user set stay as they are.
  Future<Map<String, String>> fill(
    ConfigService config,
    GameType game,
    List<String> names,
  ) async {
    if (game.usesPakMods) throw ArgumentError.value(game, 'game', 'has no tags');
    final library = GameRegistry.of(game).libraryPath(config);
    if (library == null || library.isEmpty) return const {};

    final tags = config.modGroups(game.key);
    final open = [
      for (final name in names)
        if ((tags[name] ?? ModCategories.unknown) == ModCategories.unknown)
          if (!_done.contains((game, name))) name,
    ];
    if (open.isEmpty) return const {};
    _done.addAll([for (final name in open) (game, name)]);

    final ids = {
      for (final MapEntry(key: id, value: name)
          in config.marketplaceInstalls(game.key).entries)
        if (name != null && open.contains(name)) name: ?int.tryParse(id),
    };
    final labels = await _labelsOf(ids);
    if (labels == null) _done.removeAll([for (final name in ids.keys) (game, name)]);
    final found = labels == null ? <String, String>{} : _named(labels, game);

    // Without an answer the marketplace mods wait for the next try.
    final answered = labels?.keys ?? ids.keys;
    final local = [
      for (final name in open)
        if (!answered.contains(name)) name,
    ];
    final byDir = await CharacterFiles.detectAll([
      for (final name in local) p.join(library, name),
    ], game);
    for (final MapEntry(key: dir, value: id) in byDir.entries) {
      found[p.basename(dir)] = id;
    }

    return await config.fillModGroups(game.key, found) ? found : const {};
  }

  /// What GameBanana files each of [ids] under, by mod name. Mods it no
  /// longer lists are left out; null when it is out of reach.
  Future<Map<String, List<String>>?> _labelsOf(Map<String, int> ids) async {
    if (ids.isEmpty) return const {};
    try {
      final labels = await _client.labels(ids.values.toList()).timeout(_timeout);
      return {
        for (final MapEntry(key: name, value: id) in ids.entries) name: ?labels[id],
      };
    } catch (e) {
      AppLog.warn('GameBanana did not say whose mods these are', details: '$e');
      return null;
    }
  }

  static Map<String, String> _named(Map<String, List<String>> labels, GameType game) {
    final roster = GameRoster.of(game);
    return {
      for (final MapEntry(key: name, value: names) in labels.entries)
        name: ?names.map(roster.idForUploadLabel).nonNulls.firstOrNull,
    };
  }
}
