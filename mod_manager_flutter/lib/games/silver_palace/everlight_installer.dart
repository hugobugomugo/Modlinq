import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../services/game_process_watch.dart';
import 'everlight_pins.dart';
import 'silver_palace_detection.dart';

enum EverlightState { notInstalled, installed, missingFiles, unsupported }

const int _maxVersionChars = 32;
const String _unknownVersion = '(unknown version)';

String everlightUnsupportedMessage(String version) =>
    'Silver Palace $version is newer than the loader Modlinq knows. Update Modlinq.';

/// What is on disk next to the game right now.
class EverlightStatus {
  /// The pin matching this game build, null when the build is unknown.
  final EverlightPin? pin;
  final String gameVersion;

  /// Every install target path, and whether the file exists.
  final Map<String, bool> present;

  /// When the loader last wrote its log, null when it never has.
  final DateTime? lastLoad;

  const EverlightStatus({
    required this.pin,
    required this.gameVersion,
    required this.present,
    required this.lastLoad,
  });

  bool get anyPresent => present.values.any((v) => v);

  EverlightState get state {
    if (pin == null) return EverlightState.unsupported;
    if (!anyPresent) return EverlightState.notInstalled;
    if (present.values.every((v) => v)) return EverlightState.installed;
    return EverlightState.missingFiles;
  }
}

class EverlightInstaller {
  final SilverPalaceInstall install;
  final Map<String, EverlightPin> pins;
  final String repoBase;
  final GameProcessWatch? processes;

  EverlightInstaller({
    required this.install,
    this.pins = everlightPins,
    this.repoBase = everlightRepoBase,
    this.processes,
  }) {
    if (!install.valid) {
      throw ArgumentError.value(install.path, 'install', 'not a valid install');
    }
    if (install.path.isEmpty) {
      throw ArgumentError.value(install.path, 'install', 'empty path');
    }
  }

  String get _loaderDir => p.join(install.binariesPath, 'Everlight');

  String get rootWrapper => p.join(install.path, 'dbghelp.dll');
  String get win64Wrapper => p.join(install.binariesPath, 'dbghelp.dll');
  String get asi => p.join(_loaderDir, 'Everlight.asi');
  String get cfg => p.join(_loaderDir, 'Configuration', 'Everlight.cfg');
  String get sig => p.join(_loaderDir, 'Configuration', 'Everlight.sig');
  String get log => p.joinAll([
    install.binariesPath,
    ...p.posix.split(everlightLogRelative),
  ]);

  List<String> get targets => [rootWrapper, win64Wrapper, asi, cfg, sig];

  Future<EverlightStatus> status() async {
    final paths = [install.exePath, install.baseDllPath];
    if (paths.any((e) => e.isEmpty)) {
      throw StateError('install has no binary paths');
    }
    final hashes = await Isolate.run(() => _hashFiles(paths));
    final candidate = hashes[0] == null ? null : pins[hashes[0]];
    final pin = candidate != null && candidate.baseDllSha256 == hashes[1]
        ? candidate
        : null;

    final present = <String, bool>{
      for (final t in targets) t: File(t).existsSync(),
    };
    return EverlightStatus(
      pin: pin,
      gameVersion: _readVersion(),
      present: present,
      lastLoad: _lastLoad(),
    );
  }

  String _readVersion() {
    try {
      final lines = File(install.versionFile).readAsLinesSync();
      if (lines.isEmpty) return _unknownVersion;
      final first = lines.first.trim();
      if (first.isEmpty) return _unknownVersion;
      return first.length > _maxVersionChars
          ? first.substring(0, _maxVersionChars)
          : first;
    } on FileSystemException {
      return _unknownVersion;
    } on FormatException {
      return _unknownVersion;
    }
  }

  DateTime? _lastLoad() {
    try {
      final file = File(log);
      return file.existsSync() ? file.lastModifiedSync() : null;
    } on FileSystemException {
      return null;
    }
  }
}

/// Streams each file through sha256. A missing or unreadable file is null.
Future<List<String?>> _hashFiles(List<String> paths) async {
  if (paths.isEmpty) throw ArgumentError.value(paths, 'paths', 'empty');
  if (paths.length > 8) throw ArgumentError.value(paths, 'paths', 'too many');
  final out = <String?>[];
  for (final path in paths) {
    try {
      final digest = await sha256.bind(File(path).openRead()).first;
      out.add(digest.toString());
    } on FileSystemException {
      out.add(null);
    }
  }
  return out;
}
