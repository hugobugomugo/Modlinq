import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/character_info.dart';
import '../models/game_type.dart';
import '../models/nte_mod.dart';
import '../utils/mod_categories.dart';
import '../utils/game_roster.dart';
import '../utils/deadlock_characters.dart';
import '../utils/nte_characters.dart';
import '../utils/silver_palace_characters.dart';
import 'mod_notes.dart';
import 'nte_mod_library.dart';
import 'serial_section.dart';

/// What the mods screen needs from a game whose mods are copied files rather
/// than 3DMigoto symlinks.
///
/// NTE and Deadlock differ in how files reach the game, not in how the user
/// works with them, so the grid talks to this and never to a specific game.
///
/// Whatever changes files or the stored state goes through here, one change at
/// a time per game: copies run in the background, and a second change would
/// work on files the first one is still writing. Games implement the protected
/// methods, which must not call the public ones.
abstract class FileModManager {
  static final Map<GameType, SerialSection> _changes = {
    for (final game in GameType.values) game: SerialSection(),
  };

  SerialSection get _section =>
      _changes[gameType] ?? (throw StateError('no section for $gameType'));

  GameType get gameType;

  /// The app-managed folder the mods were imported into.
  NteModLibrary get library;

  List<NteMod> listMods();

  /// Installs whatever should be enabled but is not, without ever
  /// uninstalling. Run on load so a mod the game had locked is retried.
  Future<NteApplyResult> syncWithIntent() async {
    await _section.enter();
    try {
      return await applyIntent();
    } finally {
      _section.leave();
    }
  }

  @protected
  Future<NteApplyResult> applyIntent();

  /// Copies folders and archives into the library. [skipped] collects sources
  /// that held nothing installable, with the reason.
  /// [nameOverride] names the resulting mod instead of deriving the name from
  /// the file, which is how a marketplace install keeps the title the user
  /// clicked. Only honoured for a single source; a batch keeps its own names.
  Future<List<NteMod>> import(
    List<String> paths, {
    required Map<String, String> skipped,
    String? nameOverride,
  });

  String? previewImageFor(String modName);

  bool isFavorite(String modName);

  /// Turns a single mod on or off, applying the change immediately.
  Future<NteApplyResult> setEnabled(String modName, bool enabled) =>
      setAllEnabled([modName], enabled);

  /// [setEnabled] for several mods with one config write. One that fails does
  /// not stop the others.
  Future<NteApplyResult> setAllEnabled(
    List<String> modNames,
    bool enabled,
  ) async {
    await _section.enter();
    try {
      return await applyEnabled(modNames, enabled);
    } finally {
      _section.leave();
    }
  }

  @protected
  Future<NteApplyResult> applyEnabled(List<String> modNames, bool enabled);

  /// Files a mod under [category], or under none when null.
  Future<NteApplyResult> setCategory(String modName, String? category) =>
      setAllCategories([modName], category);

  /// [setCategory] for several mods with one config write.
  Future<NteApplyResult> setAllCategories(
    List<String> modNames,
    String? category,
  ) async {
    await _section.enter();
    try {
      return await applyCategory(modNames, category);
    } finally {
      _section.leave();
    }
  }

  @protected
  Future<NteApplyResult> applyCategory(List<String> modNames, String? category);

  Future<void> delete(String modName) async {
    await _section.enter();
    try {
      await applyDelete(modName);
    } finally {
      _section.leave();
    }
  }

  @protected
  Future<void> applyDelete(String modName);

  Future<NteMod> rename(String oldName, String newName) async {
    await _section.enter();
    try {
      return await applyRename(oldName, newName);
    } finally {
      _section.leave();
    }
  }

  @protected
  Future<NteMod> applyRename(String oldName, String newName);

  Future<void> toggleFavorite(String modName);

  String setPreviewImage(String modName, List<int> bytes, {String extension});

  bool clearPreviewImage(String modName);
}

/// Presents the NTE library through the same shapes the mods screen already
/// uses for ZZZ and Wuthering Waves.
///
/// The screen groups mods by character; NTE groups them by user-defined
/// category, so categories take the place of characters and the existing grid,
/// cards and context menu work unchanged.
class NteModsAdapter {
  final FileModManager manager;

  NteModsAdapter(this.manager);

  GameType get gameType => manager.gameType;

  /// The library as [ModInfo], ready for the mod grid.
  List<ModInfo> listMods() {
    return manager.listMods().map(_toModInfo).toList();
  }

  /// A mod's group: the category the user assigned, otherwise the character
  /// detected from its folder name, otherwise the unknown bucket.
  ///
  /// Detection follows the loaded game. Both pak games share this adapter, so
  /// a hardcoded roster here filed Deadlock mods under NTE's espers.
  ///
  /// An assigned category that names someone on the roster, typed as "Akane"
  /// or filed that way by GameBanana, becomes the roster id: the icon file is
  /// `akane.png`, and the same esper must not show up as two groups. Anything
  /// else, such as "Zero (F)", stays the user's own group.
  String groupOf(NteMod mod) {
    final assigned = mod.category;
    if (assigned != null && assigned.isNotEmpty) {
      return GameRoster.of(gameType).idForLabel(assigned) ?? assigned;
    }

    return _detect(mod.name) ?? ModCategories.unknown;
  }

