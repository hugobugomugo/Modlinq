import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/packs/pack_contents.dart';
import 'package:modlinq/packs/pack_manifest.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:path/path.dart' as p;

/// Writes a complete pack for [key] into [dir], manifest included.
void writePack(String dir, String key, String version, {String content = 'png'}) {
  File(p.join(dir, 'characters_$key', 'a.png'))
    ..createSync(recursive: true)
    ..writeAsStringSync(content);
  final manifest = buildManifestSync(dir, key, version);
  File(p.join(dir, packManifestName)).writeAsStringSync(manifest.encode());
}

/// Writes [count] files into [dir] and a manifest listing them. Returns the
/// sum of their sizes.
int writeFiles(String dir, String key, int count) {
  var total = 0;
  for (var i = 0; i < count; i++) {
    final content = 'file $i${'x' * i}';
    File(p.join(dir, 'characters_$key', 'f$i.png'))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
    total += content.length;
  }
  final manifest = buildManifestSync(dir, key, '2.0.0');
  File(p.join(dir, packManifestName)).writeAsStringSync(manifest.encode());
  return total;
}

void main() {
  late Directory tmp;
  late PackStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('pack_store_');
    store = PackStore(tmp.path);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('a fresh pack verifies ok', () async {
    writePack(store.dirOf('nte'), 'nte', '2.0.0');

    final status = await store.verify('nte', '2.0.0');

    expect(status.state, PackState.ok);
    expect(status.usable, isTrue);
  });

  test('a fresh pack reports its size and full health', () async {
    final bytes = writeFiles(store.dirOf('nte'), 'nte', 3);

    final status = await store.verify('nte', '2.0.0');

    expect(status.state, PackState.ok);
    expect(status.bytes, bytes);
    expect(status.health, 1.0);
  });

  test('a deleted file lowers health', () async {
    final _ = writeFiles(store.dirOf('nte'), 'nte', 4);
    File(p.join(store.dirOf('nte'), 'characters_nte', 'f2.png')).deleteSync();

    final status = await store.verify('nte', '2.0.0');

    expect(status.state, PackState.damaged);
    expect(status.health, 0.75);
  });

  test('an extra file alone keeps health below full', () async {
    final _ = writeFiles(store.dirOf('nte'), 'nte', 2);
    File(p.join(store.dirOf('nte'), 'extra.txt')).writeAsStringSync('x');

    final status = await store.verify('nte', '2.0.0');

    expect(status.state, PackState.damaged);
    expect(status.health, closeTo(2 / 3, 1e-9));
  });

  test('a missing pack has no size and no health', () async {
    final status = await store.verify('sp', '2.0.0');

    expect(status.bytes, isNull);
    expect(status.health, 0.0);
  });

  test('an older pack is outdated but still usable', () async {
    writePack(store.dirOf('nte'), 'nte', '1.0.0');

    final status = await store.verify('nte', '2.0.0');

    expect(status.state, PackState.outdated);
    expect(status.usable, isTrue);
  });

  test('no folder is missing', () async {
    final status = await store.verify('sp', '2.0.0');

    expect(status.state, PackState.missing);
    expect(status.usable, isFalse);
  });

  test('a flipped byte is damaged and named', () async {
    writePack(store.dirOf('nte'), 'nte', '2.0.0');
    File(p.join(store.dirOf('nte'), 'characters_nte', 'a.png')).writeAsStringSync('pnG');

    final status = await store.verify('nte', '2.0.0');

    expect(status.state, PackState.damaged);
    expect(status.detail, 'changed characters_nte/a.png');
  });

  test('a manifest for another game is damaged', () async {
    writePack(store.dirOf('nte'), 'zzz', '2.0.0');

    final status = await store.verify('nte', '2.0.0');

    expect(status.state, PackState.damaged);
  });

  test('an unreadable manifest is damaged', () async {
    writePack(store.dirOf('nte'), 'nte', '2.0.0');
    File(p.join(store.dirOf('nte'), packManifestName)).writeAsStringSync('{');

    final status = await store.verify('nte', '2.0.0');

    expect(status.state, PackState.damaged);
  });

  test('swapIn replaces the pack and leaves nothing aside', () async {
    writePack(store.dirOf('nte'), 'nte', '1.0.0', content: 'old');
    final staging = p.join(tmp.path, '.staging-nte');
    writePack(staging, 'nte', '2.0.0', content: 'new');

    await store.swapIn('nte', staging);

    expect(
      File(p.join(store.dirOf('nte'), 'characters_nte', 'a.png')).readAsStringSync(),
      'new',
    );
    expect(Directory(staging).existsSync(), isFalse);
    expect(Directory(p.join(tmp.path, '.old-nte')).existsSync(), isFalse);
    expect((await store.verify('nte', '2.0.0')).state, PackState.ok);
  });

  test('swapIn into an empty store works', () async {
    final staging = p.join(tmp.path, '.staging-sp');
    writePack(staging, 'sp', '2.0.0');

    await store.swapIn('sp', staging);

    expect((await store.verify('sp', '2.0.0')).state, PackState.ok);
  });

  test('removeLeftovers keeps installed packs only', () async {
    writePack(store.dirOf('nte'), 'nte', '2.0.0');
    writePack(store.dirOf('zzz'), 'zzz', '2.0.0');
    Directory(p.join(tmp.path, '.staging-sp')).createSync();
    File(p.join(tmp.path, '.download-ww.zip')).writeAsStringSync('zip');

    final sweep = await store.removeLeftovers({'nte'});

    expect(sweep.error, isNull);
    expect(sweep.removed.toSet(), {'zzz', '.staging-sp', '.download-ww.zip'});
    expect(Directory(store.dirOf('nte')).existsSync(), isTrue);
    expect(Directory(store.dirOf('zzz')).existsSync(), isFalse);
    expect(Directory(p.join(tmp.path, '.staging-sp')).existsSync(), isFalse);
    expect(File(p.join(tmp.path, '.download-ww.zip')).existsSync(), isFalse);
  });

  test('removeLeftovers on a missing root removes nothing', () async {
    final empty = PackStore(p.join(tmp.path, 'nowhere'));

    expect((await empty.removeLeftovers({'nte'})).removed, isEmpty);
  });

  test('removeLeftovers on an unreadable root reports it instead of throwing', () async {
    writePack(store.dirOf('nte'), 'nte', '2.0.0');
    final locked = Process.runSync('chmod', ['000', tmp.path]);
    addTearDown(() => Process.runSync('chmod', ['755', tmp.path]));
    expect(locked.exitCode, 0);

    final sweep = await store.removeLeftovers({'zzz'});

    expect(sweep.removed, isEmpty);
    expect(sweep.error, contains('Permission denied'));
  }, skip: Platform.isWindows ? 'chmod is POSIX' : false);

  test('delete removes one pack', () async {
    writePack(store.dirOf('sp'), 'sp', '2.0.0');

    expect(await store.delete('sp'), isTrue);
    expect(Directory(store.dirOf('sp')).existsSync(), isFalse);
  });

  test('dirOf refuses unknown games', () {
    expect(() => store.dirOf('minecraft'), throwsArgumentError);
    expect(() => store.dirOf('../nte'), throwsArgumentError);
  });
}
