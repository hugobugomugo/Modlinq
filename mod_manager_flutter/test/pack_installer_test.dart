import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:modlinq/packs/pack_installer.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:path/path.dart' as p;

import '../tool/build_packs.dart';

/// A cancel that turns on from its [at]-th read, to land between two steps.
class _CancelAt extends PackCancel {
  final int at;
  int reads = 0;

  _CancelAt(this.at);

  @override
  bool get isCancelled => ++reads >= at;
}

/// Polls a [DownloadAbort] the way a download's progress callback does.
Future<int> _pollAbort(SendPort toMain) => Isolate.run(() async {
  final abort = DownloadAbort(toMain);
  try {
    for (var i = 0; i < 10000; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      abort.throwIfRequested();
    }
  } finally {
    abort.close();
  }
  return 10000;
});

/// Waits on a [DownloadAbort]'s done future, the way downloadFile does.
Future<bool> _awaitAbort(SendPort toMain) => Isolate.run(() async {
  final abort = DownloadAbort(toMain);
  try {
    await abort.done.timeout(const Duration(seconds: 5));
    return abort.requested;
  } finally {
    abort.close();
  }
});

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

  test('a cancel at any step keeps the installed pack and leaves nothing behind', () async {
    for (var n = 1; n <= 4; n++) {
      store = PackStore(p.join(tmp.path, 'appdata-$n', 'packs'));
      build('9.9.9');
      final _ = await installer().install('sp');
      build('9.9.9', icon: 'thorn');

      await expectLater(
        installer().install('sp', cancel: _CancelAt(n)),
        throwsA(isA<PackCancelled>()),
        reason: 'cancel at check $n',
      );

      expect(
        File(p.join(store.dirOf('sp'), 'characters_sp', 'red_rose.png')).readAsStringSync(),
        'rose',
        reason: 'check $n',
      );
      expect((await store.verify('sp', '9.9.9')).state, PackState.ok, reason: 'check $n');
      for (final leftover in ['.staging-sp', '.download-sp.zip', '.old-sp']) {
        final type = FileSystemEntity.typeSync(p.join(store.root, leftover));
        expect(type, FileSystemEntityType.notFound, reason: '$leftover after check $n');
      }
    }
  });

  test('cancel reaches a running download isolate', () async {
    final cancel = PackCancel();
    final port = ReceivePort();
    final sub = port.listen((message) {
      if (message is SendPort) {
        cancel.bindIsolate(message);
        cancel.cancel();
      }
    });
    addTearDown(() async {
      await sub.cancel();
      port.close();
    });

    await expectLater(_pollAbort(port.sendPort), throwsA(isA<StateError>()));
    expect(cancel.isCancelled, isTrue);
  });

  test('cancel completes the abort a stalled download waits on', () async {
    final cancel = PackCancel();
    final port = ReceivePort();
    final sub = port.listen((message) {
      if (message is SendPort) {
        cancel.bindIsolate(message);
        cancel.cancel();
      }
    });
    addTearDown(() async {
      await sub.cancel();
      port.close();
    });

    expect(await _awaitAbort(port.sendPort), isTrue);
  });

  test('a cancelled install names its pack', () {
    expect('${const PackCancelled('sp')}', 'pack sp cancelled');
  });

  test('no local pack and no release is an error, nothing is left', () async {
    await expectLater(installer().install('sp'), throwsA(isA<HttpException>()));

    expect(Directory(store.dirOf('sp')).existsSync(), isFalse);
  });
}
