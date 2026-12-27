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

  group('applyKeybindEdits', () {
    test('rewrites only the named section, matching keys in any case', () {
      final lines = [
        '[KeyOther]',
        'key = VK_F1',
        '[KeySwapJacket]',
        'Key = VK_F5',
        r'$swapvar = 0,1',
        '[KeyAfter]',
        'key = VK_F9',
      ];

      final changed = IniParserService.applyKeybindEdits(
        lines,
        'keyswapjacket',
        {'key': 'VK_F6', 'missing': 'x'},
      );

      expect(changed, 1);
      expect(lines, [
        '[KeyOther]',
        'key = VK_F1',
        '[KeySwapJacket]',
        'Key = VK_F6',
        r'$swapvar = 0,1',
        '[KeyAfter]',
        'key = VK_F9',
      ]);
    });

    test('a section the file lacks changes nothing', () {
      final lines = ['[KeyA]', 'key = a'];
      expect(IniParserService.applyKeybindEdits(lines, 'KeyB', {'key': 'b'}), 0);
      expect(lines, ['[KeyA]', 'key = a']);
    });

    test('an empty section name is refused', () {
      expect(
        () => IniParserService.applyKeybindEdits(['[KeyA]'], '', {'key': 'b'}),
        throwsArgumentError,
      );
    });
  });

  group('carrySettings', () {
    /// Carries from [old] to [fresh] and returns the new lines.
    List<String> carry(List<String> old, List<String> fresh, {int? changes}) {
      final lines = List.of(fresh);
      final count = IniParserService.carrySettings(old, lines);
      if (changes != null) expect(count, changes);
      return lines;
    }

    test('hotkeys and remembered values stay the user\'s', () {
      expect(
        carry(
          [
            '[Constants]',
            r'global persist $swapvar = 2',
            '[KeySwap]',
            'key = VK_F6',
            'back = SHIFT VK_F6',
          ],
          [
            '[Constants]',
            r'global persist $swapvar = 0',
            '[KeySwap]',
            'key = V',
            'back = SHIFT V',
          ],
          changes: 3,
        ),
        [
          '[Constants]',
          r'global persist $swapvar = 2',
          '[KeySwap]',
          'key = VK_F6',
          'back = SHIFT VK_F6',
        ],
      );
    });

    test('what the author changed or added stays the author\'s', () {
      final fresh = [
        '[Constants]',
        r'global $mesh_count = 900',
        r'global persist $hat = 1',
        '[KeySwap]',
        r'condition = $active == 1',
        'type = cycle',
        r'$swapvar = 0,1,2,3',
        '[KeyHat]',
        'key = H',
      ];

      expect(
        carry(
          [
            '[Constants]',
            r'global $mesh_count = 500',
            '[KeySwap]',
            r'condition = $old == 1',
            'type = toggle',
            r'$swapvar = 0,1',
          ],
          fresh,
          changes: 0,
        ),
        fresh,
      );
    });

    test('a key counts only in its own section', () {
      expect(
        carry(
          ['[KeyA]', 'key = 1', '[KeyB]', 'key = 2'],
          ['[KeyB]', 'key = b', '[KeyC]', 'key = c'],
        ),
        ['[KeyB]', 'key = 2', '[KeyC]', 'key = c'],
      );
    });

    test('several hotkeys of one section keep their places', () {
      expect(
        carry(
          ['[KeySwap]', 'key = 1', 'key = XB_A'],
          ['[KeySwap]', 'key = V', 'type = cycle', 'key = XB_B'],
        ),
        ['[KeySwap]', 'key = 1', 'type = cycle', 'key = XB_A'],
      );
    });

    test('a different number of hotkeys is the author\'s rebuild', () {
      final fresh = ['[KeySwap]', 'key = V'];

      expect(carry(['[KeySwap]', 'key = 1', 'key = 2'], fresh), fresh);
    });

    test('a section split in two is read as one', () {
      expect(
        carry(
          [
            '[Constants]',
            r'global persist $a = 1',
            '[Present]',
            '[Constants]',
            r'global persist $b = 1',
          ],
          ['[Constants]', r'global persist $b = 0', r'global persist $a = 0'],
        ),
        ['[Constants]', r'global persist $b = 1', r'global persist $a = 1'],
      );
    });

    test('case and spacing do not matter, line ends and indents survive', () {
      expect(
        carry(
          ['[CONSTANTS]\r', '  GLOBAL  PERSIST  \$Swap=3\r', '[keyswap]\r', 'KEY=1\r'],
          ['[Constants]\r', '\tglobal persist \$swap = 0\r', '[KeySwap]', '  key = V'],
        ),
        ['[Constants]\r', '\tglobal persist \$swap = 3\r', '[KeySwap]', '  key = 1'],
      );
    });

    test('blank and commented values are nobody\'s choice', () {
      final fresh = [
        r'global persist $a = 0',
        r'; global persist $b = 0',
        '[KeySwap]',
        'key = V',
      ];

      expect(
        carry([
          r'; global persist $a = 1',
          r'global persist $b = 1',
          '[KeySwap]',
          'key =',
        ], fresh, changes: 0),
        fresh,
      );
    });
  });
}
