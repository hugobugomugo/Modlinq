import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;

import '../../games/game_icon_store.dart';
import '../../games/game_module.dart';
import '../../games/game_rail.dart';
import '../../games/game_registry.dart';
import '../../packs/packs_provider.dart';
import '../../services/api_service.dart';
import '../../services/gamebanana_client.dart';
import '../../services/config_service.dart';
import '../../utils/path_helper.dart';
import '../../utils/state_providers.dart';
import 'games_panel.dart';
import 'remove_game_dialog.dart';

/// Vertical game switcher on the far left.
///
/// Games grow downwards like browser tabs instead of sharing one row, so the
/// rail stays readable no matter how many games are supported. Order,
/// favourites, categories and icons are the user's; the games shown are the
/// installed ones.
class GameRailSidebar extends ConsumerStatefulWidget {
  const GameRailSidebar({super.key});

  @override
  ConsumerState<GameRailSidebar> createState() => _GameRailSidebarState();
}

enum _RailAction { pasteIcon, pickIcon, resetIcon, toggleFavorite, category, remove }

class _GameRailSidebarState extends ConsumerState<GameRailSidebar> {
  ConfigService? _config;
  late final GameIconStore _icons = GameIconStore(
    p.join(PathHelper.getAppDataPath(), 'game_icons'),
  );

  List<String> _order = const [];
  List<String> _favorites = const [];
  Map<String, String> _categories = const {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final config = await ApiService.getConfigService();
    if (!mounted) return;

    setState(() {
      _config = config;
      _order = config.gameOrder;
      _favorites = config.gameFavorites;
      _categories = config.gameCategories;
    });

    unawaited(_fetchMissingIcons());
  }

  /// Pulls each game's icon off its GameBanana page once and caches it.
  ///
  /// Shipping artwork for every supported game would mean bundling logos we
  /// have no licence for; GameBanana already hosts one per game, and the user
  /// can override it anyway.
  Future<void> _fetchMissingIcons() async {
    final client = GameBananaClient();

    for (final module in GameRegistry.modules) {
      if (_icons.effectiveIconPath(module.type) != null) continue;

      try {
        final url = await client.gameArtworkUrl(module.marketplaceGameId);
        if (url == null) continue;

        final response = await http.get(Uri.parse(url));
        if (response.statusCode != 200) continue;

        await _icons.saveAutoIcon(module.type, response.bodyBytes);
        if (mounted) setState(() {});
      } catch (_) {
        // Offline or a changed page: the letter tile is a fine fallback.
      }
    }
  }

