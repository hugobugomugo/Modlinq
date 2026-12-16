import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/packs/pack_manifest.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:modlinq/packs/packs_provider.dart';
import 'package:modlinq/screens/components/games_panel.dart';
import 'package:modlinq/screens/components/pack_health_bar.dart';
import 'package:modlinq/utils/format_bytes.dart';

/// Stands in for the real notifier: fixed state, installs only recorded.
class _FakePacks extends PacksNotifier {
  final PacksState initial;
  final List<String> installs = [];
  final List<String> cancels = [];

  _FakePacks(this.initial);

  @override
  PacksState build() => initial;

  @override
  Future<void> install(String key) async => installs.add(key);

  @override
  Future<void> cancel(String key) async => cancels.add(key);
}

void main() {
  Future<_FakePacks> pumpPanel(WidgetTester tester, PacksState state) async {
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fake = _FakePacks(state);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [packsProvider.overrideWith(() => fake)],
        child: const MaterialApp(home: Scaffold(body: GamesPanel())),
      ),
    );
    await tester.pump();
    return fake;
  }

  Finder inRow(String key, String text) =>
      find.descendant(of: find.byKey(ValueKey('game-row-$key')), matching: find.text(text));

  double barOf(WidgetTester tester, String key) => tester
      .widget<PackHealthBar>(
        find.descendant(
          of: find.byKey(ValueKey('game-row-$key')),
          matching: find.byType(PackHealthBar),
        ),
      )
      .value;

  double topOf(WidgetTester tester, Finder finder) => tester.getTopLeft(finder).dy;

  const states = PacksState(
    ready: true,
    statuses: {
      'nte': PackStatus(PackState.ok),
      'sp': PackStatus(PackState.damaged, 'changed characters_sp/a.png'),
    },
  );

  testWidgets('rows show each game state and its action', (tester) async {
    await pumpPanel(tester, states);

    expect(inRow('nte', 'Installed'), findsOneWidget);
    expect(inRow('nte', 'Remove…'), findsOneWidget);
    expect(inRow('sp', 'Damaged'), findsOneWidget);
    expect(inRow('sp', 'Repair'), findsOneWidget);
    expect(inRow('sp', 'changed characters_sp/a.png'), findsOneWidget);
    expect(inRow('zzz', 'Install'), findsOneWidget);
    expect(inRow('zzz', 'Remove…'), findsNothing);
    expect(find.textContaining('·'), findsNothing);
  });

  testWidgets('Install asks the notifier to install that game', (tester) async {
    final fake = await pumpPanel(tester, states);

    await tester.tap(inRow('zzz', 'Install'));
    await tester.pump();

    expect(fake.installs, ['zzz']);
  });

  testWidgets('installed games come first, the rest under Not installed', (tester) async {
    await pumpPanel(tester, states);

    final notInstalled = topOf(tester, find.text('Not installed'));
    expect(topOf(tester, find.byKey(const ValueKey('game-row-sp'))), lessThan(notInstalled));
    expect(notInstalled, lessThan(topOf(tester, find.byKey(const ValueKey('game-row-zzz')))));
  });

  testWidgets('a running download shows Cancel and its progress', (tester) async {
    final fake = await pumpPanel(
      tester,
      const PacksState(
        ready: true,
        statuses: {'nte': PackStatus(PackState.ok)},
        jobs: {'nte': PackJob(running: true, progress: 0.42)},
      ),
    );

    expect(inRow('nte', 'Cancel'), findsOneWidget);
    expect(inRow('nte', 'Remove…'), findsNothing);
    expect(barOf(tester, 'nte'), 0.42);

    await tester.tap(inRow('nte', 'Cancel'));
    await tester.pump();

    expect(fake.cancels, ['nte']);
  });

  testWidgets('a first install in progress is listed with the installed games', (tester) async {
    await pumpPanel(
      tester,
      const PacksState(ready: true, jobs: {'deadlock': PackJob(running: true, progress: 0.1)}),
    );

    expect(
      topOf(tester, find.byKey(const ValueKey('game-row-deadlock'))),
      lessThan(topOf(tester, find.text('Not installed'))),
    );
  });

  testWidgets('size and health come from the pack status', (tester) async {
    await pumpPanel(
      tester,
      const PacksState(
        ready: true,
        statuses: {
          'nte': PackStatus(
            PackState.ok,
            null,
            PackCounts(listed: 4, matching: 4, unexpected: 0, bytes: 37 << 20),
          ),
          'sp': PackStatus(
            PackState.damaged,
            'missing a.png',
            PackCounts(listed: 4, matching: 3, unexpected: 0, bytes: 1 << 20),
          ),
        },
      ),
    );

    expect(inRow('nte', formatBytes(37 << 20)), findsOneWidget);
    expect(barOf(tester, 'nte'), 1.0);
    expect(barOf(tester, 'sp'), 0.75);
    expect(find.textContaining('·'), findsNothing);
  });

  testWidgets('the widest row still fits the rail dialog', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          packsProvider.overrideWith(
            () => _FakePacks(
              const PacksState(
                ready: true,
                statuses: {
                  'deadlock': PackStatus(
                    PackState.damaged,
                    'changed citadel/addons/a_very_long_file_name_dir.vpk',
                    PackCounts(listed: 4, matching: 3, unexpected: 0, bytes: 999 << 20),
                  ),
                },
                jobs: {'deadlock': PackJob(error: 'no release v9.9.9: 404')},
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Center(child: SizedBox(width: 520, child: GamesPanel())),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(inRow('deadlock', 'Retry'), findsOneWidget);
  });

  testWidgets('a long failure wraps to three lines with the full text on hover', (tester) async {
    final error = 'no release v9.9.9: ${'x' * 300}';
    final detail = 'changed ${'a/' * 150}b.vpk';
    await pumpPanel(
      tester,
      PacksState(
        ready: true,
        statuses: {'deadlock': PackStatus(PackState.damaged, detail)},
        jobs: {'deadlock': PackJob(error: error)},
      ),
    );

    final failed = tester.widget<Text>(inRow('deadlock', 'Failed: $error'));
    expect(failed.maxLines, 3);
    expect(find.byTooltip('Failed: $error'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a damaged pack shows its detail on up to three lines', (tester) async {
    final detail = 'changed ${'a/' * 150}b.vpk';
    await pumpPanel(
      tester,
      PacksState(ready: true, statuses: {'sp': PackStatus(PackState.damaged, detail)}),
    );

    expect(tester.widget<Text>(inRow('sp', detail)).maxLines, 3);
    expect(tester.widget<Text>(inRow('sp', 'Damaged')).maxLines, 3);
    expect(find.byTooltip(detail), findsOneWidget);
  });

  testWidgets('each action button names its game for screen readers', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpPanel(
      tester,
      const PacksState(
        ready: true,
        statuses: {'sp': PackStatus(PackState.damaged, 'missing a.png')},
        jobs: {'nte': PackJob(running: true, progress: 0.5)},
      ),
    );

    expect(find.bySemanticsLabel('Install Wuthering Waves'), findsOneWidget);
    expect(find.bySemanticsLabel('Cancel Neverness to Everness'), findsOneWidget);
    expect(find.bySemanticsLabel('Repair Silver Palace'), findsOneWidget);
    expect(find.bySemanticsLabel('Remove… Silver Palace'), findsOneWidget);
    semantics.dispose();
  });

  test('the bar is full only when every file matches', () {
    expect(PackHealthBar.filledFor(1.0, 10), 10);
    expect(PackHealthBar.filledFor(0.99, 10), 9);
    expect(PackHealthBar.filledFor(0.42, 10), 4);
    expect(PackHealthBar.filledFor(0, 10), 0);
    expect(() => PackHealthBar.filledFor(1.2, 10), throwsArgumentError);
    expect(() => PackHealthBar.filledFor(0.5, 0), throwsArgumentError);
  });

  testWidgets('downloads and failures show progress and Retry', (tester) async {
    await pumpPanel(
      tester,
      const PacksState(
        ready: true,
        statuses: {'nte': PackStatus(PackState.missing), 'sp': PackStatus(PackState.missing)},
        jobs: {
          'nte': PackJob(running: true, progress: 0.42),
          'sp': PackJob(error: 'no release v9.9.9: 404'),
        },
      ),
    );

    expect(inRow('nte', 'Downloading 42%'), findsOneWidget);
    expect(inRow('sp', 'Failed: no release v9.9.9: 404'), findsOneWidget);
    expect(inRow('sp', 'Retry'), findsOneWidget);
  });

  testWidgets('a missing pack offers Repair', (tester) async {
    await pumpPanel(
      tester,
      const PacksState(ready: true, statuses: {'deadlock': PackStatus(PackState.missing)}),
    );

    expect(inRow('deadlock', 'Not downloaded'), findsOneWidget);
    expect(inRow('deadlock', 'Repair'), findsOneWidget);
  });
}
