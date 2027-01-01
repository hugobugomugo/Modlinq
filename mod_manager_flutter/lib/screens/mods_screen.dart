import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as path;
import 'package:desktop_drop/desktop_drop.dart';
import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../packs/packs_provider.dart';
import '../core/constants.dart';
import '../models/character_info.dart';
import '../models/keybind_info.dart';
import '../services/api_service.dart';
import '../services/app_log.dart';
import '../services/archive_formats.dart';
import '../services/archive_service.dart';
import '../services/character_lookup.dart';
import '../services/broken_mods.dart';
import '../utils/state_providers.dart';
import '../utils/bulk_mods_provider.dart';
import '../utils/cancellation_token.dart';
import '../utils/cover_ratios.dart';
import '../utils/path_helper.dart';
import '../utils/reload_queue.dart';
import '../l10n/app_localizations.dart';
import 'components/mode_toggle_widget.dart';
import 'components/nte_setup_panel.dart';
import '../utils/mod_categories.dart';
import '../utils/mod_conflicts.dart';
import '../utils/mod_filter.dart';
import '../utils/mod_updates_provider.dart';
import '../utils/name_list.dart';
import '../utils/shown_mods_provider.dart';
import '../utils/game_roster.dart';
import '../services/config_service.dart';
import '../services/ini_parser_service.dart';
import '../services/marketplace_queue.dart';
import '../services/mod_profiles.dart';
import '../services/mod_updates.dart';
import '../games/deadlock/deadlock_manager.dart';
import '../games/game_module.dart';
import '../games/game_registry.dart';
import '../integrity/integrity_provider.dart';
import '../games/silver_palace/silver_palace_manager.dart';
import '../games/silver_palace/silver_palace_module.dart';
import '../services/nte_mod_manager.dart';
import '../services/nte_mods_adapter.dart';
import '../services/serial_section.dart';
import '../theme/hud_widgets.dart';
import 'components/add_mod_tile.dart';
import 'components/bulk_bar.dart';
import 'components/character_strip.dart';
import 'components/conflict_banner.dart';
import 'components/marketplace_dialogs.dart';
import 'components/mod_dialogs.dart';
import 'components/mod_filter_bar.dart';
import 'components/mod_grid.dart';
import 'components/mod_notes_dialog.dart';
import 'components/mod_tile.dart';
import 'components/mods_header.dart';
import 'components/profile_menu.dart';
import 'components/update_badge.dart';

class ModsScreen extends ConsumerStatefulWidget {
  const ModsScreen({super.key});

  @override
  ConsumerState<ModsScreen> createState() => _ModsScreenState();
}

class _ModsScreenState extends ConsumerState<ModsScreen> {
  AppLocalizations get loc => context.loc;
  bool isLoading = false;
  String? errorMessage;
  Map<String, String> modCharacterTags = {}; // modId -> characterId
  Set<String> favoriteMods = {};
  ConfigService? _cachedConfigService;

  // Prevent multiple simultaneous operations
  bool _isOperationInProgress = false;
  final SerialSection _paksToggle = SerialSection();

  // Serialises mod loads so a game switch during a slow load is deferred
  // rather than dropped.
  final ReloadQueue _modReloads = ReloadQueue();

  // Cache for preventing unnecessary rebuilds
  List<CharacterInfo>? _lastCharactersState;

  // Drag & drop state
  bool _isDragging = false;

  // Whether a 7-Zip binary was found; gates the rar and 7z formats.
  bool _externalToolAvailable = false;

  // Proportions of the covers, for tiles in thumbnail size.
  final CoverRatios _coverRatios = CoverRatios();

  final FocusNode _focusNode = FocusNode();

  /// The search outlives a visit to another tab, so the field takes it over.
  late final TextEditingController _search;

  /// Resolved while the widget is mounted: the listener has to come off in
  /// dispose(), where `ref` is unusable.
  late final MarketplaceQueue _queue;

  /// Installs that were through when the screen last looked.
  Set<MarketplaceJob> _finishedJobs = const {};

  /// Updates that finished while others were still waiting: null for done,
  /// else the reason.
  final Map<String, String?> _updated = {};

  bool _checkingUpdates = false;

  /// Library names of the ticked mods, the one ticked last at the end.
  final Set<String> _ticked = {};

  @override
  void initState() {
    super.initState();
    _search = TextEditingController(text: ref.read(searchQueryProvider));
    HardwareKeyboard.instance.addHandler(_onSelectAll);
    _queue = ref.read(marketplaceQueueProvider);
    _finishedJobs = _jobsDone();
    _queue.addListener(_onQueueChanged);
    unawaited(_loadTagsThenNotice());
    unawaited(_probeExternalTool());
    unawaited(loadMods());
    unawaited(ref.read(modUpdatesProvider.notifier).check());
  }

  /// The notice needs the config [_loadTags] caches, so it waits for it.
  Future<void> _loadTagsThenNotice() async {
    await _loadTags();
    if (!mounted) return;
    await _showLoaderNotice(ref.read(selectedGameProvider));
  }

  /// Checks once whether 7-Zip is installed, so rar and 7z are only ever
  /// offered on machines that can actually open them.
  Future<void> _probeExternalTool() async {
    final available = await ArchiveService.isExternalToolAvailable();
    if (!mounted) return;
    setState(() => _externalToolAvailable = available);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onSelectAll);
    _queue.removeListener(_onQueueChanged);
    _focusNode.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadTags() async {
    final configService = await ApiService.getConfigService();
    if (!mounted) return;
    setState(() {
      _cachedConfigService = configService;
      modCharacterTags = configService.modCharacterTags;
    });
  }

  Future<void> _saveTag(String modId, String characterId) async {
    // For NTE the strip holds categories, so dropping a mod regroups it.
    if (ref.read(selectedGameProvider).usesPakMods) {
      final adapter = _nteAdapter;
      if (adapter == null) return;

      final mods = ref.read(modsProvider);
      final mod = mods.where((m) => m.id == modId).firstOrNull;
      if (mod == null) return;

      final result = await adapter.setCategory(mod, characterId);
      if (result.locked.isNotEmpty) {
        _showSnack(loc.t('nte.mods.locked'), isError: true);
      }
      await _loadNteMods(showLoading: false);
      return;
    }

    final configService = await ApiService.getConfigService();
    await configService.setModCharacterTag(modId, characterId);
    setState(() {
      modCharacterTags[modId] = characterId;
    });

    await loadMods(showLoading: false);
  }

  /// Cards for mods that are not tied to one character.
  ///
  /// Misc is always offered so there is a drop target for game-wide mods such
  /// as RabbitFX; unknown only appears once auto-tagging has left something in
  /// it.
  List<CharacterInfo> _buildSpecialCategories(
    Map<String, List<ModInfo>> modsByCategory,
  ) {
    final unknownMods = modsByCategory[ModCategories.unknown] ?? const [];

    return [
      CharacterInfo(
        id: ModCategories.misc,
        name: loc.t('mods.categories.misc'),
        skins: modsByCategory[ModCategories.misc] ?? const [],
      ),
      if (unknownMods.isNotEmpty)
        CharacterInfo(
          id: ModCategories.unknown,
          name: loc.t('mods.categories.unknown'),
          skins: unknownMods,
        ),
    ];
  }

  /// Mods the user hid for the selected game. Hiding is display-only: the
  /// files in the game folder are left exactly as they are.
  Set<String> _hiddenMods = const {};

  /// Drops hidden mods before anything reaches the grid, so every count,
  /// filter and character bucket agrees with what is on screen.
  List<ModInfo> _withoutHidden(List<ModInfo> mods) {
    if (_hiddenMods.isEmpty) return mods;

    return mods.where((mod) => !_hiddenMods.contains(mod.id)).toList();
  }

  Future<void> _loadHiddenMods() async {
    final config = await ApiService.getConfigService();
    final hidden = config
        .hiddenMods(ref.read(selectedGameProvider).key)
        .toSet();
    if (!mounted) return;

    setState(() => _hiddenMods = hidden);
  }

  /// Adapter for the selected copy-based game, or null when its folder has
  /// not been located yet.
  ///
  /// NTE, Deadlock and Silver Palace share this screen: all copy files into
  /// the game and group mods by category, only the installer differs.
  NteModsAdapter? get _nteAdapter {
    final config = _cachedConfigService;
    if (config == null) return null;

    final FileModManager? manager = switch (ref.read(selectedGameProvider)) {
      GameType.nte => NteModManager.fromConfig(
        config,
        // Unknown until the start-up check is done, so wait for it.
        loaderFilesReady:
            ref.read(packsProvider).statuses['nte']?.usable ?? false,
      ),
      GameType.deadlock => DeadlockModManager.fromConfig(config),
      GameType.silverPalace => SilverPalaceModManager.fromConfig(config),
      _ => null,
    };

    return manager == null ? null : NteModsAdapter(manager);
  }

  /// Loads the NTE library into the same providers the mod grid reads.
  Future<void> _loadNteMods({bool showLoading = true}) async {
    final startedAt = DateTime.now();
    setState(() {
      if (showLoading) isLoading = true;
      errorMessage = null;
    });

    _cachedConfigService = await ApiService.getConfigService();
    final adapter = _nteAdapter;

    if (adapter == null) {
      ref.read(charactersProvider.notifier).setValue([]);
      ref.read(modsProvider.notifier).setValue([]);
      if (mounted) setState(() => isLoading = false);
      return;
    }

    adapter.manager.library.ensureExists();

    // Reapply intent so a mod the game had locked earlier is retried.
    final sync = await adapter.manager.syncWithIntent();
    unawaited(_noticeDifferingMods());

    await _loadHiddenMods();
    final mods = _withoutHidden(adapter.listMods());
    final characters = <CharacterInfo>[];

    final favorites = mods.where((mod) => mod.isFavorite).toList();
    if (favorites.isNotEmpty) {
      characters.add(
        CharacterInfo(
          id: 'favorites',
          name: loc.t('mods.favorites'),
          skins: favorites,
        ),
      );
    }

    if (mods.isNotEmpty) {
      characters.add(
        CharacterInfo(id: 'all', name: loc.t('mods.all'), skins: mods),
      );
    }

    characters.addAll(adapter.buildCategories(mods));
    characters.addAll(_buildSpecialCategories(adapter.specialBuckets(mods)));

    if (!mounted) return;

    // Same as the other games: a switch made mid-load has queued its own
    // reload, so these results are already stale.
    if (_modReloads.isSuperseded) return;

    final selectedId = _selectedCharacterId;
    ref.read(charactersProvider.notifier).setValue(characters);
    ref.read(modsProvider.notifier).setValue(mods);
    _selectCharacter(selectedId, characters);

    AppLog.info(
      'Loaded ${mods.length} mods for ${ref.read(selectedGameProvider).key} '
      'in ${DateTime.now().difference(startedAt).inMilliseconds} ms',
      details: '${_hiddenMods.length} hidden, ${characters.length} groups',
    );

    setState(() {
      _lastCharactersState = List.from(characters);
      favoriteMods = mods.where((m) => m.isFavorite).map((m) => m.id).toSet();
      isLoading = false;
    });

    if (sync.locked.isNotEmpty) {
      _showSnack(loc.t('nte.mods.locked'), isError: true);
    }

    if (sync.errors.isNotEmpty) {
      _showSnack(sync.errors.values.first, isError: true);
    }

    // A game patch takes the loader with it and leaves the mods in place, so
    // the user sees a vanilla game while this app still says "enabled". Worth
    // saying out loud once it has been put back.
    // The loader is mapped at game start, so a repair done now is inert until
    // the next launch. Saying only "restored" would send the user straight
    // back into a vanilla game.
    if (sync.loaderRepaired) {
      _showSnack(
        sync.gameRunning
            ? 'Mod loader was missing and was restored. Restart the game for '
                  'mods to load.'
            : 'Mod loader was missing after a game update and was restored',
      );
    } else if (sync.gameRunning && sync.applied.isNotEmpty) {
      _showSnack(
        'Mods changed while the game is running. Restart the game '
        'for them to load.',
      );
    }
  }

