import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import '../core/constants.dart';
import '../integrity/library_hashes.dart';
import '../utils/path_helper.dart';
import 'app_log.dart';

class ConfigService {
  static const String _keyModsPath = 'mods_path';
  static const String _keySaveModsPath = 'save_mods_path';
  static const String _keyWwModsPath = 'mods_path_ww';
  static const String _keyWwSaveModsPath = 'save_mods_path_ww';
  static const String _keyCurrentGame = 'current_game';
  static const String _keyNteGamePath = 'game_path_nte';
  static const String _keyNteLibraryPath = 'library_path_nte';
  static const String _keyNteModCategories = 'mod_categories_nte';
  static const String _keyNteEnabledMods = 'enabled_mods_nte';
  static const String _keyNteFavoriteMods = 'favorite_mods_nte';
  static const String _keySpModsFolderMigrated = 'sp_mods_folder_migrated';
  static const String _keyGameOrder = 'game_order';
  static const String _keyGameFavorites = 'game_favorites';
  static const String _keyGameCategories = 'game_categories';
  static const String _keyGameHidden = 'game_hidden';
  static const String _keyInstalledGames = 'installed_games';
  static const String _keyDeadlockGamePath = 'game_path_deadlock';
  static const String _keyDeadlockLibraryPath = 'library_path_deadlock';
  static const String _keyDeadlockCategories = 'mod_categories_deadlock';
  static const String _keyDeadlockSlots = 'slots_deadlock';
  static const String _keyDeadlockFavorites = 'favorite_mods_deadlock';
  static const String _keyNteAnticensor = 'anticensor_nte';
  static const String _keyNteHideUid = 'hide_uid_nte';
  static const String _keyActiveMods = 'active_mods';
  static const String _keyWwActiveMods = 'active_mods_ww';
  static const String _keyTheme = 'theme';
  static const String _keyLanguage = 'language';
  static const String _keyModCharacterTags = 'mod_character_tags';
  static const String _keyWwModCharacterTags = 'mod_character_tags_ww';
  static const String _keyFavoriteMods = 'favorite_mods';
  static const String _keyWwFavoriteMods = 'favorite_mods_ww';
  static const String _keyFirstRun = 'first_run';
  static const String _keyPersistModSettings = 'persist_mod_settings';
  static const String _keyTestChannel = 'test_channel';
  static const String _keyRealSizeTiles = 'real_size_tiles';
  static const String _keyModPersistStates = 'mod_persist_states';

  final SharedPreferences _prefs;
  File? _configFile;

  /// The file records of the mod libraries, which everything that changes a
  /// library keeps up to date. Null where nobody checks them, as in tests.
  final LibraryHashStore? libraryHashes;

  /// Creates a config store.
  ///
  /// [configDirectory] overrides where `config.json` lives. Tests MUST pass a
  /// temporary directory: without it the settings land in the real user
  /// profile, and a single `set...Paths` call in a test is enough to wipe the
  /// developer's own mod paths, active mods and favourites.
  ConfigService(this._prefs, {String? configDirectory, this.libraryHashes}) {
    _initConfigFile(configDirectory);
  }

  /// Where settings are being written. Exposed so tests can prove isolation.
  String? get debugConfigFilePath => _configFile?.path;

  /// Every stored setting, for a diagnostics report.
  ///
  /// Reads the store directly rather than going through the typed getters:
  /// a key nobody wrote an accessor for is exactly the one worth seeing when
  /// a user's install behaves in a way the code does not explain.
  Map<String, Object?> debugSnapshot() => {
    for (final key in _prefs.getKeys()) key: _prefs.get(key),
  };

  void _initConfigFile(String? configDirectory) {
    try {
      final appDataPath = configDirectory ?? PathHelper.getAppDataPath();
      final configPath = path.join(appDataPath, AppConstants.configFileName);
      _configFile = File(configPath);

      final dir = Directory(appDataPath);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
    } catch (e) {
      // fallback to cwd during dev
      final configPath = path.join(Directory.current.path, AppConstants.configFileName);
      _configFile = File(configPath);
    }
  }

  String get currentGame => _prefs.getString(_keyCurrentGame) ?? 'zzz';
  bool get isNte => currentGame == 'nte';

  /// NTE install folder, detected or picked by the user.
  String? get nteGamePath => _prefs.getString(_keyNteGamePath);

  /// App-managed folder holding imported NTE mods.
  String? get nteLibraryPath => _prefs.getString(_keyNteLibraryPath);

  Future<bool> setNteGamePath(String path) async {
    try {
      return await _prefs.setString(_keyNteGamePath, path);
    } catch (e) {
      return false;
    }
  }

  Future<bool> setNteLibraryPath(String path) async {
    try {
      return await _prefs.setString(_keyNteLibraryPath, path);
    } catch (e) {
      return false;
    }
  }

  /// Category assigned to each NTE mod, keyed by mod name.
  Map<String, String> get nteModCategories {
    final json = _prefs.getString(_keyNteModCategories);
    if (json == null || json.isEmpty) return {};
    try {
      return Map<String, String>.from(jsonDecode(json) as Map);
    } catch (e) {
      return {};
    }
  }

