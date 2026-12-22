import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import 'nte_game_detection.dart';

/// What one directory listing told the scan, read in a single pass.
class _Listing {
  final List<String> dirs = [];
  bool hasIni = false;
  String? mods;
}

/// A directory waiting in the breadth-first scan.
class _Pending {
  final String path;
  final int depth;

  const _Pending(this.path, this.depth);
}

/// Finds the XXMI Mods folder of a game: `<xxmi or XXMI Launcher>/<sub>/Mods`
/// where `<sub>` (zzmi, wwmi, efmi) also holds `d3dx.ini`, so a stray Mods
/// folder never counts. The launcher's usual folders come first; only when
/// they hold nothing is every drive walked.
class XxmiModsDetection {
  /// How far below a drive root the `<sub>` folder may sit.
  static const int maxDepth = 6;
  static const int maxVisited = 200000;
  static const Duration timeLimit = Duration(seconds: 20);

  static const int _maxHits = 64;
  static const int _maxEntries = 100000;
  static const int _maxMounts = 4096;
  static const int _maxUsers = 64;

  static const Map<String, String> _subfolders = {'zzz': 'zzmi', 'ww': 'wwmi', 'endfield': 'efmi'};
  static const Set<String> _launcherNames = {'xxmi', 'xxmi launcher'};
  static const Set<String> _driveTypes = {
    'ext4',
    'btrfs',
    'xfs',
    'f2fs',
    'zfs',
    'ntfs',
    'ntfs3',
    'exfat',
    'vfat',
    'fuseblk',
  };
  static const List<String> _skipped = [
    '/proc',
    '/sys',
    '/dev',
    '/run',
    '/tmp',
    '/boot',
    '/efi',
    '/var',
    '/snap',
  ];

  /// The XXMI subfolder of [gameKey], lowercase.
  static String subfolderOf(String gameKey) {
    final sub = _subfolders[gameKey];
    if (sub == null) throw ArgumentError.value(gameKey, 'gameKey', 'not an XXMI game');
    if (sub.isEmpty) throw StateError('empty XXMI subfolder for $gameKey');
    return sub;
  }

  /// Every Mods folder found for [gameKey], sorted. Runs off the main
  /// isolate, which is throttled while the window is covered.
  static Future<List<String>> detect(String gameKey) async {
    final sub = subfolderOf(gameKey);
    final hits = await Isolate.run(() => findIn(sub, bases: fastPathBases(), roots: driveRoots()));
    if (hits.length > _maxHits) throw StateError('too many XXMI hits: ${hits.length}');
    return hits;
  }

  /// Hits under the launcher [bases] if any, else hits of a walk of [roots].
  static List<String> findIn(
    String sub, {
    required List<String> bases,
    required List<String> roots,
    int maxVisited = XxmiModsDetection.maxVisited,
    Duration timeLimit = XxmiModsDetection.timeLimit,
  }) {
    if (sub.isEmpty) throw ArgumentError.value(sub, 'sub', 'must not be empty');
    if (maxVisited <= 0) throw ArgumentError.value(maxVisited, 'maxVisited', 'must be positive');

    final fast = SplayTreeSet<String>();
    for (var i = 0; i < bases.length && i < _maxEntries; i++) {
      fast.addAll(_hitsUnder(bases[i], sub));
    }
    if (fast.isNotEmpty) return fast.toList();
    return _walk(sub, roots, maxVisited, timeLimit);
  }

  /// Breadth-first over every root at once, so shallow folders of all drives
  /// come before deep ones of the first. A folder that is itself a root is
  /// left to its own walk, and the system trees under `/` are never entered.
  static List<String> _walk(String sub, List<String> roots, int maxVisited, Duration limit) {
    if (sub.isEmpty) throw ArgumentError.value(sub, 'sub', 'must not be empty');
    if (roots.length > _maxMounts) throw ArgumentError.value(roots.length, 'roots', 'too many');

    final rootSet = roots.toSet();
    final queue = ListQueue<_Pending>();
    for (final root in rootSet) {
      queue.add(_Pending(root, 0));
    }
    final hits = SplayTreeSet<String>();
    final clock = Stopwatch()..start();
    for (var visited = 0; visited < maxVisited && queue.isNotEmpty; visited++) {
      if (clock.elapsed > limit || hits.length >= _maxHits) break;
      final next = queue.removeFirst();
      final listing = _list(next.path);
      if (listing == null) continue;
      final hit = _hitOf(next.path, listing, sub);
      if (hit != null) hits.add(hit);
      if (next.depth >= maxDepth) continue;
      for (final dir in listing.dirs) {
        if (queue.length >= maxVisited) break;
        if (rootSet.contains(dir) || _skipped.contains(dir)) continue;
        queue.add(_Pending(dir, next.depth + 1));
      }
    }
    return hits.toList();
  }

  /// The Mods folder when [dir] is `<launcher>/<sub>` with `d3dx.ini`.
  static String? _hitOf(String dir, _Listing listing, String sub) {
    if (dir.isEmpty) throw ArgumentError.value(dir, 'dir', 'must not be empty');
    if (sub.isEmpty) throw ArgumentError.value(sub, 'sub', 'must not be empty');
    if (!listing.hasIni || listing.mods == null) return null;
    if (p.basename(dir).toLowerCase() != sub) return null;
    final launcher = p.basename(p.dirname(dir)).toLowerCase();
    return _launcherNames.contains(launcher) ? listing.mods : null;
  }

