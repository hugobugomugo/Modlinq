import 'dart:io';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../games/deadlock/deadlock_manager.dart';
import '../games/game_registry.dart';
import '../games/silver_palace/silver_palace_manager.dart';
import '../models/character_info.dart';
import '../packs/packs_provider.dart';
import '../services/app_log.dart';
import '../services/config_service.dart';
import '../services/mod_profiles.dart';
import '../services/nte_mod_manager.dart';
import '../services/nte_mods_adapter.dart';
import '../services/switchable_mods.dart';
import '../services/xxmi_update.dart';
import 'mod_categories.dart';
import 'mod_conflicts.dart';
import 'shown_mods_provider.dart';
import 'state_providers.dart';

/// What a change to several mods did.
class BulkResult {
  /// The mods that are now the way the user wants them.
  final List<String> done;

  /// Why the other ones are not, by name. [NteModManager.loaderResultKey] is
  /// no mod but NTE's mod loader.
  final Map<String, String> failed;

  /// The characters that would wear two mods in single mode. When there are
  /// any, nothing was changed.
  final List<ModConflict> refused;

  /// Whether the game was told to load its mods again.
  final bool reloaded;

  const BulkResult({
    this.done = const [],
    this.failed = const {},
    this.refused = const [],
    this.reloaded = false,
  });
}

/// Changes several mods of the selected game at once. A mod that cannot be
/// changed is reported and does not stop the others. The mods on screen have
/// to be loaded again afterwards.
class BulkMods {
  static const String _notSetUp = 'Set the game folder in settings first';

  final Ref _ref;

  const BulkMods(this._ref);

  /// Switches the mods called [names] on or off. In single mode the other mods
  /// of their characters go off, like they do for a single click.
  Future<BulkResult> setActive(List<String> names, bool active) async {
    final (mods, failed) = _pick(names);
    final single =
        active && _ref.read(activationModeProvider) == ActivationMode.single;
    final refused = single ? sharedCharacters(mods) : const <ModConflict>[];
    if (refused.isNotEmpty) return BulkResult(refused: refused);

    final others = single ? _othersOn(mods) : const <ModInfo>[];
    final game = _ref.read(selectedGameProvider);
    final backend = await _backendOf(game);
    if (backend == null) return _nothing(mods, _notSetUp, failed);

    final stuck = await _switch(backend, [
      for (final mod in others) mod.id,
    ], false);
    for (final mod in mods) {
      for (final other in others) {
        if (other.characterId == mod.characterId &&
            stuck.containsKey(other.id)) {
          failed[mod.id] = 'Could not switch off "${other.name}"';
        }
      }
    }
    final change = [
      for (final mod in mods)
        if (!failed.containsKey(mod.id) && !(active && mod.isActive)) mod.id,
    ];
    failed.addAll(await _switch(backend, change, active));
    return BulkResult(
      done: _without(failed, mods),
      failed: failed,
      reloaded: change.isNotEmpty && await _reload(game),
    );
  }

  /// Files the mods called [names] under [characterId], a character or one of
  /// [ModCategories].
  Future<BulkResult> assign(List<String> names, String characterId) async {
    if (const {'', 'all', 'favorites'}.contains(characterId)) {
      throw ArgumentError.value(characterId, 'characterId', 'is no character');
    }
    final (mods, failed) = _pick(names);
    final ids = [for (final mod in mods) mod.id];
    final group = characterId == ModCategories.unknown ? null : characterId;
    final game = _ref.read(selectedGameProvider);
    final config = await _ref.read(configServiceProvider.future);

    if (game.usesPakMods) {
      final manager = _fileManagerOf(game, config);
      if (manager == null) return _nothing(mods, _notSetUp, failed);
      final result = await manager.setAllCategories(ids, group);
      failed.addAll(PakSwitchableMods.reasonsOf(result));
    } else if (!await config.setModGroups(game.key, ids, group)) {
      return _nothing(mods, 'Could not save the change', failed);
    }
    return BulkResult(done: _without(failed, mods), failed: failed);
  }

  /// Takes the mods called [names] out of the game and then deletes them. One
  /// that the game keeps stays in the library, or nothing could remove it.
  Future<BulkResult> delete(List<String> names) async {
    final (mods, failed) = _pick(names);
    final game = _ref.read(selectedGameProvider);
    final config = await _ref.read(configServiceProvider.future);
    final library = GameRegistry.of(game).libraryPath(config);
    final backend = await _backendOf(game);
    if (backend == null || library == null || library.isEmpty) {
      return _nothing(mods, _notSetUp, failed);
    }

    failed.addAll(
      await _switch(backend, [for (final mod in mods) mod.id], false),
    );
    failed.addAll(await _deleteFolders(library, _without(failed, mods)));
    final done = _without(failed, mods);
    if (!await config.forgetMods(game.key, done.toSet())) {
      AppLog.warn('Could not save that ${done.length} mods are gone');
    }
    await _leaveProfiles(config, game.key, done.toSet());
    return BulkResult(
      done: done,
      failed: failed,
      reloaded: mods.isNotEmpty && await _reload(game),
    );
  }

