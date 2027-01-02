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
import '../services/marketplace_queue.dart';
import '../theme/hud_widgets.dart';
import '../utils/mod_age.dart';
import '../utils/mod_updates_provider.dart';
import '../utils/state_providers.dart';
import 'components/age_filter_dialog.dart';
import 'components/character_filter_dialog.dart';
import 'components/marketplace_dialogs.dart';
import 'components/marketplace_tile.dart';
import 'components/mod_dialogs.dart';
import 'components/screen_header.dart';
import 'settings/settings_widgets.dart';

/// Browses GameBanana inside the app.
///
/// The catalogue is read through the public API, so the grid looks like the
/// rest of the app, downloads are verified against the published checksum, and
/// paging goes all the way through the catalogue instead of stopping after one
/// screenful. Installs run in an app-wide queue, which keeps them alive when
/// this screen goes away.
class MarketplaceScreen extends ConsumerStatefulWidget {
  /// Stands in for GameBanana in tests.
  final GameBananaClient? client;

  const MarketplaceScreen({super.key, this.client});

  @override
  ConsumerState<MarketplaceScreen> createState() => _MarketplaceScreenState();
}

class _MarketplaceScreenState extends ConsumerState<MarketplaceScreen> {
  late final GameBananaClient _client = widget.client ?? GameBananaClient();
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  /// GameBanana ids in the library. The open preview listens to it too.
  final ValueNotifier<Set<String>> _installed = ValueNotifier(const {});

  List<GameBananaMod> _mods = const [];
  List<GameBananaCategory> _categories = const [];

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

  /// Picked instead of [_categoryId]: a mod is filed under one of the two.
  GameBananaCategory? _character;
  List<GameBananaCategory> _characters = const [];
  String _query = '';
  ModAge? _age;

  /// The earliest upload [_age] lets through, fixed when a load starts so that
  /// all of its pages agree.
  DateTime? _since;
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
    _installed.dispose();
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

    // Progress only: the buttons and the queue window read it straight off
    // the queue.
    final signature = _queueSignature();
    if (signature == _lastQueueSignature) return;
    _lastQueueSignature = signature;

    final config = await ApiService.getConfigService();
    if (!mounted) return;

    setState(() {
      _installed.value = config.installedMarketplaceMods(_game.key).toSet();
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
      _since = _age?.since(DateTime.now());
    });

