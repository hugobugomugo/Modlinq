import 'dart:convert';

import 'package:http/http.dart' as http;

import 'app_log.dart';

/// One page of results plus the total, so the UI knows when to stop asking.
class GameBananaPage {
  final List<GameBananaMod> mods;
  final int totalCount;
  final int page;
  final int perPage;

  const GameBananaPage({
    required this.mods,
    required this.totalCount,
    required this.page,
    required this.perPage,
  });

  bool get hasMore => page * perPage < totalCount;

  /// This page of a list that starts with the newest upload, as the last one
  /// when it reaches past [since].
  GameBananaPage endingAt(DateTime since) {
    final oldest = mods.lastOrNull?.addedAt;
    if (oldest == null || !oldest.isBefore(since)) return this;
    return GameBananaPage(
      mods: mods,
      totalCount: page * perPage,
      page: page,
      perPage: perPage,
    );
  }
}

/// A category a game groups its mods into, e.g. "Character Skins".
class GameBananaCategory {
  final int id;
  final String name;
  final String? iconUrl;
  final int? modCount;

  const GameBananaCategory({
    required this.id,
    required this.name,
    this.iconUrl,
    this.modCount,
  });

  factory GameBananaCategory.fromJson(Map<String, dynamic> json) =>
      GameBananaCategory(
        id: (json['_idRow'] ?? 0) as int,
        name: (json['_sName'] ?? '') as String,
        iconUrl: json['_sIconUrl'] as String?,
        modCount: json['_nItemCount'] as int?,
      );
}

/// A mod as listed by GameBanana.
class GameBananaMod {
  final int id;
  final String name;
  final String author;
  final String profileUrl;

  /// Grid-sized art, 530px wide where GameBanana has it.
  final String? thumbnailUrl;

  /// Best available art, kept as the mod's preview once it is installed: a
  /// library card is far larger than a marketplace tile, so the small variant
  /// the grid browses with looks upscaled there.
  final String? previewUrl;

  final String? category;

  /// The subcategory the uploader filed the mod under. For every supported
  /// game this is the character: "Mina", "Grey Talon", "Jane Doe". Null for
  /// mods that are not character-specific, such as HUD or map mods.
  final String? subCategory;
  final DateTime? updatedAt;

  /// First upload. Only known for mods straight from GameBanana, not stored.
  final DateTime? addedAt;

  /// Whether the submission has files at all. Pages, guides and WiPs show up
  /// in the same feed and cannot be installed.
  final bool hasFiles;

  final int likes;
  final int views;

  /// GameBanana's own "this has content ratings" flag, which in practice
  /// means adult content.
  final bool isAdult;

  const GameBananaMod({
    required this.id,
    required this.name,
    required this.author,
    required this.profileUrl,
    required this.hasFiles,
    this.thumbnailUrl,
    this.previewUrl,
    this.category,
    this.subCategory,
    this.updatedAt,
    this.addedAt,
    this.likes = 0,
    this.views = 0,
    this.isAdult = false,
  });

  /// Stands in for a mod that is only known by its id and its [name] in the
  /// library, to download it again.
  factory GameBananaMod.installed(int id, String name) {
    if (id <= 0) throw ArgumentError.value(id, 'id');
    if (name.isEmpty) throw ArgumentError.value(name, 'name');
    return GameBananaMod(
      id: id,
      name: name,
      author: '',
      profileUrl: 'https://gamebanana.com/mods/$id',
      hasFiles: true,
    );
  }

  static GameBananaMod fromJson(Map<String, dynamic> json) {
    final images = (json['_aPreviewMedia']?['_aImages'] as List?) ?? const [];
    final first = images.isEmpty ? null : images.first as Map<String, dynamic>;

    return GameBananaMod(
      id: (json['_idRow'] ?? 0) as int,
      name: (json['_sName'] ?? '') as String,
      author: (json['_aSubmitter']?['_sName'] ?? '') as String,
      profileUrl: (json['_sProfileUrl'] ?? '') as String,
      hasFiles: (json['_bHasFiles'] ?? false) as bool,
      // Not every image carries every variant - plenty of records only have
      // _sFile100 - so each size is picked from what is actually there.
      thumbnailUrl: _imageUrl(first, const [
        '_sFile530',
        '_sFile220',
        '_sFile',
        '_sFile100',
      ]),
      previewUrl: _imageUrl(first, const [
        '_sFile',
        '_sFile530',
        '_sFile220',
        '_sFile100',
      ]),
      category: json['_aRootCategory']?['_sName'] as String?,
      subCategory: json['_aSubCategory']?['_sName'] as String?,
      updatedAt: _dateOf(json['_tsDateModified'] ?? json['_tsDateAdded']),
      addedAt: _dateOf(json['_tsDateAdded']),
      likes: (json['_nLikeCount'] ?? 0) as int,
      views: (json['_nViewCount'] ?? 0) as int,
      isAdult: (json['_bHasContentRatings'] ?? false) as bool,
    );
  }

