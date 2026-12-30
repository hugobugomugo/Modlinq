import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/screens/instance_gate.dart';
import 'package:modlinq/services/instance_lock.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('instance_lock_'));
  tearDown(() {
    InstanceLock.release();
    tmp.deleteSync(recursive: true);
  });

  /// Another process that has the lock.
  Future<Process> otherModlinq() async {
    final root = Platform.environment['FLUTTER_ROOT'];
    final exe = Platform.isWindows ? 'dart.exe' : 'dart';
    final other = await Process.start(
      root == null ? exe : p.join(root, 'bin', 'cache', 'dart-sdk', 'bin', exe),
      [
        p.join('test', 'support', 'hold_lock.dart'),
        p.join(tmp.path, InstanceLock.fileName),
      ],
    );
    final said = await other.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first;
    expect(said, 'locked');
    return other;
  }

  test('only one process gets the lock', () async {
    final other = await otherModlinq();
    expect(InstanceLock.acquire(directory: tmp.path), isFalse);

    await other.stdin.close();
    expect(await other.exitCode, 0);
    expect(InstanceLock.acquire(directory: tmp.path), isTrue);
  });

  test('a crash leaves nothing locked', () async {
    final other = await otherModlinq();
    expect(other.kill(ProcessSignal.sigkill), isTrue);
    final _ = await other.exitCode;

    expect(InstanceLock.acquire(directory: tmp.path), isTrue);
  });

  test('other data folders do not get in the way', () async {
    final other = await otherModlinq();
    final elsewhere = p.join(tmp.path, 'elsewhere');
    expect(InstanceLock.acquire(directory: elsewhere), isTrue);
    await other.stdin.close();
    expect(await other.exitCode, 0);
  });

  testWidgets('the app opens once the other one is closed', (tester) async {
    final other = (await tester.runAsync(otherModlinq))!;
    await tester.pumpWidget(
      InstanceGate(
        directory: tmp.path,
        child: const Text('the app', textDirection: TextDirection.ltr),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Modlinq is already running'), findsOneWidget);
    expect(find.text('the app'), findsNothing);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('the app'), findsNothing);

    await tester.runAsync(() async {
      await other.stdin.close();
      expect(await other.exitCode, 0);
    });
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('the app'), findsOneWidget);
  });
}
