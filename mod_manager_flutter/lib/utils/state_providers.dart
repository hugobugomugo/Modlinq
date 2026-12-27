import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../games/game_icon_store.dart';
import '../models/character_info.dart';
import '../models/game_type.dart';
import '../services/api_service.dart';
import '../services/app_log.dart';
import '../services/broken_mods.dart';
import '../services/config_service.dart';
import '../services/mod_manager_service.dart';
import '../services/marketplace_installer.dart';
import '../services/marketplace_queue.dart';
import '../services/marketplace_queue_store.dart';
import '../services/update_service.dart';
import 'path_helper.dart';

export '../models/game_type.dart';

// API Service Provider
final modManagerServiceProvider = FutureProvider<ModManagerService>((ref) async {
  return await ApiService.getModManagerService();
});

/// The config store settings widgets read and write. Tests override it with
/// one on a temp folder, so a widget test never touches the real profile.
final configServiceProvider = FutureProvider<ConfigService>((ref) => ApiService.getConfigService());

/// The icons the user set for games. Tests override it with a temp folder too.
final gameIconStoreProvider = Provider<GameIconStore>(
  (ref) => GameIconStore(p.join(PathHelper.getAppDataPath(), 'game_icons')),
);

/// The General "persist settings across skin swaps" switch, shared so a
/// change there reaches every game page that is already open.
class PersistModSettingsNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    final config = await ref.watch(configServiceProvider.future);
    if (!ref.mounted) throw StateError('persist setting is gone');
    return config.persistModSettings;
  }

  /// Writes [value]. The state only changes when the write succeeded.
  Future<bool> set(bool value) async {
    final config = await ref.read(configServiceProvider.future);
    if (!ref.mounted) return false;
    if (!await config.setPersistModSettings(value)) {
      AppLog.warn('Could not save persist_mod_settings', details: '$value');
      return false;
    }
    if (ref.mounted) state = AsyncData(value);
    return true;
  }
}

final persistModSettingsProvider = AsyncNotifierProvider<PersistModSettingsNotifier, bool>(
  PersistModSettingsNotifier.new,
);

class _DoubleNotifier extends Notifier<double> {
  final double _initial;
  _DoubleNotifier(this._initial);
  @override
  double build() => _initial;

  void setValue(double value) => state = value;
}

class _IntNotifier extends Notifier<int> {
  final int _initial;
  _IntNotifier(this._initial);
  @override
  int build() => _initial;

  void setValue(int value) => state = value;
}

class _BoolNotifier extends Notifier<bool> {
  final bool _initial;
  _BoolNotifier(this._initial);
  @override
  bool build() => _initial;

  void setValue(bool value) => state = value;
}

class _StringNotifier extends Notifier<String> {
  final String _initial;
  _StringNotifier(this._initial);
  @override
  String build() => _initial;

  void setValue(String value) => state = value;
}

class _CharactersNotifier extends Notifier<List<CharacterInfo>> {
  @override
  List<CharacterInfo> build() => [];

  void setValue(List<CharacterInfo> value) => state = value;
}

class _ModsNotifier extends Notifier<List<ModInfo>> {
  @override
  List<ModInfo> build() => [];

  void setValue(List<ModInfo> value) => state = value;
}

class _LocaleNotifier extends Notifier<Locale> {
  @override
  Locale build() => const Locale('en');

  void setValue(Locale value) => state = value;
}

enum ActivationMode { single, multi }

class _ActivationModeNotifier extends Notifier<ActivationMode> {
  @override
  ActivationMode build() => ActivationMode.single;

  void setValue(ActivationMode value) => state = value;
}

// Zoom scale provider
final zoomScaleProvider = NotifierProvider<_DoubleNotifier, double>(
  () => _DoubleNotifier(1.0),
);

// Tab index provider
final tabIndexProvider = NotifierProvider<_IntNotifier, int>(
  () => _IntNotifier(0),
);

// Characters list
final charactersProvider = NotifierProvider<_CharactersNotifier, List<CharacterInfo>>(
  _CharactersNotifier.new,
);

// Selected character index
final selectedCharacterIndexProvider = NotifierProvider<_IntNotifier, int>(
  () => _IntNotifier(0),
);

// Current mods list (all mods)
final modsProvider = NotifierProvider<_ModsNotifier, List<ModInfo>>(
  _ModsNotifier.new,
);

// Search query provider
final searchQueryProvider = NotifierProvider<_StringNotifier, String>(
  () => _StringNotifier(''),
);

