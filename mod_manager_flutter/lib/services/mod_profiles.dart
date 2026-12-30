import 'dart:convert';

import '../utils/mod_conflicts.dart';
import 'app_log.dart';
import 'config_service.dart';

/// The mod selections one game remembers, and which of them is in use.
///
/// The profile in use is whatever is switched on right now, so its stored
/// list is only refreshed when the user leaves it.
class ModProfiles {
  static const String defaultName = 'Default';
  static const int maxProfiles = 50;
  static const int maxNameLength = 40;

  final String current;
  final Map<String, List<String>> selections;

  /// A switch to [current] began and did not finish. The mods that are on
  /// belong to neither profile then, so they must not be stored.
  final bool switching;

  ModProfiles({
    required this.current,
    required Map<String, List<String>> selections,
    this.switching = false,
  }) : selections = Map.unmodifiable(selections) {
    if (!selections.containsKey(current)) {
      throw ArgumentError.value(current, 'current', 'not a stored profile');
    }
    if (selections.length > maxProfiles) {
      throw ArgumentError('more than $maxProfiles profiles');
    }
  }

  factory ModProfiles.initial() =>
      ModProfiles(current: defaultName, selections: const {defaultName: []});

  /// Reads what [toJson] wrote. Null, and only null, means nothing is stored;
  /// anything unreadable throws, so it is never overwritten by mistake.
  factory ModProfiles.fromJson(String? json) {
    if (json == null) return ModProfiles.initial();
    final data = jsonDecode(json);
    if (data is! Map || data['selections'] is! Map) {
      throw const FormatException('not a profile list');
    }
    final stored = data['selections'] as Map;
    return ModProfiles(
      current: '${data['current']}',
      selections: {
        for (final entry in stored.entries)
          '${entry.key}': List<String>.from(entry.value as List),
      },
      switching: data['switching'] == true,
    );
  }

  String toJson() => jsonEncode({
    'current': current,
    'selections': selections,
    if (switching) 'switching': true,
  });

  List<String> get names => selections.keys.toList();

  List<String> get currentSelection => selections[current]!;

  /// Why [name] cannot be a new profile, or the new name of the profile
  /// [renaming]. Null when it can.
  String? problemWith(String name, {String? renaming}) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 'Enter a name';
    if (trimmed.length > maxNameLength) {
      return 'At most $maxNameLength characters';
    }
    if (renaming == null && selections.length >= maxProfiles) {
      return 'At most $maxProfiles profiles';
    }
    final lower = trimmed.toLowerCase();
    final taken = names.any(
      (other) => other != renaming && other.toLowerCase() == lower,
    );
    return taken ? 'This profile already exists' : null;
  }

  /// Adds the empty profile [name] without switching to it.
  ModProfiles withNew(String name) {
    final problem = problemWith(name);
    if (problem != null) throw ArgumentError.value(name, 'name', problem);
    return _copy(selections: {...selections, name.trim(): const []});
  }

  /// Stores [active] as the selection of the profile in use.
  ModProfiles withActive(Iterable<String> active) {
    if (switching) return this;
    return _copy(
      selections: {...selections, current: active.toSet().toList()..sort()},
    );
  }

  ModProfiles switchingTo(String name) {
    if (!selections.containsKey(name)) {
      throw ArgumentError.value(name, 'name', 'no such profile');
    }
    return _copy(current: name, switching: true);
  }

  ModProfiles switched() => _copy(switching: false);

  /// Removes [name], which must not be the profile in use.
  ModProfiles without(String name) {
    if (name == current || !selections.containsKey(name)) {
      throw ArgumentError.value(name, 'name', 'cannot be removed');
    }
    return _copy(selections: {...selections}..remove(name));
  }

  /// Gives the profile [oldName] the name [newName]. It keeps its place.
  ModProfiles withRenamed(String oldName, String newName) {
    final problem = selections.containsKey(oldName)
        ? problemWith(newName, renaming: oldName)
        : 'No such profile';
    if (problem != null) throw ArgumentError.value(newName, 'newName', problem);
    final name = newName.trim();
    return _copy(
      current: current == oldName ? name : current,
      selections: {
        for (final entry in selections.entries)
          entry.key == oldName ? name : entry.key: entry.value,
      },
    );
  }

  /// Drops the deleted [mods] from every profile.
  ModProfiles withoutMods(Set<String> mods) => _copy(
    selections: {
      for (final entry in selections.entries)
        entry.key: [
          for (final mod in entry.value)
            if (!mods.contains(mod)) mod,
        ],
    },
  );

  /// Follows a renamed mod in every profile.
  ModProfiles withRenamedMod(String oldName, String newName) {
    if (oldName.isEmpty || newName.isEmpty) {
      throw ArgumentError('mod names must not be empty');
    }
    return _copy(
      selections: {
        for (final entry in selections.entries)
          entry.key: [
            for (final mod in entry.value) mod == oldName ? newName : mod,
          ],
      },
    );
  }

  ModProfiles _copy({
    String? current,
    Map<String, List<String>>? selections,
    bool? switching,
  }) => ModProfiles(
    current: current ?? this.current,
    selections: selections ?? this.selections,
    switching: switching ?? this.switching,
  );
}