  Future<bool> setNteModCategory(String modName, String? category) async {
    try {
      final categories = nteModCategories;
      if (category == null || category.isEmpty) {
        categories.remove(modName);
      } else {
        categories[modName] = category;
      }
      return await _prefs.setString(_keyNteModCategories, jsonEncode(categories));
    } catch (e) {
      return false;
    }
  }

  /// Mods the user has switched on. Kept so a mod the game had locked can be
  /// retried on the next apply.
  List<String> get nteEnabledMods => _prefs.getStringList(_keyNteEnabledMods) ?? [];

  Future<bool> setNteEnabledMods(List<String> modNames) async {
    try {
      return await _prefs.setStringList(_keyNteEnabledMods, modNames);
    } catch (e) {
      return false;
    }
  }

  /// Order of the game rail, by game key. Games missing from the list keep
  /// their default position behind the ones listed here.
  List<String> get gameOrder => _prefs.getStringList(_keyGameOrder) ?? [];

  Future<bool> setGameOrder(List<String> keys) async {
    try {
      return await _prefs.setStringList(_keyGameOrder, keys);
    } catch (e) {
      return false;
    }
  }

  /// Games pinned to the top of the rail.
  List<String> get gameFavorites => _prefs.getStringList(_keyGameFavorites) ?? [];

  Future<bool> setGameFavorites(List<String> keys) async {
    try {
      return await _prefs.setStringList(_keyGameFavorites, keys);
    } catch (e) {
      return false;
    }
  }

  /// Games hidden from the rail by versions before game packs. Read once by
  /// the pack migration, which then removes the key.
  List<String> get hiddenGames => _prefs.getStringList(_keyGameHidden) ?? [];

  /// Games the user picked, by key. Null means never decided: a fresh
  /// install before the welcome screen, or a config from before packs.
  List<String>? get installedGames => _prefs.getStringList(_keyInstalledGames);

  /// Stores the picked games, each key once, in the given order.
  Future<bool> setInstalledGames(List<String> keys) async {
    if (keys.length > 64) throw ArgumentError.value(keys.length, 'keys', 'too many');
    final unique = <String>[];
    for (final key in keys) {
      if (!RegExp(r'^[a-z0-9]+$').hasMatch(key)) {
        throw ArgumentError.value(key, 'keys', 'lowercase letters and digits only');
      }
      if (!unique.contains(key)) unique.add(key);
    }
    return _saveList(_keyInstalledGames, unique);
  }

  /// Deletes stored settings outright, and from `config.json` too, which the
  /// next start would otherwise replay into the store. True when all are gone.
  Future<bool> removeKeys(List<String> keys) async {
    if (keys.length > 256) throw ArgumentError.value(keys.length, 'keys', 'too many');
    var allGone = true;
    for (final key in keys) {
      if (key.isEmpty) throw ArgumentError.value(key, 'keys', 'empty key');
      try {
        allGone = await _prefs.remove(key) && allGone;
      } catch (e) {
        AppLog.error('Could not remove $key', error: e);
        allGone = false;
      }
    }
    final saved = await _saveToFile();
    if (!saved) AppLog.warn('Could not rewrite config file after removing settings');
    return allGone;
  }

  /// Rail category per game key, e.g. `{zzz: Gacha, deadlock: Source 2}`.
  Map<String, String> get gameCategories {
    final json = _prefs.getString(_keyGameCategories);
    if (json == null || json.isEmpty) return {};
    try {
      return Map<String, String>.from(jsonDecode(json) as Map);
    } catch (e) {
      return {};
    }
  }

  Future<bool> setGameCategory(String gameKey, String? category) async {
    try {
      final categories = gameCategories;
      if (category == null || category.isEmpty) {
        categories.remove(gameKey);
      } else {
        categories[gameKey] = category;
      }
      return await _prefs.setString(_keyGameCategories, jsonEncode(categories));
    } catch (e) {
      return false;
    }
  }

  /// GameBanana ids the user installed through the marketplace, per game.
  ///
  /// Without this the cards would still read "Install" after a successful
  /// install, because the library name rarely matches the GameBanana title.
  List<String> installedMarketplaceMods(String gameKey) =>
      marketplaceInstalls(gameKey).keys.toList();

  /// Those ids with the library name each mod landed under.
  ///
  /// The name is what makes an install removable again: deleting a mod only
  /// knows the library name, so without it the card kept reading "Installed"
  /// for a mod that is no longer on disk. Entries written before the name was
  /// recorded map to null and stay until the mod is installed again.
  ///
  /// Stored as `id:name` strings in the list the ids used to live in, so an
  /// older config keeps working and an older build still reads the ids.
  Map<String, String?> marketplaceInstalls(String gameKey) {
    final entries = _prefs.getStringList(_marketplaceKey(gameKey)) ?? const [];

    return {
      for (final entry in entries)
        if (entry.isNotEmpty)
          entry.split(':').first: entry.contains(':')
              ? entry.substring(entry.indexOf(':') + 1)
              : null,
    };
  }

  static String _marketplaceKey(String gameKey) =>
      'marketplace_installed_$gameKey';

  Future<bool> _writeMarketplaceInstalls(
    String gameKey,
    Map<String, String?> installs,
  ) async {
    try {
      return await _prefs.setStringList(_marketplaceKey(gameKey), [
        for (final entry in installs.entries)
          entry.value == null ? entry.key : '${entry.key}:${entry.value}',
      ]);
    } catch (e) {
      return false;
    }
  }

