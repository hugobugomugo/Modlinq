import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../games/game_module.dart';
import '../games/game_registry.dart';
import '../services/api_service.dart';
import '../services/app_log.dart';
import '../services/archive_service.dart';
import '../services/gamebanana_client.dart';
import '../services/marketplace_installer.dart';
import '../services/marketplace_queue.dart';
import '../utils/state_providers.dart';
import 'components/mod_cover_image.dart';

/// Browses GameBanana inside the app.
///
/// The catalogue is read through the public API, so the grid looks like the
/// rest of the app, downloads are verified against the published checksum, and
/// paging goes all the way through the catalogue instead of stopping after one
/// screenful. Installs run in an app-wide queue, which keeps them alive when
/// this screen goes away.
class MarketplaceScreen extends ConsumerStatefulWidget {
  const MarketplaceScreen({super.key});

  @override
  ConsumerState<MarketplaceScreen> createState() => _MarketplaceScreenState();
}

class _MarketplaceScreenState extends ConsumerState<MarketplaceScreen> {
  final GameBananaClient _client = GameBananaClient();
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  List<GameBananaMod> _mods = const [];
  List<GameBananaCategory> _categories = const [];
  Set<String> _installedIds = const {};

  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _isFilling = false;

  /// Bumped by every fresh load, so a page still in flight for the previous
  /// query or sort is dropped instead of appended to the new results.
  int _generation = 0;
  bool _hasMore = false;
  bool _isConfigured = true;
  int _page = 1;
  int _total = 0;
  String? _error;
  String _sort = GameBananaClient.sortNewest;
  int? _categoryId;
  String _query = '';
  bool _hideAdult = false;
  bool _hideInstalled = false;
  bool _checkingUpdates = false;

  /// Resolved once, while the widget is still mounted: `ref` is unusable
  /// from dispose(), and the listener has to come off there.
  late final MarketplaceQueue _queue = ref.read(marketplaceQueueProvider);

  GameModule get _game => GameRegistry.of(ref.read(selectedGameProvider));

