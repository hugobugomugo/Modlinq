import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as path;
import 'package:flutter_staggered_animations/flutter_staggered_animations.dart';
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
import '../services/broken_mods.dart';
import '../utils/dialog_close.dart';
import '../utils/state_providers.dart';
import '../utils/cancellation_token.dart';
import '../utils/cover_grid_delegate.dart';
import '../utils/cover_ratios.dart';
import '../utils/path_helper.dart';
import '../utils/reload_queue.dart';
import '../l10n/app_localizations.dart';
import 'components/mode_toggle_widget.dart';
import 'components/nte_setup_panel.dart';
import '../utils/mod_categories.dart';
import '../utils/game_roster.dart';
import '../services/config_service.dart';
import '../services/ini_parser_service.dart';
import '../services/mod_profiles.dart';
import '../services/switchable_mods.dart';
import '../games/deadlock/deadlock_manager.dart';
import '../games/game_module.dart';
import '../games/game_registry.dart';
import '../integrity/integrity_provider.dart';
import '../games/silver_palace/silver_palace_manager.dart';
import '../games/silver_palace/silver_palace_module.dart';
import '../services/nte_mod_manager.dart';
import '../services/nte_mods_adapter.dart';
import 'components/character_cards_list_widget.dart';
import 'components/mod_card_widget.dart';
import 'components/mod_cover_image.dart';
import 'components/mod_notes_dialog.dart';
import 'components/profile_menu.dart';

/// The mod grid: six fixed columns with 16px gutters. Named because the row
/// height is derived from them at layout time.
const int _modGridColumns = 6;
const double _modGridSpacing = 16;

class ModsScreen extends ConsumerStatefulWidget {
  const ModsScreen({super.key});

  @override
  ConsumerState<ModsScreen> createState() => _ModsScreenState();
}

