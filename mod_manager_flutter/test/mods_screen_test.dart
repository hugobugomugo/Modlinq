import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/screens/components/bulk_bar.dart';
import 'package:modlinq/screens/components/mod_dialogs.dart';
import 'package:modlinq/services/mod_profiles.dart';
import 'package:modlinq/theme/hud_widgets.dart';
import 'package:modlinq/utils/mod_filter.dart';
import 'package:modlinq/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/hud_screen.dart';
import 'support/mods_screen_rig.dart';

/// The mods screen as the user has it: clicks and keys on real libraries in a
/// temp folder.
void main() {
  setUpAll(loadHudFonts);

  Finder chip(ModFilter filter) =>
      find.byKey(ValueKey('filter-${filter.name}'));

  String chipText(WidgetTester tester, ModFilter filter) => [
    for (final text in tester.widgetList<Text>(
      find.descendant(of: chip(filter), matching: find.byType(Text)),
    ))
      text.data,
  ].join(' ');

  group('search and filters', () {
    for (final (game, ellen, other) in const [
      (GameType.zzz, 'ellen', 'miyabi'),
      (GameType.deadlock, 'abrams', 'bebop'),
    ]) {
      testWidgets('narrow the tiles of ${game.key}', (tester) async {
        final rig = await ModsScreenRig.create(tester);
        await rig.addMod('Winter Coat', game: game, character: ellen);
        await rig.addMod('Maid Outfit', game: game, character: ellen);
        await rig.addMod('Summer Coat', game: game, character: other);
        await rig.addMod('Loose', game: game);
        await rig.open();
        if (game != GameType.zzz) await rig.switchTo(game);
        expect(rig.shown, hasLength(4));
        expect(chipText(tester, ModFilter.all), 'All 4');

        await tester.enterText(find.byType(TextField), 'coat');
        await rig.settle();
        expect(rig.shown.toSet(), {'Winter Coat', 'Summer Coat'});
        expect(chipText(tester, ModFilter.all), 'All 2');
        expect(chipText(tester, ModFilter.unassigned), 'Unassigned 0');
        expect(find.byType(OutlinedButton), findsWidgets);

        await rig.press(LogicalKeyboardKey.escape);
        expect(rig.shown, hasLength(4));
        await rig.tap(chip(ModFilter.unassigned));
        expect(rig.shown, ['Loose']);

        await tester.enterText(find.byType(TextField), 'coat');
        await rig.settle();
        expect(rig.shown, isEmpty);
        final notice = tester.widget<HudNotice>(find.byType(HudNotice));
        expect(notice.text, 'Search: "coat"\nFilter: Unassigned');
        await rig.tapText('Show all mods');
        expect(rig.shown, hasLength(4));
        expect(find.text('coat'), findsNothing);
      });
    }

    testWidgets('stay for a visit to another tab and go with the game', (
      tester,
    ) async {
      final rig = await ModsScreenRig.create(tester);
      await rig.addMod('Winter Coat', character: 'ellen', on: true);
      await rig.addMod('Maid Outfit', character: 'ellen');
      await rig.addMod('Hook', game: GameType.deadlock);
      await rig.open();
      expect(find.text('1/2 on'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'ellen');
      await rig.tap(chip(ModFilter.off));
      expect(rig.shown, ['Maid Outfit']);

      await rig.open();
      expect(find.text('ellen'), findsOneWidget);
      expect(rig.shown, ['Maid Outfit']);

      await rig.switchTo(GameType.deadlock);
      expect(find.text('ellen'), findsNothing);
      expect(rig.shown, ['Hook']);
    });

    testWidgets('the search takes text from the clipboard', (tester) async {
      final rig = await ModsScreenRig.create(tester);
      await rig.addMod('Winter Coat');
      await rig.addMod('Maid Outfit');
      await rig.open();
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => switch (call.method) {
          'Clipboard.getData' => {'text': 'maid'},
          'Clipboard.hasStrings' => {'value': true},
          _ => null,
        },
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await rig.press(
        LogicalKeyboardKey.keyF,
        holding: LogicalKeyboardKey.controlLeft,
      );
      await rig.press(
        LogicalKeyboardKey.keyV,
        holding: LogicalKeyboardKey.controlLeft,
      );
      expect(find.text('maid'), findsOneWidget);
      expect(rig.shown, ['Maid Outfit']);
    });

    testWidgets('the picked character stays when others get in front of it', (
      tester,
    ) async {
      final rig = await ModsScreenRig.create(tester);
      const game = GameType.deadlock;
      await rig.addMod('Hook', game: game, character: 'bebop');
      await rig.addMod('Bomb', game: game, character: 'bebop');
      await rig.addMod('Book', game: game, character: 'abrams');
      await rig.open();
      await rig.switchTo(game);
      await rig.tap(find.bySemanticsLabel('Bebop'));
      expect(rig.shown.toSet(), {'Hook', 'Bomb'});

      await rig.tap(
        find.descendant(
          of: rig.tile('Hook'),
          matching: find.byIcon(Icons.star_border_sharp),
        ),
      );
      expect(find.bySemanticsLabel('Favorites'), findsWidgets);
      expect(rig.shown.toSet(), {'Hook', 'Bomb'});
    });
  });

  group('selection', () {
    Finder tickBox(String name) => find.bySemanticsLabel('Select $name');
    Finder button(BulkAction action) =>
        find.byKey(ValueKey('bulk-${action.name}'));

    Future<ModsScreenRig> openWith(
      WidgetTester tester,
      Map<String, String?> mods, {
      ActivationMode mode = ActivationMode.multi,
    }) async {
      final rig = await ModsScreenRig.create(tester);
      for (final MapEntry(key: name, value: character) in mods.entries) {
        await rig.addMod(name, character: character);
      }
      rig.container.read(activationModeProvider.notifier).setValue(mode);
      await rig.open();
      return rig;
    }

    Map<String, String?> letters(int count) => {
      for (final name in const [
        'Alpha',
        'Bravo',
        'Charlie',
        'Delta',
        'Echo',
        'Foxtrot',
        'Golf',
        'Hotel',
        'India',
        'Juliett',
        'Kilo',
      ].take(count))
        name: null,
    };

    testWidgets('grows by box, Ctrl, Shift and Ctrl+A and ends with Esc', (
      tester,
    ) async {
      final rig = await openWith(tester, letters(6));
      final names = rig.shown;
      expect(find.byType(BulkBar), findsNothing);

      await rig.tap(tickBox(names[0]));
      expect(find.text('1 selected'), findsOneWidget);
      await rig.tapWith(LogicalKeyboardKey.controlLeft, rig.tile(names[1]));
      expect(find.text('2 selected'), findsOneWidget);
      await rig.tapWith(LogicalKeyboardKey.shiftLeft, rig.tile(names[4]));
      expect(find.text('5 selected'), findsOneWidget);
      await rig.tapWith(LogicalKeyboardKey.controlLeft, rig.tile(names[3]));
      expect(find.text('4 selected'), findsOneWidget);
      expect(rig.linked, isEmpty);

      const ctrl = LogicalKeyboardKey.controlLeft;
      await rig.press(LogicalKeyboardKey.keyF, holding: ctrl);
      await rig.press(LogicalKeyboardKey.keyA, holding: ctrl);
      expect(find.text('4 selected'), findsOneWidget);
      FocusManager.instance.primaryFocus?.unfocus();
      await rig.press(LogicalKeyboardKey.keyA, holding: ctrl);
      expect(find.text('6 selected'), findsOneWidget);

      await tester.enterText(find.byType(TextField), names[2]);
      await rig.settle();
      expect(find.text('6 selected, 5 not shown'), findsOneWidget);
      await rig.press(LogicalKeyboardKey.escape);
      expect(find.byType(BulkBar), findsNothing);
      expect(rig.shown, [names[2]]);
      await rig.press(LogicalKeyboardKey.escape);
      expect(rig.shown, names);
    });

    testWidgets('a plain click still switches the mod', (tester) async {
      final rig = await openWith(tester, letters(2));
      await rig.tap(rig.tile('Alpha'));
      expect(rig.linked, {'Alpha'});
      expect(find.byType(BulkBar), findsNothing);
    });

    testWidgets('switches all ticked mods on and off', (tester) async {
      final rig = await openWith(tester, letters(3));
      await rig.tap(tickBox('Alpha'));
      await rig.tap(tickBox('Charlie'));
      await rig.tap(button(BulkAction.enable));
      expect(rig.linked, {'Alpha', 'Charlie'});
      await rig.sees('2/3 on');
      expect(
        find.text('2 mods on\nPress F10 in the game to reload'),
        findsOneWidget,
      );
      expect(find.text('2 selected'), findsOneWidget);

      await rig.closeMessages();
      await rig.tap(button(BulkAction.disable));
      expect(rig.linked, isEmpty);
      await rig.tapText('Clear');
      expect(find.byType(BulkBar), findsNothing);
    });

    testWidgets('names the characters single mode has no room for', (
      tester,
    ) async {
      final rig = await openWith(tester, {
        'Winter Coat': 'ellen',
        'Maid Outfit': 'ellen',
      }, mode: ActivationMode.single);
      await rig.tap(tickBox('Winter Coat'));
      await rig.tap(tickBox('Maid Outfit'));
      await rig.tap(button(BulkAction.enable));
      expect(rig.linked, isEmpty);
      expect(
        find.textContaining(
          RegExp('one mod:\nEllen.*: (Winter Coat|Maid Outfit) and '),
        ),
        findsOneWidget,
      );
    });

    testWidgets('names the mods that failed and why', (tester) async {
      final rig = await openWith(tester, letters(8));
      await rig.press(
        LogicalKeyboardKey.keyA,
        holding: LogicalKeyboardKey.controlLeft,
      );
      final names = rig.shown;
      for (final name in names.skip(1)) {
        Directory(
          p.join(rig.libraryOf(GameType.zzz), name),
        ).deleteSync(recursive: true);
      }
      await rig.tap(button(BulkAction.enable));
      expect(
        find.textContaining(
          '${names[5]}: Mod is no longer in the library\nand 2 more',
        ),
        findsOneWidget,
      );
      await rig.sees('1 selected');
      expect(rig.linked, {names.first});
    });

    testWidgets('is assigned to one character', (tester) async {
      final rig = await openWith(tester, letters(3));
      await rig.tap(tickBox('Alpha'));
      await rig.tap(tickBox('Bravo'));
      await rig.tap(button(BulkAction.assign));
      final dialog = tester.widget<EditTagDialog>(find.byType(EditTagDialog));
      expect(dialog.modName, '2 mods');
      Navigator.of(tester.element(find.byType(EditTagDialog))).pop('ellen');
      await rig.settle();
      expect(rig.config.modCharacterTags, {'Alpha': 'ellen', 'Bravo': 'ellen'});
      expect(find.textContaining('2 mods assigned to Ellen'), findsOneWidget);
    });

    testWidgets('is only deleted after a yes, with the names in sight', (
      tester,
    ) async {
      final rig = await openWith(tester, letters(11));
      final names = rig.shown;
      for (final name in names.take(10)) {
        await rig.tapWith(LogicalKeyboardKey.controlLeft, rig.tile(name));
      }
      await rig.tap(button(BulkAction.delete));
      expect(find.text('Delete 10 mods?'), findsOneWidget);
      expect(find.textContaining('${names[7]}\nand 2 more'), findsOneWidget);
      await rig.tapText('Cancel');
      expect(rig.inLibrary(), hasLength(11));

      await rig.tap(button(BulkAction.delete));
      await rig.tap(find.widgetWithText(OutlinedButton, 'Delete').last);
      expect(rig.inLibrary(), {names.last});
      await rig.sees('10 mods deleted');
      await rig.shows([names.last]);
      expect(find.byType(BulkBar), findsNothing);
    });

    testWidgets('one mod is called by its name', (tester) async {
      final rig = await openWith(tester, letters(2));
      await rig.tap(tickBox('Alpha'));
      await rig.tap(button(BulkAction.delete));
      expect(find.text('Delete "Alpha"?'), findsOneWidget);
      await rig.tap(find.widgetWithText(OutlinedButton, 'Delete').last);
      await rig.sees('"Alpha" deleted');
      await rig.shows(['Bravo']);
    });

    testWidgets('goes with the game', (tester) async {
      final rig = await openWith(tester, letters(2));
      await rig.addMod('Alpha', game: GameType.deadlock);
      await rig.tap(tickBox('Alpha'));
      await rig.switchTo(GameType.deadlock);
      expect(rig.shown, ['Alpha']);
      expect(find.byType(BulkBar), findsNothing);
    });
  });

  group('one click', () {
    Set<String> inGame(ModsScreenRig rig) => {
      for (final file in Directory(rig.addons).listSync())
        if (file.path.endsWith('_dir.vpk')) File(file.path).readAsStringSync(),
    };

    Future<ModsScreenRig> openDeadlock(WidgetTester tester) async {
      final rig = await ModsScreenRig.create(tester);
      for (final name in const ['Hook', 'Bomb', 'Book']) {
        await rig.addMod(name, game: GameType.deadlock);
      }
      rig.container
          .read(activationModeProvider.notifier)
          .setValue(ActivationMode.multi);
      await rig.open();
      await rig.switchTo(GameType.deadlock);
      await rig.tap(rig.tile('Hook'));
      await rig.tap(rig.tile('Book'));
      await rig.sees('2/3 on');
      expect(inGame(rig), {'; Hook', '; Book'});
      return rig;
    }

    testWidgets('takes all mods out of the game and puts them back', (
      tester,
    ) async {
      final rig = await openDeadlock(tester);
      await rig.tapText('Disable all');
      await rig.sees('0/3 on');
      expect(inGame(rig), isEmpty);

      await rig.switchTo(GameType.zzz);
      expect(find.text('Disable all'), findsOneWidget);
      await rig.switchTo(GameType.deadlock);
      await rig.tapText('Re-enable all');
      await rig.sees('2/3 on');
      expect(inGame(rig), {'; Hook', '; Book'});
      expect(find.text('Disable all'), findsOneWidget);
    });

    testWidgets('does not delete a mod that the game holds', (tester) async {
      final rig = await openDeadlock(tester);
      Process.runSync('chmod', ['555', rig.addons]);
      addTearDown(() => Process.runSync('chmod', ['755', rig.addons]));
      await tester.tap(rig.tile('Hook'), buttons: kSecondaryButton);
      await rig.settle();
      await rig.tapText('Delete');
      await rig.tap(find.widgetWithText(OutlinedButton, 'Delete').last);
      await rig.sees('Hook: ');
      expect(rig.inLibrary(GameType.deadlock), {'Hook', 'Bomb', 'Book'});
    }, skip: Platform.isWindows);

    testWidgets('switches the profile and names what is missing or too much', (
      tester,
    ) async {
      final rig = await ModsScreenRig.create(tester);
      await rig.addMod('Winter Coat', character: 'ellen');
      await rig.addMod('Maid Outfit', character: 'ellen');
      await tester.runAsync(
        () => rig.config.setModProfilesOf(
          'zzz',
          ModProfiles(
            current: 'Default',
            selections: const {
              'Default': [],
              'Raid': ['Winter Coat', 'Gone'],
              'Both': ['Winter Coat', 'Maid Outfit'],
            },
          ).toJson(),
        ),
      );
      await rig.open();
      await rig.tapText('Profile: Default');
      await rig.tapText('Raid');
      await rig.sees('No longer in the library: Gone');
      await rig.sees('1/2 on');
      expect(rig.linked, {'Winter Coat'});

      await rig.closeMessages();
      await rig.tapText('Profile: Raid');
      await rig.tapText('Both');
      await rig.sees('In single mode a character has room for one mod');
      expect(find.text('Profile: Raid'), findsOneWidget);
      expect(rig.linked, {'Winter Coat'});
    });
  });
}
