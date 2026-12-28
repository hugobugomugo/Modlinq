import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/models/character_info.dart';
import 'package:modlinq/models/keybind_info.dart';
import 'package:modlinq/screens/components/add_mod_tile.dart';
import 'package:modlinq/screens/components/character_strip.dart';
import 'package:modlinq/screens/components/mod_grid.dart';
import 'package:modlinq/screens/components/mod_tile.dart';
import 'package:modlinq/screens/components/mode_toggle_widget.dart';
import 'package:modlinq/screens/components/mods_header.dart';
import 'package:modlinq/screens/components/profile_menu.dart';
import 'package:modlinq/services/mod_profiles.dart';
import 'package:modlinq/theme/hud_widgets.dart';
import 'package:modlinq/utils/state_providers.dart';

import 'support/hud_screen.dart';

ModInfo _mod(int i, {bool active = false}) => ModInfo(
  id: 'mod$i',
  name:
      '[Author]A mod with quite a long name that needs more than two lines $i',
  characterId: 'ellen',
  isActive: active,
  isFavorite: i.isEven,
  keybinds: [
    KeybindInfo(section: 'KeyOne', keys: const {'key': 'A'}),
  ],
  notes: const ['readme.txt'],
);

final _characters = [
  CharacterInfo(id: 'favorites', name: 'Favorites'),
  CharacterInfo(id: 'all', name: 'All'),
  for (var i = 0; i < 40; i++)
    CharacterInfo(id: 'hero$i', name: 'Hero with a long name $i'),
  CharacterInfo(id: 'ellen', name: 'Ellen'),
];

Widget _tile(
  ModInfo mod, {
  VoidCallback? onToggle,
  VoidCallback? onFavorite,
  ValueChanged<Offset>? onMenu,
}) => ModTile(
  mod: mod,
  group: 'A character with a long name',
  marketplaceId: mod.isFavorite ? 581204 : null,
  onToggle: onToggle ?? () {},
  onFavorite: onFavorite ?? () {},
  onMenu: onMenu ?? (_) {},
);

/// The mods screen from its parts, for a game that has every button.
Widget _screen() => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    ModsHeader(
      active: 37,
      total: 302,
      actions: [
        ProfileMenuButton(
          profiles: ModProfiles(
            current: 'A profile with a name that is longer than the button',
            selections: const {
              'A profile with a name that is longer than the button': [],
            },
          ),
          onChoice: (_) {},
        ),
        FilledButton(onPressed: () {}, child: const Text('Add mods')),
        HudToggleButton(label: 'Re-enable all', on: true, onPressed: () {}),
        OutlinedButton(onPressed: () {}, child: const Text('Refresh')),
        HudToggleButton(label: 'Auto F10 off', on: false, onPressed: () {}),
        OutlinedButton(onPressed: () {}, child: const Text('Reload F10')),
        ModeToggleWidget(
          activationMode: ActivationMode.single,
          onModeChanged: (_) {},
        ),
      ],
    ),
    CharacterStrip(
      characters: _characters,
      selectedIndex: 2,
      onSelected: (_) {},
      onAssign: (_, _) {},
    ),
    Expanded(
      child: ModGrid(
        count: 91,
        tileBuilder: (_, i) => i == 90
            ? AddModTile(dropping: false, onPressed: () {})
            : _tile(_mod(i, active: i % 3 == 0)),
      ),
    ),
  ],
);

