import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/games/game_registry.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:modlinq/packs/packs_provider.dart';
import 'package:modlinq/screens/components/bulk_bar.dart';
import 'package:modlinq/screens/components/conflict_banner.dart';
import 'package:modlinq/screens/components/marketplace_dialogs.dart';
import 'package:modlinq/screens/components/marketplace_tile.dart';
import 'package:modlinq/screens/components/mod_grid.dart';
import 'package:modlinq/screens/settings/settings_screen.dart';
import 'package:modlinq/screens/welcome_screen.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/gamebanana_client.dart';
import 'package:modlinq/services/marketplace_queue.dart';
import 'package:modlinq/theme/hud_widgets.dart';
import 'package:modlinq/utils/mod_filter.dart';
import 'package:modlinq/utils/state_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/hud_screen.dart';
import 'support/mods_screen_rig.dart';

/// Every game ready, with no pack work behind it.
class _ReadyPacks extends PacksNotifier {
  @override
  PacksState build() => PacksState(
    ready: true,
    statuses: {
      for (final module in GameRegistry.modules)
        module.key: const PackStatus(PackState.ok),
    },
  );

  @override
  Future<void> refresh() async {}
}

const _file = GameBananaFile(
  name: 'a_rather_long_archive_name_with_version_1.2.3_final.zip',
  size: 200 * 1024 * 1024,
  downloadUrl: 'https://example.invalid/1',
  description: 'The variant with the longer coat and the other colour',
);

GameBananaMod _mod(int id, {bool hasFiles = true}) => GameBananaMod(
  id: id,
  name: 'A mod whose name needs two full lines and then still goes on $id',
  author: 'an author with quite a long name as well',
  profileUrl: 'https://example.invalid/$id',
  hasFiles: hasFiles,
  category: 'Character Skins',
  subCategory: 'Somebody Longname',
  likes: 12345,
  views: 1234567,
  isAdult: id.isEven,
  updatedAt: DateTime(2026, 1, 2),
);

MarketplaceJob _job(int id, MarketplaceJobStatus status, {double? progress}) =>
    MarketplaceJob(
      mod: _mod(id),
      file: _file,
      gameKey: 'nte',
      status: status,
      progress: progress,
      error: status == MarketplaceJobStatus.failed
          ? 'The server closed the connection before the download was done'
          : null,
    );

/// One job per state, so each looks for its room.
MarketplaceQueue _busyQueue() =>
    MarketplaceQueue(worker: (_, _) async => throw StateError('not in a test'))
      ..value = [
        _job(1, MarketplaceJobStatus.queued),
        _job(2, MarketplaceJobStatus.running),
        _job(3, MarketplaceJobStatus.running, progress: 0.42),
        _job(4, MarketplaceJobStatus.failed),
        _job(5, MarketplaceJobStatus.done),
      ];

/// Two conflicts and two updates among mods with long names.
Future<ModsScreenRig> _fullModsScreen(WidgetTester tester) async {
  final rig = await ModsScreenRig.create(tester);
  var id = 0;
  for (final character in const ['ellen', 'miyabi']) {
    for (final kind in const ['the long winter coat', 'the other outfit']) {
      final name = 'A mod for $character with $kind and more to say';
      await rig.addMod(name, character: character, on: true);
      await rig.addUpdate(name, ++id);
    }
  }
  rig.container
      .read(activationModeProvider.notifier)
      .setValue(ActivationMode.multi);
  return rig;
}

