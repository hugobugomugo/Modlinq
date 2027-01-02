import 'package:flutter/widgets.dart';

import '../models/game_type.dart';
import '../services/config_service.dart';
import 'game_registry.dart';

/// What a game can do, asked by the shared screens instead of checking which
/// game is selected.
///
/// A new game answers these questions once, in its own module, rather than
/// adding another branch to every screen.
class GameCaps {
  /// Mods are grouped by playable character, with a character grid on top.
  final bool hasCharacters;

  /// Mods are installed as files copied into the game (`.pak`, `.asi`, `.vpk`)
  /// rather than as 3DMigoto symlinks.
  final bool usesPakMods;

  /// The game reloads mods on F10 while running.
  final bool hasF10Reload;

  /// The game needs a loader or patched config before mods do anything.
  final bool needsLoader;

  const GameCaps({
    this.hasCharacters = false,
    this.usesPakMods = false,
    this.hasF10Reload = false,
    this.needsLoader = false,
  });
}

/// A warning shown once before the first mod of a game goes on.
class AntiCheatNotice {
  /// Remembered as `notice_shown_<id>` once accepted. Never renamed: a new
  /// id asks again.
  final String id;
  final String title;
  final String text;

  const AntiCheatNotice({required this.id, required this.title, required this.text});
}

/// Whether switching a mod on must first warn about the game's anti-cheat:
/// only for a game that carries a notice, only when enabling, and only until
/// that game's notice was accepted once.
bool needsAntiCheatNotice(GameType game, bool enabling, ConfigService config) {
  if (!enabling) return false;
  final notice = GameRegistry.of(game).antiCheatNotice;
  if (notice == null) return false;
  if (notice.id.isEmpty) throw StateError('${game.key} anti-cheat notice has no id');
  return !config.noticeShown(notice.id);
}

/// Everything the app needs to know about one supported game.
///
/// Adding a game means writing one of these and listing it in the registry;
/// no screen should ever name a game directly.
abstract class GameModule {
  const GameModule();

  /// Enum member this module backs. Kept while `GameType` is still the value
  /// persisted in the config.
  GameType get type;

  /// Stable key used in config storage and on-disk paths.
  String get key => type.key;

  /// Short label for the game switcher.
  String get shortLabel;

  /// Full game name, used in headers and tooltips.
  String get displayName;

  /// Name in the sidebar, short enough for one line beside the short label.
  String get sidebarName => displayName;

  /// GameBanana hub id, which drives the marketplace for this game.
  int get marketplaceGameId;

  /// GameBanana category whose subcategories are this game's characters.
  int get marketplaceCharactersId;

  GameCaps get caps;

  /// The warning shown before the first mod goes on, or null when the game
  /// ships no anti-cheat worth warning about.
  AntiCheatNotice? get antiCheatNotice => null;

  /// Whether this game has the folders it needs to install anything.
  ///
  /// The marketplace asks before offering an install: downloading a mod for a
  /// game whose folder is unknown would end in an error after the download,
  /// which is the worst possible moment to find out.
  bool isConfigured(ConfigService config);

  /// Executable names that mean the game is running. Removal is refused
  /// while any of them is up.
  List<String> get processNames;

  /// The game's page in Settings: paths, its tools and hidden mods. A
  /// column without a title; the settings screen scrolls it.
  Widget buildSettingsPage();

  /// Config keys deleted whenever the game is removed: paths into the game,
  /// enabled state, hidden mods and the game's own switches.
  List<String> get settingsKeys;

  /// Config keys that describe the mod library. Deleted only when the user
  /// does not keep their mods, so adding the game back restores them.
  List<String> get libraryKeys;

  /// Folder holding this game's mod library, or null when none is set.
  String? libraryPath(ConfigService config);

  /// The game folder Modlinq writes into (XXMI's Mods folder for the XXMI
  /// games), or null when none is set. Deleting another game's library
  /// must never take it along.
  String? gameFolder(ConfigService config);

  /// Why the game loads no mod at all although they are all in place, null
  /// when nothing stands in the way or its mods need nothing from Modlinq.
  Future<String?> loaderProblem(ConfigService config) async => null;

  /// Undoes everything Modlinq wrote into the game folder, and nothing else.
  Future<void> removeGameChanges(ConfigService config);

  String get marketplaceUrl => 'https://gamebanana.com/games/$marketplaceGameId';

  String marketplaceSearchUrl(String query) =>
      'https://gamebanana.com/search?_type=Mods&game=$marketplaceGameId'
      '&query=${Uri.encodeComponent(query)}';
}
