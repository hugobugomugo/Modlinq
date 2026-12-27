import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/integrity/integrity_finding.dart';
import 'package:modlinq/integrity/library_check.dart';
import 'package:modlinq/integrity/library_hashes.dart';
import 'package:modlinq/integrity/mod_check_input.dart';
import 'package:modlinq/models/game_type.dart';
import 'package:path/path.dart' as p;

/// Outside of main, whose variables an isolate cannot take along.
Future<LibraryCheckResult> _checkInIsolate(
  ModCheckInput input,
  String records,
  int maxFiles,
) => Isolate.run(() => checkLibrary(input, records, maxFiles: maxFiles));

/// Scope C of "Check files": the mod library against its file records.
void main() {
  late Directory tmp;
  late String library;
  late LibraryHashStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('library_check_');
    library = p.join(tmp.path, 'library');
    store = LibraryHashStore(p.join(tmp.path, 'hashes'));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  File file(String mod, String path) => File(p.join(library, mod, path));

  void write(String mod, String path, [String? content]) => file(mod, path)
    ..createSync(recursive: true)
    ..writeAsStringSync(content ?? '$mod/$path');

  Future<LibraryCheckResult> check({
    GameType game = GameType.nte,
    Set<String> marketplace = const {},
    Set<String> enabled = const {},
    int maxFiles = 1000,
  }) {
    final input = ModCheckInput(
      game: game,
      libraryRoot: '$library${p.separator}',
      gameTarget: '/game/~mods',
      gameRoot: '/game',
      asiTarget: '/game/bin',
      enabled: enabled,
      marketplaceMods: marketplace,
    );
    return _checkInIsolate(input, store.fileOf(game.key), maxFiles);
  }

  /// Checks and stores the baselines, as a finished run does.
  Future<LibraryCheckResult> checkAndStore() async {
    final result = await check();
    final stored = await store.mergeBaselines(
      'nte',
      library,
      result.baselines,
      replaceAll: result.rebaseline,
    );
    expect(stored, isTrue);
    return result;
  }

  List<String> texts(LibraryCheckResult result) => [
    for (final finding in result.findings) finding.text,
  ];

  test('the first check only records', () async {
    for (final mod in ['A', 'B', 'C']) {
      write(mod, 'a.pak');
    }
    final first = await checkAndStore();
    expect(texts(first), [
      'Baseline recorded for 3 mods, nothing to compare yet',
    ]);
    expect(first.baselines.keys, ['A', 'B', 'C']);
    expect(first.findings.single.kind.isProblem, isFalse);

    final second = await check();
    expect(second.findings, isEmpty);
    expect(second.baselines, isEmpty);
  });

  test('changed, missing and added files are one finding', () async {
    write('M', 'a.pak', 'one');
    write('M', 'b.utoc');
    final _ = await checkAndStore();

    write('M', 'a.pak', 'two');
    file('M', 'b.utoc').deleteSync();
    write('M', 'c.pak');
    write('M', 'preview.png');

    final result = await check(marketplace: {'M'});
    expect(texts(result), [
      'M: 1 changed, 1 missing, 1 added: a.pak, b.utoc, c.pak',
    ]);
    expect(result.findings.single.gameKey, 'nte');
    expect(result.findings.single.marketplace, isTrue);
    expect(result.compared.keys, ['M']);
  });

  test(
    'linked mods count every file, but not what the system writes',
    () async {
      write('M', 'mod.ini');
      expect(await store.recordMod('zzz', p.join(library, 'M')), isTrue);
      write('M', 'Desktop.ini');
      expect((await check(game: GameType.zzz)).findings, isEmpty);
      write('M', 'preview.png');
      expect(texts(await check(game: GameType.zzz)), [
        'M: 1 added: preview.png',
      ]);
    },
  );

  test('a mod folder that is gone', () async {
    write('A', 'a.pak');
    write('M', 'a.pak');
    final _ = await checkAndStore();
    Directory(p.join(library, 'M')).deleteSync(recursive: true);

    final result = await check();
    expect(texts(result), ['M: mod folder is gone']);
    expect(actionsFor(result.findings.single, appRepairable: true), [
      FindingAction.forget,
    ]);
  });

  test('a library that moved starts over with one line', () async {
    write('A', 'a.pak');
    write('B', 'b.pak');
    final _ = await checkAndStore();
    final moved = p.join(tmp.path, 'moved');
    final _ = Directory(library).renameSync(moved);
    library = moved;

    final result = await checkAndStore();
    expect(texts(result), [
      'Library folder changed, baseline recorded again for 2 mods',
    ]);
    expect(result.rebaseline, isTrue);
    expect((await check()).findings, isEmpty);
  });

  test('unreadable records start over', () async {
    write('A', 'a.pak');
    write('B', 'b.pak');
    File(store.fileOf('nte'))
      ..createSync(recursive: true)
      ..writeAsStringSync('garbage');

    expect(texts(await checkAndStore()), [
      'Hash records were unreadable, baseline recorded again for 2 mods',
    ]);
    expect((await check()).findings, isEmpty);
  });

  test('a library past the limit says where it stopped', () async {
    for (final path in ['a.pak', 'b.pak', 'c.pak']) {
      write('A', path);
    }
    write('B', 'a.pak');
    write('B', 'b.pak');
    final _ = await checkAndStore();

    expect(texts(await check(maxFiles: 4)), [
      'Stopped after 3 files, the rest of the library was not checked',
    ]);
  });

  test('a missing library matters only when there was one', () async {
    expect((await check()).findings, isEmpty);
    expect(
      (await check(enabled: {'M'})).findings.single.kind,
      FindingKind.libraryMissing,
    );

    write('M', 'a.pak');
    final _ = await checkAndStore();
    final aside = p.join(tmp.path, 'unmounted');
    final _ = Directory(library).renameSync(aside);

    final result = await checkAndStore();
    expect(texts(result), ['Mod library folder $library is missing']);
    final _ = Directory(aside).renameSync(library);
    expect((await check()).findings, isEmpty);
  });

  test('what Modlinq changed during the check is no finding', () async {
    for (final mod in ['Edited', 'Updated', 'Renamed']) {
      write(mod, 'a.pak', 'old');
    }
    final _ = await checkAndStore();
    write('Edited', 'a.pak', 'by hand');
    write('Updated', 'a.pak', 'new');
    final _ = Directory(
      p.join(library, 'Renamed'),
    ).renameSync(p.join(library, 'Other'));

    final result = await check();
    expect(result.findings.where((f) => f.kind.isProblem), hasLength(3));
    expect(await store.recordMod('nte', p.join(library, 'Updated')), isTrue);
    expect(await store.renameMod('nte', 'Renamed', 'Other'), isTrue);

    final left = await dropOutdated(result, store.fileOf('nte'), 'nte');
    expect(
      [
        for (final finding in left)
          if (finding.kind.isProblem) finding.text,
      ],
      ['Edited: 1 changed: a.pak'],
    );
  });

  test('an unreadable mod does not end the check', () async {
    write('A', 'a.pak');
    write('B', 'b.pak');
    write('C', 'c.pak');
    expect(await store.recordMod('nte', p.join(library, 'C')), isTrue);
    void access(String mod, String path, String mode) =>
        Process.runSync('chmod', [mode, p.join(library, mod, path)]);
    access('A', '', '000');
    access('C', 'c.pak', '000');
    addTearDown(() => access('A', '', '755'));

    final result = await check();
    expect(result.findings.map((f) => (f.subject, f.kind)), [
      ('A', FindingKind.modNotChecked),
      ('C', FindingKind.libraryModChanged),
      ('', FindingKind.libraryBaseline),
    ]);
    expect(result.baselines.keys, ['B']);
  }, testOn: 'linux');
}
