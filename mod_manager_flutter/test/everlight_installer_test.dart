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
    for (final t in make().targets) {
      write(t, 'x');
    }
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
}