  /// The mod as the app stores it, for a queue that has to survive a restart.
  ///
  /// Not the API's shape: that one is GameBanana's `_sName`/`_idRow` record
  /// and only exists while a response is being parsed.
  Map<String, dynamic> toStored() => {
    'id': id,
    'name': name,
    'author': author,
    'profileUrl': profileUrl,
    'hasFiles': hasFiles,
    'thumbnailUrl': thumbnailUrl,
    'previewUrl': previewUrl,
    'category': category,
    'subCategory': subCategory,
    'updatedAt': updatedAt?.millisecondsSinceEpoch,
    'likes': likes,
    'views': views,
    'isAdult': isAdult,
  };

  static GameBananaMod fromStored(Map<String, dynamic> json) => GameBananaMod(
    id: (json['id'] ?? 0) as int,
    name: (json['name'] ?? '') as String,
    author: (json['author'] ?? '') as String,
    profileUrl: (json['profileUrl'] ?? '') as String,
    hasFiles: (json['hasFiles'] ?? true) as bool,
    thumbnailUrl: json['thumbnailUrl'] as String?,
    previewUrl: json['previewUrl'] as String?,
    category: json['category'] as String?,
    subCategory: json['subCategory'] as String?,
    updatedAt: json['updatedAt'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(json['updatedAt'] as int),
    likes: (json['likes'] ?? 0) as int,
    views: (json['views'] ?? 0) as int,
    isAdult: (json['isAdult'] ?? false) as bool,
  );

  /// First variant in [keys] the record actually carries.
  static String? _imageUrl(Map<String, dynamic>? image, List<String> keys) {
    if (image == null) return null;

    final base = image['_sBaseUrl'] as String?;
    if (base == null || base.isEmpty) return null;

    for (final key in keys) {
      final file = image[key] as String?;
      if (file != null && file.isNotEmpty) return '$base/$file';
    }

    return null;
  }

  static DateTime? _dateOf(Object? timestamp) => timestamp is int
      ? DateTime.fromMillisecondsSinceEpoch(timestamp * 1000)
      : null;
}

/// A downloadable file of a mod.
class GameBananaFile {
  final String name;
  final int size;
  final String downloadUrl;
  final String? md5;

  /// GameBanana's own scan verdict, `ok` when it found nothing.
  final String? analysisResult;

  /// Upload time. A file newer than the library copy is an update.
  final DateTime? addedAt;

  /// The uploader's label, which is what tells variants apart.
  final String? description;

  const GameBananaFile({
    required this.name,
    required this.size,
    required this.downloadUrl,
    this.md5,
    this.analysisResult,
    this.addedAt,
    this.description,
  });

  bool get isScanClean => analysisResult == null || analysisResult == 'ok';

  Map<String, dynamic> toStored() => {
    'name': name,
    'size': size,
    'downloadUrl': downloadUrl,
    'md5': md5,
    'analysisResult': analysisResult,
    'addedAt': addedAt?.millisecondsSinceEpoch,
    'description': description,
  };

  static GameBananaFile fromStored(Map<String, dynamic> json) => GameBananaFile(
    name: (json['name'] ?? '') as String,
    size: (json['size'] ?? 0) as int,
    downloadUrl: (json['downloadUrl'] ?? '') as String,
    md5: json['md5'] as String?,
    analysisResult: json['analysisResult'] as String?,
    addedAt: json['addedAt'] is int
        ? DateTime.fromMillisecondsSinceEpoch(json['addedAt'] as int)
        : null,
    description: json['description'] as String?,
  );

  static GameBananaFile fromJson(Map<String, dynamic> json) => GameBananaFile(
    name: (json['_sFile'] ?? '') as String,
    size: (json['_nFilesize'] ?? 0) as int,
    downloadUrl: (json['_sDownloadUrl'] ?? '') as String,
    md5: json['_sMd5Checksum'] as String?,
    analysisResult: json['_sAnalysisResult'] as String?,
    addedAt: GameBananaMod._dateOf(json['_tsDateAdded']),
    description: json['_sDescription'] as String?,
  );
}

/// GameBanana answered, but not with what was asked for.
class GameBananaStatusException extends http.ClientException {
  final int status;