class _ModsScreenState extends ConsumerState<ModsScreen>
    with TickerProviderStateMixin {
  AppLocalizations get loc => context.loc;
  bool isLoading = false;
  String? errorMessage;
  Map<String, String> modCharacterTags = {}; // modId -> characterId
  Set<String> favoriteMods = {};
  ConfigService? _cachedConfigService;
  late AnimationController _loadingAnimationController;
  late Animation<double> _loadingAnimation;

  // Animation controller for mode toggle liquid effect
  late AnimationController _modeToggleAnimationController;
  late Animation<double> _modeToggleAnimation;

  // Debounce timers to prevent rapid rebuilds
  Timer? _rebuildDebounce;
  Timer? _characterSelectionDebounce;

  // Prevent multiple simultaneous operations
  bool _isOperationInProgress = false;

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
  late final ScrollController _modsScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _loadingAnimationController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    );
    _loadingAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _loadingAnimationController,
        curve: Curves.easeInOut,
      ),
    );

    // Initialize liquid animation controller
    _modeToggleAnimationController = AnimationController(
      duration: const Duration(milliseconds: 800),
      vsync: this,
    );
    _modeToggleAnimation = CurvedAnimation(
      parent: _modeToggleAnimationController,
      curve: Curves.easeInOutCubic,
    );

    unawaited(_loadTagsThenNotice());
    unawaited(_probeExternalTool());
    unawaited(loadMods());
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
    _loadingAnimationController.dispose();
    _modeToggleAnimationController.dispose();
    _rebuildDebounce?.cancel();
    _characterSelectionDebounce?.cancel();
    _focusNode.dispose();
    _modsScrollController.dispose();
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

    ref.read(charactersProvider.notifier).setValue(characters);
    ref.read(modsProvider.notifier).setValue(mods);

    AppLog.info(
      'Loaded ${mods.length} mods for ${ref.read(selectedGameProvider).key} '
      'in ${DateTime.now().difference(startedAt).inMilliseconds} ms',
      details: '${_hiddenMods.length} hidden, ${characters.length} groups',
    );

    final selectedIndex = ref.read(selectedCharacterIndexProvider);
    if (selectedIndex >= characters.length) {
      ref.read(selectedCharacterIndexProvider.notifier).setValue(0);
    }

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
            ? 'Mod loader was missing and was restored — restart the game for '
                  'mods to load'
            : 'Mod loader was missing after a game update and was restored',
      );
    } else if (sync.gameRunning && sync.applied.isNotEmpty) {
      _showSnack(
        'Mods changed while the game is running — restart the game '
        'for them to load',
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

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? const Color(0xFFDC2626) : null,
      ),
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
      final favoriteSet = configService.favoriteMods.toSet();
      final currentGame = ref.read(selectedGameProvider);
      final roster = GameRoster.of(currentGame);
      final gameCharacters = roster.characterIds;
      final gameStr = currentGame.key;

      final Map<String, List<ModInfo>> characterMods = {};
      final List<ModInfo> allMods = [];
      final List<String> validModIds = [];

      for (var oldMod in loadedMods) {
        if (_hiddenMods.contains(oldMod.id)) continue;
        // One filesystem check per mod, so a switch should not have to sit
        // through the whole library before the new game starts loading.
        if (CancellationToken.isCancelledOrNull(cancelled)) return;

        validModIds.add(oldMod.id);

        String charId = modCharacterTags[oldMod.id] ?? 'unknown';

        if (charId == 'unknown') {
          charId = roster.idInModName(oldMod.id) ?? roster.idInModName(oldMod.name) ?? charId;
        }

        final localImagePath = path.join(
          PathHelper.getModImagesPath(game: gameStr),
          '${oldMod.id}.png',
        );
        final localImageFile = File(localImagePath);
        final imagePath = await localImageFile.exists()
            ? localImagePath
            : oldMod.imagePath;

        final mod = ModInfo(
          id: oldMod.id,
          name: oldMod.name,
          characterId: charId,
          isActive: oldMod.isActive,
          imagePath: imagePath,
          isFavorite: favoriteSet.contains(oldMod.id),
        );

        allMods.add(mod);

        if (!characterMods.containsKey(charId)) {
          characterMods[charId] = [];
        }
        characterMods[charId]!.add(mod);
      }

      await configService.cleanupInvalidTags(validModIds);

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

      // Only update state if it actually changed to prevent unnecessary rebuilds
      final previousCharacters = ref.read(charactersProvider);
      final selectedIndex = ref.read(selectedCharacterIndexProvider);
      String? previousSelectedId;
      if (previousCharacters.isNotEmpty &&
          selectedIndex >= 0 &&
          selectedIndex < previousCharacters.length) {
        previousSelectedId = previousCharacters[selectedIndex].id;
      }

      // A switch made mid-load already queued its own reload, so publishing
      // these results now would only flash the old game's mods on screen.
      if (_modReloads.isSuperseded) return;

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

      if (previousSelectedId != null && characters.isNotEmpty) {
        final newIndex = characters.indexWhere(
          (char) => char.id == previousSelectedId,
        );
        ref
            .read(selectedCharacterIndexProvider.notifier)
            .setValue(newIndex != -1 ? newIndex : 0);
      } else if (characters.isNotEmpty) {
        ref.read(selectedCharacterIndexProvider.notifier).setValue(0);
      }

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

    // Cancel any pending debounce
    _rebuildDebounce?.cancel();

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

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              wasActive
                  ? loc.t('mods.snackbar.deactivated')
                  : loc.t('mods.snackbar.activated'),
            ),
            duration: AppConstants.snackBarDuration,
            behavior: SnackBarBehavior.floating,
            width: 200,
          ),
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

    // Single mode is a library rule, not a 3DMigoto one: pak games used to
    // ignore it because this branch returns before the shared handling.
    final result = await adapter.toggle(
      mod,
      exclusive: ref.read(activationModeProvider) == ActivationMode.single,
    );
    if (result.locked.isNotEmpty) {
      _showSnack(loc.t('nte.mods.locked'), isError: true);
    }
    for (final error in result.errors.values) {
      _showSnack(error, isError: true);
    }
    await _loadNteMods(showLoading: false);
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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          loc.t('mods.errors.generic', params: {'message': e.toString()}),
        ),
        backgroundColor: Colors.red,
      ),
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Icon(
                  success ? Icons.check_circle : Icons.error,
                  color: Colors.white,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  success
                      ? loc.t('mods.snackbar.reload_success')
                      : loc.t('mods.snackbar.reload_failure'),
                ),
              ],
            ),
            backgroundColor: success ? Colors.green : Colors.red,
            duration: const Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
            width: 300,
          ),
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

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isFavorite
                  ? loc.t('mods.snackbar.favorites_removed')
                  : loc.t('mods.snackbar.favorites_added'),
            ),
            duration: const Duration(seconds: 1),
            behavior: SnackBarBehavior.floating,
            width: 240,
          ),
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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(loc.t('mods.snackbar.list_refreshed')),
        duration: const Duration(seconds: 1),
        behavior: SnackBarBehavior.floating,
        width: 220,
      ),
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

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loc.t('mods.profiles.delete', params: {'name': name})),
        content: Text(
          loc.t('mods.profiles.delete_text', params: {'next': next}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(loc.t('mods.dialog.cancel')),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(loc.t('mods.profiles.delete_button')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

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
    final config = await ApiService.getConfigService();
    final mods = await _switchableMods(game, config);
    if (mods == null || !mounted || _isOperationInProgress) return null;

    // Covers the whole window, so neither a mod nor the game can be changed
    // before the switch is through.
    final navigator = Navigator.of(context, rootNavigator: true);
    final progress = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _profileProgress(name),
    );
    setState(() => _isOperationInProgress = true);
    unawaited(navigator.push(progress));
    try {
      final paused = ref.read(savedActiveModsProvider);
      final result = await ModProfileSwitcher(
        config: config,
        gameKey: game.key,
        mods: mods,
      ).switchTo(from, name, paused: paused);
      _forgetPausedMods(paused, result.profiles.selections[from.current]);
      await _reportProfileSwitch(game, result);
      return result.profiles;
    } catch (e, stack) {
      AppLog.error('Profile switch failed', error: e, stack: stack);
      _showGenericError(e);
      return null;
    } finally {
      if (progress.isActive) navigator.removeRoute(progress);
      _isOperationInProgress = false;
      if (mounted) await loadMods(showLoading: false);
      if (mounted) setState(() {});
    }
  }

  Future<SwitchableMods?> _switchableMods(
    GameType game,
    ConfigService config,
  ) async {
    if (game.usesPakMods) {
      final adapter = _nteAdapter;
      return adapter == null ? null : PakSwitchableMods(adapter.manager);
    }
    return XxmiSwitchableMods(
      manager: await ApiService.getModManagerService(),
      config: config,
      gameKey: game.key,
    );
  }

  Widget _profileProgress(String name) => AlertDialog(
    content: Row(
      children: [
        const CircularProgressIndicator(),
        const SizedBox(width: 20),
        Expanded(
          child: Text(
            loc.t('mods.profiles.switching', params: {'name': name}),
          ),
        ),
      ],
    ),
  );

  /// Ends "all mods off" once a profile took over the mods it had put aside.
  /// Mods put aside in another game stay remembered.
  void _forgetPausedMods(List<String> paused, List<String>? stored) {
    if (!mounted) return;
    final taken = stored != null && paused.any(stored.contains);
    if (paused.isNotEmpty && !taken) return;
    ref.read(allModsDisabledProvider.notifier).setValue(false);
    ref.read(savedActiveModsProvider.notifier).setValue([]);
  }

  Future<void> _reportProfileSwitch(GameType game, ProfileSwitch result) async {
    final reloads =
        game == GameType.zzz &&
        ref.read(autoF10ReloadProvider) &&
        await (await ApiService.getModManagerService()).reloadMods();
    if (!mounted) return;

    final name = result.profiles.current;
    final failed = result.failed.take(5).join(', ');
    final missing = result.missing.take(5).join(', ');
    _showSnack(
      [
        loc.t('mods.profiles.switched', params: {'name': name}),
        if (failed.isNotEmpty)
          loc.t('mods.profiles.failed', params: {'mods': failed}),
        if (missing.isNotEmpty)
          loc.t('mods.profiles.missing', params: {'mods': missing}),
        if (!game.usesPakMods && !reloads) loc.t('mods.profiles.press_f10'),
      ].join('\n'),
      isError: failed.isNotEmpty,
    );
  }

  Future<void> _toggleAllMods() async {
    final isDisabled = ref.read(allModsDisabledProvider);

    if (!isDisabled) {
      // Save which mods are currently active, then kill all of them
      final allCharacters = ref.read(charactersProvider);
      final allChar = allCharacters.firstWhere(
        (c) => c.id == 'all',
        orElse: () =>
            CharacterInfo(id: 'all', name: '', iconPath: null, skins: []),
      );
      final activeIds = allChar.skins
          .where((m) => m.isActive)
          .map((m) => m.id)
          .toList();
      ref.read(savedActiveModsProvider.notifier).setValue(activeIds);

      setState(() => _isOperationInProgress = true);
      for (final id in activeIds) {
        await ApiService.toggleMod(id, currentlyActive: true);
      }
      setState(() => _isOperationInProgress = false);

      ref.read(allModsDisabledProvider.notifier).setValue(true);
      await loadMods(showLoading: false);
    } else {
      // Re-enable whatever was active before
      final savedIds = ref.read(savedActiveModsProvider);
      setState(() => _isOperationInProgress = true);
      for (final id in savedIds) {
        await ApiService.toggleMod(id, currentlyActive: false);
      }
      setState(() => _isOperationInProgress = false);

      ref.read(allModsDisabledProvider.notifier).setValue(false);
      ref.read(savedActiveModsProvider.notifier).setValue([]);
      await loadMods(showLoading: false);
    }
  }

  Widget _buildDisableAllToggle() {
    final isDisabled = ref.watch(allModsDisabledProvider);

    return Tooltip(
      message: isDisabled
          ? 'Re-enable all mods'
          : 'Disable all mods temporarily',
      child: GestureDetector(
        onTap: _isOperationInProgress ? null : _toggleAllMods,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: isDisabled
                ? const Color(0xFFF59E0B)
                : const Color(0xFF64748B),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color:
                    (isDisabled
                            ? const Color(0xFFF59E0B)
                            : const Color(0xFF64748B))
                        .withValues(alpha: 0.4),
                blurRadius: 12,
                spreadRadius: 1,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Icon(
            isDisabled ? Icons.layers_clear : Icons.layers,
            color: Colors.white,
            size: 20,
          ),
        ),
      ),
    );
  }

  Widget _buildAutoF10Toggle() {
    final autoF10Enabled = ref.watch(autoF10ReloadProvider);

    return Tooltip(
      message: autoF10Enabled
          ? loc.t('mods.tooltips.auto_f10_on')
          : loc.t('mods.tooltips.auto_f10_off'),
      child: GestureDetector(
        onTap: () {
          ref.read(autoF10ReloadProvider.notifier).setValue(!autoF10Enabled);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: autoF10Enabled
                ? const Color(0xFF10B981)
                : const Color(0xFFEF4444),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color:
                    (autoF10Enabled
                            ? const Color(0xFF10B981)
                            : const Color(0xFFEF4444))
                        .withValues(alpha: 0.4),
                blurRadius: 12,
                spreadRadius: 1,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Icon(
            autoF10Enabled ? Icons.power : Icons.power_off,
            color: Colors.white,
            size: 20,
          ),
        ),
      ),
    );
  }

  Widget _buildF10ReloadButton() {
    return Tooltip(
      message: loc.t('mods.tooltips.reload'),
      child: Container(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
          ),
          borderRadius: BorderRadius.circular(8),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF0EA5E9).withValues(alpha: 0.3),
              blurRadius: 8,
              spreadRadius: 1,
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: _isOperationInProgress ? null : _reloadMods,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedRotation(
                    turns: _isOperationInProgress ? 1 : 0,
                    duration: const Duration(milliseconds: 1000),
                    child: Icon(Icons.refresh, color: Colors.white, size: 18),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'F10',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Manual import, for when dragging a folder onto the window is awkward.
  Widget _buildAddModsButton() {
    return Tooltip(
      message: loc.t('mods.add.tooltip'),
      child: Builder(
        builder: (buttonContext) => ElevatedButton.icon(
          onPressed: () {
            // Anchor the menu under the button that opened it.
            final box = buttonContext.findRenderObject() as RenderBox?;
            final origin = box == null
                ? Offset.zero
                : box.localToGlobal(Offset(0, box.size.height));
            unawaited(_showAddModsMenu(origin));
          },
          icon: const Icon(Icons.add, size: 18),
          label: Text(loc.t('mods.add.button')),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF0EA5E9),
            foregroundColor: Colors.white,
            elevation: 4,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRefreshModsButton() {
    final isBusy = isLoading || _modReloads.isRunning;

    return Tooltip(
      message: loc.t('mods.tooltips.refresh'),
      child: Container(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF6366F1), Color(0xFF8B5CF6)],
          ),
          borderRadius: BorderRadius.circular(8),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF6366F1).withValues(alpha: 0.3),
              blurRadius: 8,
              spreadRadius: 1,
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: isBusy ? null : _refreshModsList,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildRefreshIndicator(isBusy),
                  const SizedBox(width: 6),
                  Text(
                    loc.t('mods.actions.refresh'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRefreshIndicator(bool isBusy) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(scale: animation, child: child),
      ),
      child: isBusy
          ? const SizedBox(
              key: ValueKey('loader'),
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            )
          : const Icon(
              Icons.sync,
              key: ValueKey('icon'),
              color: Colors.white,
              size: 18,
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
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(loc.t('mods.snackbar.clipboard_empty')),
              backgroundColor: Colors.orange,
            ),
          );
        }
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

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(loc.t('mods.snackbar.photo_updated')),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 1),
          ),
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
    if (!mounted) return;
    final loc = context.loc;

    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.block, color: Colors.orange, size: 22),
            const SizedBox(width: 10),
            Expanded(child: Text(loc.t('mods.dialog.unsupported_title'))),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(loc.t('mods.dialog.unsupported_body')),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final name in fileNames)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          '• $name',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              loc.t(
                'mods.dialog.unsupported_formats',
                params: {'formats': _supportedArchiveLabel},
              ),
              style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(loc.t('mods.dialog.got_it')),
          ),
        ],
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
  Future<void> _showAddModsMenu(Offset position) async {
    final loc = context.loc;

    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        position.dx,
        position.dy,
      ),
      items: [
        PopupMenuItem(
          value: 'folder',
          child: Row(
            children: [
              const Icon(Icons.folder_open, size: 18),
              const SizedBox(width: 8),
              Text(loc.t('mods.add.folder')),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'archive',
          child: Row(
            children: [
              const Icon(Icons.archive_outlined, size: 18),
              const SizedBox(width: 8),
              // The list grew past what fits on one menu line, so the formats
              // sit underneath the label instead of inside it.
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(loc.t('mods.add.archive')),
                    Text(
                      _supportedArchiveLabel,
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade400,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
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
    final controller = TextEditingController(text: mod.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename mod'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'New name'),
          onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    controller.dispose();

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
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('"${mod.name}" renamed to "$newName"')),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Rename failed — name may already be taken'),
        ),
      );
    }
  }

  /// Lets the marketplace card go back to "Install" once the mod is gone.
  ///
  /// The install is remembered by GameBanana id, which a deleted mod no
  /// longer carries, so the lookup goes through the library name the install
  /// was recorded under.
  Future<void> _forgetMarketplaceInstall(String libraryName) async {
    final config = await ApiService.getConfigService();
    await config.forgetMarketplaceInstall(
      ref.read(selectedGameProvider).key,
      libraryName,
    );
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
  int? _marketplaceIdFor(ModInfo mod) {
    final config = _cachedConfigService;
    if (config == null) return null;

    final installs = config.marketplaceInstalls(
      ref.read(selectedGameProvider).key,
    );

    for (final entry in installs.entries) {
      if (entry.value != mod.id) continue;
      final id = int.tryParse(entry.key);
      if (id != null && id > 0) return id;
    }

    return null;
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

    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(notice.title),
        content: Text(notice.text),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Enable'),
          ),
        ],
      ),
    );
    if (accepted != true) return false;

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
    final read = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Silver Palace mods need an injecting loader'),
        content: const Text(loaderNoticeText),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
    _loaderNoticeOpen = false;
    if (read != true) return;

    if (!await config.setNoticeShown(loaderNoticeId)) {
      AppLog.warn('Could not remember the loader notice');
    }
  }

  Future<void> _deleteMod(ModInfo mod) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete mod'),
        content: Text(
          'Delete "${mod.name}"? This will permanently remove the mod folder from disk.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    if (ref.read(selectedGameProvider).usesPakMods) {
      final adapter = _nteAdapter;
      if (adapter == null) return;

      await adapter.delete(mod);
      await _forgetMarketplaceInstall(mod.id);
      await _loadNteMods(showLoading: false);
      _showSnack('"${mod.name}" deleted');
      return;
    }

    final success = await ApiService.deleteMod(mod.id);
    if (!mounted) return;

    if (success) {
      await _forgetMarketplaceInstall(mod.id);
      if (!mounted) return;

      final characters = ref.read(charactersProvider);
      final updatedCharacters = characters.map((char) {
        return char.copyWith(
          skins: char.skins.where((s) => s.id != mod.id).toList(),
        );
      }).toList();
      ref.read(charactersProvider.notifier).setValue(updatedCharacters);

      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('"${mod.name}" deleted')));
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to delete "${mod.name}"')));
    }
  }

  void _showEditDialog(ModInfo mod) {
    final selectedChar = ValueNotifier<String>(mod.characterId);

    unawaited(
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(loc.t('mods.dialog.edit_title')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                mod.name,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                loc.t('mods.dialog.character_tag'),
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 8),
              _buildCharacterDropdown(selectedChar),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(loc.t('mods.dialog.cancel')),
            ),
            FilledButton(
              onPressed: () => _saveEditedTag(context, mod, selectedChar.value),
              child: Text(loc.t('mods.dialog.save')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _saveEditedTag(
    BuildContext dialogContext,
    ModInfo mod,
    String characterId,
  ) async {
    final nav = Navigator.of(dialogContext);
    final messenger = ScaffoldMessenger.of(dialogContext);
    if (!closeIfCurrent(nav, ModalRoute.of(dialogContext))) return;
    await _saveTag(mod.id, characterId);
    await loadMods(showLoading: false);
    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(loc.t('mods.snackbar.tag_saved')),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  Widget _buildCharacterDropdown(ValueNotifier<String> selectedChar) {
    return ValueListenableBuilder<String>(
      valueListenable: selectedChar,
      builder: (context, value, _) {
        final roster = GameRoster.of(ref.read(selectedGameProvider));
        final options = roster.assignableIds;

        return DropdownButtonFormField<String>(
          initialValue: options.contains(value) ? value : options.first,
          decoration: InputDecoration(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 8,
            ),
            isDense: true,
          ),
          items: [
            for (final charId in options) _characterOption(roster, charId),
          ],
          onChanged: (newValue) {
            if (newValue != null) {
              selectedChar.value = newValue;
            }
          },
        );
      },
    );
  }

  DropdownMenuItem<String> _characterOption(GameRoster roster, String charId) {
    return DropdownMenuItem(
      value: charId,
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Image.file(
              File(roster.iconPathFor(charId)),
              width: 24,
              height: 24,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Icon(
                ModCategories.isSpecial(charId)
                    ? Icons.folder_outlined
                    : Icons.person,
                size: 24,
                color: Colors.grey[600],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            roster.labelFor(
              charId,
              miscLabel: loc.t('mods.categories.misc'),
              unknownLabel: loc.t('mods.categories.unknown'),
            ),
          ),
        ],
      ),
    );
  }

  void _showEditKeybindDialog(ModInfo mod, KeybindInfo keybind) {
    final controllers = {
      for (final entry in keybind.keys.entries)
        entry.key: TextEditingController(text: entry.value),
    };

    unawaited(
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.edit_outlined, size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Edit Keybind: ${keybind.displayName}',
                  style: const TextStyle(fontSize: 18),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildCycleVarTip(),
                const SizedBox(height: 16),
                for (final entry in controllers.entries)
                  _buildKeybindField(entry.key, entry.value),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  _submitKeybindEdit(context, mod, keybind, controllers),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCycleVarTip() {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B).withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: const Text(
        'Tip: For cycle variables (e.g. \$swapvar = 0, 1, 2), move your preferred default to the first position to persist that variant across reloads.',
        style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
      ),
    );
  }

  Widget _buildKeybindField(String key, TextEditingController controller) {
    final isKeyField = key.toLowerCase() == 'key';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        autofocus: isKeyField,
        decoration: InputDecoration(
          labelText: key,
          hintText: isKeyField ? 'e.g., VK_F1, CTRL VK_A' : null,
          prefixIcon: Icon(
            isKeyField ? Icons.keyboard : Icons.tune,
            color: const Color(0xFFFBBF24),
            size: 20,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: Color(0xFF334155)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: Color(0xFF334155)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: Color(0xFFFBBF24), width: 2),
          ),
        ),
      ),
    );
  }

  Future<void> _submitKeybindEdit(
    BuildContext dialogContext,
    ModInfo mod,
    KeybindInfo keybind,
    Map<String, TextEditingController> controllers,
  ) async {
    final nav = Navigator.of(dialogContext);
    final updatedValues = {
      for (final entry in controllers.entries)
        if (entry.value.text.trim().isNotEmpty)
          entry.key: entry.value.text.trim(),
    };
    if (!closeIfCurrent(nav, ModalRoute.of(dialogContext))) return;
    await _saveKeybindValues(mod, keybind, updatedValues);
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
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Saved $updatedCount field(s) in [${keybind.section}]',
              ),
              backgroundColor: const Color(0xFF10B981),
            ),
          );
        }
        break;
      }
    } catch (e) {
      AppLog.error('Error saving keybind: $e');
      _showSnack('Error saving keybind: $e');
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

  void _showKeybindsDialog(ModInfo mod) {
    final validKeybinds = [
      for (final kb in mod.keybinds ?? const <KeybindInfo>[])
        if (kb.keyValue?.isNotEmpty ?? false) kb,
    ];

    if (validKeybinds.isEmpty) return;

    unawaited(
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.keyboard_outlined, size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Keybinds: ${mod.name}',
                  style: const TextStyle(fontSize: 18),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final keybind in validKeybinds)
                    _buildKeybindChip(context, mod, keybind),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }

  /// One keybind as name plus key; tapping it opens the editor.
  Widget _buildKeybindChip(
    BuildContext dialogContext,
    ModInfo mod,
    KeybindInfo keybind,
  ) {
    return InkWell(
      onTap: () {
        Navigator.pop(dialogContext);
        _showEditKeybindDialog(mod, keybind);
      },
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              const Color(0xFF1E293B).withValues(alpha: 0.8),
              const Color(0xFF0F172A).withValues(alpha: 0.9),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFF334155), width: 1.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              keybind.displayName,
              style: const TextStyle(
                color: Color(0xFFE2E8F0),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 10),
            _buildKeyCap(keybind.keyValue ?? ''),
            const SizedBox(width: 6),
            const Icon(Icons.edit_outlined, size: 14, color: Color(0xFF94A3B8)),
          ],
        ),
      ),
    );
  }

  Widget _buildKeyCap(String key) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: const Color(0xFFFBBF24).withValues(alpha: 0.3),
          width: 1.5,
        ),
      ),
      child: Text(
        key,
        style: const TextStyle(
          color: Color(0xFFFBBF24),
          fontSize: 12,
          fontWeight: FontWeight.bold,
          fontFamily: 'monospace',
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  /// Hides a mod from the grid, optionally uninstalling it as well.
  ///
  /// Both are reversible: the library copy is never touched, so unhiding in
  /// settings brings the mod back exactly as it was.
  Future<void> _hideMod(ModInfo mod) async {
    final alsoUninstall = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Hide "${mod.name}"'),
        content: const Text(
          'The mod disappears from the grid. Its files in the game are left '
          'alone unless you also uninstall it. Both can be undone in '
          'settings.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(null),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Hide only'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Hide and uninstall'),
          ),
        ],
      ),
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

  void _showContextMenu(BuildContext context, ModInfo mod, Offset position) {
    unawaited(_runContextMenu(context, mod, position));
  }

  /// Opens the card menu and runs whatever was picked once it has closed.
  Future<void> _runContextMenu(
    BuildContext context,
    ModInfo mod,
    Offset position,
  ) async {
    final storePage = _storePageFor(mod);
    final keybindCount = mod.keybinds?.length ?? 0;
    final hasNotes = mod.notes?.isNotEmpty ?? false;

    final picked = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        position.dx,
        position.dy,
      ),
      items: [
        _contextMenuItem('hide', Icons.visibility_off_rounded, 'Hide'),
        _contextMenuItem('edit', Icons.edit, loc.t('mods.context_menu.edit')),
        _contextMenuItem('rename', Icons.drive_file_rename_outline, 'Rename'),
        _contextMenuItem(
          'add_image',
          Icons.image,
          loc.t('mods.context_menu.add_image'),
        ),
        if (mod.imagePath != null)
          _contextMenuItem(
            'remove_image',
            Icons.hide_image_outlined,
            loc.t('mods.context_menu.remove_image'),
          ),
        if (keybindCount > 0)
          _contextMenuItem(
            'keybinds',
            Icons.keyboard_outlined,
            'Keybinds ($keybindCount)',
          ),
        if (hasNotes)
          _contextMenuItem('notes', Icons.description_outlined, 'Keys & notes'),
        _contextMenuItem(
          'favorite',
          mod.isFavorite ? Icons.star : Icons.star_border,
          mod.isFavorite
              ? loc.t('mods.context_menu.favorite_remove')
              : loc.t('mods.context_menu.favorite_add'),
        ),
        if (storePage != null)
          _contextMenuItem(
            'store',
            Icons.open_in_new_rounded,
            'GameBanana page',
          ),
        _contextMenuItem(
          'toggle',
          mod.isActive ? Icons.toggle_off : Icons.toggle_on,
          mod.isActive
              ? loc.t('mods.context_menu.deactivate')
              : loc.t('mods.context_menu.activate'),
        ),
        _contextMenuItem(
          'delete',
          Icons.delete_outline,
          'Delete',
          color: Colors.red,
        ),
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
        _showEditDialog(mod);
      case 'rename':
        await _showRenameDialog(mod);
      case 'add_image':
        await _pasteImageFromClipboard(mod);
      case 'remove_image':
        await _removeModImage(mod);
      case 'keybinds':
        _showKeybindsDialog(mod);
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

  PopupMenuItem<String> _contextMenuItem(
    String value,
    IconData icon,
    String label, {
    Color? color,
  }) {
    return PopupMenuItem<String>(
      value: value,
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Text(label, style: color == null ? null : TextStyle(color: color)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final characters = ref.watch(charactersProvider);
    final selectedIndex = ref.watch(selectedCharacterIndexProvider);
    final currentSkins = ref.watch(currentCharacterSkinsProvider);
    final isDarkMode = ref.watch(isDarkModeProvider);

    ref.listen<GameType>(selectedGameProvider, (previous, next) async {
      if (previous != next) {
        await ApiService.setCurrentGame(next);
        await _loadTags();
        unawaited(loadMods());
        await _showLoaderNotice(next);
      }
    });

    // Copy-based games need their game folder before the grid has anything
    // to show.
    final game = ref.watch(selectedGameProvider);
    if (game.usesPakMods && _nteAdapter == null) {
      return NteSetupPanel(
        key: ValueKey(game),
        game: game,
        onInstallReady: () => loadMods(showLoading: false),
      );
    }

    if (isLoading) return _buildLoading();
    if (errorMessage != null) return _buildLoadError(errorMessage!);

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _onKeyEvent,
      child: Column(
        children: [
          _buildCharacterHeader(characters, selectedIndex, isDarkMode),
          // Counter for active mods
          if (currentSkins.isNotEmpty) _buildActiveCounter(currentSkins),
          Expanded(
            child: _buildModArea(characters, selectedIndex, currentSkins),
          ),
        ],
      ),
    );
  }

  /// Ctrl+V (Cmd+V) pastes a mod or image from the clipboard.
  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent) {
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

  Widget _buildLoading() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AnimatedBuilder(
            animation: _loadingAnimation,
            builder: (context, child) {
              return Transform.scale(
                scale: 0.8 + (_loadingAnimation.value * 0.2),
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
                    ),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF0EA5E9).withValues(alpha: 0.3),
                        blurRadius: 20,
                        spreadRadius: 5,
                      ),
                    ],
                  ),
                  child: const CircularProgressIndicator(
                    strokeWidth: 3,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 24),
          AnimatedBuilder(
            animation: _loadingAnimation,
            builder: (context, child) {
              return Opacity(
                opacity: _loadingAnimation.value,
                child: Text(
                  loc.t('mods.loading.title'),
                  style: TextStyle(
                    fontSize: 16,
                    color: Colors.grey[600],
                    fontWeight: FontWeight.w500,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildLoadError(String message) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.error_outline, size: 48, color: Colors.grey[400]),
          const SizedBox(height: 16),
          Text(
            loc.t('mods.errors.load'),
            style: TextStyle(fontSize: 16, color: Colors.grey[600]),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            style: TextStyle(fontSize: 12, color: Colors.grey[500]),
          ),
          const SizedBox(height: 24),
          TextButton.icon(
            onPressed: () => loadMods(),
            icon: const Icon(Icons.refresh),
            label: Text(loc.t('mods.errors.retry')),
          ),
        ],
      ),
    );
  }

  Widget _buildCharacterHeader(
    List<CharacterInfo> characters,
    int selectedIndex,
    bool isDarkMode,
  ) {
    return Container(
      height: 140,
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        border: Border(
          bottom: BorderSide(
            color: isDarkMode
                ? Colors.white.withValues(alpha: 0.1)
                : Colors.black.withValues(alpha: 0.05),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.all(AppConstants.defaultPadding),
            child: _buildHeaderToolbar(characters.length),
          ),
          Expanded(
            child: CharacterCardsListWidget(
              characters: characters,
              selectedIndex: selectedIndex,
              onCharacterSelected: (int index) {
                ref
                    .read(selectedCharacterIndexProvider.notifier)
                    .setValue(index);
              },
              onCharacterTagSaved: _saveTag,
              modCharacterTags: modCharacterTags,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderToolbar(int characterCount) {
    // F10 reload drives 3DMigoto through the ZZZ launcher.
    final game = ref.watch(selectedGameProvider);
    final isZzz = game == GameType.zzz;
    final profiles = _profilesOf(game);

    return Row(
      children: [
        Text(
          loc.t('mods.headers.characters'),
          style: TextStyle(
            fontSize: AppConstants.headerTextSize,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 12),
        _countBadge('$characterCount', AppConstants.activeModBorderColor),
        const SizedBox(width: 12),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: profiles == null
                ? null
                : ProfileMenuButton(
                    profiles: profiles,
                    onChoice: _onProfileChoice,
                  ),
          ),
        ),
        const SizedBox(width: 12),
        _buildAddModsButton(),
        const SizedBox(width: 12),
        // Disable all mods toggle
        _buildDisableAllToggle(),
        const SizedBox(width: 12),
        if (isZzz) ...[_buildAutoF10Toggle(), const SizedBox(width: 12)],
        _buildRefreshModsButton(),
        const SizedBox(width: 12),
        if (isZzz) ...[_buildF10ReloadButton(), const SizedBox(width: 12)],
        // Mode toggle buttons
        ModeToggleWidget(
          modeToggleAnimationController: _modeToggleAnimationController,
          modeToggleAnimation: _modeToggleAnimation,
          activationMode: ref.watch(activationModeProvider),
          onModeChanged: (ActivationMode newMode) {
            _rebuildDebounce?.cancel();
            _characterSelectionDebounce?.cancel();
            _isOperationInProgress = false;
            ref.read(activationModeProvider.notifier).setValue(newMode);
          },
        ),
      ],
    );
  }

  /// Small tinted pill with a number in it.
  Widget _countBadge(String text, int color) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: AppConstants.smallPadding,
        vertical: AppConstants.tinyPadding,
      ),
      decoration: BoxDecoration(
        color: Color(color).withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppConstants.smallPadding),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: AppConstants.captionTextSize,
          color: Color(color),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildActiveCounter(List<ModInfo> currentSkins) {
    final active = currentSkins.where((mod) => mod.isActive).length;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: AppConstants.defaultPadding,
        vertical: AppConstants.smallPadding,
      ),
      child: Row(
        children: [
          Text(
            loc.t('mods.headers.active_mods'),
            style: TextStyle(
              fontSize: AppConstants.titleTextSize,
              fontWeight: FontWeight.w500,
              color: Colors.grey[600],
            ),
          ),
          SizedBox(width: AppConstants.smallMargin),
          _countBadge(
            '$active/${currentSkins.length}',
            AppConstants.activeModCountColor,
          ),
        ],
      ),
    );
  }

  Widget _buildModArea(
    List<CharacterInfo> characters,
    int selectedIndex,
    List<ModInfo> currentSkins,
  ) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 500),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: _modAreaTransition,
      child: Padding(
        key: ValueKey('character_${selectedIndex}_${currentSkins.length}'),
        padding: EdgeInsets.all(AppConstants.defaultPadding),
        child: LayoutBuilder(
          builder: (context, constraints) {
            return DropTarget(
              onDragEntered: (details) {
                setState(() => _isDragging = true);
              },
              onDragExited: (details) {
                setState(() => _isDragging = false);
              },
              onDragDone: (details) {
                unawaited(_importModsFromFolders(details.files));
              },
              child: currentSkins.isEmpty && characters.isEmpty
                  ? _buildEmptyLibrary()
                  : _buildModGrid(context, currentSkins),
            );
          },
        ),
      ),
    );
  }

  /// The old grid slides out to the left while the new one slides in from
  /// the right, growing as it comes.
  Widget _modAreaTransition(Widget child, Animation<double> animation) {
    final outOffset = Tween<Offset>(
      begin: Offset.zero,
      end: const Offset(-1.0, 0),
    ).animate(CurvedAnimation(parent: animation, curve: Curves.easeInCubic));

    final inOffset = Tween<Offset>(
      begin: const Offset(1.0, 0),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic));

    final scaleAnimation = Tween<double>(
      begin: 0.8,
      end: 1.0,
    ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic));

    return SlideTransition(
      position: animation.status == AnimationStatus.reverse
          ? outOffset
          : inOffset,
      child: FadeTransition(
        opacity: animation,
        child: ScaleTransition(scale: scaleAnimation, child: child),
      ),
    );
  }

  Widget _buildEmptyLibrary() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.inbox_outlined, size: 64, color: Colors.grey[400]),
          const SizedBox(height: 16),
          Text(
            loc.t('mods.empty.title'),
            style: TextStyle(fontSize: 16, color: Colors.grey[600]),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: 250,
            height: 250 * 9 / 16 + ModCardWidget.footerHeight,
            child: _buildAddModCard(),
          ),
        ],
      ),
    );
  }

  static const _gridDragDevices = <PointerDeviceKind>{
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };

  bool get _realSizeTiles => _cachedConfigService?.realSizeTiles ?? false;

  Future<void> _measureCovers(List<ModInfo> mods) async {
    final changed = await _coverRatios.measure([
      for (final mod in mods) ?mod.imagePath,
    ]);
    if (changed && mounted) setState(() {});
  }

  SliverGridDelegate _modGridDelegate(double maxWidth, List<ModInfo> mods) {
    if (_realSizeTiles) {
      return CoverGridDelegate(
        columns: _modGridColumns,
        spacing: _modGridSpacing,
        footerHeight: ModCardWidget.footerHeight,
        coverRatios: [
          for (final mod in mods) _coverRatios.of(mod.imagePath),
          CoverRatios.fallback, // the card that adds mods
        ],
      );
    }
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: _modGridColumns,
      mainAxisExtent:
          _gridCardWidth(maxWidth) * 9 / 16 + ModCardWidget.footerHeight,
      crossAxisSpacing: _modGridSpacing,
      mainAxisSpacing: _modGridSpacing,
    );
  }

  Widget _buildModGrid(BuildContext context, List<ModInfo> currentSkins) {
    if (_realSizeTiles) unawaited(_measureCovers(currentSkins));
    return AnimationLimiter(
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(
          dragDevices: _gridDragDevices,
          physics: const BouncingScrollPhysics(),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            return GridView.builder(
              controller: _modsScrollController,
              padding: EdgeInsets.symmetric(
                horizontal: AppConstants.smallPadding,
              ),
              gridDelegate: _modGridDelegate(constraints.maxWidth, currentSkins),
              itemCount: currentSkins.length + 1,
              itemBuilder: (context, index) => index == currentSkins.length
                  ? _staggeredGridItem(
                      const ValueKey('add_mod_card'),
                      index,
                      _buildAddModCard(),
                    )
                  : _staggeredGridItem(
                      ValueKey(
                        'mod_${currentSkins[index].id}_${currentSkins[index].isActive}',
                      ),
                      index,
                      _buildModCard(currentSkins[index]),
                    ),
            );
          },
        ),
      ),
    );
  }

  /// A card is a 16:9 image plus a name strip, so the row height follows
  /// from the column width. A fixed childAspectRatio cannot do both: the
  /// value that fits wide cards clips the strip on a narrow window, the value
  /// that fits narrow cards leaves wide ones half empty.
  double _gridCardWidth(double maxWidth) {
    return ((maxWidth -
                AppConstants.smallPadding * 2 -
                _modGridSpacing * (_modGridColumns - 1)) /
            _modGridColumns)
        .clamp(60.0, double.infinity);
  }

  Widget _staggeredGridItem(Key key, int index, Widget child) {
    return AnimationConfiguration.staggeredGrid(
      key: key,
      position: index,
      columnCount: 4,
      duration: const Duration(milliseconds: 500),
      child: ScaleAnimation(
        scale: 0.5,
        curve: Curves.easeOutBack,
        child: FadeInAnimation(curve: Curves.easeOut, child: child),
      ),
    );
  }

  Widget _buildAddModCard() {
    final isDarkMode = ref.watch(isDarkModeProvider);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: _showImportDialog,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          decoration: _addCardDecoration(isDarkMode),
          child: Container(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(19)),
            child: _buildAddCardContent(isDarkMode),
          ),
        ),
      ),
    );
  }

  /// Quiet while idle, lit up in the accent colour while files hover over it.
  BoxDecoration _addCardDecoration(bool isDarkMode) {
    return BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: _isDragging
            ? [
                const Color(0xFF0EA5E9).withValues(alpha: 0.3),
                const Color(0xFF06B6D4).withValues(alpha: 0.3),
              ]
            : [
                isDarkMode
                    ? const Color(0xFF1F2937).withValues(alpha: 0.5)
                    : const Color(0xFFF9FAFB),
                isDarkMode
                    ? const Color(0xFF111827).withValues(alpha: 0.5)
                    : const Color(0xFFF3F4F6),
              ],
      ),
      border: Border.all(
        color: _isDragging
            ? const Color(0xFF0EA5E9)
            : isDarkMode
            ? Colors.white.withValues(alpha: 0.1)
            : Colors.black.withValues(alpha: 0.08),
        width: _isDragging ? 2.5 : 2,
        strokeAlign: BorderSide.strokeAlignInside,
      ),
      boxShadow: _isDragging
          ? [
              BoxShadow(
                color: const Color(0xFF0EA5E9).withValues(alpha: 0.3),
                blurRadius: 20,
                spreadRadius: 2,
              ),
            ]
          : [
              BoxShadow(
                color: isDarkMode
                    ? Colors.black.withValues(alpha: 0.2)
                    : Colors.grey.withValues(alpha: 0.1),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
    );
  }

  Widget _buildAddCardContent(bool isDarkMode) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _isDragging
                ? const Color(0xFF0EA5E9).withValues(alpha: 0.2)
                : (isDarkMode
                      ? Colors.white.withValues(alpha: 0.05)
                      : Colors.black.withValues(alpha: 0.03)),
            shape: BoxShape.circle,
          ),
          child: Icon(
            _isDragging ? Icons.file_download : Icons.add,
            size: 36,
            color: _isDragging
                ? const Color(0xFF0EA5E9)
                : (isDarkMode
                      ? Colors.white.withValues(alpha: 0.6)
                      : Colors.black.withValues(alpha: 0.4)),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          _isDragging ? loc.t('mods.empty.prompt') : loc.t('mods.empty.cta'),
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: _isDragging
                ? const Color(0xFF0EA5E9)
                : (isDarkMode
                      ? Colors.white.withValues(alpha: 0.7)
                      : Colors.black.withValues(alpha: 0.6)),
          ),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            _isDragging
                ? loc.t('mods.empty.add_folders')
                : loc.t('mods.empty.drag'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: isDarkMode
                  ? Colors.white.withValues(alpha: 0.5)
                  : Colors.black.withValues(alpha: 0.4),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildModCard(ModInfo mod) {
    final isDarkMode = ref.watch(isDarkModeProvider);
    final coverRatio = _realSizeTiles
        ? _coverRatios.of(mod.imagePath)
        : CoverRatios.fallback;

    return LongPressDraggable<ModInfo>(
      data: mod,
      delay: AppConstants.dragDelay,
      hapticFeedbackOnStart: true,
      feedback: _buildDragFeedback(mod),
      childWhenDragging: Opacity(
        opacity: AppConstants.dragFeedbackOpacity,
        child: ModCardWidget(
          mod: mod,
          isDarkMode: isDarkMode,
          modCharacterTags: modCharacterTags,
          getCharacterName: _getCharacterName,
          onFavoriteToggle: () {},
          coverRatio: coverRatio,
        ),
      ),
      child: Tooltip(
        message: loc.t('mods.tooltips.card'),
        child: GestureDetector(
          onTap: () => toggleMod(mod),
          onSecondaryTapDown: (details) {
            _showContextMenu(context, mod, details.globalPosition);
          },
          child: ModCardWidget(
            mod: mod,
            isDarkMode: isDarkMode,
            modCharacterTags: modCharacterTags,
            getCharacterName: _getCharacterName,
            onFavoriteToggle: () => _toggleFavorite(mod),
            coverRatio: coverRatio,
          ),
        ),
      ),
    );
  }

  /// The small card that follows the pointer while a mod is dragged.
  Widget _buildDragFeedback(ModInfo mod) {
    final imagePath = mod.imagePath;

    return Material(
      elevation: AppConstants.dragFeedbackElevation,
      borderRadius: BorderRadius.circular(AppConstants.modCardBorderRadius),
      child: Container(
        width: 200, // Fixed width for feedback
        height: 200 * 9 / 16 + ModCardWidget.footerHeight,
        decoration: _dragFeedbackDecoration(),
        child: Column(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(12),
                ),
                child: imagePath != null && File(imagePath).existsSync()
                    ? SizedBox(
                        width: double.infinity,
                        child: ModCoverImage.file(File(imagePath)),
                      )
                    : Container(
                        color: Colors.grey.withValues(alpha: 0.1),
                        child: Icon(
                          Icons.image_not_supported,
                          size: 32,
                          color: Colors.grey[600],
                        ),
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                mod.name,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  BoxDecoration _dragFeedbackDecoration() {
    return BoxDecoration(
      color: Theme.of(context).cardColor,
      borderRadius: BorderRadius.circular(AppConstants.modCardBorderRadius),
      border: Border.all(
        color: const Color(AppConstants.activeModBorderColor),
        width: AppConstants.modCardBorderWidthActive,
      ),
      boxShadow: [
        BoxShadow(
          color: const Color(AppConstants.activeModBorderColor)
              .withValues(alpha: 0.3),
          blurRadius: AppConstants.modCardBlurRadiusActive,
          spreadRadius: AppConstants.modCardSpreadRadiusActive,
        ),
      ],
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
        final activeMods = character.skins
            .where((mod) => mod.isActive && mod.id != excludeModId)
            .toList();
        for (final mod in activeMods) {
          await ApiService.toggleMod(mod.id, currentlyActive: true);
        }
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
        _showWarningSnack(loc.t('mods.snackbar.import_no_folders'));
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
        _showImportDuplicatesSnack();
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
        unawaited(_showImportSuccess(importedMods.length, autoTags));
      }
    } catch (e) {
      if (mounted && dialogShown) {
        Navigator.of(context).pop();
      }
      if (mounted) _showImportFailedSnack(e);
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
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Extract failed for ${archiveFile.name}: ${result.error}',
          ),
          backgroundColor: Colors.orange,
        ),
      );
    }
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

  void _showWarningSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.orange),
    );
  }

  void _showImportDuplicatesSnack() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.info_outline, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(loc.t('mods.snackbar.import_duplicates'))),
          ],
        ),
        backgroundColor: Colors.orange,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  void _showImportFailedSnack(Object e) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.error_outline, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text('Import failed: $e')),
          ],
        ),
        backgroundColor: Colors.red,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Future<void> _showImportProgress(int count) {
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 50,
                height: 50,
                child: CircularProgressIndicator(
                  strokeWidth: 4,
                  valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF0EA5E9)),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                loc.t(
                  'mods.dialog.import_progress',
                  params: {
                    'count': count.toString(),
                    'plural': count == 1
                        ? loc.t('mods.import.single')
                        : loc.t('mods.import.plural'),
                  },
                ),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                loc.t('mods.dialog.import_progress_hint'),
                style: TextStyle(fontSize: 13, color: Colors.grey[600]),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showImportSuccess(int count, Map<String, String> autoTags) {
    return showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.check_circle, color: Color(0xFF10B981), size: 28),
            const SizedBox(width: 8),
            Text(loc.t('mods.snackbar.import_success_title')),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              loc.t(
                count == 1
                    ? 'mods.import.success_single'
                    : 'mods.import.success_plural',
                params: {'count': count.toString()},
              ),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            if (autoTags.isNotEmpty) ...[
              const SizedBox(height: 12),
              _buildAutoTagSummary(autoTags),
            ],
            const SizedBox(height: 12),
            Text(
              loc.t('mods.dialog.import_ready'),
              style: TextStyle(fontSize: 13, color: Colors.grey[600]),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(loc.t('mods.dialog.great')),
          ),
        ],
      ),
    );
  }

  /// The first five characters the import tagged on its own, and how many
  /// more there were.
  Widget _buildAutoTagSummary(Map<String, String> autoTags) {
    final roster = GameRoster.of(ref.read(selectedGameProvider));
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0EA5E9).withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: const Color(0xFF0EA5E9).withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.auto_awesome,
                color: Color(0xFF0EA5E9),
                size: 18,
              ),
              const SizedBox(width: 6),
              Text(
                loc.t('mods.dialog.import_auto_tags'),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF0EA5E9),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final entry in autoTags.entries.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                '• ${entry.key} → ${roster.displayNameOf(entry.value)}',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          if (autoTags.length > 5)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                loc.t(
                  'mods.import.auto_tag_and_more',
                  params: {'count': (autoTags.length - 5).toString()},
                ),
                style: TextStyle(fontSize: 11, color: Colors.grey[600]),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _showImportDialog() async {
    if (_isOperationInProgress) return;

    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.add_circle_outline, color: Color(0xFF0EA5E9)),
            const SizedBox(width: 8),
            Text(loc.t('mods.dialog.add_mods_title')),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              loc.t('mods.dialog.add_mods_description'),
              style: const TextStyle(fontSize: 14),
            ),
            const SizedBox(height: 16),
            _buildImportHint(),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(loc.t('mods.dialog.cancel')),
          ),
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(context, 'archive'),
            icon: const Icon(Icons.archive_outlined, size: 16),
            label: Text(
              loc.t(
                'mods.add.archive',
                params: {
                  'formats': _supportedArchiveExtensions
                      .map((e) => '.$e')
                      .join(', '),
                },
              ),
            ),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, 'folder'),
            icon: const Icon(Icons.folder_open, size: 16),
            label: Text(loc.t('mods.add.folder')),
          ),
        ],
      ),
    );

    if (choice == 'folder') await _pickModFolder();
    if (choice == 'archive') await _pickModArchives();
  }

  Widget _buildImportHint() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0EA5E9).withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: const Color(0xFF0EA5E9).withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.lightbulb_outline,
            color: Color(0xFF0EA5E9),
            size: 20,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              loc.t('mods.dialog.hint'),
              style: const TextStyle(fontSize: 12, color: Color(0xFF0EA5E9)),
            ),
          ),
        ],
      ),
    );
  }

  /// Most paths one paste is checked for. Far above any real drop, and keeps
  /// a pasted wall of text from turning into thousands of disk lookups.
  static const _maxPastedPaths = 256;

  Future<void> _handlePasteFromClipboard() async {
    if (_isOperationInProgress) return;

    try {
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (text == null || text.isEmpty) {
        _showWarningSnack(loc.t('clipboard.empty'));
        return;
      }

      final paths = text
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .take(_maxPastedPaths)
          .toList();

      if (paths.isEmpty) {
        _showWarningSnack(loc.t('clipboard.no_paths'));
        return;
      }

      final validFolders = await _existingFolders(paths);
      if (validFolders.isEmpty) {
        _showWarningSnack(loc.t('clipboard.no_valid'));
        return;
      }

      await _importModsFromFolders(validFolders);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              loc.t(
                'mods.snackbar.paste_error',
                params: {'message': e.toString()},
              ),
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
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