    final generation = _generation;
    final started = DateTime.now();
    try {
      final config = await ApiService.getConfigService();
      final page = await _fetchPage(1);
      final categories = _categories.isEmpty
          ? await _client.categories(_game.marketplaceGameId)
          : _categories;

      if (!mounted || generation != _generation) return;
      setState(() {
        _mods = page.mods;
        // GameBanana knows neither the age nor a second word.
        _total = _since == null && (_character == null || _words.length < 2)
            ? page.totalCount
            : 0;
        _hasMore = page.hasMore;
        _categories = categories;
        _installed.value = config.installedMarketplaceMods(_game.key).toSet();
        _isConfigured = _game.isConfigured(config);
        _isLoading = false;
      });

      await _fillScreen();

      AppLog.info(
        'Marketplace loaded ${page.mods.length} of ${page.totalCount} mods '
        'for ${_game.key} in ${DateTime.now().difference(started).inMilliseconds} ms',
        details:
            'sort: $_sort, category: ${_categoryId ?? 'all'}, '
            'character: ${_character?.name ?? 'any'}, '
            'age: ${_age?.label ?? 'any'}, '
            'query: ${_query.isEmpty ? '-' : _query}',
      );
    } catch (e, stack) {
      AppLog.error('Marketplace load failed', error: e, stack: stack);
      if (!mounted || generation != _generation) return;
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
      // An empty grid says "Loading" until here.
      if (mounted) setState(() {});
    }
  }

  /// 20 search pages are 300 results, 20 index pages 1000.
  static const int _maxFillPages = 20;

  /// Up to here a span is loaded whole and sorted here. Of a longer one enough
  /// shows up in GameBanana's own order.
  static const Duration _longestSortedSpan = Duration(days: 190);

  Future<GameBananaPage> _fetchPage(int page) async {
    if (page < 1) throw ArgumentError.value(page, 'page');
    final gameId = _game.marketplaceGameId;
    final since = _since;
    final newest = _sort == GameBananaClient.sortNewest;
    final categoryId = _character?.id ?? _categoryId;
    if (_query.isNotEmpty && _character == null) {
      final found = await _client.search(
        gameId: gameId,
        query: _query,
        page: page,
        sort: _sort,
      );
      return since != null && newest ? found.endingAt(since) : found;
    }

    if (since != null && newest) {
      final found = await _client.index(
        gameId: gameId,
        page: page,
        sort: GameBananaClient.sortUploaded,
        categoryId: categoryId,
        nameHas: _longestWord,
      );
      return found.endingAt(since);
    }
    if (since != null && DateTime.now().difference(since) <= _longestSortedSpan) {
      return _client.uploadedSince(
        since,
        gameId: gameId,
        sort: _sort,
        categoryId: categoryId,
        nameHas: _longestWord,
      );
    }
    return _client.index(
      gameId: gameId,
      page: page,
      sort: _sort,
      categoryId: categoryId,
      nameHas: _longestWord,
    );
  }

  /// The words of the search, without those of the picked character's name:
  /// not every mod of Ellen says so. GameBanana's filter takes no comma.
  Set<String> get _words {
    Set<String> split(String text) => text.toLowerCase().split(RegExp(r'[\s,]+')).toSet();
    return split(_query).difference({'', ...split(_character?.name ?? '')});
  }

  /// The search of GameBanana takes no character. Its filter does, but only
  /// with one word of the name: the other ones are checked here.
  String? get _longestWord =>
      _words.fold(null, (best, word) => word.length > (best?.length ?? 0) ? word : best);

  /// Grid contents after the filters that the API cannot do itself.
  ///
  /// Search is sorted server-side but takes no category, so the category is
  /// applied here whenever a query is active, over the pages loaded so far.
  /// The 18+ filter is always local, because the only marker the API exposes
  /// is per record.
  List<GameBananaMod> get _visibleMods {
    var mods = _mods;

    if (_hideAdult) mods = mods.where((mod) => !mod.isAdult).toList();

    final since = _since;
    if (since != null) {
      mods = mods.where((mod) => !(mod.addedAt?.isBefore(since) ?? true)).toList();
    }

    // Browsing for something new is the normal case, and a page of cards that
    // all read "Installed" is noise.
    if (_hideInstalled) {
      mods = mods.where((mod) => !_isInstalled(mod)).toList();
    }

    if (_character != null) {
      final words = _words;
      mods = mods.where((mod) {
        final name = mod.name.toLowerCase();
        return words.every(name.contains);
      }).toList();
    } else if (_query.isNotEmpty) {
      final category = _categoryNameOf(_categoryId);
      if (category != null) {
        mods = mods.where((mod) => mod.category == category).toList();
      }
    }

    return mods;
  }

  String? _categoryNameOf(int? id) {
    if (id == null) return null;

    for (final category in _categories) {
      if (category.id == id) return category.name;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    // Switching games switches catalogues; the feed must follow.
    ref.listen(selectedGameProvider, (previous, next) {
      if (previous != next) {
        setState(() {
          _categories = const [];
          _categoryId = null;
          _characters = const [];
          _character = null;
        });
        unawaited(_load());
      }
    });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ScreenHeader(
          title: 'Marketplace',
          status: [if (_total > 0) HudLabel('$_total mods')],
          actions: _buildActions(),
        ),
        if (!_isConfigured)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: HudBanner(
              lead: 'No game folder',
              text:
                  'Browsing works, installing does not: set the '
                  '${_game.displayName} folder in Settings first.',
              action: OutlinedButton(
                onPressed: () =>
                    ref.read(tabIndexProvider.notifier).setValue(2),
                child: const Text('Open settings'),
              ),
            ),
          ),
        _buildControls(),
        Expanded(child: _buildBody()),
      ],
    );
  }

  List<Widget> _buildActions() {
    final pending = _queue.pending.length;
    if (!mounted) throw StateError('actions built while unmounted');
    return [
      if (_queue.value.isNotEmpty)
        Tooltip(
          message: 'Show the download queue',
          child: OutlinedButton(
            onPressed: () => unawaited(_showQueue()),
            child: Text(pending > 0 ? '$pending in queue' : 'Queue'),
          ),
        ),
      if (_isConfigured)
        Tooltip(
          message: 'Download newer uploads of every mod installed from here',
          child: OutlinedButton(
            onPressed: _checkingUpdates ? null : _updateAll,
            child: Text(_checkingUpdates ? 'Checking…' : 'Update all'),
          ),
        ),
    ];
  }

  void _search(String value) {
    final query = value.trim();
    if (query == _query) return;
    setState(() => _query = query);
    unawaited(_load());
  }

  /// Sort and filter stay put while searching, because a search over 5000 mods
  /// needs them more than the unfiltered list does.
  Widget _buildControls() {
    final filters = _activeFilters();
    if (!_sortLabels.containsKey(_sort)) throw StateError('no label for $_sort');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          HudSearchField(
            controller: _searchController,
            hint: 'Search GameBanana',
            onSubmitted: _search,
          ),
          Builder(
            builder: (chip) => HudChip(
              label: 'Sort: ${_sortLabels[_sort]}',
              onPressed: () => unawaited(_pickSort(chip)),
            ),
          ),
          Builder(
            builder: (chip) => HudChip(
              label: filters.isEmpty ? 'Filter' : 'Filter: ${filters.join(', ')}',
              selected: filters.isNotEmpty,
              onPressed: () => unawaited(_pickFilter(chip)),
            ),
          ),
          HudChip(
            label: _character?.name ?? 'Any character',
            selected: _character != null,
            onPressed: () => unawaited(_pickCharacter()),
          ),
          HudChip(
            label: _age?.label ?? 'Any age',
            selected: _age != null,
            onPressed: () => unawaited(_pickAge()),
          ),
          if (_query.isNotEmpty) SettingNote('Results for "$_query"'),
        ],
      ),
    );
  }

  List<String> _activeFilters() => [
    ?_categoryNameOf(_categoryId),
    if (_hideAdult) 'no 18+',
    if (_hideInstalled) 'not installed',
  ];

  Future<void> _pickSort(BuildContext chip) async {
    final picked = await showHudMenu<String>(
      chip,
      items: [
        for (final entry in _sortLabels.entries)
          hudMenuItem(entry.key, entry.value, checked: entry.key == _sort),
      ],
    );
    if (picked == null || picked == _sort || !mounted) return;
    setState(() => _sort = picked);
    // Browse and search are both sorted server-side: a fresh first page.
    unawaited(_load());
  }

  Future<void> _pickCharacter() async {
    // The dialog shows what went wrong, also when it did before it was open.
    final characters = _loadCharacters()..ignore();
    final picked = await showDialog<CharacterChoice>(
      context: context,
      builder: (_) =>
          CharacterFilterDialog(characters: characters, current: _character),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _character = picked.character;
      _categoryId = null;
    });
    unawaited(_load());
  }

  Future<List<GameBananaCategory>> _loadCharacters() async {
    if (_characters.isEmpty) {
      _characters = await _client.characters(_game.marketplaceCharactersId);
    }
    return _characters;
  }

  Future<void> _pickAge() async {
    final picked = await showDialog<AgeChoice>(
      context: context,
      builder: (_) => AgeFilterDialog(current: _age),
    );
    if (picked == null || !mounted) return;
    setState(() => _age = picked.age);
    unawaited(_load());
  }

  Future<void> _pickFilter(BuildContext chip) async {
    final picked = await showHudMenu<String>(
      chip,
      items: [
        hudMenuItem('adult', 'Hide 18+', checked: _hideAdult),
        hudMenuItem('installed', 'Hide installed', checked: _hideInstalled),
        const PopupMenuDivider(),
        hudMenuItem('category:', 'All categories', checked: _categoryId == null),
        for (final category in _categories)
          hudMenuItem(
            'category:${category.id}',
            category.name,
            checked: _categoryId == category.id,
          ),
      ],
    );
    if (picked != null && mounted) _onFilterSelected(picked);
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
    final hadCharacter = _character != null;
    setState(() {
      _categoryId = id.isEmpty ? null : int.tryParse(id);
      _character = null;
    });

    // The index endpoint filters by category server-side; search does not.
    if (_query.isEmpty || hadCharacter) unawaited(_load());
  }

  Widget _buildBody() {
    if (_isLoading) return const HudLoading('Loading mods');
    final error = _error;
    if (error != null) {
      return HudNotice(
        title: 'GameBanana did not answer',
        text: error,
        actions: [
          FilledButton(onPressed: _load, child: const Text('Try again')),
        ],
      );
    }

    final mods = _visibleMods;
    if (mods.isNotEmpty) return _buildGrid(mods);
    if (_isFilling && _hasMore) return const HudLoading('Loading mods');
    return HudNotice(
      title: _mods.isEmpty ? 'Nothing found' : 'Everything here is filtered out',
    );
  }

  Widget _buildGrid(List<GameBananaMod> mods) {
    return GridView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: MarketplaceTile.maxWidth,
        mainAxisExtent: MarketplaceTile.height,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      // One extra cell says that the next page is on its way.
      itemCount: mods.length + (_hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= mods.length) return const HudLoading('Loading more');
        final mod = mods[index];
        return MarketplaceTile(
          mod: mod,
          installed: _isInstalled(mod),
          onOpen: () => unawaited(_showPreview(mod)),
          action: _buildInstallButton(mod),
        );
      },
    );
  }

  Widget _buildInstallButton(GameBananaMod mod, {bool primary = false}) =>
      MarketplaceInstallButton(
        mod: mod,
        gameKey: _game.key,
        queue: _queue,
        installed: _installed,
        primary: primary,
        onInstall: _isConfigured ? () => unawaited(_enqueue(mod)) : null,
        onRetry: _retry,
      );

  /// Whether the library holds this mod, as recorded at install time.
  ///
  /// Deliberately not "the queue says the job finished": that job stays in the
  /// queue for the rest of the session, so a mod installed and then deleted
  /// kept reading "Installed" until the app was restarted. The queue writes
  /// the record before it marks a job done, and finishing a job reloads this
  /// list, so config alone is both correct and up to date.
  bool _isInstalled(GameBananaMod mod) => _installed.value.contains('${mod.id}');

  Future<void> _showQueue() => showDialog<void>(
    context: context,
    builder: (_) => MarketplaceQueueDialog(queue: _queue, onRetry: _retry),
  );

  Future<void> _showPreview(GameBananaMod mod) => showDialog<void>(
    context: context,
    builder: (_) => MarketplacePreview(
      mod: mod,
      installed: _installed,
      action: _buildInstallButton(mod, primary: true),
      onOpenPage: () => unawaited(_openProfile(mod)),
    ),
  );

  Future<void> _openProfile(GameBananaMod mod) async {
    if (mod.profileUrl.isEmpty) return;

    final opened = await launchUrl(
      Uri.parse(mod.profileUrl),
      mode: LaunchMode.externalApplication,
    );
    if (!opened) _snack('Could not open the browser', isError: true);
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

  /// Queues a newer upload of every marketplace mod that has one. Files
  /// GameBanana flagged are left out: each would need a question of its own.
  Future<void> _updateAll() async {
    setState(() => _checkingUpdates = true);
    try {
      final updates = ref.read(modUpdatesProvider.notifier);
      if (!await updates.check(force: true)) {
        _snack('GameBanana did not answer, try again later', isError: true);
        return;
      }
      if (!mounted) return;
      final found = await ref.read(modUpdatesProvider.future);
      if (!mounted) return;
      final n = await queueUpdates(context, updates, found.values);
      _snack(
        found.isEmpty
            ? 'Every marketplace mod is up to date'
            : 'Updating $n mod${n == 1 ? '' : 's'}',
      );
    } catch (e) {
      _snack('Update check failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _checkingUpdates = false);
    }
  }

  /// GameBanana scans uploads; a non-ok verdict is worth a stop, not a block.
  Future<bool> _confirmFlaggedFile(GameBananaFile file) async {
    if (!mounted) return false;
    return askUser(
      context,
      title: 'Flagged by GameBanana',
      text:
          '${file.name} was classified as "${file.analysisResult}". That is '
          'often harmless, a bundled .exe for example, but it can also be '
          'malware.',
      cancel: 'Cancel',
      action: 'Download anyway',
      danger: true,
    );
  }

  void _snack(String message, {bool isError = false}) {
    if (!mounted) return;

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(hudSnackBar(context, message, failed: isError));
  }
}
