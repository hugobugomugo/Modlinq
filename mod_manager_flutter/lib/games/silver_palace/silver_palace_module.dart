import 'dart:io';

import 'package:flutter/widgets.dart';

import '../../models/game_type.dart';
import '../../services/config_service.dart';
import '../../services/game_process_watch.dart';
import '../game_module.dart';
import 'everlight_installer.dart';
import 'silver_palace_detection.dart';
import 'silver_palace_manager.dart';
import 'silver_palace_settings_page.dart';

class SilverPalaceModule extends GameModule {
  const SilverPalaceModule({this.processes});

  /// Replaced in tests; the real process check when null.
  final GameProcessWatch? processes;

  @override
  GameType get type => GameType.silverPalace;

  @override
  String get shortLabel => 'SP';

  @override
  Widget buildSettingsPage() => const SilverPalaceSettingsPage();

  @override
  String get displayName => 'Silver Palace';

  @override
  int get marketplaceGameId => 24145;

  @override
  int get marketplaceCharactersId => 52707;

  /// Pak mods copied into `Content/Paks/ModlinqMods`. Since 1.0.1.9 the game
  /// loads them only through the Everlight loader, which Modlinq installs
  /// from the Silver Palace settings.
  @override
  GameCaps get caps => const GameCaps(usesPakMods: true);

  @override
  bool isConfigured(ConfigService config) =>
      (config.gamePathOf(key) ?? '').isNotEmpty;

  @override
  List<String> get processNames => const ['SilverPalaceClient-Win64-Shipping.exe'];

  @override
  AntiCheatNotice get antiCheatNotice => const AntiCheatNotice(
    id: 'sp_anticheat',
    title: 'Silver Palace ships AntiCheatExpert',
    text: 'Pak mods are widely used for this game, but the anti-cheat can '
        'still flag them. Enabling mods is at your own risk.',
  );

  @override
  List<String> get settingsKeys => const [
    'game_path_sp',
    'sp_mods_folder_migrated',
    'enabled_mods_sp',
    'hidden_mods_sp',
    'notice_shown_sp_anticheat',
    'notice_shown_sp_loader_1019',
    'notice_shown_$loaderNoticeId',
  ];

  @override
  List<String> get libraryKeys => const [
    'library_path_sp',
    'mod_categories_sp',
    'favorite_mods_sp',
    'marketplace_installed_sp',
    'marketplace_installed_at_sp',
    'marketplace_updates_sp',
    'mod_profiles_sp',
  ];

  @override
  String? gameFolder(ConfigService config) {
    final path = config.gamePathOf(key);
    return path == null || path.trim().isEmpty ? null : path;
  }

  @override
  String? libraryPath(ConfigService config) => SilverPalaceModManager.resolveLibraryPath(config);

  @override
  Future<String?> loaderProblem(ConfigService config) async {
    final path = gameFolder(config);
    if (path == null) return null;
    final install = SilverPalaceDetection.validate(path);
    if (!install.valid) return null;
    final status = await EverlightInstaller(install: install).status();
    return switch (status.state) {
      EverlightState.installed => null,
      EverlightState.notInstalled => 'Everlight is not installed',
      EverlightState.missingFiles => 'Everlight has missing or changed files',
      EverlightState.unsupported => 'Everlight does not support this game version',
    };
  }

  /// Takes the Everlight loader, `ModlinqMods` and Modlinq's old `~mods`
  /// copies back out of the game. Foreign wrappers stay and are no failure.
  @override
  Future<void> removeGameChanges(ConfigService config) async {
    final gamePath = config.gamePathOf(key);
    if (gamePath == null || gamePath.isEmpty) return;
    final install = SilverPalaceDetection.validate(gamePath);
    if (!install.valid) return;
    final watch = processes ?? GameProcessWatch();
    final manager = SilverPalaceModManager.fromConfig(config, processes: watch);
    if (manager == null) throw StateError('no mod manager for $gamePath');

    final failed = <String>[];
    try {
      final _ = await EverlightInstaller(
        install: install,
        processes: watch,
      ).remove();
    } on EverlightRefusal catch (e) {
      // The game runs: leave ModlinqMods and ~mods alone too.
      throw StateError('still installed: ${e.message}');
    } on Object catch (e) {
      failed.add('Everlight loader ($e)');
    }

    final modsDir = Directory(install.pakModsPath);
    try {
      if (modsDir.existsSync()) modsDir.deleteSync(recursive: true);
    } on FileSystemException catch (e) {
      failed.add('ModlinqMods (${e.message})');
    }

    final mods = manager.listMods();
    if (mods.length > 100000) throw StateError('library too large to clean');
    failed.addAll(manager.removeLegacyCopies(mods));
    if (failed.isNotEmpty) throw StateError('still installed: ${failed.join(', ')}');
  }
}

/// Remembered once the user read why pak mods stopped loading.
const String loaderNoticeId = 'sp_loader_everlight';

/// Shown once when Silver Palace is opened.
const String loaderNoticeText =
    'Since game patch 1.0.1.9 (December 2026), Silver Palace no longer loads '
    'pak mods from ~mods. Mods only load through a loader that injects code '
    'into the game, such as Everlight (Aurora).\n\n'
    'Modlinq can install Everlight for you under Settings → Silver Palace. '
    'AntiCheatExpert can detect injected code, so using it puts your account '
    'at risk of a ban. That risk is yours.';

/// Whether opening [game] must first explain the loader requirement: only
/// for Silver Palace, and only until read once.
bool needsLoaderNotice(GameType game, ConfigService config) {
  if (game != GameType.silverPalace) return false;
  return !config.noticeShown(loaderNoticeId);
}
