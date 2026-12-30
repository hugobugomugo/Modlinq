import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/games/game_icon_store.dart';
import 'package:modlinq/models/update_info.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:modlinq/packs/packs_provider.dart';
import 'package:modlinq/screens/components/app_sidebar.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/update_service.dart';
import 'package:modlinq/theme/hud_widgets.dart';
import 'package:modlinq/utils/state_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/hud_screen.dart';

class _FakePacks extends PacksNotifier {
  @override
  PacksState build() => const PacksState(
    ready: true,
    statuses: {
      'zzz': PackStatus(PackState.ok),
      'ww': PackStatus(PackState.missing),
      'nte': PackStatus(PackState.ok),
      'sp': PackStatus(PackState.damaged, 'loader.dll'),
    },
    jobs: {'ww': PackJob(running: true, progress: 0.62)},
  );
}

void main() {
  late Directory tmp;
  late ConfigService config;

  setUpAll(loadHudFonts);
  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('sidebar_');
    SharedPreferences.setMockInitialValues({
      'installed_games': ['zzz', 'ww', 'nte', 'sp'],
    });
    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<ProviderContainer> show(WidgetTester tester, {Size? size}) async {
    await pumpHud(
      tester,
      const Row(children: [AppSidebar(), Spacer()]),
      size: size ?? const Size(1000, 700),
      overrides: [
        configServiceProvider.overrideWith((ref) async => config),
        packsProvider.overrideWith(_FakePacks.new),
        gameIconStoreProvider.overrideWithValue(GameIconStore(tmp.path)),
      ],
    );
    return ProviderScope.containerOf(tester.element(find.byType(AppSidebar)));
  }

  Finder game(String key) => find.byKey(ValueKey('sidebar-game-$key'));

  Finder inGame(String key, Finder matching) =>
      find.descendant(of: game(key), matching: matching);

  testWidgets('lists installed games with code, name and state', (
    tester,
  ) async {
    final _ = await show(tester);

    expect(inGame('zzz', find.text('ZZZ')), findsOneWidget);
    expect(inGame('zzz', find.text('Zenless')), findsOneWidget);
    expect(inGame('ww', find.text('62%')), findsOneWidget);
    expect(inGame('sp', find.byIcon(Icons.warning_sharp)), findsOneWidget);
    expect(game('deadlock'), findsNothing);

    // The longest name still has room beside a percent.
    final name = tester.renderObject<RenderBox>(
      inGame('sp', find.text('Silver Palace')),
    );
    expect(
      name.size.width,
      greaterThanOrEqualTo(name.getMaxIntrinsicWidth(20)),
    );
  });

  testWidgets('favorites and categories get their own headings', (
    tester,
  ) async {
    await config.setGameFavorites(['nte']);
    await config.setGameCategory('zzz', 'Gacha');
    final _ = await show(tester);

    double top(Finder finder) => tester.getTopLeft(finder).dy;
    expect(top(find.text('Favorites')), lessThan(top(game('nte'))));
    expect(top(game('nte')), lessThan(top(find.text('Gacha'))));
    expect(top(find.text('Gacha')), lessThan(top(game('zzz'))));
    expect(top(game('zzz')), lessThan(top(find.text('Games'))));
    expect(top(find.text('Games')), lessThan(top(game('ww'))));
  });

  testWidgets('a page entry opens its page', (tester) async {
    final container = await show(tester);

    await tester.tap(find.text('Settings'));
    await tester.pump();

    expect(container.read(tabIndexProvider), 2);
    final entry = tester.widget<HudNavEntry>(
      find.widgetWithText(HudNavEntry, 'Settings'),
    );
    expect(entry.selected, isTrue);
  });

  testWidgets('Tab walks through games and pages', (tester) async {
    final container = await show(tester);

    // Four games, "Add game", Mods, then Marketplace.
    for (var i = 0; i < 7; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(container.read(tabIndexProvider), 1);
  });

  testWidgets('collapsed it keeps the codes and drops the names', (
    tester,
  ) async {
    final container = await show(tester, size: const Size(800, 500));

    await tester.tap(find.byTooltip('Collapse'));
    await tester.pump();

    expect(container.read(sidebarCollapsedProvider), isTrue);
    expect(inGame('zzz', find.text('ZZZ')), findsOneWidget);
    expect(find.text('Zenless'), findsNothing);
    expect(find.byTooltip('Marketplace'), findsOneWidget);
    expect(tester.getSize(find.byType(AppSidebar)).width, 64);

    await tester.tap(find.byTooltip('Expand'));
    await tester.pump();
    expect(find.text('Zenless'), findsOneWidget);
  });

  testWidgets('a game that downloads cannot be removed', (tester) async {
    final _ = await show(tester);

    Future<PopupMenuItem<Object?>> removeEntryOf(String key) async {
      await tester.tap(game(key), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      final entry = tester.widget<PopupMenuItem<Object?>>(
        find.ancestor(
          of: find.text('Remove…'),
          matching: find.byWidgetPredicate((w) => w is PopupMenuItem<Object?>),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      return entry;
    }

    expect((await removeEntryOf('ww')).enabled, isFalse);
    expect((await removeEntryOf('zzz')).enabled, isTrue);
  });

  testWidgets('a newer version shows as a button at the version', (
    tester,
  ) async {
    final container = await show(tester);
    expect(find.textContaining('Update to'), findsNothing);

    container
        .read(updateCheckProvider.notifier)
        .setValue(
          const UpdateCheckResult(
            availability: UpdateAvailability.available,
            kind: InstallKind.portable,
            info: UpdateInfo(
              version: '9.9.9',
              tag: 'v9.9.9',
              notes: '',
              assetName: '',
              assetUrl: '',
              assetSize: 1,
            ),
          ),
        );
    await tester.pump();

    expect(
      find.widgetWithText(FilledButton, 'Update to 9.9.9'),
      findsOneWidget,
    );
  });
}