/// Anything that does not fit throws while it is laid out, which fails the
/// test, so these only have to show the screens at the sizes of small windows.
void main() {
  setUpAll(loadHudFonts);

  for (final brightness in Brightness.values) {
    for (final size in const [Size(1000, 700), Size(800, 500)]) {
      final window =
          '${size.width.toInt()}x${size.height.toInt()}, ${brightness.name}';

      testWidgets('settings fit $window', (tester) async {
        final tmp = Directory.systemTemp.createTempSync('hud_sizes_');
        addTearDown(() => tmp.deleteSync(recursive: true));
        SharedPreferences.setMockInitialValues({});
        final prefs = await tester.runAsync(SharedPreferences.getInstance);
        final config = ConfigService(prefs!, configDirectory: tmp.path);
        await pumpHud(
          tester,
          const SettingsScreen(),
          size: size,
          brightness: brightness,
          overrides: [
            configServiceProvider.overrideWith((ref) async => config),
            packsProvider.overrideWith(_ReadyPacks.new),
          ],
        );
        final pages = [
          'general',
          'games',
          'maintenance',
          for (final module in GameRegistry.modules) module.key,
        ];
        for (final page in pages) {
          final entry = find.byKey(ValueKey('settings-nav-$page'));
          await tester.ensureVisible(entry);
          await tester.tap(entry);
          await settleHud(tester);
          expect(find.byKey(ValueKey('settings-page-$page')), findsOneWidget);
        }
      });

      testWidgets('the welcome flow fits $window', (tester) async {
        await pumpHud(
          tester,
          WelcomeScreen(onComplete: () {}),
          size: size,
          brightness: brightness,
        );
        await tester.tap(find.text('Next'));
        await settleHud(tester);
        for (final module in GameRegistry.modules) {
          await tester.ensureVisible(find.text(module.displayName));
          await tester.tap(find.text(module.displayName));
        }
        await tester.pump();
        await tester.tap(find.text('Next'));
        await settleHud(tester);
        for (final module in GameRegistry.modules) {
          await tester.ensureVisible(find.text(module.type.shortLabel));
          await tester.tap(find.text(module.type.shortLabel));
          await settleHud(tester);
          expect(find.text(module.displayName), findsOneWidget);
        }
        await tester.tap(find.text('Next'));
        await settleHud(tester);
        expect(find.text('Finish'), findsOneWidget);
      });

      testWidgets('mods with every bar shown fit $window', (tester) async {
        final rig = await _fullModsScreen(tester);
        // The sidebar takes its part of the window.
        await rig.open(
          size: Size(size.width - 180, size.height),
          brightness: brightness,
        );
        await rig.tap(find.byKey(const ValueKey('filter-updates')));
        await rig.sees('Update all');
        await rig.press(LogicalKeyboardKey.keyA, holding: LogicalKeyboardKey.controlLeft);
        expect(find.byType(BulkBar), findsOneWidget);
        expect(find.byType(ConflictBanner), findsOneWidget);
        for (final filter in ModFilter.values) {
          final chip = find.byKey(ValueKey('filter-${filter.name}'));
          expect(chip.hitTestable(), findsOneWidget);
        }
        for (final action in BulkAction.values) {
          final button = find.byKey(ValueKey('bulk-${action.name}'));
          expect(button.hitTestable(), findsOneWidget);
        }
        // The covers still show their badges, the rest scrolls.
        expect(tester.getSize(find.byType(ModGrid)).height, greaterThan(90));
        await tester.drag(find.byType(ModGrid), const Offset(0, -150));
        await tester.pump();
        expect(tester.takeException(), isNull);
        await rig.tapText('1 more');
        expect(find.byType(ConflictsDialog), findsOneWidget);
      });

      testWidgets('marketplace fits $window', (tester) async {
        final queue = _busyQueue();
        final installed = ValueNotifier({'6'});
        addTearDown(queue.dispose);
        addTearDown(installed.dispose);
        Widget action(int id, {bool primary = false}) =>
            MarketplaceInstallButton(
              mod: _mod(id, hasFiles: id != 8),
              gameKey: 'nte',
              queue: queue,
              installed: installed,
              onInstall: () {},
              onRetry: (_) {},
              primary: primary,
            );

        await pumpHud(
          tester,
          GridView.extent(
            maxCrossAxisExtent: MarketplaceTile.maxWidth,
            childAspectRatio: MarketplaceTile.maxWidth / MarketplaceTile.height,
            children: [
              for (var id = 1; id <= 8; id++)
                MarketplaceTile(
                  mod: _mod(id, hasFiles: id != 8),
                  installed: id == 6,
                  onOpen: () {},
                  action: action(id),
                ),
            ],
          ),
          size: size,
          brightness: brightness,
        );

        final dialogs = [
          for (final id in const [3, 4, 6, 7])
            MarketplacePreview(
              mod: _mod(id),
              installed: installed,
              action: action(id, primary: true),
              onOpenPage: () {},
            ),
          MarketplaceQueueDialog(queue: queue, onRetry: (_) {}),
          PickVariantsDialog(
            variants: [
              for (var id = 1; id <= 6; id++)
                (mod: _mod(id), files: const [_file], name: _mod(id).name),
            ],
          ),
        ];
        for (final dialog in dialogs) {
          final context = tester.element(find.byType(Scaffold));
          final closed = showDialog<void>(
            context: context,
            builder: (_) => dialog,
          );
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);
          Navigator.of(context).pop();
          await tester.pumpAndSettle();
          await closed;
        }
      });
    }
  }

  testWidgets('the install button follows the queue and the library', (
    tester,
  ) async {
    final queue = _busyQueue();
    final installed = ValueNotifier(<String>{});
    addTearDown(queue.dispose);
    addTearDown(installed.dispose);
    final retried = <int>[];
    var installs = 0;

    Future<void> show(int id, {bool hasFiles = true, bool folder = true}) =>
        pumpHud(
          tester,
          Center(
            child: MarketplaceInstallButton(
              key: ValueKey(id),
              mod: _mod(id, hasFiles: hasFiles),
              gameKey: 'nte',
              queue: queue,
              installed: installed,
              onInstall: folder ? () => installs++ : null,
              onRetry: (job) => retried.add(job.mod.id),
            ),
          ),
        );
    bool enabled(String label) => tester
        .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, label))
        .enabled;

    await show(1);
    expect(enabled('Queued'), isFalse);
    await show(2);
    expect(enabled('Installing…'), isFalse);
    await show(3);
    expect(find.text('42%'), findsOneWidget);
    expect(find.byType(SegmentBar), findsOneWidget);
    await show(4);
    await tester.tap(find.text('Failed, try again'));
    expect(retried, [4]);

    await show(7);
    await tester.tap(find.text('Install'));
    expect(installs, 1);
    installed.value = {'7'};
    await tester.pump();
    expect(enabled('Reinstall'), isTrue);
    queue.value = [_job(7, MarketplaceJobStatus.queued)];
    await tester.pump();
    expect(enabled('Queued'), isFalse);

    await show(8, hasFiles: false);
    expect(enabled('No files'), isFalse);
    await show(9, folder: false);
    expect(enabled('Install'), isFalse);
  });

  testWidgets('skipping a mod in the variant dialog is an answer', (
    tester,
  ) async {
    const other = GameBananaFile(
      name: 'short.zip',
      size: 1,
      downloadUrl: 'https://example.invalid/2',
    );
    await pumpHud(tester, const SizedBox());
    final picked = showDialog<Map<String, GameBananaFile?>>(
      context: tester.element(find.byType(SizedBox).first),
      builder: (_) => PickVariantsDialog(
        variants: [
          (mod: _mod(1), files: const [_file, other], name: 'First'),
          (mod: _mod(2), files: const [other, _file], name: 'Second'),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(HudDropdown<GameBananaFile?>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip this mod').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    expect(await picked, {'First': _file, 'Second': null});
  });
}
