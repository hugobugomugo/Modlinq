import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/packs/selected_games_file.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('selected_games_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('keeps known keys, trimmed and lowercased', () {
    File(p.join(tmp.path, SelectedGamesFile.fileName)).writeAsStringSync('nte\r\nSP\nminecraft\n');

    expect(SelectedGamesFile.read(tmp.path), ['nte', 'sp']);
  });

  test('a missing file gives null', () {
    expect(SelectedGamesFile.read(tmp.path), isNull);
  });

  test('a key listed twice is kept once', () {
    File(p.join(tmp.path, SelectedGamesFile.fileName)).writeAsStringSync('zzz\n zzz \ndeadlock\n');

    expect(SelectedGamesFile.read(tmp.path), ['zzz', 'deadlock']);
  });
}