  GameBananaStatusException(this.status, Uri uri)
    : super('GameBanana returned $status', uri);
}

/// Reads the public GameBanana API.
///
/// Replaces the embedded browser: the same catalogue, but the app can show its
/// own grid, verify checksums before unpacking and skip files GameBanana
/// flagged.
class GameBananaClient {
  final http.Client _client;

  GameBananaClient({http.Client? client}) : _client = client ?? http.Client();

  static const String base = 'https://gamebanana.com/apiv11';

  /// The Index endpoint's maximum. Fewer requests, fewer half-empty rows.
  static const int perPage = 50;

  /// Sort orders the Index endpoint understands.
  static const String sortNewest = 'Generic_LatestModified';
  static const String sortUploaded = 'Generic_Newest';
  static const String sortMostLiked = 'Generic_MostLiked';
  static const String sortMostDownloaded = 'Generic_MostDownloaded';

  /// The browsable catalogue: 50 per page, sortable, filterable by category
  /// and by a word in the name.
  ///
  /// The Subfeed endpoint mixes in tutorials and WiPs and caps out at 15 per
  /// page, which is why browsing uses this one.
  Future<GameBananaPage> index({
    required int gameId,
    int page = 1,
    String sort = sortNewest,
    int? categoryId,
    String? nameHas,
  }) async {
    final filters = <String, String>{
      '_aFilters[Generic_Game]': '$gameId',
      if (categoryId != null) '_aFilters[Generic_Category]': '$categoryId',
      if (nameHas != null) '_aFilters[Generic_Name]': 'contains,$nameHas',
    };

    final uri = Uri.parse('$base/Mod/Index').replace(
      queryParameters: {
        '_nPage': '$page',
        '_nPerpage': '$perPage',
        '_sSort': sort,
        ...filters,
      },
    );

    return _pageOf(await _get(uri), page);
  }

  /// Every mod uploaded since [since], ordered by [sort], all on one page.
  ///
  /// GameBanana cannot filter by date. Its own order by likes or downloads
  /// starts with the oldest mods, so a short span would hardly show up there.
  Future<GameBananaPage> uploadedSince(
    DateTime since, {
    required int gameId,
    required String sort,
    int? categoryId,
    String? nameHas,
  }) async {
    if (since.isAfter(DateTime.now())) throw ArgumentError.value(since, 'since');
    final found = <int, GameBananaMod>{};
    var complete = false;
    for (var first = 1; first <= maxSpanPages && !complete; first += _atOnce) {
      final pages = await Future.wait([
        for (var page = first; page < first + _atOnce; page++)
          index(
            gameId: gameId,
            page: page,
            sort: sortUploaded,
            categoryId: categoryId,
            nameHas: nameHas,
          ),
      ]);
      for (final page in pages) {
        for (final mod in page.mods) {
          if (!(mod.addedAt?.isBefore(since) ?? true)) found[mod.id] = mod;
        }
        complete = complete || !page.endingAt(since).hasMore;
      }
    }
    if (!complete) AppLog.warn('More than $maxSpanPages pages since $since');

    final rank = switch (sort) {
      sortMostLiked => {for (final mod in found.values) mod.id: mod.likes},
      sortMostDownloaded => await _downloads(found.keys.toList()),
      _ => throw ArgumentError.value(sort, 'sort', 'cannot be sorted here'),
    };
    final mods = found.values.toList()
      ..sort((a, b) => (rank[b.id] ?? 0).compareTo(rank[a.id] ?? 0));
    return GameBananaPage(
      mods: mods,
      totalCount: mods.length,
      page: 1,
      perPage: mods.length,
    );
  }

  /// Nearly twice the uploads of half a year in the busiest game.
  static const int maxSpanPages = 64;

  /// Requests that run side by side.
  static const int _atOnce = 8;

  Future<Map<int, int>> _downloads(List<int> modIds) async => {
    for (final row in await _multi(modIds, '_nDownloadCount'))
      if (row case {'_idRow': final int id, '_nDownloadCount': final int count})
        id: count,
  };

  /// Categories this game sorts its mods into, for the filter row.
  Future<List<GameBananaCategory>> categories(int gameId) async {
    final json = await _get(Uri.parse('$base/Game/$gameId/ProfilePage'));
    final categories = (json['_aModRootCategories'] as List?) ?? const [];

    return categories
        .cast<Map<String, dynamic>>()
        .map(GameBananaCategory.fromJson)
        .where((category) => category.id > 0)
        .toList();
  }