// Filtered characters based on search - optimized with select
final filteredCharactersProvider = Provider<List<CharacterInfo>>((ref) {
  final characters = ref.watch(charactersProvider);
  final query = ref.watch(searchQueryProvider);

  if (query.isEmpty) {
    return characters;
  }

  final lowerQuery = query.toLowerCase();
  return characters.where((character) {
    return character.name.toLowerCase().contains(lowerQuery) ||
        character.id.toLowerCase().contains(lowerQuery);
  }).toList();
});

// Skins for selected character - optimized
final currentCharacterSkinsProvider = Provider<List<ModInfo>>((ref) {
  final characters = ref.watch(charactersProvider);
  final selectedIndex = ref.watch(selectedCharacterIndexProvider);

  if (characters.isEmpty || selectedIndex < 0 || selectedIndex >= characters.length) {
    return const [];
  }

  return characters[selectedIndex].skins;
});

// Theme mode provider (dark/light)
final isDarkModeProvider = NotifierProvider<_BoolNotifier, bool>(
  () => _BoolNotifier(true),
);

// Settings providers
final modsPathProvider = NotifierProvider<_StringNotifier, String>(
  () => _StringNotifier(''),
);
final autoRefreshProvider = NotifierProvider<_BoolNotifier, bool>(
  () => _BoolNotifier(false),
);

// View mode: grid or carousel
final isGridViewProvider = NotifierProvider<_BoolNotifier, bool>(
  () => _BoolNotifier(true),
);

// Locale provider for localization
final localeProvider = NotifierProvider<_LocaleNotifier, Locale>(
  _LocaleNotifier.new,
);

// Activation mode: single or multi
final activationModeProvider = NotifierProvider<_ActivationModeNotifier, ActivationMode>(
  _ActivationModeNotifier.new,
);

// Sidebar collapsed state
final sidebarCollapsedProvider = NotifierProvider<_BoolNotifier, bool>(
  () => _BoolNotifier(false),
);

// Auto F10 reload toggle (green = enabled, red = disabled)
final autoF10ReloadProvider = NotifierProvider<_BoolNotifier, bool>(
  () => _BoolNotifier(false),
);

// "all mods off" kill switch - stores which mods were active before disabling
class _StringListNotifier extends Notifier<List<String>> {
  @override
  List<String> build() => [];

  void setValue(List<String> value) => state = value;
}

final allModsDisabledProvider = NotifierProvider<_BoolNotifier, bool>(
  () => _BoolNotifier(false),
);

final savedActiveModsProvider = NotifierProvider<_StringListNotifier, List<String>>(
  _StringListNotifier.new,
);

class _GameTypeNotifier extends Notifier<GameType> {
  @override
  GameType build() => GameType.zzz;

  void setValue(GameType value) => state = value;
}

final selectedGameProvider = NotifierProvider<_GameTypeNotifier, GameType>(
  _GameTypeNotifier.new,
);


/// Result of the last update check, set on startup and whenever the user
/// checks by hand. Null means "not checked yet in this session".
class _UpdateCheckNotifier extends Notifier<UpdateCheckResult?> {
  @override
  UpdateCheckResult? build() => null;

  void setValue(UpdateCheckResult? value) => state = value;
}

final updateCheckProvider =
    NotifierProvider<_UpdateCheckNotifier, UpdateCheckResult?>(
  _UpdateCheckNotifier.new,
);

/// Broken marketplace mods of the selected game, null for pak games.
///
/// Dropped once nothing watches it, so each visit to the maintenance page
/// looks at the library again.
final brokenModsProvider = FutureProvider.autoDispose<BrokenModScan?>((
  ref,
) async {
  final game = ref.watch(selectedGameProvider);
  if (game.usesPakMods) return null;
  final config = await ref.watch(configServiceProvider.future);
  return BrokenMods.scanGame(config, game.key);
});

/// App-wide install queue.
///
/// It lives in the provider scope rather than in the marketplace screen:
/// leaving the tab disposes that screen, and a download must not die because
/// the user went to look at their mods while it ran.
final marketplaceQueueProvider = Provider<MarketplaceQueue>((ref) {
  final installer = MarketplaceInstaller();
  final queue = MarketplaceQueue(worker: installer.install);

  // Keep the outstanding jobs on disk so closing the app mid-download leaves
  // something to offer on the next start. Progress ticks fire this listener
  // many times a second, so only a change in *which* jobs are outstanding is
  // worth a write.
  var signature = '';
  queue.addListener(() async {
    final pending = queue.pending;
    final next = MarketplaceQueueStore.signatureOf(pending);
    if (next == signature) return;

    signature = next;
    final config = await ApiService.getConfigService();
    await MarketplaceQueueStore(config).write(pending);
  });

  ref.onDispose(queue.dispose);
  return queue;
});
