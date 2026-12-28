import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../games/game_module.dart';
import '../models/game_type.dart';
import '../packs/pack_installer.dart';
import '../packs/pack_store.dart';
import '../services/app_log.dart';
import '../services/config_service.dart';
import '../services/update_service.dart';
import 'app_file_list.dart';
import 'app_files_check.dart';
import 'file_scan.dart';
import 'installed_mods_check.dart';
import 'integrity_finding.dart';
import 'library_check.dart';
import 'library_hashes.dart';
import 'mod_check_input.dart';

/// What "Check files" is busy with, and how far that is as 0..1.
class IntegrityStage {
  final String label;
  final double progress;

  const IntegrityStage(this.label, this.progress);
}

/// What one run of "Check files" found.
class IntegrityReport {
  final List<IntegrityFinding> findings;
  final DateTime finishedAt;
  final Duration took;

  /// The stage a cancel stopped, null for a run that went to its end.
  final String? cancelledDuring;

  /// Why Modlinq cannot fetch its own files again, null when it can.
  final String? appRepairNote;

  const IntegrityReport({
    required this.findings,
    required this.finishedAt,
    required this.took,
    this.cancelledDuring,
    this.appRepairNote,
  });

  bool get appRepairable => appRepairNote == null;

  /// The part of a headline that says where a cancelled run stopped.
  String? get cancelledWhile {
    final stage = cancelledDuring;
    if (stage == null || stage.isEmpty) return null;
    return 'cancelled while ${stage[0].toLowerCase()}${stage.substring(1)}';
  }

  /// One line per finding below a headline, for the diagnostics report.
  String toText() {
    if (took.isNegative) throw StateError('a check took ${took.inSeconds} s');
    final out = StringBuffer(
      'checked ${finishedAt.toIso8601String()} in ${took.inSeconds} s',
    );
    final stopped = cancelledWhile;
    if (stopped != null) out.write(', $stopped');
    out.writeln();
    for (final finding in findings.take(maxFindingsPerStage)) {
      out.writeln(
        '${finding.scope.name} ${finding.kind.name} ${finding.gameKey ?? '-'} '
        '${finding.text}',
      );
    }
    return out.toString();
  }
}

/// Where the last run is kept for the diagnostics report.
String lastCheckPath() =>
    p.join(AppLog.directoryPath, 'integrity-last-check.txt');

typedef _Stage = ({IntegrityScope scope, GameModule? game, String label});

/// One run of "Check files" over the app, the mods in the games and the mod
/// libraries. Repairs nothing: all it writes are the file records of library
/// mods that had none, and the last-check file.
class IntegrityCheck {
  final ConfigService config;
  final List<GameModule> games;
  final PackStore packs;
  final LibraryHashStore hashes;
  final String installDir;
  final String appVersion;
  final InstallKind installKind;
  final String lastCheckFile;

  /// Closed when the run ends or is cancelled.
  final http.Client client;

  IntegrityCheck({
    required this.config,
    required this.games,
    required this.packs,
    required this.hashes,
    required this.installDir,
    required this.appVersion,
    required this.installKind,
    required this.lastCheckFile,
    required this.client,
  }) {
    if (installDir.isEmpty) throw ArgumentError.value(installDir, 'installDir');
    if (appVersion.isEmpty) throw ArgumentError.value(appVersion, 'appVersion');
  }

  /// Sends an [IntegrityStage] to [progress] whenever something moved.
  Future<IntegrityReport> run({
    required PackCancel cancel,
    SendPort? progress,
  }) async {
    final watch = Stopwatch()..start();
    final findings = <IntegrityFinding>[];
    String? cancelledDuring;
    try {
      for (final stage in _stages()) {
        final found = await _runStage(stage, cancel, progress);
        if (found == null) {
          cancelledDuring = stage.label;
          break;
        }
        findings.addAll(found);
      }
    } finally {
      client.close();
    }
    final report = IntegrityReport(
      findings: findings,
      finishedAt: DateTime.now(),
      took: watch.elapsed,
      cancelledDuring: cancelledDuring,
      appRepairNote: _appRepairNote(),
    );
    await _keep(report);
    return report;
  }

  /// The games first and the libraries after: hashing those takes minutes.
  List<_Stage> _stages() {
    if (games.length > GameType.values.length) throw StateError('games twice');
    return [
      (scope: IntegrityScope.app, game: null, label: 'Checking app files'),
      for (final game in games)
        (
          scope: IntegrityScope.mods,
          game: game,
          label: 'Checking installed mods of ${game.displayName}',
        ),
      for (final game in games)
        (
          scope: IntegrityScope.library,
          game: game,
          label: 'Checking the mod library of ${game.displayName}',
        ),
    ];
  }

  String? _appRepairNote() {
    if (installKind == InstallKind.managed) {
      return 'Reinstall Modlinq with your package manager to repair it.';
    }
    if (!isLocalBuild(installDir)) return null;
    return 'This is a local build: rebuild it to repair it.';
  }