  /// The characters filed under [categoryId] that have mods, by name.
  Future<List<GameBananaCategory>> characters(int categoryId) async {
    if (categoryId <= 0) throw ArgumentError.value(categoryId, 'categoryId');
    final rows = await _getAs<List<dynamic>>(
      Uri.parse(
        '$base/Mod/Categories?_idCategoryRow=$categoryId'
        '&_sSort=a_to_z&_bShowEmpty=false',
      ),
    );
    return rows
        .whereType<Map<String, dynamic>>()
        .map(GameBananaCategory.fromJson)
        .where((character) => character.id > 0 && character.name.isNotEmpty)
        .toList();
  }

  /// Newest or most popular submissions of a game.
  Future<List<GameBananaMod>> feed({
    required int gameId,
    int page = 1,
    String sort = 'new',
  }) async {
    final uri = Uri.parse(
      '$base/Game/$gameId/Subfeed'
      '?_nPage=$page&_nPerpage=$perPage&_sSort=$sort',
    );

    return _records(await _get(uri));
  }

  /// Full-text search inside one game's mods, sorted by the server so the
  /// order holds across pages.
  Future<GameBananaPage> search({
    required int gameId,
    required String query,
    int page = 1,
    String sort = sortNewest,
  }) async {
    final order = _searchOrderOf(sort);
    final uri = Uri.parse(
      '$base/Util/Search/Results'
      '?_sModelName=Mod&_idGameRow=$gameId&_nPage=$page&_nPerpage=$perPage'
      '&_sOrder=$order&_sSearchString=${Uri.encodeComponent(query)}',
    );

    return _pageOf(await _get(uri), page);
  }

  /// Search knows its own orders, not the Index ones. "date" is the upload
  /// date, not the last change, and nothing sorts by downloads: search
  /// records carry no download count, so that falls back to likes.
  static String _searchOrderOf(String sort) => switch (sort) {
    sortNewest => 'date',
    sortMostLiked || sortMostDownloaded => 'popularity',
    _ => throw ArgumentError.value(sort, 'sort', 'not a known sort'),
  };

  /// Files attached to a mod, newest first as GameBanana returns them.
  ///
  /// A mod whose author archived every upload lists them only under
  /// `_aArchivedFiles`; they stay downloadable, so they are used when there is
  /// no current file.
  Future<List<GameBananaFile>> files(int modId) async {
    if (modId <= 0) throw ArgumentError.value(modId, 'modId', 'must be positive');

    final json = await _get(Uri.parse('$base/Mod/$modId/DownloadPage'));
    final current = json['_aFiles'];
    final archived = json['_aArchivedFiles'];
    final raw = current is List && current.isNotEmpty
        ? current
        : (archived is List ? archived : const <Object?>[]);
    if (raw.length > _maxFiles) {
      throw StateError('mod $modId lists ${raw.length} files');
    }

    final files = <GameBananaFile>[];
    for (final entry in raw) {
      if (entry is Map<String, dynamic>) files.add(GameBananaFile.fromJson(entry));
    }
    return files;
  }

  static const _maxFiles = 256;

  /// Longest a description fetch may take; the dialog shows its files
  /// meanwhile, so this only bounds how long the loading line stays.
  static const Duration descriptionTimeout = Duration(seconds: 15);

  /// Largest description response read. Real ones are a few KB of HTML.
  static const int maxDescriptionBytes = 512 * 1024;

  /// A mod's description as GameBanana stores it, HTML included, or null
  /// when it has none. Callers turn it into plain text; it is never rendered.
  Future<String?> description(
    int modId, {
    Duration timeout = descriptionTimeout,
  }) async {
    if (modId <= 0) throw ArgumentError.value(modId, 'modId', 'must be positive');
    if (timeout <= Duration.zero) throw ArgumentError.value(timeout, 'timeout');

    final uri = Uri.parse('$base/Mod/$modId?_csvProperties=_sText');
    final body = await _getCapped(uri, maxDescriptionBytes).timeout(timeout);

    final Object? json = jsonDecode(utf8.decode(body, allowMalformed: true));
    if (json is! Map<String, dynamic>) {
      throw FormatException('description of mod $modId is not an object');
    }

    final text = json['_sText'];
    return text is String && text.trim().isNotEmpty ? text : null;
  }