  String? _detect(String modName) => switch (gameType) {
    GameType.deadlock => detectDeadlockCharacter(modName),
    GameType.silverPalace => detectSilverPalaceCharacter(modName),
    _ => detectNteCharacter(modName),
  };

  ModInfo _toModInfo(NteMod mod) {
    // The library already listed every file, so finding readmes costs no
    // extra trip to the disk.
    final notes = ModNotes.find(mod.dirPath, mod.files);

    return ModInfo(
      id: mod.name,
      name: mod.name,
      characterId: groupOf(mod),
      isActive: mod.enabled,
      imagePath: manager.previewImageFor(mod.name),
      isFavorite: manager.isFavorite(mod.name),
      notes: notes.isEmpty ? null : notes,
      numberedPaks: {
        for (final file in mod.files)
          if (_numberedPak.hasMatch(file))
            p.basenameWithoutExtension(file).toLowerCase(),
      },
    );
  }

  static final RegExp _numberedPak = RegExp(
    r'_\d+_P\.(pak|ucas|utoc)$',
    caseSensitive: false,
  );

  /// Groups mods by character or user-defined category.
  ///
  /// The misc and unknown buckets are left out; the screen adds those for every
  /// game so they look and behave the same everywhere.
  List<CharacterInfo> buildCategories(List<ModInfo> mods) {
    final grouped = <String, List<ModInfo>>{};
    for (final mod in mods) {
      if (ModCategories.isSpecial(mod.characterId)) continue;
      grouped.putIfAbsent(mod.characterId, () => []).add(mod);
    }

    final ids = grouped.keys.toList()
      ..sort((a, b) => _labelFor(a).toLowerCase().compareTo(_labelFor(b).toLowerCase()));

    final roster = GameRoster.of(gameType);

    return [
      for (final id in ids)
        CharacterInfo(
          id: id,
          name: _labelFor(id),
          iconPath: roster.iconPathFor(id),
          skins: grouped[id]!,
        ),
    ];
  }

  /// Characters get their roster name; free-form categories keep theirs.
  ///
  /// The roster follows the loaded game, same as detection does: reading NTE's
  /// esper names here left every Deadlock group labelled with its raw id, so
  /// the grid said "grey_talon" and "mo_krill".
  String _labelFor(String id) {
    final roster = GameRoster.of(gameType);
    return roster.characterIds.contains(id) ? roster.displayNameOf(id) : id;
  }

  /// Mods grouped by the special buckets, for the screen to render.
  Map<String, List<ModInfo>> specialBuckets(List<ModInfo> mods) {
    final buckets = <String, List<ModInfo>>{};
    for (final mod in mods) {
      if (!ModCategories.isSpecial(mod.characterId)) continue;
      buckets.putIfAbsent(mod.characterId, () => []).add(mod);
    }
    return buckets;
  }

  /// Flips [mod] on or off.
  ///
  /// In single mode ([exclusive]) switching a mod on first switches off every
  /// other enabled mod of the same hero, so a hero wears one skin at a time -
  /// the rule the 3DMigoto games already followed. Pak games used to skip it
  /// entirely: the screen returned right after this call, so two Graves skins
  /// could be on at once.
  ///
  /// The shared buckets are left alone: misc and unknown hold HUD, audio and
  /// map mods that have nothing to do with each other, and turning the rest
  /// of them off to enable one would be destructive, not exclusive.
  Future<NteApplyResult> toggle(ModInfo mod, {bool exclusive = false}) async {
    if (mod.isActive || !exclusive || ModCategories.isSpecial(mod.characterId)) {
      return manager.setEnabled(mod.id, !mod.isActive);
    }

    final others = listMods().where(
      (other) =>
          other.id != mod.id &&
          other.isActive &&
          other.characterId == mod.characterId,
    );

    final applied = <String>[];
    final locked = <String>[];
    final errors = <String, String>{};
    var loaderRepaired = false;
    var gameRunning = false;

    for (final other in [...others, mod]) {
      final result = await manager.setEnabled(other.id, other.id == mod.id);

      applied.addAll(result.applied);
      locked.addAll(result.locked);
      errors.addAll(result.errors);
      loaderRepaired |= result.loaderRepaired;
      gameRunning |= result.gameRunning;
    }

    return NteApplyResult(
      applied: applied,
      locked: locked,
      errors: errors,
      loaderRepaired: loaderRepaired,
      gameRunning: gameRunning,
    );
  }

  Future<NteMod> rename(ModInfo mod, String newName) => manager.rename(mod.id, newName);

  Future<void> toggleFavorite(ModInfo mod) => manager.toggleFavorite(mod.id);

  void setImage(ModInfo mod, List<int> bytes, {String extension = 'png'}) =>
      manager.setPreviewImage(mod.id, bytes, extension: extension);

  bool clearImage(ModInfo mod) => manager.clearPreviewImage(mod.id);

  /// Moves a mod into a category.
  ///
  /// Dropping onto unknown clears the assignment, which hands the mod back to
  /// name-based detection.
  Future<NteApplyResult> setCategory(ModInfo mod, String categoryId) => manager.setCategory(
    mod.id,
    categoryId == ModCategories.unknown ? null : categoryId,
  );
}
