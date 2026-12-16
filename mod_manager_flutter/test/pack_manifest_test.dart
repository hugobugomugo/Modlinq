import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/models/game_type.dart';
import 'package:modlinq/packs/pack_contents.dart';
import 'package:modlinq/packs/pack_manifest.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late String dir;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('pack_manifest_');
    dir = p.join(tmp.path, 'nte');
    File(p.join(dir, 'nte_loader', 'loader.asi'))
      ..createSync(recursive: true)
      ..writeAsStringSync('loader bytes');
    File(p.join(dir, 'characters_nte', 'mint.png'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3, 4]);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('pack keys are the game keys', () {
    expect(packKeys, GameType.values.map((g) => g.key).toList());
    expect(packFolders.keys.toList(), packKeys);
  });

  test('zip name carries version and key', () {
    expect(packZipName('2.2.0', 'nte'), 'modlinq-2.2.0-pack-nte.zip');
    expect(() => packZipName('2.2.0', 'minecraft'), throwsArgumentError);
  });

  test('build, encode and decode keep every field', () {
    final built = buildManifestSync(dir, 'nte', '9.9.9');
    final decoded = PackManifest.decode(built.encode());

    expect(decoded.key, 'nte');
    expect(decoded.version, '9.9.9');
    expect(decoded.files.map((f) => f.path).toList(), [
      'characters_nte/mint.png',
      'nte_loader/loader.asi',
    ]);
    expect(decoded.files.first.bytes, 4);
    expect(decoded.files.first.sha256, built.files.first.sha256);
    expect(decoded.files.last.sha256, hasLength(64));
  });

  test('a manifest already in the folder is not listed', () {
    File(p.join(dir, packManifestName)).writeAsStringSync('{}');

    final built = buildManifestSync(dir, 'nte', '9.9.9');

    expect(built.files.map((f) => f.path), isNot(contains(packManifestName)));
  });

  test('checkDirSync accepts an untouched folder', () {
    final manifest = buildManifestSync(dir, 'nte', '9.9.9');
    File(p.join(dir, packManifestName)).writeAsStringSync(manifest.encode());

    expect(checkDirSync(dir, manifest), isNull);
  });

  test('checkDirSync names a deleted file', () {
    final manifest = buildManifestSync(dir, 'nte', '9.9.9');
    File(p.join(dir, 'nte_loader', 'loader.asi')).deleteSync();

    expect(checkDirSync(dir, manifest), 'missing nte_loader/loader.asi');
  });

  test('checkDirSync names a changed file', () {
    final manifest = buildManifestSync(dir, 'nte', '9.9.9');
    File(p.join(dir, 'characters_nte', 'mint.png')).writeAsBytesSync([1, 2, 3, 5]);

    expect(checkDirSync(dir, manifest), 'changed characters_nte/mint.png');
  });

  test('checkDirSync names an added file', () {
    final manifest = buildManifestSync(dir, 'nte', '9.9.9');
    File(p.join(dir, 'extra.txt')).writeAsStringSync('x');

    expect(checkDirSync(dir, manifest), 'unexpected extra.txt');
  });

  test('scanDirSync counts every file, not only the first problem', () {
    File(p.join(dir, 'nte_loader', 'extra.ini'))
      ..createSync(recursive: true)
      ..writeAsStringSync('third');
    final manifest = buildManifestSync(dir, 'nte', '9.9.9');
    File(p.join(dir, 'characters_nte', 'mint.png')).writeAsBytesSync([1, 2, 3, 5]);
    File(p.join(dir, 'extra.txt')).writeAsStringSync('x');

    final scan = scanDirSync(dir, manifest);

    expect(scan.counts.listed, 3);
    expect(scan.counts.matching, 2);
    expect(scan.counts.unexpected, 1);
    expect(scan.counts.bytes, 4 + 'loader bytes'.length + 'third'.length);
    expect(scan.problem, checkDirSync(dir, manifest));
    expect(scan.problem, startsWith('changed '));
  });

  test('a folder past the entry cap counts as unexpected, not as full health', () {
    final manifest = buildManifestSync(dir, 'nte', '9.9.9');
    final junk = Directory(p.join(dir, 'junk'))..createSync();
    for (var i = 0; i < maxPackFiles * 2 + 1; i++) {
      Directory(p.join(junk.path, '$i')).createSync();
    }

    final scan = scanDirSync(dir, manifest);

    expect(scan.counts.unexpected, greaterThanOrEqualTo(1));
    expect(scan.problem, startsWith('more than '));
  });

  test('decode refuses malformed manifests', () {
    expect(() => PackManifest.decode('{"key":1}'), throwsFormatException);
    expect(() => PackManifest.decode('not json'), throwsFormatException);
    expect(
      () => PackManifest.decode(
        '{"key":"nte","version":"1","files":[{"path":"../x","bytes":1,'
        '"sha256":"${'a' * 64}"}]}',
      ),
      throwsFormatException,
    );
  });
}
