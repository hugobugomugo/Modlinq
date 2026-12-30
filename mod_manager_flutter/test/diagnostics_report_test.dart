import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/integrity/library_hashes.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/defender_exclusions.dart';
import 'package:modlinq/services/diagnostics_report.dart';
import 'package:modlinq/core/app_version.dart';
import 'package:modlinq/packs/pack_contents.dart';
import 'package:modlinq/packs/pack_manifest.dart';
import 'package:modlinq/packs/pack_store.dart';

/// A store whose check blows up, to prove one section cannot sink the rest.
class _ThrowingStore extends PackStore {
  _ThrowingStore(super.root);

  @override
  Future<PackStatus> verify(String key, String appVersion) async =>
      throw StateError('store exploded');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late PackStore packs;
  late ConfigService config;

  DiagnosticsReport report({DefenderExclusions? defender}) => DiagnosticsReport(
    config: config,
    packs: packs,
    defender:
        defender ?? DefenderExclusions(supported: false, run: (_) async => throw 'no'),
    lastCheckFile: p.join(tmp.path, 'last-check.txt'),
    hashes: LibraryHashStore(p.join(tmp.path, 'hashes')),
    logTail: () => 'LOGLINE-ONE\nLOGLINE-TWO',
    now: () => DateTime.utc(2026, 9, 28, 14, 5, 6),
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('modlinq_diag_');
    packs = PackStore(p.join(tmp.path, 'packs'));
    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('every section is present even with nothing configured', () async {
    final text = await report().build();

    for (final section in [
      '== modlinq ==',
      '== bundle ==',
      '== integrity ==',
      '== defender ==',
      '== config ==',
      '== nte ==',
      '== deadlock ==',
      '== silver palace ==',
      '== zzz / wuwa ==',
      '== log ==',
    ]) {
      expect(text, contains(section), reason: 'missing $section');
    }
  });

  test('endfield folders are reported with the other xxmi games', () async {
    expect(await config.setXxmiPaths('endfield', '/lib/endfield', p.join(tmp.path, 'missing')), isTrue);

    final text = await report().build();

    expect(text, contains('endfield mods path: /lib/endfield'));
    expect(text, contains('endfield game path does not exist'));
  });

  test('the log tail is carried into the report', () async {
    expect(await report().build(), contains('LOGLINE-TWO'));
  });

  test('stored settings appear, including keys with no typed getter', () async {
    await config.setNteGamePath(r'D:\NTE');
    SharedPreferences.setMockInitialValues({'some_legacy_key': 'kept'});
    final fresh = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );

    final text = await DiagnosticsReport(
      config: fresh,
      packs: packs,
      defender: DefenderExclusions(supported: false, run: (_) async => throw 'no'),
      lastCheckFile: p.join(tmp.path, 'last-check.txt'),
      hashes: LibraryHashStore(p.join(tmp.path, 'hashes')),
      logTail: () => '',
    ).build();

    expect(text, contains('some_legacy_key = kept'));
  });

  test('every pack is listed, missing ones included', () async {
    final text = await report().build();

    for (final key in packKeys) {
      expect(text, matches(RegExp('^$key +missing\$', multiLine: true)));
    }
  });

  test('a damaged pack is named with its problem', () async {
    final dir = packs.dirOf('nte');
    File(p.join(dir, 'nte_loader', 'loader.asi'))
      ..createSync(recursive: true)
      ..writeAsStringSync('loader');
    File(p.join(dir, packManifestName))
        .writeAsStringSync(buildManifestSync(dir, 'nte', appVersion).encode());
    File(p.join(dir, 'nte_loader', 'loader.asi')).deleteSync();

    final text = await report().build();

    expect(text, matches(RegExp(r'^nte +damaged +missing nte_loader/loader.asi$', multiLine: true)));
  });

  test('an intact pack reads as ok', () async {
    final dir = packs.dirOf('sp');
    File(p.join(dir, 'characters_sp', 'red_rose.png'))
      ..createSync(recursive: true)
      ..writeAsStringSync('png');
    File(p.join(dir, packManifestName))
        .writeAsStringSync(buildManifestSync(dir, 'sp', appVersion).encode());

    expect(await report().build(), matches(RegExp(r'^sp +ok$', multiLine: true)));
  });

  test('the last file check and the recorded mods are listed', () async {
    final before = await report().build();
    expect(before, contains('last check: none'));
    expect(before, contains('library hashes: sp 0 mods'));

    File(p.join(tmp.path, 'last-check.txt'))
        .writeAsStringSync('checked now in 3 s\nmods linkMissing zzz A: gone\n');
    final store = LibraryHashStore(p.join(tmp.path, 'hashes'));
    for (final mod in ['A', 'B']) {
      final dir = p.join(tmp.path, 'library', mod);
      File(p.join(dir, 'a.pak')).createSync(recursive: true);
      expect(await store.recordMod('sp', dir), isTrue);
    }
    File(store.fileOf('nte')).writeAsStringSync('garbage');

    final text = await report().build();
    expect(text, contains('checked now in 3 s\nmods linkMissing zzz A: gone\n'));
    expect(text, contains('library hashes: sp 2 mods'));
    expect(text, contains('library hashes: nte unreadable'));
  });

  test('a section that throws does not take the report with it', () async {
    final text = await DiagnosticsReport(
      config: config,
      packs: _ThrowingStore(p.join(tmp.path, 'packs')),
      defender: DefenderExclusions(supported: false, run: (_) async => throw 'no'),
      lastCheckFile: p.join(tmp.path, 'last-check.txt'),
      hashes: LibraryHashStore(p.join(tmp.path, 'hashes')),
      logTail: () => 'STILL-HERE',
    ).build();

    expect(text, contains('!! section failed'));
    expect(text, contains('STILL-HERE'));
    expect(text, contains('== config =='));
  });

  test('missing defender exclusions are named', () async {
    await config.setNteGamePath(r'D:\NTE');

    final text = await report(
      defender: DefenderExclusions(
        supported: true,
        run: (_) async => ProcessResult(0, 0, '', ''),
      ),
    ).build();

    expect(text, contains('INCOMPLETE'));
    expect(text, contains(r'D:\NTE\Client\WindowsNoEditor\HT\Binaries\Win64'));
  });

  test('the file name carries a sortable timestamp', () async {
    final file = await report().writeToLogFolder();

    expect(p.basename(file.path), startsWith('modlinq-diagnostics-2026-09-28'));
    expect(file.readAsStringSync(), contains('== modlinq =='));
    file.deleteSync();
  });
}
