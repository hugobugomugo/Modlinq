import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/services/ini_parser_service.dart';

void main() {
  late Directory tmp;
  final parser = IniParserService();

  setUp(() => tmp = Directory.systemTemp.createTempSync('ini_parse_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<Map<String, Map<String, String>>> parse(String content) async {
    final file = File(p.join(tmp.path, 'mod.ini'))..writeAsStringSync(content);
    final keybinds = await parser.parseIniFile(file.path);
    return {for (final k in keybinds) k.section: k.keys};
  }

  test('keybind sections are read with their keys', () async {
    final result = await parse('''
; comment
[KeySwapJacket]
key = VK_F5
type = cycle

[KeyHair]
key = h
''');
    expect(result, {
      'KeySwapJacket': {'key': 'VK_F5', 'type': 'cycle'},
      'KeyHair': {'key': 'h'},
    });
  });

  test('keys of other sections do not leak into the next keybind', () async {
    final result = await parse('''
[Constants]
global persist \$swapvar = 0

[KeySwap]
key = VK_F6
''');
    expect(result, {
      'KeySwap': {'key': 'VK_F6'},
    });
  });

  test('a missing file gives no keybinds', () async {
    expect(await parser.parseIniFile(p.join(tmp.path, 'nope.ini')), isEmpty);
  });
}
