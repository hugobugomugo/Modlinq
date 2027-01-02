import 'package:flutter/widgets.dart';

import '../models/game_type.dart';
import 'package:path/path.dart' as p;

import '../services/config_service.dart';
import '../services/nte_loader_service.dart';
import '../services/nte_mod_manager.dart';
import 'game_module.dart';
import 'nte/nte_settings_page.dart';

class NteModule extends GameModule {
  const NteModule();

  @override
  GameType get type => GameType.nte;

  @override
  String get shortLabel => 'NTE';

  @override
  Widget buildSettingsPage() => const NteSettingsPage();

  @override
  String get displayName => 'Neverness to Everness';

  @override
  String get sidebarName => 'Neverness';

  @override
  int get marketplaceGameId => 23012;

  @override
  int get marketplaceCharactersId => 37906;

  @override
  GameCaps get caps =>
      const GameCaps(usesPakMods: true, needsLoader: true);

  @override
  bool isConfigured(ConfigService config) =>
      (config.nteGamePath ?? '').isNotEmpty;

  @override
  List<String> get processNames => const ['NTEGlobalGame.exe', 'NTEGame.exe', 'NTETWGame.exe'];

  @override
  List<String> get settingsKeys => const [
    'game_path_nte',
    'enabled_mods_nte',
    'hidden_mods_nte',
    'anticensor_nte',
    'hide_uid_nte',
  ];

  @override
  List<String> get libraryKeys => const [
    'library_path_nte',
    'mod_categories_nte',
    'favorite_mods_nte',
    'marketplace_installed_nte',
    'marketplace_installed_at_nte',
    'marketplace_updates_nte',
    'mod_profiles_nte',
  ];

  @override
  String? gameFolder(ConfigService config) {
    final path = config.nteGamePath;
    return path == null || path.trim().isEmpty ? null : path;
  }

  @override
  String? libraryPath(ConfigService config) => NteModManager.resolveLibraryPath(config);

  @override
  Future<String?> loaderProblem(ConfigService config) async {
    final loader = NteLoaderService.fromConfig(config);
    if (loader == null || loader.status.valid) return null;
    return 'the mod loader is missing or incomplete';
  }

  /// Removes the loader, the bundled extras and every installed mod. The
  /// `.asi` mods live next to the loader, outside `~mods`, so they are named.
  @override
  Future<void> removeGameChanges(ConfigService config) async {
    final loader = NteLoaderService.fromConfig(config);
    if (loader == null) return;

    final asiNames = <String>[];
    final manager = NteModManager.fromConfig(config);
    for (final mod in manager?.listMods() ?? const []) {
      if (!mod.isAsi) continue;
      for (final file in mod.files) {
        asiNames.add(p.basename(file));
      }
    }

    final status = await loader.clean(installedAsiNames: asiNames);
    if (status.asiFound) throw StateError('NTE loader is still in place');
  }
}