  /// Read on every build: adding or removing a game changes the installed
  /// list, and the packs provider rebuilds this widget when that happens.
  List<GameRailGroup> get _groups {
    final config = _config;
    if (config == null) return const [];
    return GameRail.layout(
      modules: GameRegistry.installed(config),
      order: _order,
      favorites: _favorites,
      categories: _categories,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = ref.watch(isDarkModeProvider);
    final selected = ref.watch(selectedGameProvider);
    // Only here to rebuild the rail when a game is added or removed.
    final _ = ref.watch(packsProvider);

    return Container(
      width: 76,
      decoration: BoxDecoration(
        color: isDarkMode ? const Color(0xFF0D0D10) : Colors.grey[100],
        border: Border(
          right: BorderSide(
            color: isDarkMode
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.black.withValues(alpha: 0.06),
          ),
        ),
      ),
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                children: [
                  for (final group in _groups) ...[
                    _buildGroupLabel(group, isDarkMode),
                    for (final module in group.games) ...[
                      _buildTile(module, selected, isDarkMode),
                      const SizedBox(height: 6),
                    ],
                    const SizedBox(height: 6),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _buildAddButton(isDarkMode),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupLabel(GameRailGroup group, bool isDarkMode) {
    final label = group.isFavorites ? 'FAVORITES' : group.name?.toUpperCase();
    if (label == null) return const SizedBox(height: 4);

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
      child: Text(
        label,
        textAlign: TextAlign.center,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 8,
          letterSpacing: 1.1,
          fontWeight: FontWeight.w800,
          color: isDarkMode ? Colors.grey[600] : Colors.grey[500],
        ),
      ),
    );
  }

  Widget _buildTile(GameModule module, GameType selected, bool isDarkMode) {
    final isActive = module.type == selected;
    final isFavorite = _favorites.contains(module.key);

    return Tooltip(
      message: module.displayName,
      waitDuration: const Duration(milliseconds: 600),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => _select(module),
          onSecondaryTapDown: (details) =>
              _showTileMenu(module, details.globalPosition),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 52,
                height: 52,
                decoration: _tileDecoration(isActive, isDarkMode),
                child: _buildTileFace(module, isActive),
              ),
              if (isFavorite)
                const Positioned(
                  top: -3,
                  right: -3,
                  child: Icon(Icons.star_rounded, size: 13, color: Color(0xFFFBBF24)),
                ),
            ],
          ),
        ),
      ),
    );
  }

  BoxDecoration _tileDecoration(bool isActive, bool isDarkMode) => BoxDecoration(
    gradient: isActive
        ? const LinearGradient(
            colors: [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
          )
        : null,
    color: isActive
        ? null
        : isDarkMode
        ? Colors.white.withValues(alpha: 0.04)
        : Colors.black.withValues(alpha: 0.04),
    borderRadius: BorderRadius.circular(14),
    border: Border.all(
      color: isActive
          ? Colors.transparent
          : isDarkMode
          ? Colors.white.withValues(alpha: 0.06)
          : Colors.black.withValues(alpha: 0.05),
    ),
    boxShadow: isActive
        ? [
            BoxShadow(
              color: const Color(0xFF0EA5E9).withValues(alpha: 0.35),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ]
        : null,
  );

  Widget _buildTileFace(GameModule module, bool isActive) {
    final iconPath = _icons.effectiveIconPath(module.type);
    final labelColor = isActive ? Colors.white : Colors.grey[500];

    if (iconPath == null) {
      return Center(
        child: Text(
          module.shortLabel,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.3,
            color: labelColor,
          ),
        ),
      );
    }

    // Game icons come from GameBanana at 32x32 and there is no bigger
    // variant, so they are drawn near their native size with the label
    // underneath. Stretching them over the tile turned them to mush, and the
    // banner is not the icon.
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Image.file(
          File(iconPath),
          width: 30,
          height: 30,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          // The path is stable per game, so the cache would keep showing the
          // previous icon after a change.
          key: ValueKey(
            '${module.key}-${File(iconPath).lastModifiedSync()}',
          ),
          errorBuilder: (_, _, _) => const SizedBox(width: 30, height: 30),
        ),
        const SizedBox(height: 2),
        Text(
          module.shortLabel,
          style: TextStyle(
            fontSize: 8,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.3,
            color: labelColor,
          ),
        ),
      ],
    );
  }

  Widget _buildAddButton(bool isDarkMode) {
    return Tooltip(
      message: 'Games',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: _showGamesPanel,
          child: Container(
            width: 52,
            height: 40,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDarkMode
                    ? Colors.white.withValues(alpha: 0.15)
                    : Colors.black.withValues(alpha: 0.12),
                style: BorderStyle.solid,
              ),
            ),
            child: Icon(Icons.add_rounded, size: 18, color: Colors.grey[600]),
          ),
        ),
      ),
    );
  }

  Future<void> _select(GameModule module) async {
    if (ref.read(selectedGameProvider) == module.type) return;

    await ApiService.setCurrentGame(module.type);
  }

  Future<void> _showTileMenu(GameModule module, Offset position) async {
    final isFavorite = _favorites.contains(module.key);

    final action = await showMenu<_RailAction>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        position.dx,
        position.dy,
      ),
      items: _tileMenuItems(_icons.hasCustomIcon(module.type), isFavorite, _downloading(module)),
    );

    if (action == null || !mounted) return;
    await _runTileAction(action, module, isFavorite);
  }

  /// True while [module]'s pack downloads. Removing it then would let the
  /// finished download bring the pack back.
  bool _downloading(GameModule module) {
    if (module.key.isEmpty) throw ArgumentError.value(module.key, 'module');
    if (!mounted) return false;
    return ref.read(packsProvider).jobs[module.key]?.running ?? false;
  }

  List<PopupMenuEntry<_RailAction>> _tileMenuItems(
    bool hasCustomIcon,
    bool isFavorite,
    bool downloading,
  ) {
    return [
      PopupMenuItem(
        value: _RailAction.pasteIcon,
        child: const Text('Icon from clipboard'),
      ),
      PopupMenuItem(
        value: _RailAction.pickIcon,
        child: const Text('Icon from file…'),
      ),
      // Only offered when there is something to undo, so the menu never
      // shows an action that would do nothing.
      if (hasCustomIcon)
        PopupMenuItem(
          value: _RailAction.resetIcon,
          child: const Text('Reset icon'),
        ),
      const PopupMenuDivider(),
      PopupMenuItem(
        value: _RailAction.toggleFavorite,
        child: Text(isFavorite ? 'Remove from favorites' : 'Add to favorites'),
      ),
      PopupMenuItem(
        value: _RailAction.category,
        child: const Text('Change category…'),
      ),
      PopupMenuItem(
        value: _RailAction.remove,
        enabled: !downloading,
        child: const Text('Remove…'),
      ),
    ];
  }

  Future<void> _runTileAction(
    _RailAction action,
    GameModule module,
    bool isFavorite,
  ) async {
    switch (action) {
      case _RailAction.pasteIcon:
        await _setIconFromClipboard(module);
      case _RailAction.pickIcon:
        await _setIconFromFile(module);
      case _RailAction.resetIcon:
        await _icons.clearIcon(module.type);
        setState(() {});
      case _RailAction.toggleFavorite:
        await _toggleFavorite(module, !isFavorite);
      case _RailAction.category:
        await _editCategory(module);
      case _RailAction.remove:
        // A download may have started while the menu was open.
        if (_downloading(module)) return;
        await RemoveGameDialog.run(context, module);
        await _load();
    }
  }

  Future<void> _setIconFromClipboard(GameModule module) async {
    final bytes = await Pasteboard.image;
    if (bytes == null) {
      _snack('No image in the clipboard');
      return;
    }

    await _icons.setIcon(module.type, bytes);
    _refreshImages();
  }

  Future<void> _setIconFromFile(GameModule module) async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: GameIconStore.supportedExtensions,
    );

    final path = result?.files.single.path;
    if (path == null) return;

    await _icons.setIcon(
      module.type,
      await File(path).readAsBytes(),
      extension: p.extension(path).replaceFirst('.', '').toLowerCase(),
    );
    _refreshImages();
  }

  /// Flutter caches decoded images by path, and the icon path never changes.
  void _refreshImages() {
    imageCache.clear();
    imageCache.clearLiveImages();
    if (mounted) setState(() {});
  }

  Future<void> _toggleFavorite(GameModule module, bool favorite) async {
    final config = _config;
    if (config == null) return;

    final favorites = _favorites.toSet();
    favorite ? favorites.add(module.key) : favorites.remove(module.key);

    await config.setGameFavorites(favorites.toList());
    await _load();
  }

  Future<void> _editCategory(GameModule module) async {
    final config = _config;
    if (config == null) return;

    final controller = TextEditingController(
      text: _categories[module.key] ?? '',
    );

    final value = await showDialog<String?>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Category for ${module.displayName}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'e.g. Gacha, Source 2',
              ),
              onSubmitted: (text) => Navigator.of(dialogContext).pop(text),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              children: [
                for (final name in _categories.values.toSet())
                  ActionChip(
                    label: Text(name),
                    onPressed: () => Navigator.of(dialogContext).pop(name),
                  ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(''),
            child: const Text('None'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (value == null) return;

    await config.setGameCategory(module.key, value.trim());
    await _load();
  }

  /// Every game with its pack state, to add one or repair it.
  Future<void> _showGamesPanel() async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Games'),
        content: const SizedBox(
          width: 520,
          child: SingleChildScrollView(child: GamesPanel()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    if (mounted) await _load();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}
