import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/integrity/file_scan.dart';
import 'package:modlinq/packs/pack_installer.dart';
import 'package:path/path.dart' as p;

/// Bounded listing, hashing and comparing, shared by all three check scopes.
void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('file_scan_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  String write(String path, [Object content = 'x']) {
    final file = File(p.join(tmp.path, path))..createSync(recursive: true);
    content is List<int>
        ? file.writeAsBytesSync(content)
        : file.writeAsStringSync('$content');
    return file.path;
  }

  /// An abort whose cancel has already arrived.
  Future<DownloadAbort> requestedAbort() async {
    final toMain = ReceivePort();
    final abort = DownloadAbort(toMain.sendPort);
    (await toMain.first as SendPort).send(true);
    await Future<void>.delayed(Duration.zero);
    addTearDown(abort.close);
    return abort;
  }

  group('tracked files', () {
    test('pak games track the payload, not previews and metadata', () {
      for (final file in ['a.pak', 'sub/b.utoc', 'preview.png', 'mod.json']) {
        write('Skin/$file');
      }

      for (final layout in [ModLayout.pakCopies, ModLayout.deadlockSlots]) {
        final tracked = trackedFilesIn(p.join(tmp.path, 'Skin'), layout);
        expect(tracked.files, ['a.pak', 'sub/b.utoc']);
        expect(tracked.truncated, isFalse);
      }
    });

    test('linked games track everything but system files', () {
      for (final file in [
        'mod.ini',
        'preview.png',
        'desktop.ini',
        'sub/Thumbs.db',
        '.DS_Store',
      ]) {
        write('Skin/$file');
      }

      final tracked = trackedFilesIn(p.join(tmp.path, 'Skin'), ModLayout.links);

      expect(tracked.files, ['mod.ini', 'preview.png']);
    });

    test('stops at the limit and says so', () {
      for (var i = 0; i < 5; i++) {
        write('Skin/$i.pak');
      }

      final tracked = trackedFilesIn(
        p.join(tmp.path, 'Skin'),
        ModLayout.pakCopies,
        maxFiles: 3,
      );

      expect(tracked.files, hasLength(3));
      expect(tracked.truncated, isTrue);
    });

    test('a name no record can hold is left out', () {
      write('Skin/a.pak');
      write(r'Skin/sub\b.pak');

      expect(
        trackedFilesIn(p.join(tmp.path, 'Skin'), ModLayout.pakCopies).files,
        ['a.pak'],
      );
    }, skip: Platform.isWindows);
  });

  test('mod folders are listed like the mods screen lists them', () {
    for (final mod in ['b', 'a', '.git', '__x']) {
      Directory(p.join(tmp.path, mod)).createSync();
    }
    write('loose.pak');

    expect(listModDirsBounded(tmp.path, ModLayout.links).names, ['a', 'b']);
    expect(listModDirsBounded(tmp.path, ModLayout.pakCopies).names, [
      '.git',
      '__x',
      'a',
      'b',
    ]);
  });

  group('hash', () {
    test('matches the content', () async {
      final bytes = Uint8List.fromList(List.generate(200000, (i) => i % 251));

      expect(
        await sha256OfFile(write('big', bytes)),
        '${sha256.convert(bytes)}',
      );
      expect(
        await sha256OfFile(write('empty', '')),
        '${sha256.convert(const [])}',
      );
    });

    test('a cancel stops it', () async {
      final abort = await requestedAbort();
      final path = write('a', 'x');

      await expectLater(
        sha256OfFile(path, abort: abort),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', 'cancelled'),
        ),
      );
    });
  });

  group('compare', () {
    test('sees one changed byte and any size difference', () async {
      final bytes = Uint8List.fromList(List.generate(3000001, (i) => i % 251));
      final flipped = Uint8List.fromList(bytes)..[2500000] ^= 1;
      final lastFlipped = Uint8List.fromList(bytes)..[3000000] ^= 1;
      final a = write('a', bytes);

      expect(await sameContent(a, write('b', bytes)), isTrue);
      expect(await sameContent(a, write('c', flipped)), isFalse);
      expect(await sameContent(a, write('d', lastFlipped)), isFalse);
      expect(await sameContent(a, write('e', bytes.sublist(1))), isFalse);
      expect(await sameContent(write('f', ''), write('g', '')), isTrue);
    });

    test('a cancel stops it', () async {
      final abort = await requestedAbort();

      await expectLater(
        sameContent(write('a'), write('b'), abort: abort),
        throwsStateError,
      );
    });
  });

  test('progress is sent once per percent at most', () async {
    final port = ReceivePort();
    final meter = ProgressMeter(port.sendPort, 1000);
    for (var i = 0; i < 1000; i++) {
      meter.add(1);
    }
    port.sendPort.send('end');

    final sent = await port
        .takeWhile((m) => m != 'end')
        .cast<double>()
        .toList();

    expect(sent.length, lessThanOrEqualTo(101));
    expect(sent.last, 1.0);
    expect(sent, List.of(sent)..sort());
  });

  test(
    'a scan with nothing to do is complete, not a division by zero',
    () async {
      final port = ReceivePort();
      ProgressMeter(port.sendPort, 0).add(0);

      expect(await port.first, 1.0);
    },
  );
}
