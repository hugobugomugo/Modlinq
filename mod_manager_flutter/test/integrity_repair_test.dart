import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/services/integrity_repair.dart';
import 'package:modlinq/services/integrity_service.dart';

const _asi = 'assets/nte_loader/loader.asi';
const _dll = 'assets/nte_loader/subloader.dll';
const _asiBody = 'the-real-loader';
const _dllBody = 'the-real-subloader';

void main() {
  late Directory tmp;
  late Directory installDir;

  String assetPath(String key) =>
      p.join(installDir.path, 'data', 'flutter_assets', key);

  void placeFile(String key, String content) {
    File(assetPath(key))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  String manifestJson() => jsonEncode({
    'files': [
      for (final e in {_asi: _asiBody, _dll: _dllBody}.entries)
        {
          'asset': e.key,
          'bytes': utf8.encode(e.value).length,
          'sha256': sha256.convert(utf8.encode(e.value)).toString(),
        },
    ],
  });

  /// A release zip laid out the way the real one is.
  File releaseZip({String asiBody = _asiBody}) {
    final archive = Archive();
    for (final e in {_asi: asiBody, _dll: _dllBody}.entries) {
      final bytes = utf8.encode(e.value);
      archive.addFile(
        ArchiveFile('data/flutter_assets/${e.key}', bytes.length, bytes),
      );
    }
    archive.addFile(ArchiveFile('modlinq.exe', 4, utf8.encode('exe!')));

    final zip = File(p.join(tmp.path, 'release.zip'))
      ..writeAsBytesSync(ZipEncoder().encodeBytes(archive));
    return zip;
  }

  IntegrityService newIntegrity() => IntegrityService(
    installDir: installDir,
    readManifest: () async => manifestJson(),
  );

  /// Stands in for the elevated copy step.
  late Map<String, String> placed;

  IntegrityRepair newRepair({File? package}) => IntegrityRepair(
    integrity: newIntegrity(),
    fetchPackage: () async => package ?? releaseZip(),
    placeFiles: (fromTo) async {
      placed = fromTo;
      for (final entry in fromTo.entries) {
        File(entry.value)
          ..createSync(recursive: true)
          ..writeAsBytesSync(File(entry.key).readAsBytesSync());
      }
    },
  );

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('modlinq_repair_');
    installDir = Directory(p.join(tmp.path, 'app'))..createSync();
    placed = {};
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('a deleted file is put back and the install reads healthy', () async {
    placeFile(_dll, _dllBody);

    final report = await newIntegrity().check();
    expect(report.broken.single.assetKey, _asi);

    final result = await newRepair().run(report);

    expect(result.restored, [_asi]);
    expect(File(assetPath(_asi)).readAsStringSync(), _asiBody);
    expect((await newIntegrity().check()).healthy, isTrue);
  });

  test('only the broken files are touched', () async {
    placeFile(_dll, _dllBody);

    await newRepair().run(await newIntegrity().check());

    expect(placed.keys.length, 1);
    expect(placed.values.single, assetPath(_asi));
  });

  test('a healthy install downloads nothing', () async {
    placeFile(_asi, _asiBody);
    placeFile(_dll, _dllBody);

    var fetched = false;
    final repair = IntegrityRepair(
      integrity: newIntegrity(),
      fetchPackage: () async {
        fetched = true;
        return releaseZip();
      },
      placeFiles: (_) async {},
    );

    final result = await repair.run(await newIntegrity().check());

    expect(result.restored, isEmpty);
    expect(fetched, isFalse);
  });

  test('a package whose bytes do not match the manifest is refused', () async {
    placeFile(_dll, _dllBody);

    final repair = newRepair(package: releaseZip(asiBody: 'tampered-loader'));

    await expectLater(
      repair.run(await newIntegrity().check()),
      throwsA(isA<IntegrityRepairException>()),
    );
    expect(File(assetPath(_asi)).existsSync(), isFalse);
  });

  test('a package missing the file fails loudly', () async {
    placeFile(_dll, _dllBody);

    final empty = File(p.join(tmp.path, 'empty.zip'))
      ..writeAsBytesSync(ZipEncoder().encodeBytes(Archive()));

    await expectLater(
      newRepair(package: empty).run(await newIntegrity().check()),
      throwsA(isA<IntegrityRepairException>()),
    );
  });
}