  /// Records (or clears) an install. [name] is the folder the mod landed in.
  Future<bool> setMarketplaceInstalled(
    String gameKey,
    int modId,
    bool installed, {
    String? name,
  }) async {
    final installs = marketplaceInstalls(gameKey);
    installed ? installs['$modId'] = name : installs.remove('$modId');

    final times = marketplaceInstallTimes(gameKey)
      ..removeWhere((id, _) => !installs.containsKey(id));
    if (installed) times['$modId'] = DateTime.now();

    return await _writeMarketplaceInstalls(gameKey, installs) &&
        await _saveList(_perGame('marketplace_installed_at', gameKey), [
          for (final MapEntry(key: id, value: at) in times.entries)
            '$id:${at.millisecondsSinceEpoch}',
        ]);
  }

  /// When the marketplace mods of [gameKey] were installed, by GameBanana id.
  /// Installs from before this was recorded are missing.
  Map<String, DateTime> marketplaceInstallTimes(String gameKey) {
    final key = _perGame('marketplace_installed_at', gameKey);
    final times = <String, DateTime>{};
    for (final entry in _prefs.getStringList(key) ?? const <String>[]) {
      final split = entry.indexOf(':');
      final at = split < 1 ? null : int.tryParse(entry.substring(split + 1));
      if (at == null) continue;
      times[entry.substring(0, split)] = DateTime.fromMillisecondsSinceEpoch(at);
    }
    return times;
  }

  /// Forgets the install that lives under [libraryName], after a delete.
  Future<bool> forgetMarketplaceInstall(
    String gameKey,
    String libraryName,
  ) async {
    final installs = marketplaceInstalls(gameKey);
    final before = installs.length;
    installs.removeWhere((_, name) => name == libraryName);

    if (installs.length == before) return true;

    return _writeMarketplaceInstalls(gameKey, installs);
  }

  /// Follows a renamed mod, so deleting it later still clears its card.
  Future<bool> renameMarketplaceInstall(
    String gameKey,
    String oldName,
    String newName,
  ) async {
    final installs = marketplaceInstalls(gameKey);
    final ids = installs.entries
        .where((entry) => entry.value == oldName)
        .map((entry) => entry.key)
        .toList();

    if (ids.isEmpty) return true;

    for (final id in ids) {
      installs[id] = newName;
    }

    return _writeMarketplaceInstalls(gameKey, installs);
  }

  /// Installs that were still queued or running when the app was closed.
  ///
  /// Each entry is one encoded [MarketplaceJob]. Kept so the next start can
  /// offer to pick them up instead of silently dropping a download.
  List<String> get interruptedInstalls =>
      _prefs.getStringList('marketplace_queue') ?? const [];

  Future<bool> setInterruptedInstalls(List<String> jobs) async {
    try {
      return await _prefs.setStringList('marketplace_queue', jobs);
    } catch (e) {
      return false;
    }
  }

  /// Mods the user does not want to see, per game.
  ///
  /// Hiding is display-only: an installed mod stays installed, so the list can
  /// be emptied at any time without the game folder changing.
  List<String> hiddenMods(String gameKey) =>
      _prefs.getStringList('hidden_mods_$gameKey') ?? [];

  Future<bool> setHiddenMods(String gameKey, List<String> modNames) async {
    try {
      return await _prefs.setStringList('hidden_mods_$gameKey', modNames);
    } catch (e) {
      return false;
    }
  }

  Future<bool> setModHidden(String gameKey, String modName, bool hidden) async {
    final mods = hiddenMods(gameKey).toSet();
    hidden ? mods.add(modName) : mods.remove(modName);

    return setHiddenMods(gameKey, mods.toList());
  }

  /// Storage key for a per-game value: `<name>_<gameKey>`, the scheme NTE
  /// and Deadlock already use (`game_path_nte`, `enabled_mods_nte`), so any
  /// game can share the accessors below.
  static String _perGame(String name, String gameKey) {
    if (gameKey.isEmpty) {
      throw ArgumentError.value(gameKey, 'gameKey', 'must not be empty');
    }
    if (!RegExp(r'^[a-z0-9]+$').hasMatch(gameKey)) {
      throw ArgumentError.value(gameKey, 'gameKey', 'lowercase letters and digits only');
    }
    return '${name}_$gameKey';
  }

  Future<bool> _saveString(String key, String value) async {
    try {
      return await _prefs.setString(key, value);
    } catch (e) {
      AppLog.error('Could not save $key', error: e);
      return false;
    }
  }

  Future<bool> _saveList(String key, List<String> value) async {
    try {
      return await _prefs.setStringList(key, value);
    } catch (e) {
      AppLog.error('Could not save $key', error: e);
      return false;
    }
  }

  String? gamePathOf(String gameKey) =>
      _prefs.getString(_perGame('game_path', gameKey));

  Future<bool> setGamePathOf(String gameKey, String path) =>
      _saveString(_perGame('game_path', gameKey), path);

  String? libraryPathOf(String gameKey) =>
      _prefs.getString(_perGame('library_path', gameKey));

  Future<bool> setLibraryPathOf(String gameKey, String path) =>
      _saveString(_perGame('library_path', gameKey), path);

