import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

/// Most `/proc` entries looked at in one check. Far past any pid count.
const int _maxProcEntries = 65536;

/// Answers whether a game binary is currently running.
///
/// The mod loader is a DLL the game maps at process start, so a loader this
/// app writes while the game is already up does nothing until the next launch.
/// Without this check that is a silent no-op: the app reports success, the
/// game stays vanilla, and the user has no way to connect the two.
class GameProcessWatch {
  /// Lists processes matching an image name. Replaced in tests.
  final Future<ProcessResult> Function(String exe) _list;

  /// Whether this platform can be asked at all: Windows through `tasklist`,
  /// Linux through `/proc`, where Wine and Proton keep the Windows exe path
  /// as argv[0].
  final bool _supported;

  /// Where pids are read from. Set means the `/proc` scan is used.
  final String? _procRoot;

  GameProcessWatch({
    Future<ProcessResult> Function(String exe)? list,
    bool? supported,
    String? procRoot,
  })  : _list = list ?? _tasklist,
        _supported = supported ?? (Platform.isWindows || Platform.isLinux),
        _procRoot = procRoot ?? (list == null && Platform.isLinux ? '/proc' : null);

  static Future<ProcessResult> _tasklist(String exe) =>
      Process.run('tasklist', ['/NH', '/FI', 'IMAGENAME eq $exe']);

  /// True when [exe] shows up in the process list. Never throws: a failed
  /// lookup means "unknown", and unknown is treated as not running.
  Future<bool> isRunning(String exe) async {
    if (!_supported || exe.isEmpty) return false;

    try {
      final procRoot = _procRoot;
      if (procRoot != null) return await _scanInBackground(procRoot, exe);

      final result = await _list(exe);
      return result.stdout.toString().toLowerCase().contains(exe.toLowerCase());
    } catch (_) {
      return false;
    }
  }

  /// The scan reads one small file per process. On the UI isolate each read
  /// waits its turn between frames, which added up to three seconds.
  static Future<bool> _scanInBackground(String procRoot, String exe) {
    if (procRoot.isEmpty) throw ArgumentError.value(procRoot, 'procRoot');
    if (exe.isEmpty) throw ArgumentError.value(exe, 'exe');
    return Isolate.run(() => _scanProc(procRoot, exe));
  }

  /// Looks for a pid whose argv[0] ends in [exe]. Entries that vanish or
  /// cannot be read mid-scan are skipped: processes come and go.
  static Future<bool> _scanProc(String procRoot, String exe) async {
    if (procRoot.isEmpty || exe.isEmpty) return false;
    final wanted = exe.toLowerCase();

    var seen = 0;
    try {
      await for (final entry in Directory(procRoot).list(followLinks: false)) {
        seen++;
        if (seen > _maxProcEntries) return false;
        if (!_isPid(p.basename(entry.path))) continue;
        if (await _argv0Matches(p.join(entry.path, 'cmdline'), wanted)) return true;
      }
    } on FileSystemException {
      return false;
    }
    return false;
  }

  static bool _isPid(String name) {
    if (name.isEmpty || name.length > 10) return false;
    for (final unit in name.codeUnits) {
      if (unit < 0x30 || unit > 0x39) return false;
    }
    return true;
  }

  static Future<bool> _argv0Matches(String cmdlinePath, String wanted) async {
    if (wanted.isEmpty || cmdlinePath.isEmpty) return false;
    final List<int> bytes;
    try {
      bytes = await File(cmdlinePath).readAsBytes();
    } on FileSystemException {
      return false;
    }
    if (bytes.isEmpty) return false;

    final end = bytes.indexOf(0);
    final argv0 = utf8.decode(end < 0 ? bytes : bytes.sublist(0, end), allowMalformed: true);
    final name = argv0.split(RegExp(r'[/\\]')).last;
    return name.toLowerCase() == wanted;
  }
}
