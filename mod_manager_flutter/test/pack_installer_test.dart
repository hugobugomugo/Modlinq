import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:modlinq/packs/pack_installer.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:path/path.dart' as p;

import '../tool/build_packs.dart';

void main() {
  late Directory tmp;
  late String installDir;
  late String packsRoot;
  late PackStore store;

  PackInstaller installer() => PackInstaller(
    store: store,
    installDir: installDir,
    appVersion: '9.9.9',
    client: MockClient((_) async => http.Response('offline', 404)),
  );

  void build(String version, {String icon = 'rose'}) {
    File(p.join(packsRoot, 'sp', 'characters_sp', 'red_rose.png'))
      ..createSync(recursive: true)
      ..writeAsStringSync(icon);
    final _ = buildPacks(
      packsRoot: packsRoot,
      outDir: p.join(installDir, 'packs'),
      version: version,
    );
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('pack_installer_');
    installDir = p.join(tmp.path, 'install');
    packsRoot = p.join(tmp.path, 'src');
    store = PackStore(p.join(tmp.path, 'appdata', 'packs'));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('installs a pack from the folder next to the app', () async {
    build('9.9.9');

    final status = await installer().install('sp');

    expect(status.state, PackState.ok);
    expect(status.bytes, 4);
    expect(
      File(p.join(store.dirOf('sp'), 'characters_sp', 'red_rose.png')).readAsStringSync(),
      'rose',
    );
    expect((await store.verify('sp', '9.9.9')).state, PackState.ok);
  });

  test('a wrong sum throws and keeps the installed pack', () async {
    build('9.9.9');
    final _ = await installer().install('sp');

    build('9.9.9', icon: 'thorn');
    File(p.join(installDir, 'packs', 'SHA256SUMS.txt')).writeAsStringSync(
      '${'0' * 64}  modlinq-9.9.9-pack-sp.zip\n',
    );
    // What a crashed earlier attempt left behind.
    File(p.join(store.root, '.staging-sp', 'characters_sp', 'half.png'))
      ..createSync(recursive: true)
      ..writeAsStringSync('half');
    File(p.join(store.root, '.download-sp.zip')).writeAsStringSync('partial');

    await expectLater(installer().install('sp'), throwsStateError);

    expect((await store.verify('sp', '9.9.9')).state, PackState.ok);
    expect(
      File(p.join(store.dirOf('sp'), 'characters_sp', 'red_rose.png')).readAsStringSync(),
      'rose',
    );
    expect(Directory(p.join(store.root, '.staging-sp')).existsSync(), isFalse);
    expect(File(p.join(store.root, '.download-sp.zip')).existsSync(), isFalse);
  });

  test('a pack built for another version is refused', () async {
    build('0.0.1');
    final packs = p.join(installDir, 'packs');
    final renamed = File(p.join(packs, 'modlinq-0.0.1-pack-sp.zip'))
        .renameSync(p.join(packs, 'modlinq-9.9.9-pack-sp.zip'));
    File(p.join(packs, 'SHA256SUMS.txt')).writeAsStringSync(
      '${sha256.convert(renamed.readAsBytesSync())}  modlinq-9.9.9-pack-sp.zip\n',
    );

    await expectLater(installer().install('sp'), throwsStateError);

    expect(Directory(store.dirOf('sp')).existsSync(), isFalse);
    expect(Directory(p.join(store.root, '.staging-sp')).existsSync(), isFalse);
  });

  test('no local pack and no release is an error, nothing is left', () async {
    await expectLater(installer().install('sp'), throwsA(isA<HttpException>()));

    expect(Directory(store.dirOf('sp')).existsSync(), isFalse);
  });
}