void main() {
  setUpAll(loadHudFonts);

  // The sidebar takes 182 of the window.
  for (final size in const [Size(818, 666), Size(618, 466), Size(1218, 866)]) {
    for (final brightness in Brightness.values) {
      testWidgets('fits a window of $size, ${brightness.name}', (tester) async {
        await pumpHud(tester, _screen(), size: size, brightness: brightness);

        expect(tester.takeException(), isNull);
        expect(find.text('37/302 on'), findsOneWidget);
        final window = Offset.zero & size;
        for (final label in const ['Add mods', 'Reload F10', 'Multi']) {
          final rect = tester.getRect(find.text(label).first);
          expect(window.contains(rect.topLeft), isTrue, reason: label);
          expect(window.contains(rect.bottomRight), isTrue, reason: label);
        }
      });
    }
  }

  testWidgets('a wider window shows more columns, not larger tiles', (
    tester,
  ) async {
    final widths = <double>[];
    for (final width in const [618.0, 818.0, 1218.0, 2400.0]) {
      await pumpHud(tester, _screen(), size: Size(width, 700));
      widths.add(tester.getSize(find.byType(ModTile).first).width);
    }

    for (final width in widths) {
      expect(width, inInclusiveRange(130, 184));
    }
  });

  testWidgets('click, star and right click on a tile do their own thing', (
    tester,
  ) async {
    final done = <String>[];
    await pumpHud(
      tester,
      Center(
        child: SizedBox(
          width: 160,
          height: 200,
          child: _tile(
            _mod(1),
            onToggle: () => done.add('toggle'),
            onFavorite: () => done.add('favorite'),
            onMenu: (_) => done.add('menu'),
          ),
        ),
      ),
    );
    expect(find.text('Off'), findsOneWidget);
    expect(find.text('Local'), findsOneWidget);

    await tester.tap(find.textContaining('[Author]'));
    await tester.tap(find.byTooltip('Add to favorites'));
    await tester.tap(
      find.textContaining('[Author]'),
      buttons: kSecondaryMouseButton,
    );
    expect(done, ['toggle', 'favorite', 'menu']);
  });

  testWidgets('a tile works from the keyboard', (tester) async {
    final done = <String>[];
    await pumpHud(
      tester,
      Center(
        child: SizedBox(
          width: 160,
          height: 200,
          child: _tile(
            _mod(2, active: true),
            onToggle: () => done.add('toggle'),
            onMenu: (_) => done.add('menu'),
          ),
        ),
      ),
    );
    expect(find.text('On'), findsOneWidget);
    expect(find.text('GB 581204'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    expect(done, ['toggle', 'menu']);
  });

  testWidgets('a tile held down can be dropped on a character', (tester) async {
    final assigned = <String>[];
    await pumpHud(
      tester,
      Column(
        children: [
          CharacterStrip(
            characters: _characters,
            selectedIndex: 1,
            query: 'e',
            onSelected: (_) {},
            onAssign: (mod, to) => assigned.add('${mod.id} to ${to.id}'),
          ),
          SizedBox(width: 160, height: 200, child: _tile(_mod(3))),
        ],
      ),
    );

    for (final name in const ['Hero with a long name 0', 'Favorites']) {
      final held = await tester.startGesture(
        tester.getCenter(find.textContaining('[Author]')),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await held.moveTo(tester.getCenter(find.bySemanticsLabel(name)));
      await tester.pump();
      if (name != 'Favorites') expect(find.text(name), findsOneWidget);
      await held.up();
      await tester.pumpAndSettle();
    }
    expect(assigned, ['mod3 to hero0']);
  });

  testWidgets('the strip shows what the search matches and picks by place', (
    tester,
  ) async {
    final picked = <int>[];
    await pumpHud(
      tester,
      CharacterStrip(
        characters: _characters,
        selectedIndex: 1,
        query: ' ELLEN',
        onSelected: picked.add,
        onAssign: (_, _) {},
      ),
    );

    expect(find.byType(OutlinedButton), findsOneWidget);
    await tester.tap(find.byType(OutlinedButton));
    expect(picked, [_characters.length - 1]);

    await pumpHud(
      tester,
      CharacterStrip(
        characters: _characters,
        selectedIndex: 1,
        query: 'nobody',
        onSelected: picked.add,
        onAssign: (_, _) {},
      ),
    );
    expect(find.text('No characters found'), findsOneWidget);
  });
}
