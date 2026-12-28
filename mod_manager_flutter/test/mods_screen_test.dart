import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/theme/hud_widgets.dart';
import 'package:modlinq/utils/mod_filter.dart';
import 'package:modlinq/utils/state_providers.dart';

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
}