  /// Says once per game and app run that game files are not what the library
  /// has, and where the full check is.
  Future<void> _noticeDifferingMods() async {
    final module = GameRegistry.of(ref.read(selectedGameProvider));
    final n = await ref.read(integrityProvider.notifier).quickCheck(module);
    if (n == 0) return;
    _showSnack(
      '$n installed mod${n == 1 ? '' : 's'} of ${module.displayName} '
      '${n == 1 ? 'differs' : 'differ'} from your library. '
      'Settings > Maintenance > Check files',
    );
  }

  /// XXMI games the broken mod notice already ran for in this app run.
  static final Set<String> _brokenNoticeGames = {};

  /// Says once per game and app run that the old archive import left mods
  /// without their ini, and where the repair is.
  Future<void> _noticeBrokenMods(String gameKey) async {
    if (!ConfigService.xxmiGames.contains(gameKey)) return;
    if (_brokenNoticeGames.length > ConfigService.xxmiGames.length) {
      throw StateError('broken mod notice ran for unknown games');
    }
    if (!_brokenNoticeGames.add(gameKey)) return;

    try {
      final config = await ApiService.getConfigService();
      final found = await BrokenMods.scanGame(config, gameKey);
      final n = found.mods.length;
      if (n == 0) return;
      if (!mounted || ref.read(selectedGameProvider).key != gameKey) {
        _brokenNoticeGames.remove(gameKey);
        return;
      }
      _showSnack(
        '$n mod${n == 1 ? ' was' : 's were'} imported incomplete. '
        'Settings > Maintenance > Reinstall broken mods',
      );
    } catch (e) {
      AppLog.warn('Broken mod check for $gameKey failed: $e');
    }
  }

