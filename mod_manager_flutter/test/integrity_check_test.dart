import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:modlinq/games/game_registry.dart';
import 'package:modlinq/games/silver_palace/silver_palace_detection.dart';
import 'package:modlinq/integrity/app_file_list.dart';
import 'package:modlinq/integrity/integrity_check.dart';
import 'package:modlinq/integrity/integrity_finding.dart';
import 'package:modlinq/integrity/library_hashes.dart';
import 'package:modlinq/packs/pack_installer.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/update_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// "Check files" from the first stage to the report.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late ConfigService config;
  late LibraryHashStore hashes;
  late String install;
  late String library;

  String at(String first, [String? second, String? third]) =>
      p.join(tmp.path, first, second, third);

  void write(String path, String content) => File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('integrity_check_');
    SharedPreferences.setMockInitialValues({
      'installed_games': ['zzz', 'sp'],
    });
    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: at('config'),
    );
    hashes = LibraryHashStore(at('hashes'));

    install = at('install');
    write(p.join(install, 'modlinq'), 'binary');
    final list = buildFileListSync(install, '9.9.9', appPlatform());
    write(
      p.join(install, 'packs', appFileListName('9.9.9', appPlatform())),
      list.encode(),
    );

    final game = at('game', 'SilverPalace');
    final _ = Directory(p.join(game, 'Content', 'Paks'))
      ..createSync(recursive: true);
    write(
      p.join(game, 'Binaries', 'Win64', SilverPalaceDetection.shippingExe),
      '',
    );
    library = at('library');
    write(p.join(library, 'Skin', 'skin.pak'), 'pak');
    expect(await config.setGamePathOf('sp', at('game')), isTrue);
    expect(await config.setLibraryPathOf('sp', library), isTrue);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<(IntegrityReport, List<IntegrityStage>)> run({
    PackCancel? cancel,
    bool Function(IntegrityStage)? cancelAt,
    InstallKind kind = InstallKind.portable,
    http.Client? client,
  }) async {
    final handle = cancel ?? PackCancel();
    final stages = <IntegrityStage>[];
    final port = ReceivePort();
    final listener = port.listen((message) {
      final stage = message as IntegrityStage;
      stages.add(stage);
      if (cancelAt?.call(stage) ?? false) handle.cancel();
    });
    final report = await IntegrityCheck(
      config: config,
      games: GameRegistry.installed(config),
      packs: PackStore(at('packs')),
      hashes: hashes,
      installDir: install,
      appVersion: '9.9.9',
      installKind: kind,
      client: client ?? MockClient((_) async => throw 'asked the network'),
      lastCheckFile: at('logs', 'last.txt'),
    ).run(cancel: handle, progress: port.sendPort);
    await Future<void>.delayed(Duration.zero);
    await listener.cancel();
    port.close();
    return (report, stages);
  }

  test('a full run reports all three scopes in order', () async {
    write(p.join(install, 'modlinq'), 'edited');
    write(at('packs', 'sp', 'manifest.json'), 'garbage');
    expect(await config.setEnabledModsOf('sp', ['Skin']), isTrue);

    final (report, stages) = await run();
    expect(report.findings.map((f) => (f.scope, f.kind, f.gameKey)), [
      (IntegrityScope.app, FindingKind.appChanged, null),
      (IntegrityScope.app, FindingKind.packMissing, 'zzz'),
      (IntegrityScope.app, FindingKind.packDamaged, 'sp'),
      (IntegrityScope.mods, FindingKind.gameNotSet, 'zzz'),
      (IntegrityScope.mods, FindingKind.loaderMissing, 'sp'),
      (IntegrityScope.mods, FindingKind.gameFilesMissing, 'sp'),
      (IntegrityScope.library, FindingKind.libraryBaseline, 'sp'),
    ]);
    expect(report.cancelledDuring, isNull);
    expect(
      {for (final stage in stages) stage.label},
      {
        'Checking app files',
        'Checking installed mods of Zenless Zone Zero',
        'Checking installed mods of Silver Palace',
        'Checking the mod library of Zenless Zone Zero',
        'Checking the mod library of Silver Palace',
      },
    );
    expect(stages.every((s) => s.progress >= 0 && s.progress <= 1), isTrue);
    expect(stages.last.progress, 1);

    final stored = LibraryRecords.readSync(hashes.fileOf('sp'), 'sp');
    expect(stored.mods.keys, ['Skin']);
    final (again, _) = await run();
    expect(
      again.findings.where((f) => f.scope == IntegrityScope.library),
      isEmpty,
    );
  });

  test('a local build is told to rebuild, a package to reinstall', () async {
    final (local, _) = await run();
    expect(local.appRepairable, isFalse);
    expect(
      local.appRepairNote,
      'This is a local build: rebuild it to repair it.',
    );

    final (managed, _) = await run(kind: InstallKind.managed);
    expect(
      managed.appRepairNote,
      'Reinstall Modlinq with your package manager to repair it.',
    );

    Directory(p.join(install, 'packs')).deleteSync(recursive: true);
    final (release, _) = await run(
      client: MockClient((_) async => http.Response('', 404)),
    );
    expect(release.appRepairable, isTrue);
    expect(release.findings.first.kind, FindingKind.appNotChecked);
  });

  test('a cancel between stages keeps what was found', () async {
    expect(await config.setEnabledModsOf('sp', ['Skin']), isTrue);
    final (report, _) = await run(
      cancelAt: (stage) => stage.label.contains('library of Zenless'),
    );
    expect(report.cancelledDuring, 'Checking the mod library of Silver Palace');
    expect(report.findings.last.kind, FindingKind.gameFilesMissing);
    expect(File(hashes.fileOf('sp')).existsSync(), isFalse);
  });

  test('a cancel reaches the isolate that hashes', () async {
    final big = File(
      p.join(library, 'Skin', 'big.pak'),
    ).openSync(mode: FileMode.write);
    final chunk = Uint8List(1 << 20);
    for (var i = 0; i < 256; i++) {
      final _ = big.writeFromSync(chunk);
    }
    big.closeSync();

    final watch = Stopwatch()..start();
    final (report, stages) = await run(
      cancelAt: (stage) =>
          stage.label.endsWith('library of Silver Palace') &&
          stage.progress > 0,
    );
    expect(report.cancelledDuring, 'Checking the mod library of Silver Palace');
    expect(stages.last.progress, lessThan(1));
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    expect(File(hashes.fileOf('sp')).existsSync(), isFalse);
  });

  test('a cancel does not wait for the network', () async {
    Directory(p.join(install, 'packs')).deleteSync(recursive: true);
    final client = _HangingClient();
    final cancel = PackCancel();
    final running = run(cancel: cancel, client: client);
    await client.asked.future;
    cancel.cancel();

    final (report, _) = await running.timeout(const Duration(seconds: 5));
    expect(report.cancelledDuring, 'Checking app files');
    expect(report.findings, isEmpty);
  });

  test('a stage that fails does not end the check', () async {
    final _ = Process.runSync('chmod', ['000', library]);
    addTearDown(() => Process.runSync('chmod', ['755', library]));

    final (report, _) = await run();
    expect(report.findings.map((f) => (f.scope, f.kind, f.gameKey)), [
      (IntegrityScope.app, FindingKind.packMissing, 'zzz'),
      (IntegrityScope.app, FindingKind.packMissing, 'sp'),
      (IntegrityScope.mods, FindingKind.gameNotSet, 'zzz'),
      (IntegrityScope.mods, FindingKind.modNotChecked, 'sp'),
      (IntegrityScope.library, FindingKind.modNotChecked, 'sp'),
    ]);
    expect(report.findings.last.text, startsWith('Mod library: not checked, '));
  }, testOn: 'linux');

  test('the last check is kept for the diagnostics report', () async {
    final (report, _) = await run(kind: InstallKind.managed);
    final lines = File(at('logs', 'last.txt')).readAsLinesSync();
    expect(lines.first, matches(RegExp(r'^checked \d{4}-.* in \d+ s$')));
    expect(lines, hasLength(report.findings.length + 1));
    expect(lines[1], 'app packMissing zzz Game files are missing');

    final (_, _) = await run(cancelAt: (stage) => true);
    expect(
      File(at('logs', 'last.txt')).readAsLinesSync().first,
      contains(' s, cancelled while checking '),
    );
  });
}

/// Answers only once it is closed, and then with an error.
class _HangingClient extends http.BaseClient {
  final Completer<void> asked = Completer<void>();
  final Completer<http.StreamedResponse> _answer = Completer();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (!asked.isCompleted) asked.complete();
    return _answer.future;
  }

  @override
  void close() {
    if (_answer.isCompleted) return;
    _answer.completeError(http.ClientException('closed'));
  }
}