  /// Mods the user switched on, kept so a mod the game had locked or a game
  /// update had wiped is reinstalled on the next sync.
  List<String> enabledModsOf(String gameKey) =>
      _prefs.getStringList(_perGame('enabled_mods', gameKey)) ?? [];

  Future<bool> setEnabledModsOf(String gameKey, List<String> modNames) =>
      _saveList(_perGame('enabled_mods', gameKey), modNames);

  List<String> favoriteModsOf(String gameKey) =>
      _prefs.getStringList(_perGame('favorite_mods', gameKey)) ?? [];

  Future<bool> setFavoriteModsOf(String gameKey, List<String> modNames) =>
      _saveList(_perGame('favorite_mods', gameKey), modNames);

  /// Character or category each mod is filed under, keyed by mod name.
  /// A stored value that does not decode reads as empty rather than throwing.
  Map<String, String> modCategoriesOf(String gameKey) =>
      _mapAt(_perGame('mod_categories', gameKey));

  Map<String, String> _mapAt(String key) {
    final json = _prefs.getString(key);
    if (json == null || json.isEmpty) return {};
    try {
      return Map<String, String>.from(jsonDecode(json) as Map);
    } catch (e) {
      AppLog.error('Unreadable $key', error: e);
      return {};
    }
  }

  Future<bool> setModCategoryOf(
    String gameKey,
    String modName,
    String? category,
  ) {
    if (modName.isEmpty) {
      throw ArgumentError.value(modName, 'modName', 'must not be empty');
    }
    final categories = modCategoriesOf(gameKey);
    if (category == null || category.isEmpty) {
      categories.remove(modName);
    } else {
      categories[modName] = category;
    }
    return _saveString(_perGame('mod_categories', gameKey), jsonEncode(categories));
  }

  /// The stored mod profiles of [gameKey], see `ModProfiles`.
  String? modProfilesOf(String gameKey) =>
      _prefs.getString(_perGame('mod_profiles', gameKey));

  Future<bool> setModProfilesOf(String gameKey, String json) {
    if (json.isEmpty) throw ArgumentError.value(json, 'json');
    return _saveString(_perGame('mod_profiles', gameKey), json);
  }

  /// The last update check of [gameKey], see `ModUpdateRecord`.
  String? modUpdatesOf(String gameKey) =>
      _prefs.getString(_perGame('marketplace_updates', gameKey));

  Future<bool> setModUpdatesOf(String gameKey, String json) {
    if (json.isEmpty) throw ArgumentError.value(json, 'json');
    return _saveString(_perGame('marketplace_updates', gameKey), json);
  }

  /// The mod conflicts of [gameKey] the user does not want to hear of again,
  /// see `conflictsKey`.
  String? hiddenConflictsOf(String gameKey) =>
      _prefs.getString(_perGame('hidden_conflicts', gameKey));

  Future<bool> setHiddenConflictsOf(String gameKey, String key) {
    if (key.isEmpty) throw ArgumentError.value(key, 'key');
    return _saveString(_perGame('hidden_conflicts', gameKey), key);
  }

  /// One-time notices, such as the anti-cheat warning before the first
  /// Silver Palace mod is enabled.
  bool noticeShown(String id) => _prefs.getBool(_noticeKey(id)) ?? false;

  Future<bool> setNoticeShown(String id) async {
    try {
      return await _prefs.setBool(_noticeKey(id), true);
    } catch (e) {
      AppLog.error('Could not remember notice $id', error: e);
      return false;
    }
  }

  /// Whether Silver Palace mods were moved from `~mods` to `ModlinqMods`.
  bool get spModsFolderMigrated => _prefs.getBool(_keySpModsFolderMigrated) ?? false;

  Future<bool> setSpModsFolderMigrated() async {
    try {
      return await _prefs.setBool(_keySpModsFolderMigrated, true);
    } catch (e) {
      AppLog.error('Could not remember the Silver Palace folder migration', error: e);
      return false;
    }
  }

  static String _noticeKey(String id) {
    if (id.isEmpty) throw ArgumentError.value(id, 'id', 'must not be empty');
    if (!RegExp(r'^[a-z0-9_]+$').hasMatch(id)) {
      throw ArgumentError.value(id, 'id', 'lowercase letters, digits and _ only');
    }
    return 'notice_shown_$id';
  }

  String? get deadlockGamePath => _prefs.getString(_keyDeadlockGamePath);

  Future<bool> setDeadlockGamePath(String value) async {
    try {
      return await _prefs.setString(_keyDeadlockGamePath, value);
    } catch (e) {
      return false;
    }
  }

  String? get deadlockLibraryPath => _prefs.getString(_keyDeadlockLibraryPath);

  Future<bool> setDeadlockLibraryPath(String value) async {
    try {
      return await _prefs.setString(_keyDeadlockLibraryPath, value);
    } catch (e) {
      return false;
    }
  }

  Map<String, String> get deadlockModCategories {
    final json = _prefs.getString(_keyDeadlockCategories);
    if (json == null || json.isEmpty) return {};
    try {
      return Map<String, String>.from(jsonDecode(json) as Map);
    } catch (e) {
      return {};
    }
  }

