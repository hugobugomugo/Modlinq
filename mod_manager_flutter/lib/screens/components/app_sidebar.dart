import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;

import '../../core/app_version.dart';
import '../../games/game_icon_store.dart';
import '../../games/game_module.dart';
import '../../games/game_rail.dart';
import '../../games/game_registry.dart';
import '../../l10n/app_localizations.dart';
import '../../packs/packs_provider.dart';
import '../../services/api_service.dart';
import '../../services/config_service.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_widgets.dart';
import '../../theme/pixel_border.dart';
import '../../utils/state_providers.dart';
import 'games_panel.dart';
import 'remove_game_dialog.dart';
import 'update_dialog.dart';

/// The one column on the left: the installed games, the pages of the app and
/// the version.
///
/// Order, favourites, categories and icons of the games are the user's.
class AppSidebar extends ConsumerStatefulWidget {
  const AppSidebar({super.key});

  @override
  ConsumerState<AppSidebar> createState() => _AppSidebarState();
}

enum _GameAction { pasteIcon, pickIcon, resetIcon, toggleFavorite, category, remove }

class _AppSidebarState extends ConsumerState<AppSidebar> {
  static const double _width = 180;
  static const double _compactWidth = 64;

  ConfigService? _config;
  List<String> _order = const [];
  List<String> _favorites = const [];
  Map<String, String> _categories = const {};

  /// The icons the user set, by game, with the time each file was written:
  /// a new icon keeps the old path.
  Map<String, (File, DateTime)> _icons = const {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final config = await ref.read(configServiceProvider.future);
    if (!mounted) return;

    setState(() {
      _config = config;
      _order = config.gameOrder;
      _favorites = config.gameFavorites;
      _categories = config.gameCategories;
      _icons = _readIcons();
    });
  }

