import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/games/silver_palace/everlight_installer.dart';
import 'package:modlinq/games/silver_palace/everlight_pins.dart';
import 'package:modlinq/games/silver_palace/silver_palace_detection.dart';
import 'package:modlinq/services/game_process_watch.dart';

String _sha(String s) => sha256.convert(utf8.encode(s)).toString();

void main() {
  late Directory tmp;
  late String root;
  late String win64;
  late SilverPalaceInstall install;
  late Map<String, EverlightPin> pins;

  EverlightInstaller make({Map<String, EverlightPin>? withPins}) =>
      EverlightInstaller(
        install: install,
        pins: withPins ?? pins,
        processes: GameProcessWatch(
          supported: true,
          list: (exe) async => ProcessResult(0, 0, '', ''),
        ),
      );

  void write(String path, String body) {
    File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(body);
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('everlight_status_');
    root = p.join(tmp.path, 'Silver Palace');
    win64 = p.join(root, 'SilverPalace', 'Binaries', 'Win64');
    Directory(p.join(root, 'SilverPalace', 'Content', 'Paks'))
        .createSync(recursive: true);
    write(p.join(win64, SilverPalaceDetection.shippingExe), 'exe');
    write(p.join(win64, SilverPalaceDetection.baseDll), 'base');
    write(
      p.join(root, 'SilverPalace', 'Saved', 'Version', 'Version.txt'),
      '1.0.1.16\r\n',
    );
    install = SilverPalaceDetection.validate(root);
    pins = {
      _sha('exe'): EverlightPin(
        gameVersion: '1.0.1.16',
        commit: 'a' * 40,
        baseDllSha256: _sha('base'),
        sha256ByRepoPath: {
          everlightWrapperPath: _sha('w'),
          everlightAsiPath: _sha('a'),
          everlightSigPath: _sha('s'),
        },
      ),
    };
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  void placeAll() {
    final t = make().targets;
    write(t[0], 'w');
    write(t[1], 'w');
    write(t[2], 'a');
    write(t[3], everlightCfg);
    write(t[4], '[Everlight]\nFolder = ModlinqMods\n');
  }

  test('fresh folder is notInstalled', () async {
    final s = await make().status();
    expect(s.state, EverlightState.notInstalled);
    expect(s.gameVersion, '1.0.1.16');
    expect(s.pin, isNotNull);
    expect(s.anyPresent, isFalse);
  });

  test('all five targets is installed, one missing is missingFiles', () async {
    placeAll();
    expect((await make().status()).state, EverlightState.installed);
    File(make().sig).deleteSync();
    final s = await make().status();
    expect(s.state, EverlightState.missingFiles);
    expect(s.anyPresent, isTrue);
  });

  test('an asi that differs from the pin is missingFiles', () async {
    placeAll();
    write(make().asi, 'other asi');
    final s = await make().status();
    expect(s.state, EverlightState.missingFiles);
    expect(s.anyPresent, isTrue);
  });

  test('a wrapper that differs from the pin is missingFiles', () async {
    placeAll();
    write(make().win64Wrapper, 'aurora wrapper');
    expect((await make().status()).state, EverlightState.missingFiles);
  });

  test('a cfg that differs from everlightCfg is missingFiles', () async {
    placeAll();
    write(make().cfg, 'edited');
    expect((await make().status()).state, EverlightState.missingFiles);
  });

  test('a sig pointing at AuroraMods is missingFiles', () async {
    placeAll();
    write(make().sig, '[Everlight]\nFolder = AuroraMods\n');
    expect((await make().status()).state, EverlightState.missingFiles);
  });

  test('unknown exe hash is unsupported', () async {
    final s = await EverlightInstaller(install: install, pins: const {})
        .status();
    expect(s.state, EverlightState.unsupported);
    expect(
      everlightUnsupportedMessage(s.gameVersion),
      'Silver Palace 1.0.1.16 is newer than the loader Modlinq knows. Update Modlinq.',
    );
  });

  test('known exe with a changed base dll is unsupported', () async {
    write(p.join(win64, SilverPalaceDetection.baseDll), 'base2');
    expect((await make().status()).state, EverlightState.unsupported);
  });

  test('unreadable Version.txt reads as (unknown version)', () async {
    File(install.versionFile).deleteSync();
    expect((await make().status()).gameVersion, '(unknown version)');
    write(install.versionFile, '  \n');
    expect((await make().status()).gameVersion, '(unknown version)');
    write(install.versionFile, '${'9' * 50}\n');
    expect((await make().status()).gameVersion, '9' * 32);
  });

  test('lastLoad is the log mtime, null without a log', () async {
    expect((await make().status()).lastLoad, isNull);
    write(make().log, 'x');
    final when = DateTime(2026, 12, 1, 12);
    File(make().log).setLastModifiedSync(when);
    expect((await make().status()).lastLoad, when);
  });

  test('invalid install is refused', () {
    expect(
      () => EverlightInstaller(install: const SilverPalaceInstall.notFound()),
      throwsArgumentError,
    );
  });

  test('targets match the spec layout', () {
    final installer = make();
    expect(installer.targets, [
      p.join(root, 'dbghelp.dll'),
      p.join(win64, 'dbghelp.dll'),
      p.join(win64, 'Everlight', 'Everlight.asi'),
      p.join(win64, 'Everlight', 'Configuration', 'Everlight.cfg'),
      p.join(win64, 'Everlight', 'Configuration', 'Everlight.sig'),
    ]);
    expect(installer.log, p.join(win64, 'Everlight.log'));
  });

  group('install and remove', () {
    const sigBody = '[General]\nDebug  = true\n[Everlight]\nFolder = AuroraMods\nMode = 1';
    final served = {
      everlightWrapperPath: 'w',
      everlightAsiPath: 'a',
      everlightSigPath: sigBody,
    };
    late HttpServer server;
    late int requests;
    late String base;
    late EverlightInstaller installer;
    var running = false;

    EverlightInstaller build(
      Map<String, EverlightPin> forPins, {
      Set<int> faults = const {},
    }) =>
        EverlightInstaller(
          install: install,
          undoFaults: faults,
          pins: forPins,
          repoBase: base,
          processes: GameProcessWatch(
            supported: true,
            list: (exe) async =>
                ProcessResult(0, 0, running ? exe : '', ''),
          ),
        );

    Map<String, EverlightPin> pinsFor(Map<String, String> bodies, String exe) =>
        {
          _sha(exe): EverlightPin(
            gameVersion: '1.0.1.16',
            commit: 'b' * 40,
            baseDllSha256: _sha('base'),
            sha256ByRepoPath: {
              for (final e in bodies.entries) e.key: _sha(e.value),
            },
          ),
        };

    setUp(() async {
      running = false;
      requests = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((req) {
        requests++;
        final prefix = '/${'b' * 40}/';
        final path = req.uri.path;
        final body = path.startsWith(prefix)
            ? served[path.substring(prefix.length)]
            : null;
        if (body == null) {
          req.response.statusCode = 404;
        } else {
          req.response.add(utf8.encode(body));
        }
        unawaited(req.response.close());
      });
      pins = pinsFor(served, 'exe');
      installer = build(pins);
    });

    tearDown(() async {
      await server.close(force: true);
    });

    List<String> strays() => Directory(root)
        .listSync()
        .where((e) => p.basename(e.path).startsWith('.modlinq-everlight-'))
        .map((e) => e.path)
        .toList();

    test('install places five files, cfg written, sig folder set, temp gone',
        () async {
      final s = await installer.install();
      expect(s.state, EverlightState.installed);
      expect(File(installer.cfg).readAsStringSync(), everlightCfg);
      expect(File(installer.sig).readAsStringSync(), contains('Folder = ModlinqMods'));
      expect(File(installer.rootWrapper).readAsStringSync(), 'w');
      expect(File(installer.win64Wrapper).readAsStringSync(), 'w');
      expect(File(installer.asi).readAsStringSync(), 'a');
      expect(strays(), isEmpty);
    });

    test('repair over a complete install keeps it complete', () async {
      await installer.install();
      File(installer.asi).writeAsStringSync('broken');
      final s = await installer.install();
      expect(s.state, EverlightState.installed);
      expect(File(installer.asi).readAsStringSync(), 'a');
      expect(strays(), isEmpty);
    });

    test('checksum mismatch leaves the game folder untouched', () async {
      final bad = Map.of(served)..[everlightAsiPath] = 'not a';
      final broken = build(pinsFor(bad, 'exe'));
      await expectLater(broken.install(), throwsStateError);
      for (final t in broken.targets) {
        expect(File(t).existsSync(), isFalse);
      }
      expect(Directory(p.dirname(broken.asi)).existsSync(), isFalse);
      expect(strays(), isEmpty);
    });

    test('unknown exe is refused before any request', () async {
      final unknown = build(const {});
      await expectLater(
        unknown.install(),
        throwsA(isA<EverlightRefusal>().having(
          (e) => e.message,
          'message',
          everlightUnsupportedMessage('1.0.1.16'),
        )),
      );
      expect(requests, 0);
      expect(strays(), isEmpty);
    });

    test('foreign dbghelp.dll is refused and kept', () async {
      write(installer.rootWrapper, 'other');
      await expectLater(
        installer.install(),
        throwsA(isA<EverlightRefusal>().having(
          (e) => e.message,
          'message',
          '${installer.rootWrapper} is not a dbghelp.dll Modlinq installed. Move it away, then try again.',
        )),
      );
      expect(File(installer.rootWrapper).readAsStringSync(), 'other');
      expect(File(installer.asi).existsSync(), isFalse);
      expect(requests, 0);
      expect(strays(), isEmpty);
    });

    test('a foreign wrapper dropped during the download is refused', () async {
      final slow = HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final late = await slow;
      final lateBase = 'http://127.0.0.1:${late.port}';
      late.listen((req) {
        write(installer.rootWrapper, 'foreign');
        final prefix = '/${'b' * 40}/';
        final body = served[req.uri.path.substring(prefix.length)] ?? '';
        req.response.add(utf8.encode(body));
        unawaited(req.response.close());
      });
      final racing = EverlightInstaller(
        install: install,
        pins: pins,
        repoBase: lateBase,
        processes: GameProcessWatch(
          supported: true,
          list: (exe) async => ProcessResult(0, 0, '', ''),
        ),
      );
      await expectLater(
        racing.install(),
        throwsA(isA<EverlightRefusal>().having(
          (e) => e.message,
          'message',
          '${racing.rootWrapper} is not a dbghelp.dll Modlinq installed. Move it away, then try again.',
        )),
      );
      await late.close(force: true);
      expect(File(racing.rootWrapper).readAsStringSync(), 'foreign');
      expect(File(racing.asi).existsSync(), isFalse);
      expect(strays(), isEmpty);
    });

    test('a failure while placing restores the previous install', () async {
      await installer.install();
      File(installer.asi).writeAsStringSync('old asi');
      File(installer.sig).deleteSync();
      Directory(installer.sig).createSync();
      await expectLater(installer.install(), throwsA(isA<FileSystemException>()));
      expect(File(installer.asi).readAsStringSync(), 'old asi');
      expect(File(installer.cfg).readAsStringSync(), everlightCfg);
      expect(File(installer.rootWrapper).readAsStringSync(), 'w');
      expect(File(installer.win64Wrapper).readAsStringSync(), 'w');
      expect(Directory(installer.sig).existsSync(), isTrue);
      expect(strays(), isEmpty);
    });

    test('a failure on a fresh folder leaves no loader files or folders',
        () async {
      Directory(installer.sig).createSync(recursive: true);
      await expectLater(installer.install(), throwsA(isA<FileSystemException>()));
      expect(File(installer.asi).existsSync(), isFalse);
      expect(File(installer.cfg).existsSync(), isFalse);
      expect(File(installer.rootWrapper).existsSync(), isFalse);
      expect(File(installer.win64Wrapper).existsSync(), isFalse);
      expect(strays(), isEmpty);
    });

    // Win64 read-only: the loader folders below it still take files, the
    // root wrapper goes in, and only the Win64 wrapper step fails.
    Future<void> lockWin64() async {
      Directory(p.join(win64, 'Everlight', 'Configuration'))
          .createSync(recursive: true);
      expect(Process.runSync('chmod', ['555', win64]).exitCode, 0);
      addTearDown(() => Process.runSync('chmod', ['755', win64]));
    }

    test('undo that cannot remove a wrapper keeps the loader files', () async {
      final faulty = build(pins, faults: {0});
      await lockWin64();
      await expectLater(
        faulty.install(),
        throwsA(isA<StateError>().having(
            (e) => e.message, 'm', contains('.modlinq-everlight-'))),
      );
      expect(File(faulty.rootWrapper).existsSync(), isTrue);
      expect(File(faulty.asi).existsSync(), isTrue);
      expect(File(faulty.cfg).existsSync(), isTrue);
      expect(strays(), hasLength(1));
    });

    test('undo that cannot restore the loader keeps every backup', () async {
      await installer.install();
      File(installer.asi).writeAsStringSync('old asi');
      final faulty = build(pins, faults: {2});
      await lockWin64();
      await expectLater(faulty.install(), throwsA(isA<StateError>()));
      final temp = strays();
      expect(temp, hasLength(1));
      expect(File(p.join(temp.single, 'backup', '2')).readAsStringSync(), 'old asi');
      expect(File(p.join(temp.single, 'backup', '0')).readAsStringSync(), 'w');
      expect(File(faulty.rootWrapper).existsSync(), isFalse);
      expect(File(faulty.asi).readAsStringSync(), 'a');
      expect(File(faulty.win64Wrapper).existsSync(), isTrue);
    });

    test('running game refuses install and remove, nothing changes', () async {
      await installer.install();
      running = true;
      File(installer.asi).writeAsStringSync('keep');
      const text = 'Close Silver Palace first.';
      await expectLater(
        installer.install(),
        throwsA(isA<EverlightRefusal>().having((e) => e.toString(), 's', text)),
      );
      await expectLater(
        installer.remove(),
        throwsA(isA<EverlightRefusal>().having((e) => e.message, 'm', text)),
      );
      expect(File(installer.asi).readAsStringSync(), 'keep');
      expect(File(installer.sig).existsSync(), isTrue);
      expect(strays(), isEmpty);
    });

    test('remove deletes loader files, log and empty Everlight folders only',
        () async {
      await installer.install();
      write(installer.log, 'log');
      write(p.join(win64, 'other.dll'), 'mine');
      final kept = await installer.remove();
      expect(kept, isEmpty);
      for (final t in installer.targets) {
        expect(File(t).existsSync(), isFalse);
      }
      expect(File(installer.log).existsSync(), isFalse);
      expect(Directory(p.join(win64, 'Everlight')).existsSync(), isFalse);
      expect(File(p.join(win64, 'other.dll')).readAsStringSync(), 'mine');
    });

    test('remove keeps an Everlight folder that holds other files', () async {
      await installer.install();
      write(p.join(win64, 'Everlight', 'Plugins', 'x.asi'), 'x');
      await installer.remove();
      expect(File(p.join(win64, 'Everlight', 'Plugins', 'x.asi')).existsSync(), isTrue);
      expect(Directory(p.dirname(installer.cfg)).existsSync(), isFalse);
    });

    test('remove works without a log', () async {
      await installer.install();
      expect(await installer.remove(), isEmpty);
    });

    test('remove keeps a foreign wrapper and reports it', () async {
      await installer.install();
      File(installer.win64Wrapper).writeAsStringSync('other');
      final kept = await installer.remove();
      expect(kept, [installer.win64Wrapper]);
      expect(File(installer.win64Wrapper).readAsStringSync(), 'other');
      expect(File(installer.rootWrapper).existsSync(), isFalse);
      expect(File(installer.asi).existsSync(), isFalse);
    });

    test('remove works on an unsupported build', () async {
      await installer.install();
      final other = build(pinsFor(served, 'another exe'));
      expect((await other.status()).state, EverlightState.unsupported);
      expect(await other.remove(), isEmpty);
      for (final t in other.targets) {
        expect(File(t).existsSync(), isFalse);
      }
    });

    test('withSigFolder replaces Folder and keeps the rest', () {
      final out = EverlightInstaller.withSigFolder(sigBody, 'ModlinqMods');
      expect(out, sigBody.replaceFirst('AuroraMods', 'ModlinqMods'));
      expect(out.endsWith('\n'), isFalse);
      expect(out.split('\n')[3], 'Folder = ModlinqMods');
      expect(
        EverlightInstaller.withSigFolder('[A]\r\nFolder=x\r\nB = 1', 'Y'),
        '[A]\r\nFolder=Y\r\nB = 1',
      );
      expect(EverlightInstaller.withSigFolder('[A]\nB = 1', 'Y'), '[A]\nB = 1\nFolder = Y');
      expect(() => EverlightInstaller.withSigFolder(sigBody, ''), throwsArgumentError);
    });
  });
}
