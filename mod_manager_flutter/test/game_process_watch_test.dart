import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/services/game_process_watch.dart';

ProcessResult _out(String stdout) => ProcessResult(0, 0, stdout, '');

void main() {
  test('a listed process counts as running', () async {
    final watch = GameProcessWatch(
      supported: true,
      list: (exe) async => _out('$exe  1234 Console  1  512 K'),
    );

    expect(await watch.isRunning('NTEGlobalGame.exe'), isTrue);
  });

  test('the "no tasks" reply counts as not running', () async {
    final watch = GameProcessWatch(
      supported: true,
      list: (_) async => _out('INFO: No tasks are running which match.'),
    );

    expect(await watch.isRunning('NTEGlobalGame.exe'), isFalse);
  });

  test('an unusable platform answers no without asking', () async {
    var asked = false;
    final watch = GameProcessWatch(
      supported: false,
      list: (exe) async {
        asked = true;
        return _out(exe);
      },
    );

    expect(await watch.isRunning('NTEGlobalGame.exe'), isFalse);
    expect(asked, isFalse);
  });

  test('a failed lookup is not running rather than a crash', () async {
    final watch = GameProcessWatch(
      supported: true,
      list: (_) async => throw const ProcessException('tasklist', []),
    );

    expect(await watch.isRunning('NTEGlobalGame.exe'), isFalse);
  });

  group('linux /proc', () {
    late Directory proc;

    setUp(() => proc = Directory.systemTemp.createTempSync('fake_proc_'));
    tearDown(() => proc.deleteSync(recursive: true));

    void cmdline(String pid, String argv) => File('${proc.path}/$pid/cmdline')
      ..createSync(recursive: true)
      ..writeAsStringSync(argv);

    GameProcessWatch watch() => GameProcessWatch(supported: true, procRoot: proc.path);

    test('a Wine path in argv[0] counts as running', () async {
      cmdline('123', 'Z:\\games\\SP\\SilverPalaceClient-Win64-Shipping.exe\x00-foo\x00');

      expect(await watch().isRunning('SilverPalaceClient-Win64-Shipping.exe'), isTrue);
    });

    test('a Linux path in argv[0] counts, ignoring case', () async {
      cmdline('456', '/home/u/Deadlock/game/bin/win64/Deadlock.exe\x00');

      expect(await watch().isRunning('deadlock.exe'), isTrue);
    });

    test('the name only in a later argument does not count', () async {
      cmdline('789', 'bash\x00-c\x00pgrep deadlock.exe\x00');

      expect(await watch().isRunning('deadlock.exe'), isFalse);
    });

    test('non-numeric entries are ignored', () async {
      cmdline('self', '/usr/bin/deadlock.exe\x00');

      expect(await watch().isRunning('deadlock.exe'), isFalse);
    });

    test('a cmdline that is a folder is skipped without throwing', () async {
      Directory('${proc.path}/321/cmdline').createSync(recursive: true);
      cmdline('654', 'C:\\Deadlock\\deadlock.exe\x00');

      expect(await watch().isRunning('deadlock.exe'), isTrue);
    });

    test('finds this test process in the real /proc', skip: !Platform.isLinux, () async {
      final self = Platform.resolvedExecutable.split('/').last;

      expect(await GameProcessWatch(supported: true).isRunning(self), isTrue);
    });

    test('a missing proc root is not running', () async {
      final gone = GameProcessWatch(supported: true, procRoot: '${proc.path}/nope');

      expect(await gone.isRunning('deadlock.exe'), isFalse);
    });
  });
}