  /// The body of [uri], read no further than [maxBytes].
  Future<List<int>> _getCapped(Uri uri, int maxBytes) async {
    if (maxBytes <= 0) throw ArgumentError.value(maxBytes, 'maxBytes');

    final request = http.Request('GET', uri)
      ..headers['User-Agent'] = 'modlinq-marketplace';
    final response = await _client.send(request);
    final declared = response.contentLength;

    if (response.statusCode != 200 || (declared != null && declared > maxBytes)) {
      await response.stream.listen(null).cancel();
      if (response.statusCode != 200) {
        throw GameBananaStatusException(response.statusCode, uri);
      }
      throw StateError('$uri declares $declared bytes, over $maxBytes');
    }

    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > maxBytes) {
        throw StateError('$uri sent more than $maxBytes bytes');
      }
      bytes.addAll(chunk);
    }
    return bytes;
  }

  /// Frees the connection pool. The client is unusable afterwards.
  void close() => _client.close();

  /// Pages by the size the server reports, not the one asked for: search
  /// serves 15 no matter what `_nPerpage` says, and trusting the request ended
  /// paging after a third of the results.
  GameBananaPage _pageOf(Map<String, dynamic> json, int page) {
    if (page < 1) throw ArgumentError.value(page, 'page', 'must be 1 or more');

    final meta = json['_aMetadata'];
    final total = meta is Map ? meta['_nRecordCount'] : null;
    final served = meta is Map ? meta['_nPerpage'] : null;
    final size = served is int && served > 0 && served <= perPage
        ? served
        : perPage;

    return GameBananaPage(
      mods: _records(json),
      totalCount: total is int && total > 0 ? total : 0,
      page: page,
      perPage: size,
    );
  }

  List<GameBananaMod> _records(Map<String, dynamic> json) {
    final records = (json['_aRecords'] as List?) ?? const [];

    return records
        .cast<Map<String, dynamic>>()
        // Guides and WiPs share the feed with mods and have nothing to install.
        .where((record) => record['_sModelName'] == 'Mod')
        .map(GameBananaMod.fromJson)
        .toList();
  }

  /// Most tries per request. Under load GameBanana sometimes answers 200
  /// with an empty body; a second try a moment later usually gets the page.
  static const int _maxTries = 2;
  static const Duration _retryDelay = Duration(milliseconds: 500);

  /// What each of [modIds] is filed under, the narrowest category first:
  /// "Jane Doe", "Character Skins". Mods that are gone or hidden are left out.
  Future<Map<int, List<String>>> labels(List<int> modIds) async {
    if (modIds.any((id) => id <= 0)) throw ArgumentError.value(modIds, 'modIds');
    final labels = <int, List<String>>{};
    for (final row in await _multi(modIds, '_aCategory,_aSuperCategory')) {
      final names = [
        for (final key in const ['_aCategory', '_aSuperCategory'])
          if (row[key] case {'_sName': final String name}) name,
      ];
      if (row['_idRow'] case final int id when names.isNotEmpty) labels[id] = names;
    }
    return labels;
  }

  /// Looks up [properties] of all [modIds]. A mod that is gone is left out or
  /// has empty ones.
  Future<List<Map<String, dynamic>>> _multi(List<int> modIds, String properties) async {
    if (properties.isEmpty) throw ArgumentError.value(properties, 'properties');
    final rows = <Map<String, dynamic>>[];
    const step = perPage * _atOnce;
    for (var start = 0; start < modIds.length; start += step) {
      final group = modIds.skip(start).take(step).toList();
      final answers = await Future.wait([
        for (var i = 0; i < group.length; i += perPage)
          _getAs<List<dynamic>>(
            Uri.parse(
              '$base/Mod/Multi?_csvRowIds=${group.skip(i).take(perPage).join(',')}'
              '&_csvProperties=_idRow,$properties',
            ),
          ),
      ]);
      rows.addAll(answers.expand((rows) => rows).whereType<Map<String, dynamic>>());
    }
    return rows;
  }

  Future<Map<String, dynamic>> _get(Uri uri) => _getAs(uri);

  Future<T> _getAs<T extends Object>(Uri uri) async {
    if (!uri.hasScheme) throw ArgumentError.value(uri, 'uri', 'no scheme');

    for (var attempt = 1; attempt <= _maxTries; attempt++) {
      final res = await _client.get(
        uri,
        headers: const {'User-Agent': 'modlinq-marketplace'},
      );

      if (res.statusCode != 200) {
        throw GameBananaStatusException(res.statusCode, uri);
      }

      final decoded = _decode<T>(res.body);
      if (decoded != null) return decoded;
      if (attempt < _maxTries) await Future<void>.delayed(_retryDelay);
    }

    throw http.ClientException(
      'GameBanana sent an empty or broken answer, try again',
      uri,
    );
  }

  /// [body] as JSON, or null when it is empty, cut off or no [T].
  static T? _decode<T extends Object>(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final value = jsonDecode(body);
      return value is T ? value : null;
    } on FormatException {
      return null;
    }
  }
}