  /// What [stage] found, or null once [cancel] stopped it.
  Future<List<IntegrityFinding>?> _runStage(
    _Stage stage,
    PackCancel cancel,
    SendPort? progress,
  ) async {
    if (cancel.isCancelled) return null;
    progress?.send(IntegrityStage(stage.label, 0));
    final port = ReceivePort();
    final messages = port.listen((message) {
      if (message is SendPort) cancel.bindIsolate(message);
      if (message is double) {
        progress?.send(IntegrityStage(stage.label, message));
      }
      if (message == true) client.close();
    });
    try {
      // Until an isolate takes over, a cancel closes the connection.
      cancel.bindIsolate(port.sendPort);
      return _capped(stage, await _check(stage, cancel, port.sendPort));
    } catch (e, stack) {
      if (cancel.isCancelled) return null;
      AppLog.error('${stage.label} failed', error: e, stack: stack);
      return [_notChecked(stage, stage.scope.title, _reason(e))];
    } finally {
      cancel.unbindIsolate();
      await messages.cancel();
      port.close();
    }
  }

  Future<List<IntegrityFinding>> _check(
    _Stage stage,
    PackCancel cancel,
    SendPort toMain,
  ) async {
    final game = stage.game;
    if (game == null) return _checkApp(cancel, toMain);

    final input = ModCheckInput.read(game.type, config);
    if (stage.scope == IntegrityScope.library) {
      if (input == null) return const [];
      return _checkLibrary(stage, input, cancel, toMain);
    }
    if (input == null) {
      return [
        IntegrityFinding(stage.scope, FindingKind.gameNotSet, gameKey: game.key),
      ];
    }
    final problem = input.enabled.isEmpty
        ? null
        : await game.loaderProblem(config);
    return [
      if (problem != null)
        IntegrityFinding(
          stage.scope,
          FindingKind.loaderMissing,
          gameKey: game.key,
          detail: problem,
        ),
      ...await _modsInIsolate(input, toMain),
    ];
  }

  Future<List<IntegrityFinding>> _checkApp(
    PackCancel cancel,
    SendPort toMain,
  ) async {
    final (:list, :notChecked) = await loadAppFileList(
      installDir: installDir,
      version: appVersion,
      platform: appPlatform(),
      client: client,
    );
    if (cancel.isCancelled) throw StateError('cancelled');
    final findings = list == null
        ? [
            IntegrityFinding(
              IntegrityScope.app,
              FindingKind.appNotChecked,
              detail: notChecked,
            ),
          ]
        : await _appInIsolate(installDir, list, toMain);
    final statuses = <String, PackStatus>{};
    for (final game in games) {
      if (cancel.isCancelled) throw StateError('cancelled');
      statuses[game.key] = await packs.verify(game.key, appVersion);
    }
    return [...findings, ...packFindings(statuses)];
  }

  Future<List<IntegrityFinding>> _checkLibrary(
    _Stage stage,
    ModCheckInput input,
    PackCancel cancel,
    SendPort toMain,
  ) async {
    final key = input.game.key;
    final file = hashes.fileOf(key);
    await hashes.idle(key);
    final result = await _libraryInIsolate(input, file, toMain);
    // A small library may be done before the cancel gets there.
    if (cancel.isCancelled) throw StateError('cancelled');
    final stored =
        result.baselines.isEmpty ||
        await hashes.mergeBaselines(
          key,
          input.libraryRoot,
          result.baselines,
          replaceAll: result.rebaseline,
        );
    await hashes.idle(key);
    final findings = await dropOutdated(result, file, key);
    if (stored) return findings;
    return [
      for (final finding in findings)
        if (finding.kind != FindingKind.libraryBaseline &&
            finding.kind != FindingKind.libraryRebaselined)
          finding,
      _notChecked(stage, 'New mods', 'their file records could not be saved'),
    ];
  }

  // Static: an isolate cannot take along what a check holds on to.

  static Future<List<IntegrityFinding>> _appInIsolate(
    String installDir,
    AppFileList list,
    SendPort toMain,
  ) => Isolate.run(() => checkAppFiles(installDir, list, toMain: toMain));

  static Future<List<IntegrityFinding>> _modsInIsolate(
    ModCheckInput input,
    SendPort toMain,
  ) => Isolate.run(() => checkInstalledMods(input, deep: true, toMain: toMain));

  static Future<LibraryCheckResult> _libraryInIsolate(
    ModCheckInput input,
    String recordFile,
    SendPort toMain,
  ) => Isolate.run(() => checkLibrary(input, recordFile, toMain: toMain));

  List<IntegrityFinding> _capped(_Stage stage, List<IntegrityFinding> found) {
    if (found.length <= maxFindingsPerStage) return found;
    return [
      ...found.take(maxFindingsPerStage),
      IntegrityFinding(
        stage.scope,
        FindingKind.findingsCapped,
        gameKey: stage.game?.key,
        count: maxFindingsPerStage,
      ),
    ];
  }

  IntegrityFinding _notChecked(_Stage stage, String subject, String reason) {
    if (subject.isEmpty) throw ArgumentError.value(subject, 'subject', 'empty');
    if (stage.scope == IntegrityScope.app) {
      return IntegrityFinding(
        stage.scope,
        FindingKind.appNotChecked,
        detail: reason,
      );
    }
    return IntegrityFinding(
      stage.scope,
      FindingKind.modNotChecked,
      gameKey: stage.game?.key,
      subject: subject,
      detail: reason,
    );
  }

  static String _reason(Object error) => error is FileSystemException
      ? 'cannot read ${error.path ?? 'its folder'}'
      : '$error';

  Future<void> _keep(IntegrityReport report) async {
    if (lastCheckFile.isEmpty) throw StateError('no last-check file');
    try {
      final file = File(lastCheckFile);
      final _ = await file.parent.create(recursive: true);
      final _ = await file.writeAsString(report.toText(), flush: true);
    } on FileSystemException catch (e) {
      AppLog.warn('Could not keep the last file check', details: e);
    }
  }
}
