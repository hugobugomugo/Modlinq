import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/packs/pack_contents.dart';
import 'package:path/path.dart' as p;

import '../tool/build_packs.dart';

void main() {
  late Directory tmp;
  late String packsRoot;
  late String outDir;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('build_packs_');
    packsRoot = p.join(tmp.path, 'packs');
    outDir = p.join(tmp.path, 'out');
    File(p.join(packsRoot, 'zzz', 'characters', 'a.png'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([9, 8, 7]);
    File(p.join(packsRoot, 'nte', 'nte_loader', 'loader.asi'))
      ..createSync(recursive: true)
      ..writeAsStringSync('asi');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('writes one zip per game, empty ones included', () {
    final zips = buildPacks(packsRoot: packsRoot, outDir: outDir, version: '9.9.9');

    expect(zips.map((f) => p.basename(f.path)).toList(), [
      for (final key in packKeys) 'modlinq-9.9.9-pack-$key.zip',
    ]);
    for (final zip in zips) {
      expect(zip.existsSync(), isTrue);
    }

    final ww = ZipDecoder().decodeBytes(
      File(p.join(outDir, 'modlinq-9.9.9-pack-ww.zip')).readAsBytesSync(),
    );
    expect(ww.files.map((f) => f.name).toList(), [packManifestName]);
  });

  test('the nte zip carries its manifest and files', () {
    final _ = buildPacks(packsRoot: packsRoot, outDir: outDir, version: '9.9.9');

    final nte = ZipDecoder().decodeBytes(
      File(p.join(outDir, 'modlinq-9.9.9-pack-nte.zip')).readAsBytesSync(),
    );
    final manifest = nte.findFile(packManifestName)!;
    final json = jsonDecode(utf8.decode(manifest.content as List<int>)) as Map;

    expect(json['key'], 'nte');
    expect(json['version'], '9.9.9');
    expect(nte.findFile('nte_loader/loader.asi'), isNotNull);
  });

  test('every sum matches its zip', () {
    final _ = buildPacks(packsRoot: packsRoot, outDir: outDir, version: '9.9.9');

    final lines = File(p.join(outDir, packSumsName)).readAsLinesSync();
    expect(lines, hasLength(packKeys.length));
    for (final line in lines) {
      final parts = line.split('  ');
      final bytes = File(p.join(outDir, parts[1])).readAsBytesSync();
      expect(parts[0], sha256.convert(bytes).toString());
    }
  });
}