  /// `<base>/<launcher>/<sub>/Mods` hits, for the fixed launcher folders.
  static List<String> _hitsUnder(String base, String sub) {
    if (base.isEmpty) return const [];
    if (sub.isEmpty) throw ArgumentError.value(sub, 'sub', 'must not be empty');

    final hits = <String>[];
    final top = _list(base);
    if (top == null) return hits;
    for (final launcher in top.dirs) {
      if (!_launcherNames.contains(p.basename(launcher).toLowerCase())) continue;
      final inner = _list(launcher);
      if (inner == null) continue;
      for (final dir in inner.dirs) {
        if (p.basename(dir).toLowerCase() != sub) continue;
        final listing = _list(dir);
        final hit = listing == null ? null : _hitOf(dir, listing, sub);
        if (hit != null) hits.add(hit);
      }
    }
    return hits;
  }

  /// One listing of [dir] without following symlinks; null when it cannot be
  /// read. A linked Mods folder still counts, it is only never entered.
  static _Listing? _list(String dir) {
    if (dir.isEmpty) throw ArgumentError.value(dir, 'dir', 'must not be empty');
    final List<FileSystemEntity> entries;
    try {
      entries = Directory(dir).listSync(followLinks: false);
    } on FileSystemException {
      return null;
    }
    if (entries.length > _maxEntries) return null;

    final listing = _Listing();
    for (final entry in entries) {
      final name = p.basename(entry.path).toLowerCase();
      if (entry is Directory) listing.dirs.add(entry.path);
      if (name == 'd3dx.ini' && entry is! Directory) listing.hasIni = true;
      if (name == 'mods' && (entry is Directory || _isDirLink(entry))) listing.mods = entry.path;
    }
    return listing;
  }

  static bool _isDirLink(FileSystemEntity entry) {
    if (entry is! Link) return false;
    try {
      return FileSystemEntity.isDirectorySync(entry.path);
    } on FileSystemException {
      return false;
    }
  }

  /// Folders the launcher installs into: `~/.local/share` and every Wine
  /// prefix's Roaming AppData on Linux, `%APPDATA%` on Windows.
  static List<String> fastPathBases() {
    final env = Platform.environment;
    if (Platform.isWindows) {
      final appData = env['APPDATA'];
      return appData == null || appData.isEmpty ? const [] : [appData];
    }
    final home = env['HOME'];
    if (home == null || home.isEmpty) return const [];

    final bases = [p.join(home, '.local', 'share')];
    final prefixes = NteGameDetection.winePrefixes();
    for (var i = 0; i < prefixes.length && i < _maxMounts; i++) {
      final users = _list(p.join(prefixes[i], 'drive_c', 'users'));
      if (users == null) continue;
      for (var u = 0; u < users.dirs.length && u < _maxUsers; u++) {
        bases.add(p.join(users.dirs[u], 'AppData', 'Roaming'));
      }
    }
    return bases;
  }

  /// Every real drive: drive letters on Windows, disk mounts on Linux.
  static List<String> driveRoots() {
    if (Platform.isWindows) {
      final roots = <String>[];
      for (var code = 0x41; code <= 0x5A; code++) {
        final root = '${String.fromCharCode(code)}:\\';
        if (Directory(root).existsSync()) roots.add(root);
      }
      return roots;
    }
    try {
      return mountPointsFrom(File('/proc/mounts').readAsStringSync());
    } on FileSystemException {
      return const ['/'];
    }
  }

  /// Mount points of disk filesystems in a `/proc/mounts` text, each once,
  /// without the system trees.
  static List<String> mountPointsFrom(String procMounts) {
    final lines = procMounts.split('\n');
    if (lines.length > _maxMounts * 4) {
      throw ArgumentError.value(lines.length, 'procMounts', 'too long');
    }

    final roots = <String>[];
    for (var i = 0; i < lines.length && roots.length < _maxMounts; i++) {
      final fields = lines[i].trim().split(RegExp(r'\s+'));
      if (fields.length < 3 || !_driveTypes.contains(fields[2])) continue;
      final mount = fields[1].replaceAllMapped(
        RegExp(r'\\([0-7]{3})'),
        (match) => String.fromCharCode(int.parse(match[1]!, radix: 8)),
      );
      if (mount.isEmpty || _isSkipped(mount) || roots.contains(mount)) continue;
      roots.add(mount);
    }
    return roots;
  }

  static bool _isSkipped(String path) {
    if (path.isEmpty) return true;
    for (final prefix in _skipped) {
      if (path == prefix || path.startsWith('$prefix/')) return true;
    }
    return false;
  }
}

/// [XxmiModsDetection.detect] behind an object, so a widget test can stand in
/// for the disk scan.
class XxmiModsDetector {
  const XxmiModsDetector();

  Future<List<String>> detect(String gameKey) => XxmiModsDetection.detect(gameKey);
}
