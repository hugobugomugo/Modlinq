import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../games/deadlock/deadlock_installer.dart';
import '../games/silver_palace/silver_palace_manager.dart';
import '../models/game_type.dart';
import '../models/nte_mod.dart';
import '../packs/pack_installer.dart';
import '../services/nte_mod_installer.dart';
import 'file_scan.dart';
import 'integrity_finding.dart';
import 'mod_check_input.dart';

/// What the game folder should hold of one library mod.
class GameCopies {
  /// Every file the game needs, to its library file.
  final Map<String, String> files;

  /// Those of [files] that sit next to the game binary under a name the mod
  /// loader and other mods use too. They only have to be there.
  final Set<String> shared;

  /// Files of the mod the game has too much, by folder.
  final Map<String, List<String>> leftovers;

  const GameCopies(
    this.files, {
    this.shared = const {},
    this.leftovers = const {},
  });
}

/// Null for a mod that is never copied into the game: nothing in it to
/// install, or refused because of what it holds.
GameCopies? gameCopiesOf(ModCheckInput input, String name) {
  if (name.isEmpty) throw ArgumentError.value(name, 'name', 'empty');
  final dir = p.join(input.libraryRoot, name);
  if (input.layout == ModLayout.links || !Directory(dir).existsSync()) {
    return null;
  }

  final slot = input.slots[name];
  if (input.layout == ModLayout.deadlockSlots) {
    if (slot == null) return null;
    return GameCopies(_deadlock(input).gameCopiesOf(slot, dir));
  }

  final tracked = trackedFilesIn(dir, input.layout);
  final mod = NteMod(
    name: name,
    dirPath: dir,
    files: [for (final file in tracked.files) pathBelow(dir, file)],
    category: input.categories[name],
  );
  final refused =
      input.game == GameType.silverPalace &&
      SilverPalaceModManager.refusalOf(mod) != null;
  if (tracked.truncated || !mod.isInstallable || refused) return null;
  return _pakCopies(input, mod);
}

GameCopies _pakCopies(ModCheckInput input, NteMod mod) {
  final installer = NteModInstaller.forPaths(
    gameRoot: input.gameRoot!,
    pakTarget: input.gameTarget,
    asiTarget: input.asiTarget!,
  );
  final plugins = installer.pluginCopiesOf(mod);
  final shared = {
    for (final path in plugins.keys)
      if (p.extension(path).toLowerCase() != '.asi') path,
  };
  if (!mod.isPak) return GameCopies(plugins, shared: shared);

  final placement = installer.placementOf(mod);
  return GameCopies(
    {...placement.copies, ...plugins},
    shared: shared,
    leftovers: placement.leftovers(enabled: input.enabled.contains(mod.name)),
  );
}

DeadlockModInstaller _deadlock(ModCheckInput input) =>
    DeadlockModInstaller(gameRoot: input.gameRoot!, slots: MemorySlotStore());

/// Which game files of [copies] are not what the library has. Compares sizes,
/// and with [deep] the content as well.
Future<({List<String> missing, List<String> differing})> compareCopies(
  GameCopies copies, {
  required bool deep,
  DownloadAbort? abort,
}) async {
  if (copies.files.length > maxFilesPerMod) throw StateError('too many files');
  final missing = <String>[];
  final differing = <String>[];
  for (final MapEntry(key: game, value: library) in copies.files.entries) {
    if (!File(game).existsSync()) {
      missing.add(game);
      continue;
    }
    if (copies.shared.contains(game)) continue;
    try {
      final same = deep
          ? await sameContent(game, library, abort: abort)
          : File(game).lengthSync() == File(library).lengthSync();
      if (!same) differing.add(game);
    } on FileSystemException {
      // Unreadable is as good as changed: only a fresh copy helps.
      differing.add(game);
    }
  }
  return (missing: missing, differing: differing);
}

/// Compares what the game has of every library mod with the library. Runs on
/// a background isolate and stops with a [StateError] when cancelled through
/// the port it sends to [toMain].
Future<List<IntegrityFinding>> checkInstalledMods(
  ModCheckInput input, {
  required bool deep,
  SendPort? toMain,
}) async {
  final abort = toMain == null ? null : DownloadAbort(toMain);
  try {
    if (!Directory(input.libraryRoot).existsSync()) return const [];
    final layout = input.layout;
    final names = layout == ModLayout.deadlockSlots
        ? (input.slots.keys.toList()..sort())
        : listModDirsBounded(input.libraryRoot, layout).names;
    final folder = _missingFolder(input, names);
    if (folder != null) return [folder];

    final meter = ProgressMeter(toMain, names.length);
    final findings = <IntegrityFinding>[];
    for (final name in names) {
      await checkpoint(abort);
      try {
        findings.addAll(
          await checkInstalledMod(input, name, deep: deep, abort: abort),
        );
      } on FileSystemException catch (e) {
        findings.add(notReadable(IntegrityScope.mods, input.game, name, e));
      }
      meter.add(1);
    }
    return findings..addAll(_foreignAddons(input));
  } finally {
    abort?.close();
  }
}

