import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/integrity/app_file_list.dart';
import 'package:path/path.dart' as p;

import '../tool/build_file_list.dart';

/// The build step that lists a finished bundle: every file of the Flutter
/// output, but not the packs and lists a local build puts next to it.
void main() {
  late Directory tmp;
  late String bundle;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('build_file_list_');
    bundle = p.join(tmp.path, 'bundle');
    for (final path in [
      'modlinq',
      'lib/libapp.so',
      'data/flutter_assets/assets/icon.png',
      'packs/modlinq-9.9.9-pack-sp.zip',
      'modlinq-9.9.8-linux-x64-files.json',
    ]) {
      File(p.join(bundle, path))
        ..createSync(recursive: true)
        ..writeAsStringSync('content of $path');
    }
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('lists the build output with sizes and sums', () {
    final file = writeFileList(
      bundleDir: bundle,
      outDir: p.join(tmp.path, 'out'),
      version: '9.9.9',
      platform: 'linux-x64',
    );

    expect(p.basename(file.path), 'modlinq-9.9.9-linux-x64-files.json');
    final list = AppFileList.decode(file.readAsStringSync());
    expect(list.version, '9.9.9');
    expect(list.platform, 'linux-x64');
    expect(list.files.map((f) => f.path), [
      'data/flutter_assets/assets/icon.png',
      'lib/libapp.so',
      'modlinq',
    ]);
    for (final entry in list.files) {
      final bytes = File(p.join(bundle, entry.path)).readAsBytesSync();
      expect(entry.bytes, bytes.length, reason: entry.path);
      expect(entry.sha256, '${sha256.convert(bytes)}', reason: entry.path);
    }
  });

  test('a bundle with a link is refused', () {
    Link(p.join(bundle, 'lib', 'libother.so')).createSync('libapp.so');

    expect(
      () => buildFileListSync(bundle, '9.9.9', 'linux-x64'),
      throwsStateError,
    );
  }, skip: Platform.isWindows);

  test('a missing or empty bundle is refused', () {
    for (final name in ['nowhere', 'empty']) {
      if (name == 'empty') Directory(p.join(tmp.path, name)).createSync();
      expect(
        () => writeFileList(
          bundleDir: p.join(tmp.path, name),
          outDir: tmp.path,
          version: '9.9.9',
        ),
        throwsStateError,
        reason: name,
      );
    }
  });
}