  Map<String, (File, DateTime)> _readIcons() {
    final store = ref.read(gameIconStoreProvider);
    final icons = <String, (File, DateTime)>{};
    for (final module in GameRegistry.modules) {
      final path = store.iconPathFor(module.type);
      if (path == null) continue;
      final file = File(path);
      icons[module.key] = (file, file.lastModifiedSync());
    }
    return icons;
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
    final colors = HudColors.of(context);
    final compact = ref.watch(sidebarCollapsedProvider);

    return Container(
      width: compact ? _compactWidth : _width,
      decoration: BoxDecoration(
        color: colors.rail,
        border: Border(right: BorderSide(color: colors.line, width: PixelBorder.width)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [..._gameList(compact), ..._viewList(compact)],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
            child: _footer(compact),
          ),
        ],
      ),
    );
  }

  Widget _groupName(String name, bool compact) {
    if (compact) return const SizedBox(height: 12);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
      child: HudLabel(name),
    );
  }

  List<Widget> _gameList(bool compact) {
    final loc = context.loc;
    final packs = ref.watch(packsProvider);
    final selected = ref.watch(selectedGameProvider);
    final groups = _groups;
    return [
      if (groups.isEmpty) _groupName(loc.t('navigation.games'), compact),
      for (final group in groups) ...[
        _groupName(
          group.isFavorites
              ? loc.t('navigation.favorites')
              : group.name ?? loc.t('navigation.games'),
          compact,
        ),
        for (final module in group.games)
          _gameEntry(module, packs, selected: module.type == selected, compact: compact),
      ],
      HudNavEntry(
        label: loc.t('navigation.add_game'),
        code: const Text('+', style: HudText.label),
        dimmed: true,
        compact: compact,
        onPressed: () => unawaited(_showGamesPanel()),
      ),
    ];
  }

  Widget _gameEntry(
    GameModule module,
    PacksState packs, {
    required bool selected,
    required bool compact,
  }) {
    final job = packs.jobs[module.key];
    final running = job != null && job.running;
    if (running && (job.progress < 0 || job.progress > 1)) {
      throw StateError('progress of ${module.key} out of range');
    }
    final failed = job?.error != null || !(packs.statuses[module.key]?.usable ?? true);
    final broken = failed && !running;

    return GestureDetector(
      key: ValueKey('sidebar-game-${module.key}'),
      onSecondaryTapDown: (details) => unawaited(_showGameMenu(module, details.globalPosition)),
      child: HudNavEntry(
        label: module.sidebarName,
        code: _gameCode(module),
        state: running
            ? Text('${(job.progress * 100).round()}%')
            : broken
            ? Icon(Icons.warning_sharp, size: 12, color: HudColors.of(context).warning)
            : null,
        tooltip: broken
            ? context.loc.t('navigation.game_broken', params: {'game': module.displayName})
            : module.displayName,
        selected: selected,
        dimmed: running || broken,
        compact: compact,
        onPressed: () => unawaited(_select(module)),
      ),
    );
  }

  /// The user's own icon, or the short label of the game.
  Widget _gameCode(GameModule module) {
    const size = 20.0;
    final code = Text(module.shortLabel, style: HudText.label);
    final icon = _icons[module.key];
    if (icon == null) return code;

    final (file, changed) = icon;
    return Image.file(
      file,
      key: ValueKey(changed),
      width: size,
      height: size,
      fit: BoxFit.contain,
      cacheHeight: (size * MediaQuery.devicePixelRatioOf(context)).round(),
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, _, _) => code,
    );
  }

  List<Widget> _viewList(bool compact) {
    final loc = context.loc;
    final tab = ref.watch(tabIndexProvider);
    final views = [
      (loc.t('navigation.mods'), Icons.grid_view_sharp),
      (loc.t('navigation.marketplace'), Icons.storefront_sharp),
      (loc.t('navigation.settings'), Icons.settings_sharp),
    ];
    return [
      _groupName(loc.t('navigation.view'), compact),
      for (final (index, (label, icon)) in views.indexed)
        HudNavEntry(
          label: label,
          code: compact ? Icon(icon) : null,
          selected: index == tab,
          compact: compact,
          onPressed: () => ref.read(tabIndexProvider.notifier).setValue(index),
        ),
    ];
  }

  /// The running version, with a button above it once a check found a newer
  /// one.
  Widget _footer(bool compact) {
    final loc = context.loc;
    final toggle = IconButton(
      tooltip: loc.t(compact ? 'navigation.expand' : 'navigation.collapse'),
      onPressed: () => ref.read(sidebarCollapsedProvider.notifier).setValue(!compact),
      icon: Icon(compact ? Icons.chevron_right_sharp : Icons.chevron_left_sharp),
    );
    if (compact) return Center(child: toggle);

    final update = ref.watch(updateCheckProvider);
    final version = update?.info?.version;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (update != null && update.hasUpdate && version != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: FilledButton(
              onPressed: () => unawaited(UpdateDialog.show(context, update)),
              child: Text(
                loc.t('navigation.update', params: {'version': version}),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        Row(
          children: [
            const SizedBox(width: 10),
            const Expanded(child: HudLabel('v$appVersion')),
            toggle,
          ],
        ),
      ],
    );
  }

  Future<void> _select(GameModule module) async {
    if (ref.read(selectedGameProvider) == module.type) return;

    await ApiService.setCurrentGame(module.type);
  }

  Future<void> _showGameMenu(GameModule module, Offset position) async {
    final isFavorite = _favorites.contains(module.key);

    final action = await showMenu<_GameAction>(
      context: context,
      popUpAnimationStyle: AnimationStyle.noAnimation,
      position: RelativeRect.fromLTRB(position.dx, position.dy, position.dx, position.dy),
      items: [
        hudMenuItem(_GameAction.pasteIcon, 'Icon from clipboard'),
        hudMenuItem(_GameAction.pickIcon, 'Icon from file…'),
        // Only offered when there is something to undo, so the menu never
        // shows an action that would do nothing.
        if (_icons.containsKey(module.key)) hudMenuItem(_GameAction.resetIcon, 'Reset icon'),
        const PopupMenuDivider(height: 10),
        hudMenuItem(
          _GameAction.toggleFavorite,
          isFavorite ? 'Remove from favorites' : 'Add to favorites',
        ),
        hudMenuItem(_GameAction.category, 'Change category…'),
        hudMenuItem(_GameAction.remove, 'Remove…', enabled: !_downloading(module)),
      ],
    );

    if (action == null || !mounted) return;
    await _runGameAction(action, module, isFavorite);
  }

  /// True while [module]'s pack downloads. Removing it then would let the
  /// finished download bring the pack back.
  bool _downloading(GameModule module) {
    if (module.key.isEmpty) throw ArgumentError.value(module.key, 'module');
    if (!mounted) return false;
    return ref.read(packsProvider).jobs[module.key]?.running ?? false;
  }

  Future<void> _runGameAction(_GameAction action, GameModule module, bool isFavorite) async {
    switch (action) {
      case _GameAction.pasteIcon:
        await _setIconFromClipboard(module);
      case _GameAction.pickIcon:
        await _setIconFromFile(module);
      case _GameAction.resetIcon:
        await ref.read(gameIconStoreProvider).clearIcon(module.type);
        await _load();
      case _GameAction.toggleFavorite:
        await _toggleFavorite(module, !isFavorite);
      case _GameAction.category:
        await _editCategory(module);
      case _GameAction.remove:
        // A download may have started while the menu was open.
        if (_downloading(module)) return;
        await RemoveGameDialog.run(context, module);
        await _load();
    }
  }

  Future<void> _setIconFromClipboard(GameModule module) async {
    final bytes = await Pasteboard.image;
    if (bytes == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(hudSnackBar(context, 'No image in the clipboard', failed: true));
      return;
    }

    final _ = await ref.read(gameIconStoreProvider).setIcon(module.type, bytes);
    await _reloadIcons();
  }

  Future<void> _setIconFromFile(GameModule module) async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: GameIconStore.supportedExtensions,
    );

    final path = result?.files.single.path;
    if (path == null || !mounted) return;

    final _ = await ref
        .read(gameIconStoreProvider)
        .setIcon(
          module.type,
          await File(path).readAsBytes(),
          extension: p.extension(path).replaceFirst('.', '').toLowerCase(),
        );
    await _reloadIcons();
  }

  /// Flutter caches decoded images by path, and the icon path never changes.
  Future<void> _reloadIcons() async {
    imageCache.clear();
    imageCache.clearLiveImages();
    if (mounted) await _load();
  }

  Future<void> _toggleFavorite(GameModule module, bool favorite) async {
    final config = _config;
    if (config == null) return;

    final favorites = _favorites.toSet();
    final _ = favorite ? favorites.add(module.key) : favorites.remove(module.key);

    await config.setGameFavorites(favorites.toList());
    await _load();
  }

  Future<void> _editCategory(GameModule module) async {
    final config = _config;
    if (config == null) return;

    final value = await showDialog<String>(
      context: context,
      builder: (_) => _CategoryDialog(
        game: module.displayName,
        current: _categories[module.key] ?? '',
        known: _categories.values.toSet().toList(),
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
}

/// Asks under which heading a game is listed. Closes with the name, or with
/// an empty one for no category.
class _CategoryDialog extends StatefulWidget {
  final String game;
  final String current;

  /// Categories other games already have.
  final List<String> known;

  const _CategoryDialog({required this.game, required this.current, required this.known});

  @override
  State<_CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends State<_CategoryDialog> {
  late final TextEditingController _name = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _close(String name) => Navigator.of(context).pop(name);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Category for ${widget.game}'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              decoration: const InputDecoration(hintText: 'e.g. Gacha, Source 2'),
              onSubmitted: _close,
            ),
            if (widget.known.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final name in widget.known)
                      HudChip(label: name, onPressed: () => _close(name)),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => _close(''), child: const Text('No category')),
        FilledButton(onPressed: () => _close(_name.text), child: const Text('Save')),
      ],
    );
  }
}