  Future<bool> setDeadlockModCategory(String modName, String? category) async {
    try {
      final categories = deadlockModCategories;
      if (category == null || category.isEmpty) {
        categories.remove(modName);
      } else {
        categories[modName] = category;
      }
      return await _prefs.setString(
        _keyDeadlockCategories,
        jsonEncode(categories),
      );
    } catch (e) {
      return false;
    }
  }

  /// Which `pakNN` slot each Deadlock mod occupies. The number is the load
  /// order, and it cannot be recovered from the game folder once installed.
  Map<String, int> get deadlockSlots {
    final json = _prefs.getString(_keyDeadlockSlots);
    if (json == null || json.isEmpty) return {};
    try {
      return Map<String, int>.from(jsonDecode(json) as Map);
    } catch (e) {
      return {};
    }
  }

  Future<bool> setDeadlockSlots(Map<String, int> slots) async {
    try {
      return await _prefs.setString(_keyDeadlockSlots, jsonEncode(slots));
    } catch (e) {
      return false;
    }
  }

  List<String> get deadlockFavoriteMods =>
      _prefs.getStringList(_keyDeadlockFavorites) ?? [];

  Future<bool> setDeadlockFavoriteMods(List<String> modNames) async {
    try {
      return await _prefs.setStringList(_keyDeadlockFavorites, modNames);
    } catch (e) {
      return false;
    }
  }

  /// Bundled Anticensor plugin switched on. Mirrors what is in the game
  /// folder, so a folder wiped outside the app is corrected on the next read.
  bool get nteAnticensor => _prefs.getBool(_keyNteAnticensor) ?? false;

  Future<bool> setNteAnticensor(bool value) async {
    try {
      return await _prefs.setBool(_keyNteAnticensor, value);
    } catch (e) {
      return false;
    }
  }

  /// Bundled Hide UID pak mod switched on.
  bool get nteHideUid => _prefs.getBool(_keyNteHideUid) ?? false;

  Future<bool> setNteHideUid(bool value) async {
    try {
      return await _prefs.setBool(_keyNteHideUid, value);
    } catch (e) {
      return false;
    }
  }

  List<String> get nteFavoriteMods => _prefs.getStringList(_keyNteFavoriteMods) ?? [];

  Future<bool> setNteFavoriteMods(List<String> modNames) async {
    try {
      return await _prefs.setStringList(_keyNteFavoriteMods, modNames);
    } catch (e) {
      return false;
    }
  }

  /// Games whose mods are folders linked into an XXMI Mods folder.
  static const List<String> xxmiGames = ['zzz', 'ww', 'endfield'];

  /// Storage key of an XXMI setting for [gameKey]. ZZZ came first and keeps
  /// the bare name; every other XXMI game appends its key, as WW always did.
  static String _xxmiKey(String base, String gameKey) {
    if (base.isEmpty) throw ArgumentError.value(base, 'base', 'must not be empty');
    if (!xxmiGames.contains(gameKey)) {
      throw ArgumentError.value(gameKey, 'gameKey', 'not an XXMI game');
    }
    return gameKey == 'zzz' ? base : '${base}_$gameKey';
  }

  /// The current game's key for an XXMI setting. Games outside XXMI read the
  /// ZZZ keys, as they always have.
  String _currentXxmiKey(String base) =>
      _xxmiKey(base, xxmiGames.contains(currentGame) ? currentGame : 'zzz');

  String? xxmiModsPathOf(String gameKey) =>
      _prefs.getString(_xxmiKey(_keyModsPath, gameKey));
  String? xxmiSaveModsPathOf(String gameKey) =>
      _prefs.getString(_xxmiKey(_keySaveModsPath, gameKey));
  List<String> xxmiActiveModsOf(String gameKey) =>
      _prefs.getStringList(_xxmiKey(_keyActiveMods, gameKey)) ?? [];

  /// Stores both folders of [gameKey] at once, then mirrors config.json.
  Future<bool> setXxmiPaths(String gameKey, String modsPath, String saveModsPath) async {
    final modsKey = _xxmiKey(_keyModsPath, gameKey);
    final saveKey = _xxmiKey(_keySaveModsPath, gameKey);
    try {
      final saved = await _prefs.setString(modsKey, modsPath) &&
          await _prefs.setString(saveKey, saveModsPath);
      if (!saved) AppLog.warn('Could not save the $gameKey folders');
      if (!await _saveToFile()) AppLog.warn('Could not mirror config.json');
      return saved;
    } catch (e) {
      AppLog.error('Could not save the $gameKey folders', error: e);
      return false;
    }
  }

  String? get modsPath => _prefs.getString(_currentXxmiKey(_keyModsPath));
  String? get saveModsPath => _prefs.getString(_currentXxmiKey(_keySaveModsPath));

  String? get zzzModsPath => _prefs.getString(_keyModsPath);
  String? get zzzSaveModsPath => _prefs.getString(_keySaveModsPath);
  String? get wwModsPath => _prefs.getString(_keyWwModsPath);
  String? get wwSaveModsPath => _prefs.getString(_keyWwSaveModsPath);
  List<String> get zzzActiveMods => _prefs.getStringList(_keyActiveMods) ?? [];
  List<String> get wwActiveMods => _prefs.getStringList(_keyWwActiveMods) ?? [];

