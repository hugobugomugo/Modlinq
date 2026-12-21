import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/screens/components/mod_notes_dialog.dart';
import 'package:modlinq/services/gamebanana_client.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('notes_dialog_');
    File(p.join(dir.path, 'shortcut_key.txt')).writeAsStringSync('Numpad 1 sleeve cover');
    File(p.join(dir.path, 'gbk.txt'))
        .writeAsBytesSync([0xD0, 0xA1, 0xBC, 0xFC, 0xC5, 0xCC, 0xC7, 0xD0, 0xBB, 0xBB]);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  GameBananaClient answering(http.Response response) =>
      GameBananaClient(client: MockClient((_) async => response));

  Future<void> open(WidgetTester tester, {int? marketplaceId, GameBananaClient? client}) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ModNotesDialog(
            modName: 'hat',
            dirPath: dir.path,
            notePaths: const ['shortcut_key.txt', 'gbk.txt'],
            marketplaceId: marketplaceId,
            client: client,
          ),
        ),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
  }

  testWidgets('shows every file under its name, unreadable ones as a notice', (tester) async {
    await open(tester);

    expect(find.text('shortcut_key.txt'), findsOneWidget);
    expect(find.text('Numpad 1 sleeve cover'), findsOneWidget);
    expect(find.text('gbk.txt'), findsOneWidget);
    expect(find.text('This file uses an encoding Modlinq cannot read'), findsOneWidget);
    expect(find.text('GameBanana description'), findsNothing);
  });

  testWidgets('a marketplace mod adds its description as plain text', (tester) async {
    final client = answering(http.Response(
      jsonEncode({'_sText': '<p>F1 &amp; F2</p><script>alert(1)</script>'}),
      200,
    ));

    await open(tester, marketplaceId: 7, client: client);

    expect(find.text('GameBanana description'), findsOneWidget);
    expect(find.text('F1 & F2'), findsOneWidget);
    expect(find.textContaining('alert'), findsNothing);
  });

  testWidgets('a failed description is one quiet line, the files still show', (tester) async {
    await open(tester, marketplaceId: 7, client: answering(http.Response('down', 503)));

    expect(find.text('Numpad 1 sleeve cover'), findsOneWidget);
    expect(find.text('Could not load the GameBanana description'), findsOneWidget);
  });
}