  /// Switches from the profile in use to [name]. Mods that are only paused
  /// stay in the profile being left. Throws when the switch cannot start or
  /// the game was changed meanwhile.
  Future<ProfileSwitch> switchProfile(ModProfiles from, String name) async {
    final wanted = from.selections[name]?.toSet();
    if (wanted == null) {
      throw ArgumentError.value(name, 'name', 'no such profile');
    }
    final single = _ref.read(activationModeProvider) == ActivationMode.single;
    final refused = single
        ? sharedCharacters([
            for (final mod in _ref.read(loadedModsProvider))
              if (wanted.contains(mod.id)) mod,
          ])
        : const <ModConflict>[];
    final paused = _ref.read(savedActiveModsProvider);
    final game = _ref.read(selectedGameProvider);
    final backend = await _backendOf(game);
    if (backend == null) throw StateError(_notSetUp);
    if (refused.isNotEmpty) {
      return ProfileSwitch(
        profiles: from,
        active: await backend.active(),
        refused: refused,
      );
    }

    final result = await ModProfileSwitcher(
      config: await _ref.read(configServiceProvider.future),
      gameKey: game.key,
      mods: backend,
    ).switchTo(from, name, paused: paused);
    return ProfileSwitch(
      profiles: result.profiles,
      active: result.active,
      failed: result.failed,
      missing: result.missing,
      reloaded: await _reload(game),
    );
  }

  static Future<void> _leaveProfiles(
    ConfigService config,
    String gameKey,
    Set<String> names,
  ) async {
    final stored = config.modProfilesOf(gameKey);
    if (stored == null || names.isEmpty) return;
    try {
      final left = ModProfiles.fromJson(stored).withoutMods(names).toJson();
      if (await config.setModProfilesOf(gameKey, left)) return;
      AppLog.warn('Could not save the profiles of $gameKey');
    } catch (e) {
      AppLog.warn('The profiles of $gameKey are not readable', details: e);
    }
  }

  /// The loaded mods called [names], each once, and the reason for the rest.
  (List<ModInfo>, Map<String, String>) _pick(List<String> names) {
    final loaded = {
      for (final mod in _ref.read(loadedModsProvider)) mod.id: mod,
    };
    final mods = <ModInfo>[];
    final failed = <String, String>{};
    for (final name in names.toSet()) {
      final mod = loaded[name];
      if (mod == null) {
        failed[name] = 'Mod is no longer in the library';
      } else if (name.startsWith('.') ||
          name.isEmpty ||
          name != p.basename(name)) {
        failed[name] = 'This is not the name of a mod folder';
      } else {
        mods.add(mod);
      }
    }
    return (mods, failed);
  }

  /// What the characters of [mods] wear now. The shared buckets hold mods that
  /// have nothing to do with each other.
  List<ModInfo> _othersOn(List<ModInfo> mods) {
    final ids = {for (final mod in mods) mod.id};
    final characters = {
      for (final mod in mods)
        if (!ModCategories.isSpecial(mod.characterId)) mod.characterId,
    };
    return [
      for (final mod in _ref.read(loadedModsProvider))
        if (mod.isActive &&
            characters.contains(mod.characterId) &&
            !ids.contains(mod.id))
          mod,
    ];
  }

  static List<String> _without(
    Map<String, String> failed,
    List<ModInfo> mods,
  ) => [
    for (final mod in mods)
      if (!failed.containsKey(mod.id)) mod.id,
  ];

  static BulkResult _nothing(
    List<ModInfo> mods,
    String reason,
    Map<String, String> failed,
  ) => BulkResult(failed: {...failed, for (final mod in mods) mod.id: reason});

  static Future<Map<String, String>> _switch(
    SwitchableMods backend,
    List<String> names,
    bool active,
  ) async {
    if (names.isEmpty) return const {};
    try {
      return await backend.setActive(names, active);
    } on StateError catch (e) {
      return {for (final name in names) name: e.message};
    }
  }

  Future<SwitchableMods?> _backendOf(GameType game) async {
    final config = await _ref.read(configServiceProvider.future);
    if (!game.usesPakMods) {
      return XxmiSwitchableMods(
        manager: await _ref.read(modManagerServiceProvider.future),
        config: config,
        gameKey: game.key,
      );
    }
    final manager = _fileManagerOf(game, config);
    return manager == null ? null : PakSwitchableMods(manager);
  }

  FileModManager? _fileManagerOf(GameType game, ConfigService config) =>
      switch (game) {
        GameType.nte => NteModManager.fromConfig(
          config,
          loaderFilesReady:
              _ref.read(packsProvider).statuses[game.key]?.usable ?? false,
        ),
        GameType.deadlock => DeadlockModManager.fromConfig(config),
        GameType.silverPalace => SilverPalaceModManager.fromConfig(config),
        _ => null,
      };

  Future<bool> _reload(GameType game) async =>
      !game.usesPakMods &&
      await (await _ref.read(
        modManagerServiceProvider.future,
      )).reloadGameIfWanted();

  /// Deletes the folders [names] of [library] and returns why the ones that
  /// failed did. All are moved aside first: a file in use then keeps its mod
  /// whole instead of leaving half of it. Static and fed only strings, so the
  /// closure cannot drag anything unsendable into the isolate.
  static Future<Map<String, String>> _deleteFolders(
    String library,
    List<String> names,
  ) => Isolate.run(() {
    if (names.isEmpty) return const {};
    final failed = <String, String>{};
    final trash = XxmiUpdate.stagingIn(library);
    try {
      XxmiUpdate.sweep(library);
      trash.createSync();
    } on FileSystemException catch (e) {
      return {for (final name in names) name: _reasonOf(e)};
    }
    for (final name in names) {
      try {
        final _ = Directory(
          p.join(library, name),
        ).renameSync(p.join(trash.path, name));
      } on FileSystemException catch (e) {
        failed[name] = _reasonOf(e);
      }
    }
    try {
      trash.deleteSync(recursive: true);
    } on FileSystemException {
      // Hidden from the library, and the next sweep tries again.
    }
    return failed;
  });

  static String _reasonOf(FileSystemException e) =>
      'Could not delete its folder: ${e.osError?.message ?? e.message}';
}

/// The bulk actions for the selected game.
final bulkModsProvider = Provider<BulkMods>(BulkMods.new);