  void _showSnack(
    String message, {
    bool isError = false,
    Duration duration = const Duration(seconds: 4),
  }) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      hudSnackBar(context, message, failed: isError, duration: duration),
    );
  }

  /// Reloads the grid for the currently selected game.
  ///
  /// Requests that arrive while a load is running are deferred and replayed,
  /// so switching game mid-load lands on the game the user picked.
  Future<void> loadMods({bool showLoading = true}) => _modReloads.run(
    (cancelled) =>
        _loadModsOnce(showLoading: showLoading, cancelled: cancelled),
  );

  /// Files the mods that have no character yet under theirs.
  Future<void> _fillTags(GameType game, List<String> names) async {
    final config = await ApiService.getConfigService();
    if (!mounted) return;
    final found = await ref.read(characterLookupProvider).fill(config, game, names);
    if (found.isEmpty || !mounted) return;
    AppLog.info('Found the character of ${found.length} ${game.key} mods');
    if (ref.read(selectedGameProvider) != game) return;
    await _loadTags();
    await loadMods(showLoading: false);
  }

  Future<void> _loadModsOnce({
    bool showLoading = true,
    CancellationToken? cancelled,
  }) async {
    final startedAt = DateTime.now();
    final game = ref.read(selectedGameProvider);
    AppLog.debug('Loading mods for ${game.key}');

    // Scanning a large library is the most likely thing to block the UI, so
    // the duration is logged even when nothing goes wrong.
    // NTE stores mods as pak/asi files, so it loads through its own backend.
    if (ref.read(selectedGameProvider).usesPakMods) {
      await _loadNteMods(showLoading: showLoading);
      return;
    }

    setState(() {
      if (showLoading) {
        isLoading = true;
      }
      errorMessage = null;
    });

    try {
      final loadedMods = await ApiService.getMods(cancelled: cancelled);
      await _loadHiddenMods();
      final configService = await ApiService.getConfigService();
      if (CancellationToken.isCancelledOrNull(cancelled)) return;
      final favoriteSet = configService.favoriteMods.toSet();
      final currentGame = ref.read(selectedGameProvider);
      final roster = GameRoster.of(currentGame);
      final gameCharacters = roster.characterIds;
      final gameStr = currentGame.key;

      final Map<String, List<ModInfo>> characterMods = {};
      final List<ModInfo> allMods = [];

      for (var oldMod in loadedMods) {
        if (_hiddenMods.contains(oldMod.id)) continue;

        String charId = modCharacterTags[oldMod.id] ?? 'unknown';

        if (charId == 'unknown') {
          charId = roster.idInModName(oldMod.id) ?? roster.idInModName(oldMod.name) ?? charId;
        }

        final mod = ModInfo(
          id: oldMod.id,
          name: oldMod.name,
          characterId: charId,
          isActive: oldMod.isActive,
          imagePath: oldMod.imagePath,
          isFavorite: favoriteSet.contains(oldMod.id),
        );

        allMods.add(mod);

        if (!characterMods.containsKey(charId)) {
          characterMods[charId] = [];
        }
        characterMods[charId]!.add(mod);
      }

      setState(() {
        modCharacterTags = configService.modCharacterTags;
        favoriteMods = favoriteSet;
      });

      var characters = <CharacterInfo>[];

      final favoritesList = allMods.where((mod) => mod.isFavorite).toList();
      if (favoritesList.isNotEmpty) {
        characters.add(
          CharacterInfo(
            id: 'favorites',
            name: loc.t('mods.favorites'),
            iconPath: null,
            skins: favoritesList,
          ),
        );
      }

      if (allMods.isNotEmpty) {
        characters.add(
          CharacterInfo(
            id: 'all',
            name: loc.t('mods.all'),
            iconPath: null,
            skins: allMods,
          ),
        );
      }

      characters.addAll(
        gameCharacters
            .map(
              (charId) => CharacterInfo(
                id: charId,
                name: roster.displayNameOf(charId),
                iconPath: roster.iconPathFor(charId),
                skins: characterMods[charId] ?? [],
              ),
            )
            .where((char) => char.skins.isNotEmpty)
            .toList(),
      );

      characters.addAll(_buildSpecialCategories(characterMods));

      try {
        final modManagerService = await ApiService.getModManagerService();
        characters = await modManagerService.enrichCharactersWithKeybinds(
          characters,
        );
      } catch (e) {
        AppLog.error('Failed to load keybinds: $e');
      }

      final selectedId = _selectedCharacterId;

      // A switch made mid-load already queued its own reload, so publishing
      // these results now would only flash the old game's mods on screen.
      if (_modReloads.isSuperseded) return;
      unawaited(_fillTags(currentGame, [for (final mod in allMods) mod.id]));

      // Only update state if it actually changed to prevent unnecessary rebuilds
      if (_charactersActuallyChanged(characters)) {
        _lastCharactersState = List.from(characters);
        ref.read(charactersProvider.notifier).setValue(characters);
      }

      AppLog.info(
        'Loaded ${allMods.length} mods for $gameStr in '
        '${DateTime.now().difference(startedAt).inMilliseconds} ms',
        details: '${_hiddenMods.length} hidden, ${characters.length} groups',
      );
      unawaited(_noticeBrokenMods(gameStr));

      _selectCharacter(selectedId, characters);

      if (showLoading) {
        setState(() => isLoading = false);
      } else if (mounted) {
        setState(() {});
      }
    } catch (e) {
      setState(() {
        errorMessage = e.toString();
        isLoading = false;
      });
    }
  }

  /// Id of the picked character. Null without mods: what is picked then is
  /// only the first entry of an empty list, not the user's choice.
  String? get _selectedCharacterId => ref.read(loadedModsProvider).isEmpty
      ? null
      : ref
            .read(charactersProvider)
            .elementAtOrNull(ref.read(selectedCharacterIndexProvider))
            ?.id;

  /// Keeps the character [id] picked in the new list [characters]: a favorite
  /// or a first mod of somebody puts entries in front of it. All mods when
  /// there is no such character, as at the start.
  void _selectCharacter(String? id, List<CharacterInfo> characters) {
    var index = characters.indexWhere((character) => character.id == id);
    if (index < 0) index = characters.indexWhere((it) => it.id == 'all');
    ref
        .read(selectedCharacterIndexProvider.notifier)
        .setValue(index < 0 ? 0 : index);
  }

  Future<void> toggleMod(ModInfo mod) async {
    // Prevent multiple simultaneous operations
    if (_isOperationInProgress) return;

    final game = ref.read(selectedGameProvider);
    if (game.usesPakMods) {
      await _toggleNteMod(mod);
      return;
    }
    if (!await _acceptAntiCheatRisk(game, !mod.isActive)) return;
    if (_isOperationInProgress) return;

    _isOperationInProgress = true;

    try {
      final wasActive = mod.isActive;
      final single = ref.read(activationModeProvider) == ActivationMode.single;

      // If activating a mod in single mode, deactivate other active mods for this character
      if (!wasActive && single) {
        await _deactivateOtherModsForCharacter(
          mod.characterId,
          excludeModId: mod.id,
        );
      }

      await ApiService.toggleMod(mod.id, currentlyActive: wasActive);

      if (mounted) {
        final updatedCharacters = _charactersWithToggled(
          ref.read(charactersProvider),
          mod,
          activate: !wasActive,
          single: single,
        );
        ref.read(charactersProvider.notifier).setValue(updatedCharacters);
        _lastCharactersState = List.from(updatedCharacters);

        _showSnack(
          wasActive
              ? loc.t('mods.snackbar.deactivated')
              : loc.t('mods.snackbar.activated'),
          duration: AppConstants.snackBarDuration,
        );
      }
    } catch (e) {
      _showGenericError(e);
    } finally {
      _isOperationInProgress = false;
    }
  }

  Future<void> _toggleNteMod(ModInfo mod) async {
    final adapter = _nteAdapter;
    if (adapter == null) return;
    if (!await _acceptAntiCheatRisk(adapter.gameType, !mod.isActive)) return;

    // A click during a copy waits instead of getting lost, and then sees what
    // the one before it switched.
    await _paksToggle.enter();
    try {
      if (!mounted) return;
      // Single mode is a library rule, not a 3DMigoto one: pak games used to
      // ignore it because this branch returns before the shared handling.
      final result = await adapter.toggle(
        mod,
        exclusive: ref.read(activationModeProvider) == ActivationMode.single,
      );
      if (!mounted) return;
      if (result.locked.isNotEmpty) {
        _showSnack(loc.t('nte.mods.locked'), isError: true);
      }
      for (final error in result.errors.values) {
        _showSnack(error, isError: true);
      }
      await _loadNteMods(showLoading: false);
    } finally {
      _paksToggle.leave();
    }
  }

  /// The roster after [mod] was switched; in single mode activating it also
  /// switches off whatever else was on for the same character.
  List<CharacterInfo> _charactersWithToggled(
    List<CharacterInfo> characters,
    ModInfo mod, {
    required bool activate,
    required bool single,
  }) {
    final clearOthers = activate && single;
    return [
      for (final char in characters)
        char.copyWith(
          skins: [
            for (final skin in char.skins)
              if (skin.id == mod.id)
                skin.copyWith(isActive: activate)
              else if (clearOthers &&
                  skin.isActive &&
                  skin.characterId == mod.characterId)
                skin.copyWith(isActive: false)
              else
                skin,
          ],
        ),
    ];
  }

  void _showGenericError(Object e) {
    if (!mounted) return;
    _showSnack(
      loc.t(
        'mods.errors.generic',
        params: {'message': e is StateError ? e.message : e.toString()},
      ),
      isError: true,
    );
  }

  Future<void> _reloadMods() async {
    if (_isOperationInProgress) return;

    setState(() {
      _isOperationInProgress = true;
    });

    try {
      final modManagerService = await ref.read(
        modManagerServiceProvider.future,
      );
      final success = await modManagerService.reloadMods();

      if (mounted) {
        _showSnack(
          success
              ? loc.t('mods.snackbar.reload_success')
              : loc.t('mods.snackbar.reload_failure'),
          isError: !success,
          duration: const Duration(seconds: 2),
        );
      }
    } catch (e) {
      _showGenericError(e);
    } finally {
      if (mounted) {
        setState(() {
          _isOperationInProgress = false;
        });
      } else {
        _isOperationInProgress = false;
      }
    }
  }

  Future<void> _toggleFavorite(ModInfo mod) async {
    if (ref.read(selectedGameProvider).usesPakMods) {
      final adapter = _nteAdapter;
      if (adapter == null) return;

      await adapter.toggleFavorite(mod);
      await _loadNteMods(showLoading: false);
      return;
    }

    try {
      final configService = await ApiService.getConfigService();
      final isFavorite = favoriteMods.contains(mod.id);

      if (isFavorite) {
        await configService.removeFavoriteMod(mod.id);
      } else {
        await configService.addFavoriteMod(mod.id);
      }

      if (mounted) {
        setState(() {
          final updatedFavorites = Set<String>.from(favoriteMods);
          if (isFavorite) {
            updatedFavorites.remove(mod.id);
          } else {
            updatedFavorites.add(mod.id);
          }
          favoriteMods = updatedFavorites;
        });

        _showSnack(
          isFavorite
              ? loc.t('mods.snackbar.favorites_removed')
              : loc.t('mods.snackbar.favorites_added'),
          duration: const Duration(seconds: 1),
        );
      }

      await loadMods(showLoading: false);
    } catch (e) {
      _showGenericError(e);
    }
  }

  Future<void> _refreshModsList() async {
    if (_modReloads.isRunning) return;
    await loadMods(showLoading: false);
    if (!mounted || errorMessage != null) return;
    _showSnack(
      loc.t('mods.snackbar.list_refreshed'),
      duration: const Duration(seconds: 1),
    );
  }

  /// The mod profiles of [game], null while the settings load or when what is
  /// stored cannot be read.
  ModProfiles? _profilesOf(GameType game) {
    final config = _cachedConfigService;
    if (config == null) return null;
    try {
      return ModProfiles.fromJson(config.modProfilesOf(game.key));
    } catch (e) {
      AppLog.error('Unreadable mod profiles for ${game.key}', error: e);
      return null;
    }
  }

  Future<void> _onProfileChoice(ProfileChoice choice) async {
    final game = ref.read(selectedGameProvider);
    final profiles = _profilesOf(game);
    if (profiles == null || _isOperationInProgress) return;

    switch (choice.action) {
      case ProfileAction.select:
        if (choice.name == profiles.current && !profiles.switching) return;
        await _switchProfile(game, profiles, choice.name);
      case ProfileAction.create:
        final name = await showDialog<String>(
          context: context,
          builder: (context) => NewProfileDialog(profiles: profiles),
        );
        if (name == null || !mounted) return;
        await _switchProfile(game, profiles.withNew(name), name);
      case ProfileAction.delete:
        await _deleteProfile(game, profiles);
    }
  }

  Future<void> _deleteProfile(GameType game, ModProfiles profiles) async {
    final name = profiles.current;
    final next = profiles.names.where((other) => other != name).firstOrNull;
    if (next == null) return;

    final confirmed = await askUser(
      context,
      title: loc.t('mods.profiles.delete', params: {'name': name}),
      text: loc.t('mods.profiles.delete_text', params: {'next': next}),
      cancel: loc.t('mods.dialog.cancel'),
      action: loc.t('mods.profiles.delete_button'),
      danger: true,
    );
    if (!confirmed || !mounted) return;

    final switched = await _switchProfile(game, profiles, next);
    if (switched == null) return;
    final config = await ApiService.getConfigService();
    final left = switched.without(name).toJson();
    if (!await config.setModProfilesOf(game.key, left)) {
      _showSnack(loc.t('mods.profiles.not_saved'), isError: true);
    }
    if (mounted) setState(() {});
  }

  /// Puts the mods of profile [name] on and all others off. Null when that
  /// was refused or failed.
  Future<ModProfiles?> _switchProfile(
    GameType game,
    ModProfiles from,
    String name,
  ) async {
    final turnsModsOn = from.selections[name]?.isNotEmpty ?? false;
    if (!await _acceptAntiCheatRisk(game, turnsModsOn)) return null;
    if (!mounted || _isOperationInProgress) return null;

    final busy = _startBusy(
      loc.t('mods.profiles.switching', params: {'name': name}),
    );
    try {
      final result = await ref.read(bulkModsProvider).switchProfile(from, name);
      _reportProfileSwitch(game, result);
      if (result.refused.isNotEmpty) return null;
      // The profile that was left has taken over what "Disable all" put aside.
      ref.read(savedActiveModsProvider.notifier).setValue(const []);
      return result.profiles;
    } catch (e, stack) {
      AppLog.error('Profile switch failed', error: e, stack: stack);
      _showGenericError(e);
      return null;
    } finally {
      await _endBusy(busy);
    }
  }

  void _reportProfileSwitch(GameType game, ProfileSwitch result) {
    if (!mounted) return;
    final refused = _refusalLines(game, result.refused);
    final failed = result.failed;
    final missing = result.missing;
    _showSnack(
      refused.isNotEmpty
          ? refused.join('\n')
          : [
              loc.t(
                'mods.profiles.switched',
                params: {'name': result.profiles.current},
              ),
              if (failed.isNotEmpty)
                loc.t('mods.profiles.failed', params: {'mods': inWords(failed)}),
              if (missing.isNotEmpty)
                loc.t(
                  'mods.profiles.missing',
                  params: {'mods': inWords(missing)},
                ),
              if (!game.usesPakMods && !result.reloaded)
                loc.t('mods.profiles.press_f10'),
            ].join('\n'),
      isError: refused.isNotEmpty || failed.isNotEmpty,
      duration: Duration(
        seconds: [...refused, ...failed, ...missing].isEmpty ? 4 : 10,
      ),
    );
  }

  /// Takes every mod out of the game and remembers which ones were on, or
  /// puts those back.
  Future<void> _toggleAllMods() async {
    final game = ref.read(selectedGameProvider);
    final mods = ref.read(loadedModsProvider);
    final paused = ref.read(savedActiveModsProvider);
    if (paused.isEmpty) {
      final result = await _changeMods(BulkAction.disable, [
        for (final mod in mods)
          if (mod.isActive) mod.id,
      ]);
      if (result == null || !mounted) return;
      ref.read(savedActiveModsProvider.notifier).setValue(result.done);
      return;
    }

    if (!await _acceptAntiCheatRisk(game, true)) return;
    final back = [
      for (final mod in mods)
        if (paused.contains(mod.id)) mod.id,
    ];
    final result = await _changeMods(BulkAction.enable, back);
    if (!mounted || (back.isNotEmpty && result == null)) return;
    if (result != null && result.refused.isNotEmpty) return;
    ref.read(savedActiveModsProvider.notifier).setValue(const []);
  }

  /// What the header offers, left to right. The F10 reload drives 3DMigoto
  /// through the ZZZ launcher, so only that game has it.
  List<Widget> _buildActions(GameType game) {
    final profiles = _profilesOf(game);
    final reloadsByKey = game == GameType.zzz;
    return [
      if (profiles != null)
        ProfileMenuButton(profiles: profiles, onChoice: _onProfileChoice),
      Tooltip(
        message: loc.t('mods.add.tooltip'),
        child: Builder(
          builder: (button) => FilledButton(
            onPressed: () => unawaited(_showAddModsMenu(button)),
            child: Text(loc.t('mods.add.button')),
          ),
        ),
      ),
      _buildDisableAllToggle(),
      _buildRefreshModsButton(),
      if (reloadsByKey) _buildAutoF10Toggle(),
      if (reloadsByKey)
        Tooltip(
          message: loc.t('mods.tooltips.reload'),
          child: OutlinedButton(
            onPressed: _isOperationInProgress ? null : _reloadMods,
            child: Text(loc.t('mods.actions.reload_f10')),
          ),
        ),
      ModeToggleWidget(
        activationMode: ref.watch(activationModeProvider),
        onModeChanged: (ActivationMode newMode) {
          _isOperationInProgress = false;
          ref.read(activationModeProvider.notifier).setValue(newMode);
        },
      ),
    ];
  }

  Widget _buildDisableAllToggle() {
    final isDisabled = ref.watch(savedActiveModsProvider).isNotEmpty;
    final anyOn = ref.watch(loadedModsProvider).any((mod) => mod.isActive);
    final isIdle = !isDisabled && !anyOn;
    return Tooltip(
      message: loc.t(
        isDisabled
            ? 'mods.tooltips.enable_all'
            : 'mods.tooltips.disable_all',
      ),
      child: HudToggleButton(
        label: loc.t(
          isDisabled ? 'mods.actions.enable_all' : 'mods.actions.disable_all',
        ),
        on: isDisabled,
        onPressed: _isOperationInProgress || isIdle ? null : _toggleAllMods,
      ),
    );
  }

  Widget _buildAutoF10Toggle() {
    final autoF10Enabled = ref.watch(autoF10ReloadProvider);
    return Tooltip(
      message: autoF10Enabled
          ? loc.t('mods.tooltips.auto_f10_on')
          : loc.t('mods.tooltips.auto_f10_off'),
      child: HudToggleButton(
        label: loc.t(
          autoF10Enabled
              ? 'mods.actions.auto_f10_on'
              : 'mods.actions.auto_f10_off',
        ),
        on: autoF10Enabled,
        onPressed: () =>
            ref.read(autoF10ReloadProvider.notifier).setValue(!autoF10Enabled),
      ),
    );
  }

  Widget _buildRefreshModsButton() {
    final isBusy = isLoading || _modReloads.isRunning;
    return Tooltip(
      message: loc.t('mods.tooltips.refresh'),
      child: OutlinedButton(
        onPressed: isBusy ? null : _refreshModsList,
        child: Text(loc.t('mods.actions.refresh')),
      ),
    );
  }

  Future<void> _removeModImage(ModInfo mod) async {
    try {
      if (ref.read(selectedGameProvider).usesPakMods) {
        _nteAdapter?.clearImage(mod);
        imageCache.clear();
        imageCache.clearLiveImages();
        await _loadNteMods(showLoading: false);
        _showSnack(loc.t('mods.snackbar.photo_removed'));
        return;
      }

      final service = await ApiService.getModManagerService();
      await service.clearModImage(mod.id);

      imageCache.clear();
      imageCache.clearLiveImages();

      await _refreshModsList();
      _showSnack(loc.t('mods.snackbar.photo_removed'));
    } catch (e) {
      _showSnack(
        loc.t('mods.errors.generic', params: {'message': '$e'}),
        isError: true,
      );
    }
  }

  Future<void> _pasteImageFromClipboard(ModInfo mod) async {
    if (ref.read(selectedGameProvider).usesPakMods) {
      await _setNteImageFromClipboard(mod);
      return;
    }

    try {
      final imageBytes = await Pasteboard.image;
      if (imageBytes == null) {
        _showSnack(loc.t('mods.snackbar.clipboard_empty'), isError: true);
        return;
      }

      final file = await _writeModImage(mod.id, imageBytes);

      if (mounted) {
        await FileImage(file).evict();
        imageCache.clear();
        imageCache.clearLiveImages();
      }

      if (mounted) {
        final updatedCharacters = _charactersWithImage(
          ref.read(charactersProvider),
          mod.id,
          file.path,
        );
        ref.read(charactersProvider.notifier).setValue(updatedCharacters);
        _lastCharactersState = List.from(updatedCharacters);

        setState(() {});

        _showSnack(
          loc.t('mods.snackbar.photo_updated'),
          duration: const Duration(seconds: 1),
        );
      }
    } catch (e) {
      _showGenericError(e);
    }
  }

  /// Stores [bytes] as the cover of mod [modId], replacing any earlier one.
  Future<File> _writeModImage(String modId, Uint8List bytes) async {
    // Ensure the directory exists
    await PathHelper.ensureModImagesDirectoryExists();
    final file = File(path.join(PathHelper.getModImagesPath(), '$modId.png'));

    if (await file.exists()) {
      await file.delete();
    }

    return file.writeAsBytes(bytes);
  }

  List<CharacterInfo> _charactersWithImage(
    List<CharacterInfo> characters,
    String modId,
    String imagePath,
  ) {
    return [
      for (final char in characters)
        char.copyWith(
          skins: [
            for (final skin in char.skins)
              skin.id == modId ? skin.copyWith(imagePath: imagePath) : skin,
          ],
        ),
    ];
  }

  /// Archive types that can be unpacked on this machine.
  ///
  /// rar and 7z appear only once a 7-Zip binary has actually been found, so
  /// the user is never offered a format that cannot be opened here.
  List<String> get _supportedArchiveExtensions =>
      ArchiveFormats.pickerExtensions(
        includeExternalTool: _externalToolAvailable,
      );

  /// Formats as the user sees them, e.g. `.zip, .tar.gz, .rar`.
  String get _supportedArchiveLabel =>
      _supportedArchiveExtensions.map((e) => '.$e').join(', ');

  /// Whether [sourcePath] is something the current game can import at all.
  bool _canImport(String sourcePath) {
    if (FileSystemEntity.isDirectorySync(sourcePath)) return true;
    return _supportedArchiveExtensions.contains(
      ArchiveFormats.extensionOf(sourcePath),
    );
  }

  /// Names every file that was dropped but cannot be unpacked, in one dialog.
  ///
  /// The format list is the live one, so a machine without 7-Zip explains the
  /// rejection with the formats that do work there rather than advertising rar.
  Future<void> _showUnsupportedFormatDialog(List<String> fileNames) async {
    if (!mounted || fileNames.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (_) => UnsupportedFilesDialog(
        names: fileNames,
        formats: _supportedArchiveLabel,
      ),
    );
  }

  /// Lets the user pick a mod folder, then imports it.
  Future<void> _pickModFolder() async {
    final picked = await FilePicker.getDirectoryPath();
    if (picked == null) return;

    await _importModsFromFolders([XFile(picked)]);
  }

  /// Lets the user pick one or more mod archives, then imports them.
  Future<void> _pickModArchives() async {
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: _supportedArchiveExtensions,
    );

    final paths = result?.files.map((f) => f.path).whereType<String>().toList();
    if (paths == null || paths.isEmpty) return;

    await _importModsFromFolders(paths.map(XFile.new).toList());
  }

  /// Offers the two ways of adding mods by hand, next to drag and drop.
  Future<void> _showAddModsMenu(BuildContext button) async {
    final choice = await showHudMenu<String>(
      button,
      items: [
        hudMenuItem('folder', loc.t('mods.add.folder')),
        hudMenuItem(
          'archive',
          loc.t('mods.add.archive'),
          note: _supportedArchiveLabel,
        ),
      ],
    );

    if (choice == 'folder') await _pickModFolder();
    if (choice == 'archive') await _pickModArchives();
  }

  /// Copies dropped or picked folders and zips into the NTE library.
  Future<void> _importNteMods(List<String> paths) async {
    final adapter = _nteAdapter;
    if (adapter == null || paths.isEmpty) return;

    final skipped = <String, String>{};
    final imported = await adapter.manager.import(paths, skipped: skipped);

    await _loadNteMods(showLoading: false);

    if (imported.isNotEmpty) {
      _showSnack(
        loc.t('nte.mods.imported', params: {'count': '${imported.length}'}),
      );
    }
    for (final entry in skipped.entries) {
      _showSnack('${entry.key}: ${entry.value}', isError: true);
    }
  }

  /// NTE previews live inside the mod's own folder, so they travel with the
  /// mod when it is renamed or moved between categories.
  Future<void> _setNteImageFromClipboard(ModInfo mod) async {
    final adapter = _nteAdapter;
    if (adapter == null) return;

    try {
      final imageBytes = await Pasteboard.image;
      if (imageBytes == null) {
        _showSnack(loc.t('mods.snackbar.clipboard_empty'), isError: true);
        return;
      }

      adapter.setImage(mod, imageBytes);

      imageCache.clear();
      imageCache.clearLiveImages();

      await _loadNteMods(showLoading: false);
      _showSnack(loc.t('mods.snackbar.photo_updated'));
    } catch (e) {
      _showSnack(
        loc.t('mods.snackbar.paste_error', params: {'message': '$e'}),
        isError: true,
      );
    }
  }

  Future<void> _showRenameDialog(ModInfo mod) async {
    final newName = await showDialog<String>(
      context: context,
      builder: (_) => RenameModDialog(modName: mod.name),
    );

    if (newName == null || newName.isEmpty || newName == mod.name) return;

    if (ref.read(selectedGameProvider).usesPakMods) {
      final adapter = _nteAdapter;
      if (adapter == null) return;

      try {
        await adapter.rename(mod, newName);
        await _followRename(mod.id, newName);
        await _loadNteMods(showLoading: false);
        _showSnack('"${mod.name}" renamed to "$newName"');
      } catch (e) {
        _showSnack(e is StateError ? e.message : e.toString(), isError: true);
      }
      return;
    }

    final success = await ApiService.renameMod(mod.id, newName);
    if (!mounted) return;

    if (success) {
      await _followRename(mod.id, newName);
      await loadMods(showLoading: false);
      _showSnack('"${mod.name}" renamed to "$newName"');
    } else {
      _showSnack('Rename failed, the name may be taken already', isError: true);
    }
  }

  /// The GameBanana page the mod was installed from, or null when it did not
  /// come from the marketplace.
  ///
  /// The install record is the only link back: a mod folder keeps no trace of
  /// where it came from, so a hand-dropped mod simply has no page to open.
  /// Read straight from the config because it is already in memory, which
  /// lets the context menu decide synchronously whether to offer the item.
  Uri? _storePageFor(ModInfo mod) {
    final id = _marketplaceIdFor(mod);
    return id == null ? null : Uri.parse('https://gamebanana.com/mods/$id');
  }

  /// The GameBanana id [mod] was installed from, or null.
  int? _marketplaceIdFor(ModInfo mod) => _marketplaceIds()[mod.id];

  /// GameBanana ids of the mods that came from the marketplace, by mod id.
  Map<String, int> _marketplaceIds() {
    final config = _cachedConfigService;
    if (config == null) return const {};

    final installs = config.marketplaceInstalls(
      ref.read(selectedGameProvider).key,
    );
    final ids = <String, int>{};
    for (final entry in installs.entries) {
      final id = int.tryParse(entry.key);
      final name = entry.value;
      if (id == null || id <= 0 || name == null) continue;
      final _ = ids.putIfAbsent(name, () => id);
    }
    return ids;
  }

  /// Opens the readme files of a pak mod, plus its GameBanana description
  /// when it came from the marketplace.
  void _showNotesDialog(ModInfo mod) {
    final notes = mod.notes;
    final dirPath = _nteAdapter?.manager.library.findMod(mod.id)?.dirPath;
    if (notes == null || notes.isEmpty || dirPath == null) {
      _showSnack('The text files of this mod are gone', isError: true);
      return;
    }

    unawaited(showDialog<void>(
      context: context,
      builder: (_) => ModNotesDialog(
        modName: mod.name,
        dirPath: dirPath,
        notePaths: notes,
        marketplaceId: _marketplaceIdFor(mod),
      ),
    ));
  }

  Future<void> _openStorePage(Uri page) async {
    final opened = await launchUrl(page, mode: LaunchMode.externalApplication);
    if (!opened) _showSnack('Could not open the browser', isError: true);
  }

  /// Keeps that link pointing at the mod after it is renamed.
  Future<void> _followRename(String oldName, String newName) async {
    final config = await ApiService.getConfigService();
    await config.renameMarketplaceInstall(
      ref.read(selectedGameProvider).key,
      oldName,
      newName,
    );

    final paused = ref.read(savedActiveModsProvider);
    if (paused.contains(oldName)) {
      ref.read(savedActiveModsProvider.notifier).setValue([
        for (final name in paused) name == oldName ? newName : name,
      ]);
    }

    final game = ref.read(selectedGameProvider);
    final profiles = _profilesOf(game);
    if (profiles == null) return;
    final renamed = profiles.withRenamedMod(oldName, newName);
    if (!await config.setModProfilesOf(game.key, renamed.toJson())) {
      _showSnack(loc.t('mods.profiles.not_saved'), isError: true);
    }
  }

  /// Asks once per game before its first mod goes on, for games that ship
  /// an anti-cheat. Cancel aborts the toggle and asks again next time.
  Future<bool> _acceptAntiCheatRisk(GameType game, bool enabling) async {
    // Games without a warning never wait on the config.
    final notice = GameRegistry.of(game).antiCheatNotice;
    if (notice == null || !enabling) return true;
    final config = _cachedConfigService;
    if (config == null) return false;
    if (!needsAntiCheatNotice(game, enabling, config)) return true;

    if (!mounted) return false;
    final accepted = await askUser(
      context,
      title: notice.title,
      text: notice.text,
      cancel: 'Cancel',
      action: 'Enable',
    );
    if (!accepted) return false;

    if (!await config.setNoticeShown(notice.id)) {
      AppLog.warn('Could not remember the anti-cheat notice');
    }
    return true;
  }

  bool _loaderNoticeOpen = false;

  /// Tells once, on opening Silver Palace, why its mods stopped loading.
  Future<void> _showLoaderNotice(GameType game) async {
    final config = _cachedConfigService;
    if (config == null || _loaderNoticeOpen || !mounted) return;
    if (!needsLoaderNotice(game, config)) return;

    _loaderNoticeOpen = true;
    final read = await askUser(
      context,
      title: 'Silver Palace mods need an injecting loader',
      text: loaderNoticeText,
      action: 'Got it',
    );
    _loaderNoticeOpen = false;
    if (!read) return;

    if (!await config.setNoticeShown(loaderNoticeId)) {
      AppLog.warn('Could not remember the loader notice');
    }
  }

  Future<void> _deleteMod(ModInfo mod) async {
    if (!await _confirmDelete([mod.id])) return;
    final _ = await _changeMods(BulkAction.delete, [mod.id]);
  }

  Future<void> _showEditDialog(ModInfo mod) async {
    final characterId = await showDialog<String>(
      context: context,
      builder: (_) => EditTagDialog(
        title: loc.t('mods.dialog.edit_title'),
        modName: mod.name,
        characterId: mod.characterId,
        roster: GameRoster.of(ref.read(selectedGameProvider)),
      ),
    );
    if (characterId == null) return;
    await _saveTag(mod.id, characterId);
    await loadMods(showLoading: false);
    _showSnack(
      loc.t('mods.snackbar.tag_saved'),
      duration: const Duration(seconds: 1),
    );
  }

  Future<void> _editKeybind(ModInfo mod, KeybindInfo keybind) async {
    final edited = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => EditKeybindDialog(keybind: keybind),
    );
    if (edited == null) return;
    await _saveKeybindValues(mod, keybind, edited);
    await loadMods(showLoading: false);
  }

  /// Writes the edited values into the first ini of the mod that has the
  /// keybind's section with at least one of the keys.
  Future<void> _saveKeybindValues(
    ModInfo mod,
    KeybindInfo keybind,
    Map<String, String> updatedValues,
  ) async {
    try {
      final iniFiles = await _modIniFiles(mod);
      if (iniFiles == null) return;

      for (final iniFile in iniFiles) {
        final lines = (await iniFile.readAsString()).split('\n');
        final updatedCount = IniParserService.applyKeybindEdits(
          lines,
          keybind.section,
          updatedValues,
        );
        if (updatedCount == 0) continue;

        await iniFile.writeAsString(lines.join('\n'));
        final service = await ApiService.getModManagerService();
        service.recordIniWrite(mod.id, iniFile.path);
        _showSnack('Saved $updatedCount field(s) in [${keybind.section}]');
        break;
      }
    } catch (e) {
      AppLog.error('Error saving keybind: $e');
      _showSnack('Error saving keybind: $e', isError: true);
    }
  }

  /// Every ini file under the mod's folder, or null once the user has been
  /// told why there are none.
  Future<List<File>?> _modIniFiles(ModInfo mod) async {
    final modManagerService = await ApiService.getModManagerService();
    final modsPath = modManagerService.modsPath;
    if (modsPath == null) {
      _showSnack('Mods path not configured');
      return null;
    }

    final modDir = Directory(path.join(modsPath, mod.id));
    if (!await modDir.exists()) {
      _showSnack('Mod directory not found');
      return null;
    }

    final iniFiles = await modDir
        .list(recursive: true)
        .where(
          (entity) =>
              entity is File && entity.path.toLowerCase().endsWith('.ini'),
        )
        .cast<File>()
        .toList();

    if (iniFiles.isEmpty) {
      _showSnack('No INI file found');
      return null;
    }
    return iniFiles;
  }

  Future<void> _showKeybindsDialog(ModInfo mod) async {
    final validKeybinds = [
      for (final kb in mod.keybinds ?? const <KeybindInfo>[])
        if (kb.keyValue?.isNotEmpty ?? false) kb,
    ];
    if (validKeybinds.isEmpty) return;

    final picked = await showDialog<KeybindInfo>(
      context: context,
      builder: (_) =>
          KeybindsDialog(modName: mod.name, keybinds: validKeybinds),
    );
    if (picked == null || !mounted) return;
    await _editKeybind(mod, picked);
  }

  /// Hides a mod from the grid, optionally uninstalling it as well.
  ///
  /// Both are reversible: the library copy is never touched, so unhiding in
  /// settings brings the mod back exactly as it was.
  Future<void> _hideMod(ModInfo mod) async {
    final alsoUninstall = await showDialog<bool>(
      context: context,
      builder: (_) => HideModDialog(modName: mod.name),
    );

    if (alsoUninstall == null) return;

    if (alsoUninstall && mod.isActive) {
      await toggleMod(mod);
    }

    final config = await ApiService.getConfigService();
    await config.setModHidden(ref.read(selectedGameProvider).key, mod.id, true);

    await loadMods(showLoading: false);
    _showSnack('"${mod.name}" hidden');
  }

  /// Opens the menu of a tile and runs whatever was picked once it has closed.
  Future<void> _runContextMenu(ModInfo mod, Offset position) async {
    final storePage = _storePageFor(mod);
    final keybindCount = mod.keybinds?.length ?? 0;
    final hasNotes = mod.notes?.isNotEmpty ?? false;

    final picked = await showHudMenu<String>(
      context,
      at: position,
      items: [
        hudMenuItem('hide', 'Hide'),
        hudMenuItem('edit', loc.t('mods.context_menu.edit')),
        hudMenuItem('rename', 'Rename'),
        hudMenuItem('add_image', loc.t('mods.context_menu.add_image')),
        if (mod.imagePath != null)
          hudMenuItem('remove_image', loc.t('mods.context_menu.remove_image')),
        if (keybindCount > 0)
          hudMenuItem('keybinds', 'Keybinds ($keybindCount)'),
        if (hasNotes) hudMenuItem('notes', 'Keys & notes'),
        hudMenuItem(
          'favorite',
          mod.isFavorite
              ? loc.t('mods.context_menu.favorite_remove')
              : loc.t('mods.context_menu.favorite_add'),
        ),
        if (storePage != null) hudMenuItem('store', 'GameBanana page'),
        hudMenuItem(
          'toggle',
          mod.isActive
              ? loc.t('mods.context_menu.deactivate')
              : loc.t('mods.context_menu.activate'),
        ),
        const PopupMenuDivider(height: 10),
        hudMenuItem('delete', 'Delete', danger: true),
      ],
    );

    if (picked == null || !mounted) return;
    await _onContextMenuPicked(picked, mod, storePage);
  }

  Future<void> _onContextMenuPicked(
    String picked,
    ModInfo mod,
    Uri? storePage,
  ) async {
    switch (picked) {
      case 'hide':
        await _hideMod(mod);
      case 'edit':
        await _showEditDialog(mod);
      case 'rename':
        await _showRenameDialog(mod);
      case 'add_image':
        await _pasteImageFromClipboard(mod);
      case 'remove_image':
        await _removeModImage(mod);
      case 'keybinds':
        await _showKeybindsDialog(mod);
      case 'notes':
        _showNotesDialog(mod);
      case 'favorite':
        await _toggleFavorite(mod);
      case 'store':
        if (storePage != null) await _openStorePage(storePage);
      case 'toggle':
        await toggleMod(mod);
      case 'delete':
        await _deleteMod(mod);
      default:
        AppLog.warn('ModsScreen: unknown context menu entry "$picked"');
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<GameType>(selectedGameProvider, (previous, next) async {
      if (previous != next) {
        _search.clear();
        _ticked.clear();
        _updated.clear();
        await ApiService.setCurrentGame(next);
        await _loadTags();
        unawaited(loadMods());
        unawaited(ref.read(modUpdatesProvider.notifier).check());
        await _showLoaderNotice(next);
      }
    });

    ref.listen(loadedModsProvider, (_, mods) {
      final left = {for (final mod in mods) mod.id};
      if (!left.containsAll(_ticked)) {
        setState(() => _ticked.retainAll(left));
      }
    });

    final game = ref.watch(selectedGameProvider);
    final standIn = _buildStandIn(game);
    if (standIn != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [const ModsHeader(), Expanded(child: standIn)],
      );
    }
    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _onKeyEvent,
      child: _buildLibrary(game),
    );
  }

  /// What fills the screen as long as there are no mods to show on it.
  Widget? _buildStandIn(GameType game) {
    // Copy-based games need their game folder before the grid has anything
    // to show.
    if (game.usesPakMods && _nteAdapter == null) {
      return NteSetupPanel(
        key: ValueKey(game),
        game: game,
        onInstallReady: () => loadMods(showLoading: false),
      );
    }
    if (isLoading) return HudLoading(loc.t('mods.loading.title'));
    final error = errorMessage;
    return error == null ? null : _buildLoadError(error);
  }

  Widget _buildLibrary(GameType game) {
    final characters = ref.watch(charactersProvider);
    final selectedIndex = ref.watch(selectedCharacterIndexProvider);
    final shown = ref.watch(shownModsProvider);
    final conflicts = ref.watch(modConflictsProvider);
    final isEmpty = ref.watch(loadedModsProvider).isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ModsHeader(
          active: shown.counts[ModFilter.on]!,
          total: shown.counts[ModFilter.all]!,
          actions: _buildActions(game),
        ),
        if (!isEmpty) ...[
          ModFilterBar(
            search: _search,
            onEscape: _clearTicked,
            actions: ref.watch(modFilterProvider) == ModFilter.updates
                ? _buildUpdateActions(shown.mods)
                : const [],
          ),
          CharacterStrip(
            characters: characters,
            selectedIndex: selectedIndex,
            onSelected: ref
                .read(selectedCharacterIndexProvider.notifier)
                .setValue,
            onAssign: (mod, character) =>
                unawaited(_assignCharacter(mod, character)),
          ),
          if (conflicts.isNotEmpty &&
              _cachedConfigService?.hiddenConflictsOf(game.key) !=
                  conflictsKey(conflicts))
            _buildConflicts(game, conflicts),
          if (_ticked.isNotEmpty) _buildBulkBar(shown.mods),
        ],
        Expanded(
          child: DropTarget(
            onDragEntered: (_) => setState(() => _isDragging = true),
            onDragExited: (_) => setState(() => _isDragging = false),
            onDragDone: (details) =>
                unawaited(_importModsFromFolders(details.files)),
            child: isEmpty
                ? _buildEmptyLibrary()
                : _buildShownMods(
                    characters.elementAtOrNull(selectedIndex),
                    shown.mods,
                  ),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildUpdateActions(List<ModInfo> shown) => [
    OutlinedButton(
      onPressed: _checkingUpdates ? null : _checkForUpdates,
      child: Text(
        loc.t(_checkingUpdates ? 'mods.updates.checking' : 'mods.updates.check'),
      ),
    ),
    if (shown.length > 1)
      FilledButton(
        onPressed: () =>
            unawaited(_update([for (final mod in shown) mod.id])),
        child: Text(loc.t('mods.updates.all')),
      ),
  ];

  Future<void> _checkForUpdates() async {
    setState(() => _checkingUpdates = true);
    final answered = await ref
        .read(modUpdatesProvider.notifier)
        .check(force: true);
    if (!mounted) return;
    final found = await ref.read(modUpdatesProvider.future);
    if (!mounted) return;
    setState(() => _checkingUpdates = false);
    if (!answered) {
      _showSnack(loc.t('mods.updates.no_answer'), isError: true);
    } else if (found.isEmpty) {
      _showSnack(loc.t('mods.updates.none'));
    }
  }

  /// Queues the update of the mods called [names] that have one.
  Future<void> _update(List<String> names) async {
    final known = ref.read(modUpdatesProvider).value ?? const {};
    // The rest of the last batch may have been cancelled.
    if (!_queue.pending.any((job) => job.replaces != null)) _updated.clear();
    final _ = await queueUpdates(
      context,
      ref.read(modUpdatesProvider.notifier),
      [for (final name in names) ?known[name]],
    );
  }

  Set<MarketplaceJob> _jobsDone() => {
    for (final job in _queue.value)
      if (job.isFinished) job,
  };

  /// The queue also calls for every percent of a download.
  void _onQueueChanged() {
    final done = _jobsDone();
    final news = done.difference(_finishedJobs);
    _finishedJobs = done;
    final gameKey = ref.read(selectedGameProvider).key;
    news.removeWhere((job) => job.gameKey != gameKey);
    if (news.isNotEmpty && mounted) unawaited(_onInstallsDone(news));
  }

  /// Shows the tiles anew after installs, and says how updates went. While
  /// more of them are waiting it is one message that grows.
  Future<void> _onInstallsDone(Set<MarketplaceJob> jobs) async {
    for (final job in jobs) {
      final name = job.replaces;
      if (name == null) continue;
      _updated[name] = job.status == MarketplaceJobStatus.failed
          ? job.error ?? loc.t('common.unknown')
          : null;
    }
    if (jobs.any((job) => job.status == MarketplaceJobStatus.done)) {
      // Covers and keys may have changed, which the comparison does not see.
      _lastCharactersState = null;
      await loadMods(showLoading: false);
    }
    if (!mounted || _updated.isEmpty) return;

    final done = [
      for (final MapEntry(key: name, value: reason) in _updated.entries)
        if (reason == null) name,
    ];
    final failed = {
      for (final MapEntry(key: name, value: reason) in _updated.entries)
        name: ?reason,
    };
    final gameKey = ref.read(selectedGameProvider).key;
    final isLast = !_queue.pending.any(
      (job) => job.replaces != null && job.gameKey == gameKey,
    );
    if (isLast) _updated.clear();
    ScaffoldMessenger.of(context).clearSnackBars();
    _reportChange(
      ref.read(selectedGameProvider),
      BulkResult(done: done, failed: failed),
      done: loc.t('mods.updates.done', params: {'mods': _modsInWords(done)}),
      needsReload: ref
          .read(loadedModsProvider)
          .any((mod) => mod.isActive && done.contains(mod.id)),
    );
  }

  Widget _buildConflicts(GameType game, List<ModConflict> conflicts) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    child: ConflictBanner(
      conflicts: conflicts,
      roster: GameRoster.of(game),
      onHide: () => unawaited(_hideConflicts(game, conflicts)),
    ),
  );

  Future<void> _hideConflicts(
    GameType game,
    List<ModConflict> conflicts,
  ) async {
    final config = await ApiService.getConfigService();
    if (!await config.setHiddenConflictsOf(game.key, conflictsKey(conflicts))) {
      AppLog.warn('Could not remember the hidden conflicts of ${game.key}');
    }
    if (mounted) setState(() {});
  }

  Widget _buildBulkBar(List<ModInfo> shown) {
    final onScreen = shown.where((mod) => _ticked.contains(mod.id)).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: BulkBar(
        selected: _ticked.length,
        hidden: _ticked.length - onScreen,
        onAction: _isOperationInProgress
            ? null
            : (action) => unawaited(_changeTicked(action)),
        onClear: _clearTicked,
      ),
    );
  }

  /// False when nothing was ticked, so that Esc can do something else.
  bool _clearTicked() {
    if (_ticked.isEmpty) return false;
    setState(_ticked.clear);
    return true;
  }

  void _onTileClick(ModInfo mod) {
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isShiftPressed) {
      _tick(mod);
    } else {
      unawaited(toggleMod(mod));
    }
  }

  /// Ticks or unticks [mod]. With Shift held down it ticks everything from
  /// the mod ticked last up to [mod].
  void _tick(ModInfo mod) {
    final shown = [for (final mod in ref.read(shownModsProvider).mods) mod.id];
    final from = _ticked.isEmpty ? -1 : shown.indexOf(_ticked.last);
    final to = shown.indexOf(mod.id);
    setState(() {
      final wasTicked = _ticked.remove(mod.id);
      if (!HardwareKeyboard.instance.isShiftPressed) {
        if (!wasTicked) final _ = _ticked.add(mod.id);
        return;
      }
      if (from >= 0 && to >= 0) {
        _ticked.addAll(shown.sublist(min(from, to), max(from, to) + 1));
      }
      // Once more at the end: the next range starts here.
      final _ = _ticked.remove(mod.id);
      final _ = _ticked.add(mod.id);
    });
  }

  /// Ctrl+A ticks every mod on the screen. A dialog or menu on top and a text
  /// field keep the keys for themselves.
  bool _onSelectAll(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted || isLoading || _isTyping) {
      return false;
    }
    if (event.logicalKey != LogicalKeyboardKey.keyA ||
        !HardwareKeyboard.instance.isControlPressed ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return false;
    }
    setState(() {
      _ticked.addAll([
        for (final mod in ref.read(shownModsProvider).mods) mod.id,
      ]);
    });
    return true;
  }

  Future<void> _changeTicked(BulkAction action) async {
    final names = _ticked.toList();
    final game = ref.read(selectedGameProvider);
    var characterId = '';
    switch (action) {
      case BulkAction.enable:
        if (!await _acceptAntiCheatRisk(game, true)) return;
      case BulkAction.assign:
        final picked = await _askForCharacter(names);
        if (picked == null) return;
        characterId = picked;
      case BulkAction.delete:
        if (!await _confirmDelete(names)) return;
      case BulkAction.disable:
        break;
    }
    final _ = await _changeMods(action, names, characterId: characterId);
  }

  Future<String?> _askForCharacter(List<String> names) {
    final characters = {
      for (final mod in ref.read(loadedModsProvider))
        if (names.contains(mod.id)) mod.characterId,
    };
    return showDialog<String>(
      context: context,
      builder: (_) => EditTagDialog(
        title: loc.t('mods.bulk.assign'),
        modName: _modsInWords(names),
        characterId: characters.length == 1
            ? characters.single
            : ModCategories.unknown,
        roster: GameRoster.of(ref.read(selectedGameProvider)),
      ),
    );
  }

  static const int _mostNamesToDelete = 8;

  Future<bool> _confirmDelete(List<String> names) {
    final rest = names.length - _mostNamesToDelete;
    return askUser(
      context,
      title: loc.t(
        'mods.bulk.delete_title',
        params: {'mods': _modsInWords(names)},
      ),
      text: [
        if (names.length > 1) ...[
          ...names.take(_mostNamesToDelete),
          if (rest > 0) loc.t('mods.bulk.more', params: {'count': '$rest'}),
          '',
        ],
        loc.t('mods.bulk.delete_text'),
      ].join('\n'),
      cancel: loc.t('mods.dialog.cancel'),
      action: loc.t('mods.bulk.delete'),
      danger: true,
    );
  }

  /// One mod by its name, several by their number.
  String _modsInWords(List<String> names) => names.length == 1
      ? '"${names.single}"'
      : loc.t('mods.bulk.many', params: {'count': '${names.length}'});

  /// Runs [action] on the mods called [names] and says what came of it. Null
  /// when it did not start or broke off.
  Future<BulkResult?> _changeMods(
    BulkAction action,
    List<String> names, {
    String characterId = '',
  }) async {
    if (names.isEmpty || !mounted || _isOperationInProgress) return null;
    final game = ref.read(selectedGameProvider);
    final bulk = ref.read(bulkModsProvider);
    final wereOn = ref
        .read(loadedModsProvider)
        .any((mod) => mod.isActive && names.contains(mod.id));
    final busy = _startBusy(
      loc.t('mods.bulk.busy', params: {'mods': _modsInWords(names)}),
    );
    try {
      final result = await switch (action) {
        BulkAction.enable => bulk.setActive(names, true),
        BulkAction.disable => bulk.setActive(names, false),
        BulkAction.assign => bulk.assign(names, characterId),
        BulkAction.delete => bulk.delete(names),
      };
      final needsReload = switch (action) {
        BulkAction.enable => true,
        BulkAction.disable || BulkAction.delete => wereOn,
        BulkAction.assign => false,
      };
      _reportChange(
        game,
        result,
        done: loc.t(
          'mods.bulk.done_${action.name}',
          params: {
            'mods': _modsInWords(result.done),
            'character': _characterLabel(game, characterId),
          },
        ),
        needsReload: needsReload,
      );
      return result;
    } catch (e, stack) {
      AppLog.error('Could not ${action.name} mods', error: e, stack: stack);
      _showGenericError(e);
      return null;
    } finally {
      await _endBusy(busy);
    }
  }

  String _characterLabel(GameType game, String id) => id.isEmpty
      ? ''
      : GameRoster.of(game).labelFor(
          id,
          miscLabel: loc.t('mods.categories.misc'),
          unknownLabel: loc.t('mods.categories.unknown'),
        );

  static const int _mostReasons = 5;

  /// Says how a change to several mods went: [done], what failed and why, and
  /// in single mode which mods are in each other's way.
  void _reportChange(
    GameType game,
    BulkResult result, {
    required String done,
    required bool needsReload,
  }) {
    final reasons = _refusalLines(game, result.refused);
    if (reasons.isEmpty) {
      reasons.addAll([
        for (final MapEntry(key: name, value: reason) in result.failed.entries)
          '$name: $reason',
      ]);
    }
    final rest = reasons.length - _mostReasons;
    _showSnack(
      [
        if (result.done.isNotEmpty) done,
        ...reasons.take(_mostReasons),
        if (rest > 0) loc.t('mods.bulk.more', params: {'count': '$rest'}),
        if (needsReload &&
            result.done.isNotEmpty &&
            !game.usesPakMods &&
            !result.reloaded)
          loc.t('mods.profiles.press_f10'),
      ].join('\n'),
      isError: reasons.isNotEmpty,
      duration: Duration(seconds: reasons.isEmpty ? 4 : 10),
    );
  }

  /// The characters that would wear several mods in single mode, a line each.
  List<String> _refusalLines(GameType game, List<ModConflict> refused) => [
    if (refused.isNotEmpty) loc.t('mods.bulk.refused'),
    for (final conflict in refused)
      '${_characterLabel(game, conflict.key)}: ${inWords(conflict.names)}',
  ];

  /// Covers the whole window, so neither a mod nor the game can be changed
  /// until [_endBusy].
  DialogRoute<void> _startBusy(String title) {
    final busy = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BusyDialog(title: title),
    );
    setState(() => _isOperationInProgress = true);
    unawaited(Navigator.of(context, rootNavigator: true).push(busy));
    return busy;
  }

  Future<void> _endBusy(DialogRoute<void> busy) async {
    if (busy.isActive) busy.navigator?.removeRoute(busy);
    _isOperationInProgress = false;
    if (mounted) await loadMods(showLoading: false);
    if (mounted) setState(() {});
  }

  Future<void> _assignCharacter(ModInfo mod, CharacterInfo character) async {
    await _saveTag(mod.id, character.id);
    if (!mounted) return;
    _showSnack(
      loc.t(
        'mods.dialog.mod_assigned',
        params: {'mod': mod.name, 'character': character.name},
      ),
      duration: const Duration(seconds: 2),
    );
  }

  /// Whether keys go into a text field at the moment.
  static bool get _isTyping =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>() !=
      null;

  /// Ctrl+V (Cmd+V) pastes a mod or image from the clipboard.
  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent && !_isTyping) {
      final isControlPressed =
          HardwareKeyboard.instance.isControlPressed ||
          HardwareKeyboard.instance.isMetaPressed;
      if (isControlPressed && event.logicalKey == LogicalKeyboardKey.keyV) {
        unawaited(_handlePasteFromClipboard());
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  Widget _buildLoadError(String message) => HudNotice(
    title: loc.t('mods.errors.load'),
    text: message,
    actions: [
      OutlinedButton(
        onPressed: () => unawaited(loadMods()),
        child: Text(loc.t('mods.errors.retry')),
      ),
    ],
  );

  Widget _buildEmptyLibrary() => HudNotice(
    title: loc.t('mods.empty.title'),
    actions: [SizedBox(width: 280, height: 160, child: _buildAddModTile())],
  );

  Widget _buildAddModTile() =>
      AddModTile(dropping: _isDragging, onPressed: _showImportDialog);

  bool get _realSizeTiles => _cachedConfigService?.realSizeTiles ?? false;

  Future<void> _measureCovers(List<ModInfo> mods) async {
    final changed = await _coverRatios.measure([
      for (final mod in mods) ?mod.imagePath,
    ]);
    if (changed && mounted) setState(() {});
  }

  /// The tiles that pass the search and the picked filter, or what keeps
  /// all of them back.
  Widget _buildShownMods(CharacterInfo? character, List<ModInfo> mods) {
    final search = ref.watch(searchQueryProvider).trim();
    final filter = ref.watch(modFilterProvider);
    final isFiltered = search.isNotEmpty || filter != ModFilter.all;
    if (mods.isNotEmpty || !isFiltered) {
      // Another selection starts at the top again.
      return _buildModGrid(ValueKey((character?.id, filter, search)), mods);
    }
    return HudNotice(
      title: loc.t('mods.filter.nothing'),
      text: [
        if (search.isNotEmpty)
          loc.t('mods.filter.by_search', params: {'text': search}),
        if (filter != ModFilter.all)
          loc.t(
            'mods.filter.by_filter',
            params: {'name': loc.t('mods.filter.${filter.name}')},
          ),
        if (character != null && character.id != 'all')
          loc.t('mods.filter.by_character', params: {'name': character.name}),
      ].join('\n'),
      actions: [
        OutlinedButton(
          onPressed: _resetFilter,
          child: Text(loc.t('mods.filter.reset')),
        ),
      ],
    );
  }

  void _resetFilter() {
    _search.clear();
    ref.read(searchQueryProvider.notifier).setValue('');
    ref.read(modFilterProvider.notifier).setValue(ModFilter.all);
  }

  Widget _buildModGrid(Key key, List<ModInfo> mods) {
    final realSize = _realSizeTiles;
    if (realSize) unawaited(_measureCovers(mods));
    final marketplaceIds = _marketplaceIds();
    final updates = ref.watch(modUpdatesProvider).value ?? const {};
    final inConflict = {
      for (final conflict in ref.watch(modConflictsProvider))
        for (final mod in conflict.mods) mod.id,
    };

    return ModGrid(
      key: key,
      count: mods.length + 1,
      coverRatios: realSize
          ? [
              for (final mod in mods) _coverRatios.of(mod.imagePath),
              CoverRatios.fallback, // the tile that adds mods
            ]
          : null,
      tileBuilder: (context, index) => index == mods.length
          ? _buildAddModTile()
          : _buildModTile(
              mods[index],
              marketplaceIds[mods[index].id],
              update: updates[mods[index].id],
              inConflict: inConflict.contains(mods[index].id),
            ),
    );
  }

  Widget _buildModTile(
    ModInfo mod,
    int? marketplaceId, {
    ModUpdate? update,
    required bool inConflict,
  }) {
    // Games with hand-set tags keep them in the tag map, the others resolve
    // the character into the mod itself.
    final groupId = ModCategories.badgeIdFor(
      assignedTag: modCharacterTags[mod.id],
      characterId: mod.characterId,
    );
    return ModTile(
      key: ValueKey(mod.id),
      mod: mod,
      group: groupId == null ? null : _getCharacterName(groupId),
      marketplaceId: marketplaceId,
      badges: [
        if (inConflict)
          HudBadge(loc.t('mods.conflicts.badge'), tone: HudTone.warning),
        if (update != null)
          UpdateBadge(
            update: update,
            gameKey: ref.read(selectedGameProvider).key,
            queue: _queue,
            onUpdate: () => unawaited(_update([mod.id])),
          ),
      ],
      ticked: _ticked.contains(mod.id),
      onToggle: () => _onTileClick(mod),
      onTick: () => _tick(mod),
      onFavorite: () => unawaited(_toggleFavorite(mod)),
      onMenu: (position) => unawaited(_runContextMenu(mod, position)),
    );
  }

  String _getCharacterName(String characterId) {
    try {
      final characters = ref.read(charactersProvider);
      final character = characters.firstWhere((char) => char.id == characterId);
      return character.name;
    } catch (e) {
      return loc.t('common.unknown');
    }
  }

  bool _charactersActuallyChanged(List<CharacterInfo> newCharacters) {
    if (_lastCharactersState == null) return true;
    if (_lastCharactersState!.length != newCharacters.length) return true;

    for (int i = 0; i < newCharacters.length; i++) {
      final oldChar = _lastCharactersState![i];
      final newChar = newCharacters[i];

      if (oldChar.id != newChar.id ||
          oldChar.name != newChar.name ||
          oldChar.skins.length != newChar.skins.length) {
        return true;
      }

      // Check if any mod states changed
      for (int j = 0; j < newChar.skins.length; j++) {
        if (oldChar.skins[j].id != newChar.skins[j].id ||
            oldChar.skins[j].isActive != newChar.skins[j].isActive ||
            oldChar.skins[j].name != newChar.skins[j].name ||
            oldChar.skins[j].isFavorite != newChar.skins[j].isFavorite) {
          return true;
        }
      }
    }

    return false;
  }

  Future<void> _deactivateOtherModsForCharacter(
    String characterId, {
    String? excludeModId,
  }) async {
    try {
      final characters = ref.read(charactersProvider);
      final character = characters.firstWhere(
        (char) => char.id == characterId,
        orElse: () =>
            CharacterInfo(id: '', name: '', iconPath: null, skins: []),
      );

      if (character.id.isNotEmpty) {
        final manager = await ref.read(modManagerServiceProvider.future);
        // No reload yet: the game would load a state without the new mod and
        // miss the key that follows it.
        final _ = await manager.setModsActive([
          for (final mod in character.skins)
            if (mod.isActive && mod.id != excludeModId) mod.id,
        ], false, reload: false);
      }
    } catch (e) {
      // Handle error silently
    }
  }

  Future<void> _importModsFromFolders(List<XFile> files) async {
    if (_isOperationInProgress) return;

    // Drops arrive unfiltered, so anything the current game cannot unpack is
    // reported once, as a list, instead of failing silently file by file.
    final rejected = files.where((f) => !_canImport(f.path)).toList();
    final importable = files.where((f) => _canImport(f.path)).toList();

    if (rejected.isNotEmpty) {
      setState(() => _isDragging = false);
      await _showUnsupportedFormatDialog(
        rejected.map((f) => path.basename(f.path)).toList(),
      );
    }

    if (importable.isEmpty) {
      setState(() => _isDragging = false);
      return;
    }

    // NTE mods are copied into its own library rather than symlinked.
    if (ref.read(selectedGameProvider).usesPakMods) {
      setState(() => _isDragging = false);
      await _importNteMods(importable.map((f) => f.path).toList());
      return;
    }

    setState(() {
      _isOperationInProgress = true;
      _isDragging = false;
    });

    try {
      await _importLinkedMods(importable);
    } finally {
      if (mounted) {
        setState(() {
          _isOperationInProgress = false;
        });
      }
    }
  }

  /// Imports dropped folders and archives into the mods folder. Archives are
  /// unpacked first and deleted once their mods are in.
  Future<void> _importLinkedMods(List<XFile> importable) async {
    bool dialogShown = false;

    try {
      final staged = await _stageImports(importable);
      final folderPaths = staged.folders;

      if (folderPaths.isEmpty) {
        _showSnack(loc.t('mods.snackbar.import_no_folders'), isError: true);
        return;
      }

      if (mounted) {
        dialogShown = true;
        unawaited(_showImportProgress(folderPaths.length));
      }

      final modManagerService = await ref.read(
        modManagerServiceProvider.future,
      );
      final (importedMods, autoTags) = await modManagerService.importMods(
        folderPaths,
      );

      if (mounted && dialogShown) {
        Navigator.of(context).pop();
        dialogShown = false;
      }

      if (importedMods.isEmpty) {
        if (staged.temps.isNotEmpty) {
          AppLog.warn(
            'ModsScreen: cleaning up ${staged.temps.length} temp folders (import failed)...',
          );
        }
        await _removeExtractTemps(staged.temps);
        _showSnack(loc.t('mods.snackbar.import_duplicates'), isError: true);
        return;
      }

      await _applyAutoTags(autoTags);
      await loadMods(showLoading: false);
      await _deleteImportedArchives(staged.archives);

      if (staged.temps.isNotEmpty) {
        AppLog.debug(
          'ModsScreen: cleaning up ${staged.temps.length} temp folders...',
        );
      }
      await _removeExtractTemps(staged.temps);

      if (mounted) {
        unawaited(
          showDialog<void>(
            context: context,
            builder: (_) => ImportedDialog(
              count: importedMods.length,
              autoTags: autoTags,
              roster: GameRoster.of(ref.read(selectedGameProvider)),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted && dialogShown) {
        Navigator.of(context).pop();
      }
      _showSnack('Import failed: $e', isError: true);
    }
  }

  /// Splits a drop into folders to import as they are and archives, which
  /// are unpacked into scratch folders first.
  Future<({List<String> folders, List<String> archives, List<String> temps})>
  _stageImports(List<XFile> importable) async {
    final folderPaths = <String>[];
    final archivesToExtract = <XFile>[];

    for (final file in importable) {
      if (ArchiveService.isArchiveFile(file.path)) {
        archivesToExtract.add(file);
        AppLog.debug('ModsScreen: found archive: ${file.path}');
      } else if (await Directory(file.path).exists()) {
        folderPaths.add(file.path);
      }
    }

    if (archivesToExtract.isNotEmpty) {
      AppLog.debug(
        'ModsScreen: extracting ${archivesToExtract.length} archives...',
      );
    }

    final extractedArchives = <String>[];
    final tempFolders = <String>[];
    for (final archiveFile in archivesToExtract) {
      final extracted = await _extractForImport(archiveFile);
      if (extracted == null) continue;

      folderPaths.addAll(extracted);
      tempFolders.addAll(extracted);
      extractedArchives.add(archiveFile.path);
    }

    return (
      folders: folderPaths,
      archives: extractedArchives,
      temps: tempFolders,
    );
  }

  /// Unpacks one dropped archive. Null when it is gone or would not unpack,
  /// which is reported on the spot.
  Future<List<String>?> _extractForImport(XFile archiveFile) async {
    final file = File(archiveFile.path);
    if (!await file.exists()) {
      AppLog.warn('ModsScreen: file not found: ${archiveFile.path}');
      return null;
    }

    final result = await ArchiveService.extractArchive(archiveFile: file);
    final extracted = result.extractedFolders;
    if (result.success && extracted != null) {
      AppLog.debug(
        'ModsScreen: extracted ${extracted.length} folders from ${archiveFile.name}',
      );
      return extracted;
    }

    AppLog.error(
      'ModsScreen: extract failed for ${archiveFile.name}: ${result.error}',
    );
    _showSnack(
      'Extract failed for ${archiveFile.name}: ${result.error}',
      isError: true,
    );
    return null;
  }

  /// Deletes the scratch folders archives were unpacked into. Only a parent
  /// the extractor created, recognised by its name, is ever removed.
  Future<void> _removeExtractTemps(List<String> tempFolders) async {
    for (final tempPath in tempFolders) {
      try {
        final tempDir = Directory(tempPath);
        if (await tempDir.exists()) {
          final parentDir = tempDir.parent;
          if (parentDir.path.contains('zzz_archive_extract_')) {
            await parentDir.delete(recursive: true);
            AppLog.debug('ModsScreen: removed temp dir: ${parentDir.path}');
          }
        }
      } catch (e) {
        AppLog.error('ModsScreen: cleanup error for $tempPath: $e');
      }
    }
  }

  Future<void> _deleteImportedArchives(List<String> archivePaths) async {
    if (archivePaths.isEmpty) return;

    AppLog.debug('ModsScreen: deleting ${archivePaths.length} archives...');
    for (final archivePath in archivePaths) {
      try {
        final archiveFile = File(archivePath);
        if (await archiveFile.exists()) {
          await archiveFile.delete();
          AppLog.debug('ModsScreen: deleted archive: $archivePath');
        }
      } catch (e) {
        AppLog.error('ModsScreen: failed to delete archive $archivePath: $e');
      }
    }
  }

  Future<void> _applyAutoTags(Map<String, String> autoTags) async {
    final configService = await ApiService.getConfigService();
    for (final entry in autoTags.entries) {
      await configService.setModCharacterTag(entry.key, entry.value);
    }

    setState(() {
      modCharacterTags.addAll(autoTags);
    });
  }

  Future<void> _showImportProgress(int count) {
    if (count < 1) throw ArgumentError.value(count, 'count');
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => BusyDialog(
        title: loc.t(
          'mods.dialog.import_progress',
          params: {
            'count': '$count',
            'plural': loc.t(
              count == 1 ? 'mods.import.single' : 'mods.import.plural',
            ),
          },
        ),
        text: loc.t('mods.dialog.import_progress_hint'),
      ),
    );
  }

  Future<void> _showImportDialog() async {
    if (_isOperationInProgress) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (_) => const AddModsDialog(),
    );
    if (choice == 'folder') await _pickModFolder();
    if (choice == 'archive') await _pickModArchives();
  }

  /// Most paths one paste is checked for. Far above any real drop, and keeps
  /// a pasted wall of text from turning into thousands of disk lookups.
  static const _maxPastedPaths = 256;

  Future<void> _handlePasteFromClipboard() async {
    if (_isOperationInProgress) return;

    try {
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (text == null || text.isEmpty) {
        _showSnack(loc.t('clipboard.empty'), isError: true);
        return;
      }

      final paths = text
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .take(_maxPastedPaths)
          .toList();

      if (paths.isEmpty) {
        _showSnack(loc.t('clipboard.no_paths'), isError: true);
        return;
      }

      final validFolders = await _existingFolders(paths);
      if (validFolders.isEmpty) {
        _showSnack(loc.t('clipboard.no_valid'), isError: true);
        return;
      }

      await _importModsFromFolders(validFolders);
    } catch (e) {
      if (!mounted) return;
      _showSnack(
        loc.t('mods.snackbar.paste_error', params: {'message': e.toString()}),
        isError: true,
      );
    }
  }

  /// The pasted entries that name a folder on disk; file:// URIs included.
  Future<List<XFile>> _existingFolders(List<String> paths) async {
    final folders = <XFile>[];
    for (final filePath in paths) {
      final cleanPath = filePath.startsWith('file://')
          ? Uri.parse(filePath).toFilePath()
          : filePath;

      if (await Directory(cleanPath).exists()) {
        folders.add(XFile(cleanPath));
      }
    }
    return folders;
  }
}
