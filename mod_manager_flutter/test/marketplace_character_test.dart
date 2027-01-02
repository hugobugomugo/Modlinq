import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:modlinq/games/game_registry.dart';
import 'package:modlinq/models/game_type.dart';
import 'package:modlinq/screens/components/marketplace_tile.dart';
import 'package:modlinq/screens/marketplace_screen.dart';
import 'package:modlinq/services/gamebanana_client.dart';

import 'support/hud_screen.dart';
import 'support/mods_screen_rig.dart';

const _ellen = 30343;
const _jane = 36720;
const _skins = 30305;

/// The mods of a small GameBanana: id, category and name.
const _mods = [
  (1, _ellen, 'Megalodon Maid Ellen'),
  (2, _ellen, 'Ellen Maid Outfit'),
  (3, _ellen, 'Ellen Summer Outfit'),
  (4, _jane, 'Jane Maid Outfit'),
  (5, _skins, 'Loading screen with Ellen'),
  (6, _ellen, 'Shark Maid'),
];

class _GameBanana {
  final List<Uri> asked = [];
  bool charactersFail = false;

  late final GameBananaClient client = GameBananaClient(
    client: MockClient((request) async {
      asked.add(request.url);
      final path = request.url.path;
      if (charactersFail && path.endsWith('/Mod/Categories')) {
        return http.Response('down', 503);
      }
      return http.Response(jsonEncode(_answer(path, request.url.queryParameters)), 200);
    }),
  );

  Object _answer(String path, Map<String, String> query) {
    if (path.endsWith('/Mod/Categories')) {
      return [
        {'_idRow': 1, '_sName': 'Belle', '_nItemCount': 9},
        {'_idRow': _ellen, '_sName': 'Ellen Joe', '_nItemCount': 3},
        {'_idRow': _jane, '_sName': 'Jane Doe', '_nItemCount': 1},
      ];
    }
    if (path.endsWith('/ProfilePage')) {
      return {
        '_aModRootCategories': [
          {'_idRow': _skins, '_sName': 'Character Skins'},
        ],
      };
    }
    final category = int.tryParse(query['_aFilters[Generic_Category]'] ?? '');
    final word = query['_aFilters[Generic_Name]']?.replaceFirst('contains,', '');
    final found = [
      for (final mod in _mods)
        if (category == null || category == _skins || mod.$2 == category)
          if (word == null || mod.$3.toLowerCase().contains(word)) mod,
    ];
    return {
      '_aMetadata': {'_nRecordCount': found.length, '_nPerpage': 50},
      '_aRecords': [
        for (final (id, _, name) in found)
          {
            '_idRow': id,
            '_sModelName': 'Mod',
            '_sName': name,
            '_bHasFiles': true,
            '_aRootCategory': {'_sName': 'Character Skins'},
          },
      ],
    };
  }

  Iterable<Map<String, String>> get lists => asked
      .where((uri) => uri.path.endsWith('/Mod/Index'))
      .map((uri) => uri.queryParameters);
}

void main() {
  test('every game says where its characters are', () {
    final ids = {
      for (final type in GameType.values)
        GameRegistry.of(type).marketplaceCharactersId,
    };
    expect(ids, hasLength(GameType.values.length));
    expect(ids.every((id) => id > 0), isTrue);
  });

  List<int> shown(WidgetTester tester) => [
    for (final tile in tester.widgetList<MarketplaceTile>(find.byType(MarketplaceTile)))
      tile.mod.id,
  ];

  Future<_GameBanana> open(WidgetTester tester) async {
    final rig = await ModsScreenRig.create(tester);
    final bank = _GameBanana();
    await pumpHud(
      tester,
      MarketplaceScreen(client: bank.client),
      size: const Size(1400, 900),
      container: rig.container,
    );
    expect(shown(tester), [1, 2, 3, 4, 5, 6]);
    return bank;
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await settleHud(tester);
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField).first, text);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settleHud(tester);
  }

  testWidgets('shows the mods of one character until any is picked', (tester) async {
    final bank = await open(tester);

    await tap(tester, find.text('Any character'));
    expect(find.text('Jane Doe'), findsOneWidget);
    await tap(tester, find.text('Ellen Joe'));
    expect(shown(tester), [1, 2, 3, 6]);
    expect(find.text('4 mods'), findsOneWidget);

    await tap(tester, find.text('Ellen Joe'));
    await tap(tester, find.text('Any character'));
    expect(shown(tester), [1, 2, 3, 4, 5, 6]);
    expect(
      bank.asked.where((uri) => uri.path.endsWith('/Mod/Categories')),
      hasLength(1),
      reason: 'the list is asked for once',
    );
  });

  testWidgets('a typed name narrows the list and Enter takes the first', (tester) async {
    await open(tester);
    await tap(tester, find.text('Any character'));

    await tester.enterText(find.byType(TextField).last, 'xyz');
    await settleHud(tester);
    expect(find.text('Nobody by that name'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'ell');
    await settleHud(tester);
    expect(find.text('Belle'), findsOneWidget);
    expect(find.text('Jane Doe'), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleHud(tester);
    expect(shown(tester), [1, 2, 3, 6], reason: 'Ellen before Belle');
  });

  testWidgets('a search stays inside the character, words in any order', (tester) async {
    final bank = await open(tester);
    await tap(tester, find.text('Any character'));
    await tap(tester, find.text('Ellen Joe'));

    await search(tester, 'outfit, Maid');
    expect(shown(tester), [2]);
    expect(bank.lists.last['_aFilters[Generic_Name]'], 'contains,outfit');
    expect(bank.asked.where((uri) => uri.path.contains('Search')), isEmpty);

    await search(tester, 'maid ellen');
    expect(shown(tester), [1, 2, 6], reason: 'the last one does not name Ellen');
    expect(find.text('3 mods'), findsOneWidget);
  });

  testWidgets('a category takes the place of the character', (tester) async {
    final bank = await open(tester);
    await tap(tester, find.text('Any character'));
    await tap(tester, find.text('Ellen Joe'));

    await tap(tester, find.text('Filter'));
    await tap(tester, find.text('Character Skins').last);
    expect(find.text('Any character'), findsOneWidget);
    expect(bank.lists.last['_aFilters[Generic_Category]'], '$_skins');
    expect(shown(tester), [1, 2, 3, 4, 5, 6]);
  });

  testWidgets('says so when the characters do not load, and tries again', (tester) async {
    final bank = await open(tester);
    bank.charactersFail = true;
    await tap(tester, find.text('Any character'));
    await settleHud(tester);
    expect(find.text('GameBanana did not answer'), findsOneWidget);
    await tap(tester, find.text('Cancel'));

    bank.charactersFail = false;
    await tap(tester, find.text('Any character'));
    expect(find.text('Ellen Joe'), findsOneWidget);
  });
}