/// What is wrong with the game's copy of one library mod right now.
Future<List<IntegrityFinding>> checkInstalledMod(
  ModCheckInput input,
  String name, {
  required bool deep,
  DownloadAbort? abort,
}) async => input.layout == ModLayout.links
    ? [?_linkFinding(input, name)]
    : await _copyFindings(input, name, deep: deep, abort: abort);

/// A missing mods folder is one finding, not one per mod. Without the game
/// around it there is nothing to put back either: that would build a folder
/// tree no game reads.
IntegrityFinding? _missingFolder(ModCheckInput input, List<String> names) {
  final target = p.normalize(input.gameTarget);
  final game = p.dirname(target);
  if (!Directory(game).existsSync()) {
    return _finding(input, FindingKind.gameFolderMissing, detail: game);
  }
  if (input.layout != ModLayout.links) return null;
  if (Directory(target).existsSync()) return null;
  if (!names.any(input.enabled.contains)) return null;
  return _finding(input, FindingKind.modsFolderMissing, detail: target);
}

IntegrityFinding _finding(
  ModCheckInput input,
  FindingKind kind, {
  String mod = '',
  String? detail,
  int count = 0,
}) => IntegrityFinding(
  IntegrityScope.mods,
  kind,
  gameKey: input.game.key,
  subject: mod,
  detail: detail,
  count: count,
);

IntegrityFinding? _linkFinding(ModCheckInput input, String name) {
  if (name.isEmpty) throw ArgumentError.value(name, 'name', 'empty');
  final path = p.join(input.gameTarget, name);
  final enabled = input.enabled.contains(name);
  final type = FileSystemEntity.typeSync(path, followLinks: false);
  if (type == FileSystemEntityType.notFound) {
    return enabled ? _finding(input, FindingKind.linkMissing, mod: name) : null;
  }
  if (type != FileSystemEntityType.link) {
    return _finding(input, FindingKind.notALink, mod: name);
  }

  final target = Link(path).targetSync();
  final kind = !Directory(path).existsSync()
      ? FindingKind.linkDangling
      : !_isSameFolder(path, target, p.join(input.libraryRoot, name))
      ? FindingKind.linkElsewhere
      : enabled
      ? null
      : FindingKind.linkedNotRecorded;
  return kind == null ? null : _finding(input, kind, mod: name, detail: target);
}

bool _isSameFolder(String link, String target, String folder) {
  if (p.equals(p.join(p.dirname(link), target), folder)) return true;
  return Directory(link).resolveSymbolicLinksSync() ==
      Directory(folder).resolveSymbolicLinksSync();
}

Future<List<IntegrityFinding>> _copyFindings(
  ModCheckInput input,
  String name, {
  required bool deep,
  DownloadAbort? abort,
}) async {
  final slot = input.slots[name];
  if (slot != null &&
      !Directory(p.join(input.libraryRoot, name)).existsSync()) {
    return [
      _finding(input, FindingKind.slotWithoutMod, mod: name, count: slot),
    ];
  }
  final copies = gameCopiesOf(input, name);
  if (copies == null) return const [];

  if (input.enabled.contains(name)) {
    final result = await compareCopies(copies, deep: deep, abort: abort);
    return [
      ?_enabledFinding(input, name, result.missing, result.differing),
      ?_leftoverFinding(input, name, FindingKind.secondCopy, copies),
    ];
  }
  final complete = copies.files.keys.every((path) => File(path).existsSync());
  return [
    if (complete) _finding(input, FindingKind.copiedNotRecorded, mod: name),
    ?_leftoverFinding(
      input,
      name,
      complete ? FindingKind.secondCopy : FindingKind.partialCopy,
      copies,
    ),
  ];
}

IntegrityFinding? _enabledFinding(
  ModCheckInput input,
  String name,
  List<String> missing,
  List<String> differing,
) {
  if (differing.isNotEmpty) {
    return _finding(
      input,
      FindingKind.gameFilesDiffer,
      mod: name,
      detail: p.basename(differing.first),
      count: differing.length + missing.length,
    );
  }
  if (missing.isEmpty) return null;
  return _finding(
    input,
    FindingKind.gameFilesMissing,
    mod: name,
    count: missing.length,
  );
}

IntegrityFinding? _leftoverFinding(
  ModCheckInput input,
  String name,
  FindingKind kind,
  GameCopies copies,
) {
  if (copies.leftovers.isEmpty) return null;
  final parent = p.dirname(input.gameTarget);
  return _finding(
    input,
    kind,
    mod: name,
    detail: [
      for (final folder in copies.leftovers.keys)
        p.relative(folder, from: parent),
    ].join(', '),
    count: copies.leftovers.values.fold(0, (sum, files) => sum + files.length),
  );
}

List<IntegrityFinding> _foreignAddons(ModCheckInput input) {
  if (input.layout != ModLayout.deadlockSlots) return const [];
  final taken = input.slots.values.toSet();
  return [
    for (final name in _deadlock(input).foreignFiles(taken, maxAddonsEntries))
      IntegrityFinding(
        IntegrityScope.mods,
        FindingKind.foreignAddon,
        gameKey: input.game.key,
        subject: name,
      ),
  ];
}
