import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:modlinq/packs/packs_provider.dart';
import 'package:modlinq/screens/components/games_panel.dart';

/// Stands in for the real notifier: fixed state, installs only recorded.
class _FakePacks extends PacksNotifier {
  final PacksState initial;
  final List<String> installs = [];

  _FakePacks(this.initial);

  @override
  PacksState build() => initial;

  @override
  Future<void> install(String key) async => installs.add(key);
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
    expect(inRow('zzz', 'Add'), findsOneWidget);
    expect(inRow('zzz', 'Remove…'), findsNothing);
    expect(find.textContaining('·'), findsNothing);
  });

  testWidgets('Add asks the notifier to install that game', (tester) async {
    final fake = await pumpPanel(tester, states);

    await tester.tap(inRow('zzz', 'Add'));
    await tester.pump();

    expect(fake.installs, ['zzz']);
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
