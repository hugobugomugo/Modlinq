import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:modlinq/screens/components/marketplace_tile.dart';
import 'package:modlinq/screens/marketplace_screen.dart';
import 'package:modlinq/services/gamebanana_client.dart';

import 'support/hud_screen.dart';
import 'support/mods_screen_rig.dart';

/// A GameBanana with 600 mods. Number n was uploaded n and a half days ago,
/// older ones have more likes, and every tenth has the most downloads.
class _GameBanana {
  static const int total = 600;
  final List<Uri> asked = [];

  /// Holds back the answers of one sort order until it completes.
  final Map<String, Completer<void>> hold = {};

  late final GameBananaClient client = GameBananaClient(
    client: MockClient((request) async {
      asked.add(request.url);
      final query = request.url.queryParameters;
      await hold[query['_sSort']]?.future;
      return http.Response(jsonEncode(_answer(request.url.path, query)), 200);
    }),
  );

  Object _answer(String path, Map<String, String> query) {
    if (path.endsWith('/Mod/Multi')) {
      return [
        for (final id in query['_csvRowIds']!.split(',').map(int.parse))
          {'_idRow': id, '_nDownloadCount': id % 10 == 0 ? 1000 - id : 0},
      ];
    }
    if (!path.endsWith('/Mod/Index')) return {'_aModRootCategories': <Object>[]};
    final page = int.parse(query['_nPage']!);
    final ids = [for (var id = 1; id <= total; id++) id];
    final sorted = query['_sSort'] == GameBananaClient.sortMostLiked
        ? ids.reversed
        : ids;
    return {
      '_aMetadata': {'_nRecordCount': total, '_nPerpage': 50},
      '_aRecords': [
        for (final id in sorted.skip((page - 1) * 50).take(50))
          {
            '_idRow': id,
            '_sModelName': 'Mod',
            '_sName': 'Mod $id',
            '_bHasFiles': true,
            '_nLikeCount': id,
            '_tsDateAdded': _daysAgo(id),
            '_tsDateModified': _daysAgo(0),
          },
      ],
    };
  }

  static int _daysAgo(int days) =>
      DateTime.now()
          .subtract(Duration(days: days, hours: 12))
          .millisecondsSinceEpoch ~/
      1000;
}

void main() {
  final since = DateTime.now().subtract(const Duration(days: 121));

  test('a span is loaded whole and sorted by likes', () async {
    final bank = _GameBanana();
    final page = await bank.client.uploadedSince(
      since,
      gameId: 1,
      sort: GameBananaClient.sortMostLiked,
    );

    expect([for (final mod in page.mods) mod.id], [for (var id = 120; id > 0; id--) id]);
    expect(page.hasMore, isFalse);
    expect(bank.asked, hasLength(8), reason: 'stops at the first older mod');
  });

  test('a span is sorted by downloads, which the list does not carry', () async {
    final bank = _GameBanana();
    final page = await bank.client.uploadedSince(
      since,
      gameId: 1,
      sort: GameBananaClient.sortMostDownloaded,
    );

    expect(page.mods, hasLength(120));
    expect([for (final mod in page.mods.take(3)) mod.id], [10, 20, 30]);
  });

  test('a span that covers everything ends with the last page', () async {
    final page = await _GameBanana().client.uploadedSince(
      DateTime(2000),
      gameId: 1,
      sort: GameBananaClient.sortMostLiked,
    );
    expect(page.mods, hasLength(_GameBanana.total));
  });

  group('the marketplace', () {
    List<int> shown(WidgetTester tester) => [
      for (final tile in tester.widgetList<MarketplaceTile>(find.byType(MarketplaceTile)))
        tile.mod.id,
    ];

    Future<void> pick(WidgetTester tester, String count, String unit) async {
      await tester.tap(find.textContaining(RegExp('^(Any age|Last .*)\$')));
      await settleHud(tester);
      await tester.enterText(find.byType(TextField).last, count);
      await tester.tap(find.text(unit));
      await tester.pump();
      await tester.tap(find.text('Show'));
    }

    Future<void> sortByLikes(WidgetTester tester) async {
      await tester.tap(find.textContaining('Sort:'));
      await settleHud(tester);
      await tester.tap(find.text('Most liked').last);
    }

    Future<_GameBanana> open(WidgetTester tester) async {
      final rig = await ModsScreenRig.create(tester);
      final bank = _GameBanana();
      await pumpHud(
        tester,
        MarketplaceScreen(client: bank.client),
        size: const Size(1400, 900),
        container: rig.container,
      );
      return bank;
    }

    testWidgets('shows only mods of the chosen age, in every order', (tester) async {
      await open(tester);
      expect(find.text('600 mods'), findsOneWidget);

      await pick(tester, '5', 'Days');
      await settleHud(tester);
      expect(shown(tester), [1, 2, 3, 4]);
      expect(find.text('Last 5 days'), findsOneWidget);
      expect(find.text('600 mods'), findsNothing);

      await sortByLikes(tester);
      await settleHud(tester);
      expect(shown(tester), [4, 3, 2, 1]);

      await tester.tap(find.text('Last 5 days'));
      await settleHud(tester);
      await tester.tap(find.text('Any age'));
      await settleHud(tester);
      expect(shown(tester).first, 600);
      expect(find.text('600 mods'), findsOneWidget);
    });

    testWidgets('a long span keeps the order of GameBanana', (tester) async {
      final bank = await open(tester);
      await sortByLikes(tester);
      await settleHud(tester);
      bank.asked.clear();

      await pick(tester, '250', 'Days');
      await settleHud(tester);
      expect(shown(tester).first, 249);
      expect(
        bank.asked.map((uri) => uri.queryParameters['_sSort']).nonNulls.toSet(),
        {GameBananaClient.sortMostLiked},
      );
    });

    testWidgets('does not take a number it cannot use', (tester) async {
      await open(tester);
      await pick(tester, '0', 'Years');
      await settleHud(tester);
      expect(find.text('Type a number from 1 to 999'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await settleHud(tester);
      expect(find.text('Any age'), findsOneWidget);
    });

    testWidgets('a slow answer does not replace a newer one', (tester) async {
      final bank = await open(tester);
      await sortByLikes(tester);
      await settleHud(tester);
      final slow = bank.hold[GameBananaClient.sortUploaded] = Completer<void>();
      await pick(tester, '5', 'Days');
      await settleHud(tester);
      expect(find.text('Loading mods'), findsOneWidget);

      await tester.tap(find.text('Last 5 days'));
      await settleHud(tester);
      await tester.tap(find.text('Any age'));
      await settleHud(tester);
      expect(shown(tester).first, 600);

      slow.complete();
      await settleHud(tester);
      expect(shown(tester).first, 600);
    });
  });
}
