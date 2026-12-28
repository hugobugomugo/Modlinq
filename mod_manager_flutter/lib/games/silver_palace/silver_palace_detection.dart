import 'dart:io';

import 'package:path/path.dart' as p;

import '../../services/nte_game_detection.dart';

/// A candidate Silver Palace install folder, checked.
class SilverPalaceInstall {
  final bool valid;
  final String path;

  const SilverPalaceInstall({required this.valid, required this.path});

  const SilverPalaceInstall.notFound() : valid = false, path = '';

  /// The folder the Everlight loader mounts. Silver Palace itself ignores
  /// `~mods` since 1.0.1.9.
  static const String modFolderName = 'ModlinqMods';

  /// Where pak mods are copied.
  String get pakModsPath =>
      p.join(path, 'SilverPalace', 'Content', 'Paks', modFolderName);

  /// Where Modlinq copied pak mods before the loader.
  String get legacyPakModsPath =>
      p.join(path, 'SilverPalace', 'Content', 'Paks', '~mods');

  String get binariesPath => p.join(path, 'SilverPalace', 'Binaries', 'Win64');

  String get exePath => p.join(binariesPath, SilverPalaceDetection.shippingExe);

  String get baseDllPath => p.join(binariesPath, SilverPalaceDetection.baseDll);

  String get versionFile =>
      p.join(path, 'SilverPalace', 'Saved', 'Version', 'Version.txt');
}

/// Locates Silver Palace. The game comes from its own launcher, not Steam, so
/// it sits at a fixed path below `Program Files`: probed directly on Windows
/// and inside every known Wine / Proton prefix on Linux. Anything else goes
/// through the folder picker.
class SilverPalaceDetection {
  const SilverPalaceDetection._();

  /// Launcher install folder, relative to a Windows drive or `drive_c`.
  static const String relativeInstallDir =
      'Program Files/SilverPalaceLauncherGlobal/Silver Palace';

  static const String shippingExe = 'SilverPalaceClient-Win64-Shipping.exe';

  static const String baseDll = 'SilverPalaceClient-Win64-ShippingBase.dll';

  static const int _maxCandidates = 512;

  static SilverPalaceInstall validate(String gamePath) {
    if (gamePath.isEmpty) return const SilverPalaceInstall.notFound();

    // The Windows binaries are there on Linux too: the game runs under Wine.
    final paks = Directory(p.join(gamePath, 'SilverPalace', 'Content', 'Paks'));
    final exe = File(
      p.join(gamePath, 'SilverPalace', 'Binaries', 'Win64', shippingExe),
    );

    try {
      if (!Directory(gamePath).existsSync()) {
        return const SilverPalaceInstall.notFound();
      }
      return SilverPalaceInstall(
        valid: paks.existsSync() && exe.existsSync(),
        path: gamePath,
      );
    } on FileSystemException {
      // A prefix owned by another user, or a dead mount: not an install.
      return const SilverPalaceInstall.notFound();
    }
  }

  /// Folders that may hold the game, in search order. [prefixes] replaces
  /// the platform default, which is how tests avoid the real home folder.
  static List<String> candidatePaths({Iterable<String>? prefixes}) {
    if (prefixes == null && Platform.isWindows) {
      return [p.joinAll(['C:\\', ...p.posix.split(relativeInstallDir)])];
    }

    final roots = prefixes ?? NteGameDetection.winePrefixes();
    final candidates = <String>[];
    for (final prefix in roots) {
      if (candidates.length >= _maxCandidates) break;
      if (prefix.isEmpty) continue;
      candidates.add(
        p.joinAll([prefix, 'drive_c', ...p.posix.split(relativeInstallDir)]),
      );
    }
    return candidates;
  }

  static SilverPalaceInstall autoDetect({Iterable<String>? prefixes}) {
    final candidates = candidatePaths(prefixes: prefixes);
    if (candidates.length > _maxCandidates) {
      throw StateError('candidatePaths returned ${candidates.length} paths');
    }

    for (final candidate in candidates) {
      final install = validate(candidate);
      if (install.valid) return install;
    }
    return const SilverPalaceInstall.notFound();
  }
}