  static const Map<String, String> _sortLabels = {
    GameBananaClient.sortNewest: 'Newest',
    GameBananaClient.sortMostLiked: 'Most liked',
    GameBananaClient.sortMostDownloaded: 'Most downloaded',
  };

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _queue.addListener(_onQueueChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    // The queue itself is app-wide and must survive this screen.
    _queue.removeListener(_onQueueChanged);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  /// What the queue looks like ignoring progress, so a download does not make
  /// the screen re-read the config a hundred times on its way to 100%.
  String _queueSignature() => _queue.value
      .map((job) => '${job.gameKey}/${job.mod.id}:${job.status.name}')
      .join(',');

  String _lastQueueSignature = '';

  Future<void> _onQueueChanged() async {
    if (!mounted) return;

    final signature = _queueSignature();
    if (signature == _lastQueueSignature) {
      // Progress only: the tiles and the queue window read it straight off
      // the queue, so a plain rebuild is enough.
      setState(() {});
      return;
    }
    _lastQueueSignature = signature;

    final config = await ApiService.getConfigService();
    if (!mounted) return;

    setState(() {
      _installedIds = config.installedMarketplaceMods(_game.key).toSet();
    });
  }

  /// Loads the next page a little before the user hits the bottom, so
  /// scrolling through thousands of mods never stalls on an empty screen.
  void _onScroll() {
    if (!_scrollController.hasClients || _isLoadingMore || !_hasMore) return;

    if (_nearBottom()) unawaited(_fillScreen());
  }

  bool _nearBottom() {
    // Everything filtered out shows a message instead of the grid.
    if (!_scrollController.hasClients) return _visibleMods.isEmpty;

    final position = _scrollController.position;
    return position.pixels > position.maxScrollExtent - _prefetchDistance;
  }

  static const double _prefetchDistance = 600;

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _error = null;
      _page = 1;
      _generation += 1;
    });

    final started = DateTime.now();
    try {
      final config = await ApiService.getConfigService();
      final page = await _fetchPage(1);
      final categories = _categories.isEmpty
          ? await _client.categories(_game.marketplaceGameId)
          : _categories;

      if (!mounted) return;
      setState(() {
        _mods = page.mods;
        _total = page.totalCount;
        _hasMore = page.hasMore;
        _categories = categories;
        _installedIds = config.installedMarketplaceMods(_game.key).toSet();
        _isConfigured = _game.isConfigured(config);
        _isLoading = false;
      });

      await _fillScreen();

      AppLog.info(
        'Marketplace loaded ${page.mods.length} of ${page.totalCount} mods '
        'for ${_game.key} in ${DateTime.now().difference(started).inMilliseconds} ms',
        details:
            'sort: $_sort, category: ${_categoryId ?? 'all'}, '
            'query: ${_query.isEmpty ? '-' : _query}',
      );
    } catch (e, stack) {
      AppLog.error('Marketplace load failed', error: e, stack: stack);
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _isLoading = false;
      });
    }
  }

  /// Appends the next page; false when paging should stop for now.
  Future<bool> _loadMore() async {
    if (!mounted || _isLoading || _isLoadingMore || !_hasMore) return false;

    final generation = _generation;
    setState(() => _isLoadingMore = true);

    try {
      final page = await _fetchPage(_page + 1);
      if (!mounted) return false;
      if (generation != _generation) {
        // A fresh load started meanwhile; its own fill may have bailed on
        // this one, so the caller keeps going against the new results.
        setState(() => _isLoadingMore = false);
        return true;
      }

      setState(() {
        _page += 1;
        // The API pages by offset, so a mod added while browsing can show up
        // twice; ids keep the grid honest.
        final known = _mods.map((mod) => mod.id).toSet();
        _mods = [
          ..._mods,
          ...page.mods.where((mod) => !known.contains(mod.id)),
        ];
        _hasMore = page.hasMore;
        _isLoadingMore = false;
      });
      return true;
    } catch (e, stack) {
      AppLog.warn('Marketplace next page failed', details: '$e\n$stack');
      if (mounted) setState(() => _isLoadingMore = false);
      return false;
    }
  }

  /// Keeps pulling pages until the grid reaches past the bottom of the
  /// window.
  ///
  /// Loading the next page is driven by scrolling, and a grid that fits the
  /// window never scrolls: a 15-result search page, or a page that "Hide
  /// installed" emptied, would otherwise stop the grid there for good.
  Future<void> _fillScreen() async {
    if (_isFilling) return;

    _isFilling = true;
    try {
      for (var i = 0; i < _maxFillPages; i++) {
        // The grid has to lay out the last page before its extent is known.
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || _isLoading || !_hasMore || !_nearBottom()) return;
        if (!await _loadMore()) return;
      }
    } finally {
      _isFilling = false;
    }
  }

  /// 20 search pages are 300 results, 20 index pages 1000.
  static const int _maxFillPages = 20;

  Future<GameBananaPage> _fetchPage(int page) => _query.isEmpty
      ? _client.index(
          gameId: _game.marketplaceGameId,
          page: page,
          sort: _sort,
          categoryId: _categoryId,
        )
      : _client.search(
          gameId: _game.marketplaceGameId,
          query: _query,
          page: page,
        );

  /// Grid contents after the filters that the API cannot do itself.
  ///
  /// Search results come back unsorted and unfiltered — GameBanana's search
  /// endpoint takes neither a sort nor a category — so sort and category are
  /// applied here whenever a query is active. The 18+ filter is always local,
  /// because the only marker the API exposes is per record.
  List<GameBananaMod> get _visibleMods {
    var mods = _mods;

    if (_hideAdult) mods = mods.where((mod) => !mod.isAdult).toList();

    // Browsing for something new is the normal case, and a page of cards that
    // all read "Installed" is noise.
    if (_hideInstalled) {
      mods = mods.where((mod) => !_isInstalled(mod)).toList();
    }

    if (_query.isNotEmpty) {
      final category = _categoryNameOf(_categoryId);
      if (category != null) {
        mods = mods.where((mod) => mod.category == category).toList();
      }

      mods = [...mods]..sort(_compareForSort);
    }

    return mods;
  }

  int _compareForSort(GameBananaMod a, GameBananaMod b) => switch (_sort) {
    GameBananaClient.sortMostLiked => b.likes.compareTo(a.likes),
    GameBananaClient.sortMostDownloaded => b.views.compareTo(a.views),
    _ => (b.updatedAt ?? DateTime(1970)).compareTo(
      a.updatedAt ?? DateTime(1970),
    ),
  };

  String? _categoryNameOf(int? id) {
    if (id == null) return null;

    for (final category in _categories) {
      if (category.id == id) return category.name;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = ref.watch(isDarkModeProvider);

    // Switching games switches catalogues; the feed must follow.
    ref.listen(selectedGameProvider, (previous, next) {
      if (previous != next) {
        setState(() {
          _categories = const [];
          _categoryId = null;
        });
        unawaited(_load());
      }
    });

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeader(isDarkMode),
          const SizedBox(height: 12),
          if (!_isConfigured) _buildNotConfiguredBanner(isDarkMode),
          _buildControls(isDarkMode),
          const SizedBox(height: 12),
          Expanded(child: _buildBody(isDarkMode)),
        ],
      ),
    );
  }

  Widget _buildHeader(bool isDarkMode) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildTitleRow(isDarkMode),
              const SizedBox(height: 3),
              Text(
                '${_game.displayName} · ${_total > 0 ? '$_total mods' : 'GameBanana ${_game.marketplaceGameId}'}',
                style: TextStyle(fontSize: 11, color: Colors.grey[600]),
              ),
            ],
          ),
        ),
        _buildSearchBox(),
      ],
    );
  }

  static const _chipSpinner = SizedBox(
    width: 12,
    height: 12,
    child: CircularProgressIndicator(strokeWidth: 2),
  );

  Widget _buildTitleRow(bool isDarkMode) {
    final pending = _queue.pending.length;

    return Row(
      children: [
        Text(
          'Marketplace',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: isDarkMode ? Colors.grey[100] : Colors.grey[900],
          ),
        ),
        if (_queue.value.isNotEmpty) ...[
          const SizedBox(width: 10),
          ActionChip(
            visualDensity: VisualDensity.compact,
            onPressed: () => _showQueue(isDarkMode),
            tooltip: 'Show the download queue',
            avatar: pending > 0
                ? _chipSpinner
                : const Icon(Icons.history_rounded, size: 14),
            label: Text(
              pending > 0 ? '$pending in queue' : 'Queue',
              style: const TextStyle(fontSize: 11),
            ),
          ),
        ],
        if (_game.caps.usesPakMods && _isConfigured) ...[
          const SizedBox(width: 10),
          ActionChip(
            visualDensity: VisualDensity.compact,
            onPressed: _checkingUpdates ? null : _updateAll,
            tooltip: 'Download newer uploads of every mod installed '
                'from here',
            avatar: _checkingUpdates
                ? _chipSpinner
                : const Icon(Icons.system_update_alt_rounded, size: 14),
            label: Text(
              _checkingUpdates ? 'Checking…' : 'Update all',
              style: const TextStyle(fontSize: 11),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSearchBox() {
    return SizedBox(
      width: 280,
      height: 38,
      child: TextField(
        controller: _searchController,
        decoration: InputDecoration(
          hintText: 'Search GameBanana…',
          hintStyle: const TextStyle(fontSize: 12),
          prefixIcon: const Icon(Icons.search, size: 18),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _query = '');
                    unawaited(_load());
                  },
                ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        style: const TextStyle(fontSize: 12),
        onSubmitted: (value) {
          setState(() => _query = value.trim());
          unawaited(_load());
        },
      ),
    );
  }

  Widget _buildNotConfiguredBanner(bool isDarkMode) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.orange.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(Icons.folder_off_rounded, size: 17, color: Colors.orange[700]),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Browsing works, installing does not: set the ${_game.displayName} '
              'folder in Settings first.',
              style: TextStyle(fontSize: 12, color: Colors.orange[700]),
            ),
          ),
          TextButton(
            onPressed: () => ref.read(tabIndexProvider.notifier).setValue(2),
            child: const Text('Open settings'),
          ),
        ],
      ),
    );
  }

  /// Sort and filter stay put while searching, because a search over 5000 mods
  /// needs them more than the unfiltered list does.
  Widget _buildControls(bool isDarkMode) {
    return Row(
      children: [
        _buildSortMenu(isDarkMode),
        const SizedBox(width: 10),
        _buildFilterMenu(isDarkMode),
        const Spacer(),
        if (_query.isNotEmpty)
          Text(
            'Results for "$_query"',
            style: TextStyle(fontSize: 11, color: Colors.grey[600]),
          ),
      ],
    );
  }

  Widget _buildSortMenu(bool isDarkMode) {
    return PopupMenuButton<String>(
      initialValue: _sort,
      tooltip: 'Sort by',
      onSelected: (value) {
        setState(() => _sort = value);
        // A server-side sort needs a fresh page; a search is sorted here.
        _query.isEmpty ? _load() : setState(() {});
      },
      itemBuilder: (context) => [
        for (final entry in _sortLabels.entries)
          PopupMenuItem(value: entry.key, child: Text(entry.value)),
      ],
      child: _controlChip(
        icon: Icons.sort_rounded,
        label: 'Sort by: ${_sortLabels[_sort]}',
        isDarkMode: isDarkMode,
      ),
    );
  }

  Widget _buildFilterMenu(bool isDarkMode) {
    final activeFilters = [
      if (_categoryId != null) _categoryNameOf(_categoryId),
      if (_hideAdult) 'no 18+',
      if (_hideInstalled) 'not installed',
    ].whereType<String>().toList();

    return PopupMenuButton<String>(
      tooltip: 'Filter',
      onSelected: _onFilterSelected,
      itemBuilder: (context) => [
        PopupMenuItem(
          value: 'category:',
          child: _checkableRow('All categories', _categoryId == null),
        ),
        for (final category in _categories)
          PopupMenuItem(
            value: 'category:${category.id}',
            child: _checkableRow(category.name, _categoryId == category.id),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'adult',
          child: _checkableRow('Hide 18+', _hideAdult),
        ),
        PopupMenuItem(
          value: 'installed',
          child: _checkableRow('Hide installed', _hideInstalled),
        ),
      ],
      child: _controlChip(
        icon: Icons.filter_list_rounded,
        label: activeFilters.isEmpty
            ? 'Filter'
            : 'Filter: ${activeFilters.join(', ')}',
        isDarkMode: isDarkMode,
        isActive: activeFilters.isNotEmpty,
      ),
    );
  }

  void _onFilterSelected(String value) {
    if (value == 'adult') {
      setState(() => _hideAdult = !_hideAdult);
      return;
    }

    if (value == 'installed') {
      setState(() => _hideInstalled = !_hideInstalled);
      // Hiding can leave the page nearly empty, which would stall paging.
      if (_hideInstalled) unawaited(_fillScreen());
      return;
    }

    final id = value.substring('category:'.length);
    setState(() => _categoryId = id.isEmpty ? null : int.tryParse(id));

    // The index endpoint filters by category server-side; search does not.
    if (_query.isEmpty) unawaited(_load());
  }

  Widget _checkableRow(String label, bool selected) => Row(
    children: [
      Icon(
        selected ? Icons.check_rounded : Icons.remove,
        size: 15,
        color: selected ? const Color(0xFF0EA5E9) : Colors.transparent,
      ),
      const SizedBox(width: 8),
      Text(label),
    ],
  );

  Widget _controlChip({
    required IconData icon,
    required String label,
    required bool isDarkMode,
    bool isActive = false,
  }) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: isActive
          ? const Color(0xFF0EA5E9).withValues(alpha: 0.15)
          : isDarkMode
          ? Colors.white.withValues(alpha: 0.04)
          : Colors.black.withValues(alpha: 0.04),
      borderRadius: BorderRadius.circular(9),
      border: Border.all(
        color: isActive
            ? const Color(0xFF0EA5E9).withValues(alpha: 0.4)
            : isDarkMode
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.06),
      ),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 15,
          color: isActive ? const Color(0xFF38BDF8) : Colors.grey[500],
        ),
        const SizedBox(width: 7),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: isActive ? const Color(0xFF38BDF8) : Colors.grey[400],
          ),
        ),
        const SizedBox(width: 4),
        Icon(Icons.expand_more_rounded, size: 15, color: Colors.grey[600]),
      ],
    ),
  );

  Widget _buildBody(bool isDarkMode) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }

    if (_error != null) return _buildError(_error!);

    final mods = _visibleMods;

    if (mods.isEmpty) {
      return Center(
        child: Text(
          _mods.isEmpty ? 'Nothing found' : 'Everything here is filtered out',
          style: TextStyle(fontSize: 12, color: Colors.grey[600]),
        ),
      );
    }

    return _buildGrid(mods, isDarkMode);
  }

  Widget _buildError(String error) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.cloud_off_rounded, size: 34, color: Colors.grey[600]),
          const SizedBox(height: 10),
          Text(
            error,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: Colors.grey[600]),
          ),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: _load, child: const Text('Retry')),
        ],
      ),
    );
  }

  Widget _buildGrid(List<GameBananaMod> mods, bool isDarkMode) {
    return GridView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.only(bottom: 20),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        // Wide enough for a cover that shows what the mod does and for two
        // lines of title: at 230 the art was a stamp and most names ended in
        // an ellipsis.
        maxCrossAxisExtent: 300,
        mainAxisExtent: _tileCoverHeight + _tileFooterHeight,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      // One extra cell carries the "loading more" spinner.
      itemCount: mods.length + (_hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= mods.length) {
          return const Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }

        return _buildCard(mods[index], isDarkMode);
      },
    );
  }

  /// Cover art of a tile. 16:9 at the widest column the grid allows.
  static const double _tileCoverHeight = 300 * 9 / 16;

  /// Title (two lines), author line and the install button below the cover.
  static const double _tileFooterHeight = 97;

  Widget _buildCard(GameBananaMod mod, bool isDarkMode) {
    final isInstalled = _isInstalled(mod);

    return InkWell(
      onTap: () => _showPreview(mod, isDarkMode),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        decoration: BoxDecoration(
          color: isDarkMode ? const Color(0xFF111114) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isInstalled
                ? const Color(0xFF10B981).withValues(alpha: 0.5)
                : isDarkMode
                ? Colors.white.withValues(alpha: 0.07)
                : Colors.black.withValues(alpha: 0.06),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildTileCover(mod, isInstalled),
            _buildTileFooter(mod, isInstalled, isDarkMode),
          ],
        ),
      ),
    );
  }

  Widget _buildTileCover(GameBananaMod mod, bool isInstalled) {
    final thumbnailUrl = mod.thumbnailUrl;
    return Stack(
      children: [
        SizedBox(
          height: _tileCoverHeight,
          width: double.infinity,
          child: thumbnailUrl == null
              ? Container(
                  color: Colors.black.withValues(alpha: 0.2),
                  child: Icon(
                    Icons.image_not_supported_outlined,
                    color: Colors.grey[700],
                  ),
                )
              : ModCoverImage.network(
                  thumbnailUrl,
                  errorBuilder: (_, _, _) => Container(
                    color: Colors.black.withValues(alpha: 0.2),
                  ),
                ),
        ),
        if (isInstalled)
          Positioned(
            top: 8,
            left: 8,
            child: _badge('Installed', const Color(0xFF10B981)),
          ),
        if (mod.isAdult)
          Positioned(
            top: 8,
            right: 8,
            child: _badge('18+', Colors.pink.shade700),
          ),
      ],
    );
  }

  Widget _buildTileFooter(GameBananaMod mod, bool isInstalled, bool isDarkMode) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 30,
            child: Text(
              mod.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.25,
                fontWeight: FontWeight.w700,
                color: isDarkMode ? Colors.grey[200] : Colors.grey[900],
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '@${mod.author}${mod.likes > 0 ? '  ♥ ${mod.likes}' : ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10, color: Colors.grey[600]),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 29,
            child: _buildInstallButton(
              mod,
              _queue.jobFor(mod.id, _game.key),
              isInstalled,
            ),
          ),
        ],
      ),
    );
  }

  /// Whether the library holds this mod, as recorded at install time.
  ///
  /// Deliberately not "the queue says the job finished": that job stays in the
  /// queue for the rest of the session, so a mod installed and then deleted
  /// kept reading "Installed" until the app was restarted. The queue writes
  /// the record before it marks a job done, and finishing a job reloads this
  /// list, so config alone is both correct and up to date.
  bool _isInstalled(GameBananaMod mod) => _installedIds.contains('${mod.id}');

  /// Everything the queue is working on, or already finished this session.
  ///
  /// The chip in the header only says how many are left; this says which, how
  /// far along each one is and what went wrong with the ones that failed.
  Future<void> _showQueue(bool isDarkMode) {
    return showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: isDarkMode ? const Color(0xFF111114) : Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 560),
          child: ListenableBuilder(
            listenable: _queue,
            builder: (context, _) => _buildQueueBody(isDarkMode),
          ),
        ),
      ),
    );
  }

  Widget _buildQueueBody(bool isDarkMode) {
    final jobs = _queue.value.reversed.toList();
    final finished = jobs.where((job) => job.isFinished).length;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 10, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Download queue',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: isDarkMode ? Colors.grey[100] : Colors.grey[900],
                  ),
                ),
              ),
              if (finished > 0)
                TextButton(
                  onPressed: _queue.clearFinished,
                  child: const Text(
                    'Clear finished',
                    style: TextStyle(fontSize: 11),
                  ),
                ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, size: 18),
                tooltip: 'Close',
              ),
            ],
          ),
        ),
        if (jobs.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 18, 24),
            child: Text(
              'Nothing queued.',
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
            ),
          )
        else
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 14),
              itemCount: jobs.length,
              separatorBuilder: (_, _) => const SizedBox(height: 2),
              itemBuilder: (context, index) =>
                  _buildQueueRow(jobs[index], isDarkMode),
            ),
          ),
      ],
    );
  }

  Widget _buildQueueRow(MarketplaceJob job, bool isDarkMode) {
    return ListTile(
      dense: true,
      leading: _buildQueueThumbnail(job.mod.thumbnailUrl),
      title: Text(
        job.mod.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: isDarkMode ? Colors.grey[200] : Colors.grey[900],
        ),
      ),
      subtitle: Text(
        _queueStatusOf(job),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          color: job.status == MarketplaceJobStatus.failed
              ? Colors.red[400]
              : Colors.grey[600],
        ),
      ),
      trailing: _buildQueueTrailing(job),
    );
  }

  Widget _buildQueueThumbnail(String? thumbnail) {
    return SizedBox(
      width: 54,
      height: 34,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: thumbnail == null
            ? Container(color: Colors.black.withValues(alpha: 0.25))
            : ModCoverImage.network(
                thumbnail,
                errorBuilder: (_, _, _) =>
                    Container(color: Colors.black.withValues(alpha: 0.25)),
              ),
      ),
    );
  }

  Widget _buildQueueTrailing(MarketplaceJob job) {
    return switch (job.status) {
      MarketplaceJobStatus.running => SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2, value: job.progress),
      ),
      MarketplaceJobStatus.queued => const Icon(
        Icons.schedule_rounded,
        size: 16,
      ),
      MarketplaceJobStatus.done => const Icon(
        Icons.check_rounded,
        size: 16,
        color: Color(0xFF10B981),
      ),
      MarketplaceJobStatus.failed => IconButton(
        onPressed: () => _retry(job),
        icon: const Icon(Icons.refresh_rounded, size: 16),
        tooltip: 'Retry',
      ),
    };
  }

  /// One line per job: which game it is for, and where it got to.
  String _queueStatusOf(MarketplaceJob job) {
    final game = GameRegistry.of(GameTypeX.fromKey(job.gameKey)).displayName;

    return switch (job.status) {
      MarketplaceJobStatus.queued => '$game · waiting',
      MarketplaceJobStatus.running =>
        job.progress == null
            ? '$game · downloading'
            : '$game · ${(job.progress! * 100).round()}%',
      MarketplaceJobStatus.done =>
        '$game · installed as "${job.installedAs ?? job.mod.name}"',
      MarketplaceJobStatus.failed => '$game · ${job.error ?? 'failed'}',
    };
  }

  /// The mod at full size, because a grid tile cannot show either the art or
  /// the title properly.
  ///
  /// Rebuilt from the queue while it is open, so an install started here
  /// shows its progress without closing the dialog.
  Future<void> _showPreview(GameBananaMod mod, bool isDarkMode) {
    return showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: isDarkMode ? const Color(0xFF111114) : Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 720),
          child: ListenableBuilder(
            listenable: _queue,
            builder: (context, _) => _buildPreviewBody(mod, isDarkMode),
          ),
        ),
      ),
    );
  }

  Widget _buildPreviewBody(GameBananaMod mod, bool isDarkMode) {
    final isInstalled = _isInstalled(mod);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildPreviewArt(mod, isInstalled),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            child: _buildPreviewDetails(mod, isInstalled, isDarkMode),
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewArt(GameBananaMod mod, bool isInstalled) {
    final art = mod.previewUrl ?? mod.thumbnailUrl;

    return Stack(
      children: [
        // Contain, not cover: the point of opening this is seeing the
        // whole picture, including the parts the tile cropped away.
        Container(
          height: 380,
          width: double.infinity,
          color: Colors.black,
          child: art == null
              ? Icon(
                  Icons.image_not_supported_outlined,
                  color: Colors.grey[700],
                )
              : ModCoverImage.network(
                  art,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => Icon(
                    Icons.broken_image_outlined,
                    color: Colors.grey[700],
                  ),
                ),
        ),
        Positioned(
          top: 8,
          right: 8,
          child: IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, size: 18),
            style: IconButton.styleFrom(
              backgroundColor: Colors.black.withValues(alpha: 0.55),
              foregroundColor: Colors.white,
            ),
            tooltip: 'Close',
          ),
        ),
        if (isInstalled)
          Positioned(
            top: 12,
            left: 12,
            child: _badge('Installed', const Color(0xFF10B981)),
          ),
        if (mod.isAdult)
          Positioned(
            bottom: 12,
            left: 12,
            child: _badge('18+', Colors.pink.shade700),
          ),
      ],
    );
  }

  Widget _buildPreviewDetails(
    GameBananaMod mod,
    bool isInstalled,
    bool isDarkMode,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          mod.name,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: isDarkMode ? Colors.grey[100] : Colors.grey[900],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '@${mod.author}',
          style: TextStyle(fontSize: 12, color: Colors.grey[600]),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            if (mod.subCategory != null) _chip(mod.subCategory!),
            if (mod.category != null) _chip(mod.category!),
            if (mod.likes > 0) _chip('♥ ${mod.likes}'),
            if (mod.views > 0) _chip('${mod.views} views'),
            if (mod.updatedAt != null) _chip(_dateOf(mod.updatedAt!)),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            SizedBox(
              height: 34,
              child: _buildInstallButton(
                mod,
                _queue.jobFor(mod.id, _game.key),
                isInstalled,
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              height: 34,
              child: OutlinedButton.icon(
                onPressed: () => _openProfile(mod),
                icon: const Icon(Icons.open_in_new_rounded, size: 15),
                label: const Text(
                  'GameBanana page',
                  style: TextStyle(fontSize: 11),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _openProfile(GameBananaMod mod) async {
    if (mod.profileUrl.isEmpty) return;

    final opened = await launchUrl(
      Uri.parse(mod.profileUrl),
      mode: LaunchMode.externalApplication,
    );
    if (!opened) _snack('Could not open the browser', isError: true);
  }

  static String _dateOf(DateTime value) =>
      '${value.day.toString().padLeft(2, '0')}.'
      '${value.month.toString().padLeft(2, '0')}.${value.year}';

  Widget _chip(String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: Colors.grey.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(label, style: TextStyle(fontSize: 11, color: Colors.grey[500])),
  );

  Widget _badge(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.9),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      label,
      style: const TextStyle(
        fontSize: 9,
        fontWeight: FontWeight.w800,
        color: Colors.white,
      ),
    ),
  );

  Widget _buildInstallButton(
    GameBananaMod mod,
    MarketplaceJob? job,
    bool isInstalled,
  ) {
    final status = job?.status;

    if (status == MarketplaceJobStatus.queued ||
        status == MarketplaceJobStatus.running) {
      final progress = job?.progress;
      final label = status == MarketplaceJobStatus.queued
          ? 'Queued'
          : progress == null
          ? 'Installing…'
          : '${(progress * 100).round()}%';

      return OutlinedButton.icon(
        onPressed: null,
        icon: SizedBox(
          width: 12,
          height: 12,
          child: CircularProgressIndicator(strokeWidth: 2, value: progress),
        ),
        label: Text(label, style: const TextStyle(fontSize: 11)),
      );
    }

    if (job != null && status == MarketplaceJobStatus.failed) {
      return OutlinedButton.icon(
        onPressed: () => _retry(job),
        icon: const Icon(Icons.refresh_rounded, size: 15),
        label: const Text('Retry', style: TextStyle(fontSize: 11)),
        style: OutlinedButton.styleFrom(foregroundColor: Colors.red[400]),
      );
    }

    if (isInstalled) {
      return OutlinedButton.icon(
        onPressed: () => _enqueue(mod),
        icon: const Icon(Icons.check_rounded, size: 15),
        label: const Text('Installed', style: TextStyle(fontSize: 11)),
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xFF10B981),
        ),
      );
    }

    return ElevatedButton.icon(
      onPressed: !mod.hasFiles || !_isConfigured ? null : () => _enqueue(mod),
      icon: const Icon(Icons.download_rounded, size: 15),
      label: Text(
        mod.hasFiles ? 'Install' : 'No files',
        style: const TextStyle(fontSize: 11),
      ),
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF0EA5E9),
        foregroundColor: Colors.white,
      ),
    );
  }

  /// Picks the file and confirms a flagged one here, while the user is still
  /// looking at the card. From then on the install needs no UI at all.
  Future<void> _enqueue(GameBananaMod mod) async {
    try {
      final files = await _client.files(mod.id);
      final installable = files
          .where((file) => ArchiveService.isArchiveFile(file.name))
          .toList();

      if (installable.isEmpty) {
        _snack('No supported archive attached to "${mod.name}"', isError: true);
        return;
      }

      final file = installable.first;
      if (!file.isScanClean && !await _confirmFlaggedFile(file)) return;

      AppLog.info(
        'Queued "${mod.name}" (${mod.id}) for ${_game.key}',
        details:
            'file: ${file.name}, ${file.size} bytes, '
            'scan: ${file.analysisResult ?? 'unknown'}',
      );

      _queue.enqueue(mod, file, _game.key);
      if (mounted) setState(() {});
    } catch (e) {
      _snack('$e', isError: true);
    }
  }

  /// A failed update is retried as an update; a fresh install would land next
  /// to the old copy as "Name (2)".
  void _retry(MarketplaceJob job) {
    final replaces = job.replaces;
    if (replaces == null) {
      unawaited(_enqueue(job.mod));
      return;
    }

    _queue.enqueue(job.mod, job.file, job.gameKey, replaces: replaces);
    setState(() {});
  }

  /// Queues a newer upload of every marketplace mod that has one.
  ///
  /// Old Deadlock skins broke the camera after a game update and the fix was
  /// a newer upload of the same mod, so checking 90 mods by hand is not an
  /// option. A mod with several new files has variants, and which one the
  /// user had is not recorded, so those are picked in one dialog. Flagged
  /// files are left out: each would need a confirmation of its own.
  Future<void> _updateAll() async {
    setState(() => _checkingUpdates = true);

    try {
      final gameKey = _game.key;
      final updates = await MarketplaceInstaller.findUpdates(
        _game.type,
        _client,
      );

      final ready = <(GameBananaMod, GameBananaFile, String)>[];
      final variants =
          <({GameBananaMod mod, List<GameBananaFile> files, String name})>[];
      var flagged = 0;

      for (final update in updates) {
        final clean = update.files.where((file) => file.isScanClean).toList();
        flagged += update.files.length - clean.length;

        if (clean.length == 1) {
          ready.add((update.mod, clean.single, update.name));
        } else if (clean.length > 1) {
          variants.add((mod: update.mod, files: clean, name: update.name));
        }
      }

      if (variants.isNotEmpty) {
        final picked = await _pickVariants(variants);
        for (final variant in variants) {
          final file = picked[variant.name];
          if (file != null) ready.add((variant.mod, file, variant.name));
        }
      }

      for (final (mod, file, name) in ready) {
        _queue.enqueue(mod, file, gameKey, replaces: name);
      }

      AppLog.info(
        'Update check for $gameKey: ${updates.length} with newer files, '
        '${ready.length} queued',
        details: ready.map((r) => '${r.$3}: ${r.$2.name}').join('\n'),
      );

      final n = ready.length;
      _snack(switch ((n, flagged)) {
        _ when updates.isEmpty => 'Every marketplace mod is up to date',
        (_, 0) => 'Updating $n mod${n == 1 ? '' : 's'}',
        _ =>
          'Updating $n mod${n == 1 ? '' : 's'}, $flagged file'
              '${flagged == 1 ? '' : 's'} skipped: flagged by GameBanana',
      });
    } catch (e) {
      _snack('Update check failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _checkingUpdates = false);
    }
  }

  /// One dropdown per mod with several new files, first file preselected.
  ///
  /// Returns the chosen file per library name; null means skip that mod, and
  /// cancelling skips them all.
  Future<Map<String, GameBananaFile?>> _pickVariants(
    List<({GameBananaMod mod, List<GameBananaFile> files, String name})>
    variants,
  ) async {
    if (!mounted) return const {};

    final choice = <String, GameBananaFile?>{
      for (final variant in variants) variant.name: variant.files.first,
    };

    String labelOf(GameBananaFile file) {
      final description = file.description?.trim() ?? '';
      return description.isEmpty ? file.name : '$description (${file.name})';
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Pick variants to update'),
          content: SizedBox(
            width: 640,
            child: ListView(
              shrinkWrap: true,
              children: [
                const Text(
                  'These mods have several new files. Which variant you had is '
                  'not recorded, so check each pick.',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 12),
                for (final variant in variants) ...[
                  Text(
                    variant.name,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  DropdownButton<GameBananaFile?>(
                    isExpanded: true,
                    value: choice[variant.name],
                    onChanged: (file) =>
                        setDialogState(() => choice[variant.name] = file),
                    items: [
                      for (final file in variant.files)
                        DropdownMenuItem(
                          value: file,
                          child: Text(
                            labelOf(file),
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      const DropdownMenuItem(
                        value: null,
                        child: Text(
                          'Skip this mod',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Skip these'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Update'),
            ),
          ],
        ),
      ),
    );

    return confirmed == true ? choice : const {};
  }

  /// GameBanana scans uploads; a non-ok verdict is worth a stop, not a block.
  Future<bool> _confirmFlaggedFile(GameBananaFile file) async {
    if (!mounted) return false;

    final proceed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Flagged by GameBanana'),
        content: Text(
          '${file.name} was classified as "${file.analysisResult}". That is '
          'often harmless, a bundled .exe for example, but it can also be '
          'malware.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Download anyway'),
          ),
        ],
      ),
    );

    return proceed ?? false;
  }

  void _snack(String message, {bool isError = false}) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.red[700] : null,
      ),
    );
  }
}
