import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/models/keybind_info.dart';
import 'package:modlinq/screens/components/mod_dialogs.dart';
import 'package:modlinq/utils/game_roster.dart';
import 'package:modlinq/utils/state_providers.dart';

import 'support/hud_screen.dart';

final _zzz = GameRoster.of(GameType.zzz);
final _keybind = KeybindInfo(
  section: 'KeySwap',
  keys: {'key': 'VK_F1', r'$swapvar': '0,1,2'},
);

/// Every dialog a mod can open, at its fullest.
final _dialogs = <String, Widget>{
  'busy': const BusyDialog(title: 'Importing 3 mods', text: 'Wait a moment'),
  'unsupported': UnsupportedFilesDialog(
    names: [for (var i = 0; i < 40; i++) 'file number $i.txt'],
    formats: '.zip, .7z, .rar',
  ),
  'add': const AddModsDialog(),
  'imported': ImportedDialog(
    count: 9,
    autoTags: {for (var i = 0; i < 9; i++) 'Mod $i': 'ellen'},
    roster: _zzz,
  ),
  'hide': const HideModDialog(modName: 'A mod with a rather long name'),
  'rename': const RenameModDialog(modName: 'Old name'),
  'tag': EditTagDialog(title: 'Edit mod', modName: 'Mod', characterId: 'ellen', roster: _zzz),
  'keybinds': KeybindsDialog(
    modName: 'Mod',
    keybinds: [for (var i = 0; i < 30; i++) _keybind],
  ),
  'edit keybind': EditKeybindDialog(keybind: _keybind),
};

void main() {
  setUpAll(loadHudFonts);

  /// Opens [dialog] and keeps what it closes with.
  Future<List<Object?>> open(
    WidgetTester tester,
    Widget dialog, {
    Size size = const Size(1000, 700),
    Brightness brightness = Brightness.dark,
  }) async {
    final results = <Object?>[];
    await pumpHud(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => results.add(
            await showDialog<Object>(context: context, builder: (_) => dialog),
          ),
          child: const Text('open'),
        ),
      ),
      size: size,
      brightness: brightness,
    );
    await tester.tap(find.text('open'));
    await settleHud(tester);
    return results;
  }

  for (final entry in _dialogs.entries) {
    for (final brightness in Brightness.values) {
      testWidgets('${entry.key} fits a small window, ${brightness.name}', (
        tester,
      ) async {
        final _ = await open(
          tester,
          entry.value,
          size: const Size(800, 500),
          brightness: brightness,
        );
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(find.textContaining('mods.'), findsNothing);
      });
    }
  }

  testWidgets('a question is only answered by its action', (tester) async {
    final answers = <bool>[];
    await pumpHud(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => answers.add(
            await askUser(
              context,
              title: 'Delete mod',
              text: 'Sure?',
              cancel: 'Cancel',
              action: 'Delete',
              danger: true,
            ),
          ),
          child: const Text('open'),
        ),
      ),
    );

    for (final button in ['Cancel', 'Delete']) {
      await tester.tap(find.text('open'));
      await settleHud(tester);
      await tester.tap(find.text(button));
      await settleHud(tester);
    }
    expect(answers, [false, true]);
  });

  testWidgets('a new name comes back without outer spaces', (tester) async {
    final results = await open(tester, _dialogs['rename']!);
    await tester.enterText(find.byType(TextField), '  New name ');
    await tester.tap(find.text('Rename'));
    await settleHud(tester);
    expect(results, ['New name']);
  });

  testWidgets('saving a tag twice closes only the dialog', (tester) async {
    final results = await open(tester, _dialogs['tag']!);
    await tester.tap(find.text('Save'));
    await tester.tap(find.text('Save'), warnIfMissed: false);
    await settleHud(tester);
    expect(results, ['ellen']);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('a keybind can be picked and edited', (tester) async {
    final picked = await open(
      tester,
      KeybindsDialog(modName: 'Mod', keybinds: [_keybind]),
    );
    await tester.tap(find.text('VK_F1'));
    await settleHud(tester);
    expect(picked, [_keybind]);

    final edited = await open(tester, _dialogs['edit keybind']!);
    await tester.enterText(find.byType(TextField).first, ' VK_F2 ');
    await tester.enterText(find.byType(TextField).last, '  ');
    await tester.tap(find.text('Save'));
    await settleHud(tester);
    expect(edited, [
      {'key': 'VK_F2'},
    ]);
  });
}
