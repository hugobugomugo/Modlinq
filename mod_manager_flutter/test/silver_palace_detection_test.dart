import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/games/silver_palace/silver_palace_detection.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('sp_detect_'));
  tearDown(() {
    Process.runSync('chmod', ['-R', 'u+rwx', tmp.path]);
    tmp.deleteSync(recursive: true);
  });

  /// Builds the two marker paths the detector looks for under [root].
  void makeInstall(String root, {bool paks = true, bool exe = true}) {
    if (paks) {
      Directory(p.join(root, 'SilverPalace', 'Content', 'Paks'))
          .createSync(recursive: true);
    }
    if (exe) {
      final bin = Directory(p.join(root, 'SilverPalace', 'Binaries', 'Win64'))
        ..createSync(recursive: true);
      File(p.join(bin.path, SilverPalaceDetection.shippingExe)).writeAsStringSync('');
    }
  }

  String installIn(String prefix) => p.join(
    prefix,
    'drive_c',
    'Program Files',
    'SilverPalaceLauncherGlobal',
    'Silver Palace',
  );

  group('validate', () {
    test('needs both the Paks folder and the shipping exe', () {
      final both = p.join(tmp.path, 'both');
      final noExe = p.join(tmp.path, 'no_exe');
      final noPaks = p.join(tmp.path, 'no_paks');
      makeInstall(both);
      makeInstall(noExe, exe: false);
      makeInstall(noPaks, paks: false);

      expect(SilverPalaceDetection.validate(both).valid, isTrue);
      expect(SilverPalaceDetection.validate(noExe).valid, isFalse);
      expect(SilverPalaceDetection.validate(noPaks).valid, isFalse);
      expect(SilverPalaceDetection.validate('').valid, isFalse);
      expect(SilverPalaceDetection.validate(p.join(tmp.path, 'nope')).valid, isFalse);
    });

    test('mods go into Content/Paks/ModlinqMods', () {
      makeInstall(tmp.path);
      final install = SilverPalaceDetection.validate(tmp.path);

      expect(
        install.pakModsPath,
        p.join(tmp.path, 'SilverPalace', 'Content', 'Paks', 'ModlinqMods'),
      );
      expect(
        install.legacyPakModsPath,
        p.join(tmp.path, 'SilverPalace', 'Content', 'Paks', '~mods'),
      );
      expect(SilverPalaceInstall.modFolderName, 'ModlinqMods');
      expect(
        install.exePath,
        p.join(install.binariesPath, SilverPalaceDetection.shippingExe),
      );
      expect(
        install.baseDllPath,
        p.join(install.binariesPath, 'SilverPalaceClient-Win64-ShippingBase.dll'),
      );
      expect(
        install.versionFile,
        p.join(tmp.path, 'SilverPalace', 'Saved', 'Version', 'Version.txt'),
      );
      expect(
        install.binariesPath,
        p.join(tmp.path, 'SilverPalace', 'Binaries', 'Win64'),
      );
    });
  });

  group('candidatePaths', () {
    test('probes the launcher folder inside each prefix', () {
      final candidates = SilverPalaceDetection.candidatePaths(prefixes: ['/x/pfx']);
      expect(candidates, [installIn('/x/pfx')]);
    });

    test('skips empty prefixes', () {
      expect(SilverPalaceDetection.candidatePaths(prefixes: ['']), isEmpty);
    });
  });

  group('autoDetect', () {
    test('finds an install two folders below Program Files', () {
      final prefix = p.join(tmp.path, 'prefix', 'pfx');
      makeInstall(installIn(prefix));

      final install = SilverPalaceDetection.autoDetect(
        prefixes: [p.join(tmp.path, 'empty'), prefix],
      );

      expect(install.valid, isTrue);
      expect(install.path, installIn(prefix));
    });

    test('returns notFound without prefixes', () {
      expect(SilverPalaceDetection.autoDetect(prefixes: const []).valid, isFalse);
    });

    test('returns notFound for an unreadable prefix instead of throwing', () {
      final locked = Directory(p.join(tmp.path, 'locked'))..createSync();
      makeInstall(installIn(locked.path));
      Process.runSync('chmod', ['000', locked.path]);

      expect(
        SilverPalaceDetection.autoDetect(prefixes: [locked.path]).valid,
        isFalse,
      );
    });
  });
}