  List<String> get activeMods => _prefs.getStringList(_activeModsKey) ?? [];
  List<String> get favoriteMods => _prefs.getStringList(_favoriteModsKey) ?? [];
  String get theme => _prefs.getString(_keyTheme) ?? 'dark';

  /// Everything but light is dark, also the names old versions stored.
  bool get isDarkTheme => theme != 'light';
  // dropped locales fall back to english instead of loading nothing
  String get language {
    final saved = _prefs.getString(_keyLanguage) ?? 'en';
    return supportedLanguages.contains(saved) ? saved : 'en';
  }

  static const List<String> supportedLanguages = ['en'];
  bool get isFirstRun => _prefs.getBool(_keyFirstRun) ?? true;
  bool get persistModSettings => _prefs.getBool(_keyPersistModSettings) ?? true;

  /// opt in to prerelease dev builds published off the test branch
  /// Whether mod tiles take the proportions of their thumbnail.
  bool get realSizeTiles => _prefs.getBool(_keyRealSizeTiles) ?? false;

  Future<bool> setRealSizeTiles(bool value) async {
    try {
      return await _prefs.setBool(_keyRealSizeTiles, value);
    } catch (e) {
      AppLog.error('Could not save the tile size', error: e);
      return false;
    }
  }

  bool get testChannel => _prefs.getBool(_keyTestChannel) ?? false;