/// The mods of one game that can be switched on and off.
abstract class SwitchableMods {
  Future<Set<String>> installed();

  Future<Set<String>> active();

  /// Switches [modNames] in one go. Returns why the ones that failed did, by
  /// name.
  Future<Map<String, String>> setActive(List<String> modNames, bool active);
}

/// What a switch did. [failed] mods kept the state they had, [missing] ones
/// are in the profile but no longer in the library.
class ProfileSwitch {
  final ModProfiles profiles;
  final Set<String> active;
  final List<String> failed;
  final List<String> missing;

  /// The characters the profile has two mods for, in single mode. When there
  /// are any, nothing was stored or switched.
  final List<ModConflict> refused;

  /// Whether the game was told to load its mods again.
  final bool reloaded;

  const ProfileSwitch({
    required this.profiles,
    required this.active,
    this.failed = const [],
    this.missing = const [],
    this.refused = const [],
    this.reloaded = false,
  });
}

/// Moves one game between its stored selections.
class ModProfileSwitcher {
  static const int maxMods = 100000;

  final ConfigService config;
  final String gameKey;
  final SwitchableMods mods;

  ModProfileSwitcher({
    required this.config,
    required this.gameKey,
    required this.mods,
  }) {
    if (gameKey.isEmpty) throw ArgumentError.value(gameKey, 'gameKey');
  }

  /// Stores the mods that are on in the profile in use, then switches to
  /// [name]. [paused] are mods the user only turned off for the moment, which
  /// still belong to the profile being left.
  Future<ProfileSwitch> switchTo(
    ModProfiles from,
    String name, {
    Iterable<String> paused = const [],
  }) async {
    final installed = await mods.installed();
    if (installed.length > maxMods) throw StateError('library too large');
    final before = await mods.active();
    final left = from.withActive({
      ...before,
      ...paused.where(installed.contains),
    });

    final target = left.switchingTo(name);
    final wanted = target.currentSelection.toSet();
    if (installed.isEmpty && (wanted.isNotEmpty || before.isNotEmpty)) {
      throw StateError('The mods folder is empty or not reachable');
    }
    await _store(target);

    final failed = await _apply(before, wanted.intersection(installed));
    final done = target.switched();
    await _store(done);
    return ProfileSwitch(
      profiles: done,
      active: await mods.active(),
      failed: failed,
      missing: wanted.difference(installed).toList()..sort(),
    );
  }

  /// Off first, so two skins of one character are never on together.
  Future<List<String>> _apply(Set<String> before, Set<String> wanted) async {
    if (before.length > maxMods || wanted.length > maxMods) {
      throw StateError('too many mods to switch');
    }
    final failed = {
      ...await mods.setActive(before.difference(wanted).toList(), false),
      ...await mods.setActive(wanted.difference(before).toList(), true),
    };
    if (failed.isNotEmpty) {
      AppLog.warn(
        'Could not switch ${failed.length} mods for $gameKey',
        details: failed,
      );
    }
    return failed.keys.toList();
  }

  Future<void> _store(ModProfiles profiles) async {
    if (!await config.setModProfilesOf(gameKey, profiles.toJson())) {
      throw StateError('The profile could not be saved');
    }
  }
}