  Future<bool> setTestChannel(bool value) async {
    try {
      await _prefs.setBool(_keyTestChannel, value);
      await _saveToFile();
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<bool> setPersistModSettings(bool value) async {
    try {
      await _prefs.setBool(_keyPersistModSettings, value);
      await _saveToFile();
      return true;
    } catch (e) {
      return false;
    }
  }

  /// The game's own "persist settings across skin swaps" toggle. On when it
  /// was never set, so a game keeps the behaviour it had before the toggle.
  bool persistModSettingsOf(String gameKey) =>
      _prefs.getBool(_perGame(_keyPersistModSettings, gameKey)) ?? true;

  Future<bool> setPersistModSettingsOf(String gameKey, bool value) async {
    if (gameKey.isEmpty) throw ArgumentError.value(gameKey, 'gameKey', 'must not be empty');
    final key = _perGame(_keyPersistModSettings, gameKey);
    try {
      final saved = await _prefs.setBool(key, value);
      if (!saved) AppLog.warn('Could not save $key');
      return saved;
    } catch (e) {
      AppLog.error('Could not save $key', error: e);
      return false;
    }
  }

  /// Whether mod state persists across skin swaps for [gameKey]: the switch
  /// in General and the game's own toggle must both be on.
  bool effectivePersistModSettings(String gameKey) =>
      persistModSettings && persistModSettingsOf(gameKey);

  Map<String, String>? getModPersistState(String modName) {
    final json = _prefs.getString(_keyModPersistStates);
    if (json == null) return null;
    try {
      final all = Map<String, dynamic>.from(jsonDecode(json));
      final entry = all[modName.toLowerCase()];
      if (entry == null) return null;
      return Map<String, String>.from(entry as Map);
    } catch (e) {
      return null;
    }
  }

  /// Stores the ini values of several mods, by mod name, in one write.
  Future<void> saveModPersistStates(Map<String, Map<String, String>> states) async {
    try {
      final json = _prefs.getString(_keyModPersistStates);
      final all = json != null ? Map<String, dynamic>.from(jsonDecode(json)) : <String, dynamic>{};
      for (final MapEntry(key: modName, value: state) in states.entries) {
        all[modName.toLowerCase()] = state;
      }
      await _prefs.setString(_keyModPersistStates, jsonEncode(all));
    } catch (e) {
      AppLog.error('ConfigService: saveModPersistStates error: $e');
    }
  }

  /// Lets the saved ini values of a mod follow its new name, which is also
  /// part of their keys.
  Future<void> renameModPersistState(String oldName, String newName) async {
    final saved = getModPersistState(oldName);
    if (saved == null) return;
    final from = '\$\\mods\\${oldName.toLowerCase()}\\';
    final to = '\$\\mods\\${newName.toLowerCase()}\\';
    await clearModPersistState(oldName);
    await saveModPersistStates({
      newName: {
        for (final MapEntry(:key, :value) in saved.entries)
          key.startsWith(from) ? to + key.substring(from.length) : key: value,
      },
    });
  }

  Future<void> clearModPersistState(String modName) async {
    try {
      final json = _prefs.getString(_keyModPersistStates);
      if (json == null) return;
      final all = Map<String, dynamic>.from(jsonDecode(json));
      all.remove(modName.toLowerCase());
      await _prefs.setString(_keyModPersistStates, jsonEncode(all));
    } catch (e) {
      AppLog.error('ConfigService: clearModPersistState error: $e');
    }
  }

  String get _activeModsKey => _currentXxmiKey(_keyActiveMods);
  String get _favoriteModsKey => _currentXxmiKey(_keyFavoriteMods);
  String get _modCharacterTagsKey => _currentXxmiKey(_keyModCharacterTags);

  Map<String, String> get modCharacterTags {
    final json = _prefs.getString(_modCharacterTagsKey);
    if (json == null) return {};
    try {
      return Map<String, String>.from(jsonDecode(json));
    } catch (e) {
      return {};
    }
  }

  Future<bool> setCurrentGame(String game) async {
    try {
      await _prefs.setString(_keyCurrentGame, game);
      await _saveToFile();
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<bool> setPaths(String modsPath, String saveModsPath) async {
    try {
      await _prefs.setString(_keyModsPath, modsPath);
      await _prefs.setString(_keySaveModsPath, saveModsPath);
      await _saveToFile();
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<bool> setZzzPaths(String modsPath, String saveModsPath) =>
      setXxmiPaths('zzz', modsPath, saveModsPath);

  Future<bool> setWwPaths(String modsPath, String saveModsPath) =>
      setXxmiPaths('ww', modsPath, saveModsPath);

  Future<bool> addActiveMod(String modId) => _addActiveMod(_activeModsKey, modId);

  /// Records [modId] as on for [gameKey], whichever game is selected.
  Future<bool> addXxmiActiveMod(String gameKey, String modId) =>
      _addActiveMod(_xxmiKey(_keyActiveMods, gameKey), modId);

  Future<bool> _addActiveMod(String key, String modId) async {
    try {
      final mods = _prefs.getStringList(key) ?? [];
      if (!mods.contains(modId)) {
        mods.add(modId);
        await _prefs.setStringList(key, mods);
        await _saveToFile();
      }
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<bool> addFavoriteMod(String modId) async {
    try {
      final mods = favoriteMods;
      if (!mods.contains(modId)) {
        mods.add(modId);
        await _prefs.setStringList(_favoriteModsKey, mods);
        await _saveToFile();
      }
      return true;
    } catch (e) {
      return false;
    }
  }

  /// [addActiveMod] or [removeActiveMod] for several mods of [gameKey] in one
  /// write.
  Future<bool> setModsActive(
    String gameKey,
    Iterable<String> names,
    bool active,
  ) async {
    final key = _xxmiKey(
      _keyActiveMods,
      xxmiGames.contains(gameKey) ? gameKey : 'zzz',
    );
    final mods = (_prefs.getStringList(key) ?? const <String>[]).toSet();
    active ? mods.addAll(names) : mods.removeAll(names.toSet());
    if (!await _saveList(key, mods.toList())) return false;
    await _saveToFile();
    return true;
  }

  /// Files [names] of [gameKey] under the character or category [groupId], or
  /// under none when that is null. One write, whatever the game.
  Future<bool> setModGroups(
    String gameKey,
    Iterable<String> names,
    String? groupId,
  ) async {
    final key = _modGroupsKey(gameKey);
    final groups = _mapAt(key);
    for (final name in names) {
      if (name.isEmpty) throw ArgumentError.value(name, 'names');
      if (groupId == null || groupId.isEmpty) {
        final _ = groups.remove(name);
      } else {
        groups[name] = groupId;
      }
    }
    if (!await _saveString(key, jsonEncode(groups))) return false;
    await _saveToFile();
    return true;
  }

  /// The character or category each mod of [gameKey] is filed under.
  Map<String, String> modGroups(String gameKey) => _mapAt(_modGroupsKey(gameKey));

  /// Files mods under [groups] unless they got one in the meantime. One write.
  Future<bool> fillModGroups(String gameKey, Map<String, String> groups) async {
    if (groups.isEmpty) return true;
    final key = _modGroupsKey(gameKey);
    final known = _mapAt(key)..removeWhere((_, id) => id == 'unknown');
    if (!await _saveString(key, jsonEncode({...groups, ...known}))) return false;
    await _saveToFile();
    return true;
  }

  static String _modGroupsKey(String gameKey) => xxmiGames.contains(gameKey)
      ? _xxmiKey(_keyModCharacterTags, gameKey)
      : _perGame('mod_categories', gameKey);

  /// Drops what is stored about [names] once they left the library of
  /// [gameKey]: group, favourite, enabled state and marketplace install.
  Future<bool> forgetMods(String gameKey, Set<String> names) async {
    if (names.isEmpty) return true;
    final groupsKey = _modGroupsKey(gameKey);
    final groups = _mapAt(groupsKey)
      ..removeWhere((name, _) => names.contains(name));
    var saved = await _saveString(groupsKey, jsonEncode(groups));

    final isXxmi = xxmiGames.contains(gameKey);
    final lists = isXxmi
        ? [_xxmiKey(_keyFavoriteMods, gameKey), _xxmiKey(_keyActiveMods, gameKey)]
        : [_perGame('favorite_mods', gameKey), _perGame('enabled_mods', gameKey)];
    for (final key in lists) {
      final list = _prefs.getStringList(key) ?? const <String>[];
      final left = list.where((name) => !names.contains(name)).toList();
      if (left.length == list.length) continue;
      saved = await _saveList(key, left) && saved;
    }

    final installs = marketplaceInstalls(gameKey);
    final before = installs.length;
    installs.removeWhere((_, name) => names.contains(name));
    if (installs.length != before) {
      saved = await _writeMarketplaceInstalls(gameKey, installs) && saved;
    }

    final hashes = libraryHashes?.forGame(gameKey);
    for (final name in names) {
      hashes?.forgetMod(name);
    }
    await _saveToFile();
    return saved;
  }

  Future<bool> removeFavoriteMod(String modId) async {
    try {
      final mods = favoriteMods;
      mods.remove(modId);
      await _prefs.setStringList(_favoriteModsKey, mods);
      await _saveToFile();
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<bool> removeActiveMod(String modId) async {
    try {
      final mods = activeMods;
      mods.remove(modId);
      await _prefs.setStringList(_activeModsKey, mods);
      await _saveToFile();
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<bool> setModCharacterTag(String modId, String characterId) async {
    try {
      final tags = modCharacterTags;
      tags[modId] = characterId;
      await _prefs.setString(_modCharacterTagsKey, jsonEncode(tags));
      await _saveToFile();
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<bool> removeModCharacterTag(String modId) async {
    try {
      final tags = modCharacterTags;
      tags.remove(modId);
      await _prefs.setString(_modCharacterTagsKey, jsonEncode(tags));
      await _saveToFile();
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<bool> setTheme(String theme) async {
    try {
      await _prefs.setString(_keyTheme, theme);
      await _saveToFile();
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<bool> setLanguage(String language) async {
    try {
      await _prefs.setString(_keyLanguage, language);
      await _saveToFile();
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<bool> setFirstRunComplete() async {
    try {
      await _prefs.setBool(_keyFirstRun, false);
      await _saveToFile();
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<bool> loadFromFile() async {
    try {
      if (_configFile == null || !await _configFile!.exists()) return false;

      final content = await _configFile!.readAsString();
      final Map<String, dynamic> config = jsonDecode(content);

      if (config.containsKey('current_game')) {
        await _prefs.setString(_keyCurrentGame, config['current_game']);
      }
      if (config.containsKey('mods_path')) {
        await _prefs.setString(_keyModsPath, config['mods_path']);
      }
      if (config.containsKey('save_mods_path')) {
        await _prefs.setString(_keySaveModsPath, config['save_mods_path']);
      }
      if (config.containsKey('mods_path_ww')) {
        await _prefs.setString(_keyWwModsPath, config['mods_path_ww']);
      }
      if (config.containsKey('save_mods_path_ww')) {
        await _prefs.setString(_keyWwSaveModsPath, config['save_mods_path_ww']);
      }
      if (config.containsKey('active_mods')) {
        final List<String> mods = List<String>.from(config['active_mods']);
        await _prefs.setStringList(_keyActiveMods, mods);
      }
      if (config.containsKey('theme')) {
        await _prefs.setString(_keyTheme, config['theme']);
      }
      if (config.containsKey('language')) {
        await _prefs.setString(_keyLanguage, config['language']);
      }
      if (config.containsKey('mod_character_tags')) {
        await _prefs.setString(_keyModCharacterTags, jsonEncode(config['mod_character_tags']));
      }
      if (config.containsKey('favorite_mods')) {
        final List<String> mods = List<String>.from(config['favorite_mods']);
        await _prefs.setStringList(_keyFavoriteMods, mods);
      }
      if (config.containsKey('favorite_mods_ww')) {
        final List<String> mods = List<String>.from(config['favorite_mods_ww']);
        await _prefs.setStringList(_keyWwFavoriteMods, mods);
      }
      if (config.containsKey('active_mods_ww')) {
        final List<String> mods = List<String>.from(config['active_mods_ww']);
        await _prefs.setStringList(_keyWwActiveMods, mods);
      }
      if (config.containsKey('mod_character_tags_ww')) {
        await _prefs.setString(_keyWwModCharacterTags, jsonEncode(config['mod_character_tags_ww']));
      }
      if (config.containsKey('first_run')) {
        await _prefs.setBool(_keyFirstRun, config['first_run']);
      }

      return true;
    } catch (e) {
      return false;
    }
  }

  /// Mirrors the ZZZ / WW settings into `config.json`. A setting that is not
  /// stored is left out rather than written empty, so a removed game's paths
  /// are not replayed by [loadFromFile] on the next start.
  Future<bool> _saveToFile() async {
    try {
      if (_configFile == null) return false;

      final config = <String, Object?>{'current_game': currentGame};
      for (final key in const [_keyModsPath, _keySaveModsPath, _keyWwModsPath, _keyWwSaveModsPath]) {
        final value = _prefs.getString(key);
        if (value != null) config[key] = value;
      }
      for (final key in const [_keyActiveMods, _keyWwActiveMods, _keyFavoriteMods, _keyWwFavoriteMods]) {
        final value = _prefs.getStringList(key);
        if (value != null) config[key] = value;
      }
      config['theme'] = theme;
      config['language'] = language;
      for (final key in const [_keyModCharacterTags, _keyWwModCharacterTags]) {
        final tags = _decodeTags(_prefs.getString(key));
        if (tags != null) config[key] = tags;
      }
      config['first_run'] = false;
      config['persist_mod_settings'] = persistModSettings;

      final jsonString = const JsonEncoder.withIndent('  ').convert(config);
      await _configFile!.writeAsString(jsonString);

      return true;
    } catch (e) {
      return false;
    }
  }

  static Map<String, String>? _decodeTags(String? json) {
    if (json == null) return null;
    try {
      return Map<String, String>.from(jsonDecode(json) as Map);
    } catch (e) {
      return <String, String>{};
    }
  }

  Future<bool> clear() async {
    try {
      await _prefs.clear();
      if (_configFile != null && await _configFile!.exists()) {
        await _configFile!.delete();
      }
      return true;
    } catch (e) {
      return false;
    }
  }
}
