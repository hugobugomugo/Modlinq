import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:modlinq/core/app_version.dart';
import 'package:modlinq/integrity/integrity_check.dart';
import 'package:modlinq/integrity/integrity_finding.dart';
import 'package:modlinq/integrity/integrity_provider.dart';
import 'package:modlinq/l10n/app_localizations.dart';
import 'package:modlinq/models/update_info.dart';
import 'package:modlinq/packs/packs_provider.dart';
import 'package:modlinq/screens/settings/integrity_panel.dart';
import 'package:modlinq/screens/settings/maintenance_page.dart';
import 'package:modlinq/services/broken_mods.dart';
import 'package:modlinq/services/update_service.dart';
import 'package:modlinq/utils/state_providers.dart';

/// Shows [initial] and only writes down what it is asked to do.
class _FakeIntegrity extends IntegrityNotifier {
  final IntegrityState initial;
  final List<String> calls = [];

  _FakeIntegrity(this.initial);

  @override
  IntegrityState build() => initial;

  @override
  Future<void> start() async => calls.add('start');

  @override
  void cancel() => calls.add('cancel');

  @override
  Future<int> repairScope(IntegrityScope scope) async {
    calls.add('scope ${scope.name}');
    return 0;
  }

  @override
  Future<bool> repair(IntegrityFinding finding, FindingAction action) async {
    calls.add('${action.name} ${finding.subject}');
    return true;
  }
}

class _FakePacks extends PacksNotifier {
  int refreshes = 0;

  @override
  PacksState build() => const PacksState(ready: true);

  @override
  Future<void> refresh() async => refreshes++;
}

IntegrityFinding _mod(
  FindingKind kind,
  String subject, {
  IntegrityScope scope = IntegrityScope.mods,
  String game = 'nte',
  String? detail,
  int count = 0,
  int changed = 0,
}) => IntegrityFinding(
  scope,
  kind,
  gameKey: game,
  subject: subject,
  detail: detail,
  count: count,
  changed: changed,
  marketplace: true,
);

final _differs = _mod(
  FindingKind.gameFilesDiffer,
  'Tail',
  detail: 'tail.pak',
  count: 1,
);
final _missing = _mod(FindingKind.gameFilesMissing, 'Skin', count: 2);
final _changed = _mod(
  FindingKind.libraryModChanged,
  'Ears',
  scope: IntegrityScope.library,
  game: 'endfield',
  detail: 'mod.ini',
  changed: 1,
);

IntegrityReport _report(
  List<IntegrityFinding> findings, {
  String? cancelledDuring,
  String? appRepairNote,
}) => IntegrityReport(
  findings: findings,
  finishedAt: DateTime.utc(2027),
  took: const Duration(seconds: 12),
  cancelledDuring: cancelledDuring,
  appRepairNote: appRepairNote,
);

/// Settings > Maintenance > Check files: progress, results and repairs.
void main() {
  Future<void> realIo(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
  }

  Future<_FakeIntegrity> pump(
    WidgetTester tester,
    IntegrityState state, {
    Widget child = const IntegrityPanel(),
    _FakePacks? packs,
    bool withTexts = false,
    double width = 1000,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fake = _FakeIntegrity(state);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          integrityProvider.overrideWith(() => fake),
          packsProvider.overrideWith(() => packs ?? _FakePacks()),
          brokenModsProvider.overrideWith((ref) async => BrokenModScan.empty),
        ],
        child: MaterialApp(
          localizationsDelegates: withTexts
              ? const [
                  AppLocalizations.delegate,
                  DefaultMaterialLocalizations.delegate,
                  DefaultWidgetsLocalizations.delegate,
                ]
              : null,
          home: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    );
    await tester.pump();
    if (withTexts) await realIo(tester);
    return fake;
  }

  double topOf(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  testWidgets('shows nothing before the first check', (tester) async {
    final _ = await pump(tester, const IntegrityState());
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('a running check shows its stage and can be cancelled', (
    tester,
  ) async {
    final fake = await pump(
      tester,
      const IntegrityState(
        running: true,
        stage: IntegrityStage('Checking app files', 0.42),
      ),
    );
    expect(find.text('Checking app files  42%'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    expect(fake.calls, ['cancel']);
  });

  testWidgets('results are grouped by scope', (tester) async {
    final fake = await pump(
      tester,
      IntegrityState(report: _report([_missing, _differs, _changed])),
    );
    expect(find.text('Checked in 12 s'), findsOneWidget);
    final tops = [
      for (final scope in IntegrityScope.values) topOf(tester, scope.title),
    ];
    expect(tops, [...tops]..sort());
    expect(find.text('No problems found'), findsOneWidget);
    expect(find.text(_missing.text), findsOneWidget);
    expect(find.text('NTE'), findsNWidgets(2));
    expect(find.text('EF'), findsOneWidget);
    expect(find.textContaining('·'), findsNothing);

    // Only the mods scope has something that is safe to run at once.
    await tester.tap(find.text('Repair'));
    expect(fake.calls, ['scope mods']);
  });

  testWidgets('what was not checked is not called fine', (tester) async {
    const note = IntegrityFinding(
      IntegrityScope.app,
      FindingKind.appNotChecked,
      detail: 'needs network',
    );
    final _ = await pump(
      tester,
      IntegrityState(report: _report([note, _missing, _changed])),
    );
    expect(find.text(note.text), findsOneWidget);
    expect(find.text('No problems found'), findsNothing);
  });

  testWidgets('what overwrites or deletes asks first', (tester) async {
    final fake = await pump(
      tester,
      IntegrityState(report: _report([_missing, _differs])),
    );
    await tester.tap(find.text('Copy from library'));
    await tester.pumpAndSettle();
    expect(find.text('Copy Tail from the library?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(fake.calls, isEmpty);

    await tester.tap(find.text('Copy from library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Put files back'));
    await tester.pumpAndSettle();
    expect(fake.calls, ['copyFromLibrary Tail', 'restoreMissing Skin']);
  });

  testWidgets('every action that asks has a question', (tester) async {
    for (final action in FindingAction.values) {
      if (!action.asks || action == FindingAction.reinstallApp) continue;
      final question = questionFor(_differs, action);
      expect(question.title, contains('Tail'), reason: action.name);
      expect(question.body, isNot(contains('null')), reason: action.name);
      expect(question.verb, isNotEmpty, reason: action.name);
    }
    expect(
      questionFor(
        _mod(FindingKind.secondCopy, 'Skin', count: 1),
        FindingAction.removeLeftover,
      ).body,
      'Deletes 1 file of Skin from the game folder. The library copy stays.',
    );
  });

  testWidgets('a repaired row says so and a failed one says why', (
    tester,
  ) async {
    final _ = await pump(
      tester,
      IntegrityState(
        report: _report([_missing, _differs]),
        repaired: {_missing.id},
        repairErrors: {_differs.id: 'disk full'},
      ),
    );
    expect(find.text('Repaired'), findsOneWidget);
    expect(find.text('Put files back').hitTestable(), findsNothing);
    expect(find.text('disk full'), findsOneWidget);
    expect(find.text('Copy from library').hitTestable(), findsOneWidget);
    expect(find.text('Repair').hitTestable(), findsNothing);
  });

  testWidgets('a repair moves nothing below it', (tester) async {
    final gone = _mod(
      FindingKind.libraryModGone,
      'Hat',
      scope: IntegrityScope.library,
    );
    final report = _report([_missing, _changed, gone]);
    final tops = <List<double>>[];
    for (final repaired in <Set<String>>[
      {},
      {_missing.id, _changed.id, gone.id},
    ]) {
      final _ = await pump(
        tester,
        IntegrityState(report: report, repaired: repaired),
      );
      tops.add([
        for (final finding in report.findings) topOf(tester, finding.text),
      ]);
      await tester.pumpWidget(const SizedBox());
    }
    expect(tops[1], tops[0]);
  });

  testWidgets('the buttons fit into the smallest window', (tester) async {
    final third = _mod(
      FindingKind.libraryModChanged,
      'A mod with quite a long name that needs more than one line',
      scope: IntegrityScope.library,
      detail: 'hat.pak',
      changed: 1,
    );
    final fake = await pump(
      tester,
      IntegrityState(report: _report([_differs, _missing, third])),
      width: 260,
    );
    expect(tester.takeException(), isNull);
    expect(
      topOf(tester, 'Delete mod…'),
      greaterThan(tester.getBottomLeft(find.text(third.text)).dy),
    );
    await tester.tap(find.text('Put files back'));
    expect(fake.calls, ['restoreMissing Skin']);
  });

  testWidgets('mods of another linked game cannot be deleted here', (
    tester,
  ) async {
    final second = _mod(
      FindingKind.libraryModGone,
      'Tail',
      scope: IntegrityScope.library,
      game: 'endfield',
    );
    final third = _mod(
      FindingKind.libraryModChanged,
      'Hat',
      scope: IntegrityScope.library,
      game: 'nte',
      detail: 'hat.pak',
      changed: 1,
    );
    final fake = await pump(
      tester,
      IntegrityState(report: _report([_changed, second])),
    );
    expect(
      find.textContaining('Select Arknights: Endfield in the sidebar'),
      findsOneWidget,
    );
    await tester.tap(find.text('Delete mod…'));
    await tester.tap(find.text('Download again'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.text('Accept as is'));
    expect(fake.calls, ['accept Ears']);

    // Copied mods do not depend on the selected game.
    await tester.pumpWidget(const SizedBox());
    final other = await pump(tester, IntegrityState(report: _report([third])));
    expect(find.textContaining('in the sidebar'), findsNothing);
    await tester.tap(find.text('Delete mod…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(other.calls, ['deleteMod Hat']);
  });

  testWidgets('a cancelled check says how far it got', (tester) async {
    final _ = await pump(
      tester,
      IntegrityState(
        report: _report([_missing], cancelledDuring: 'Checking app files'),
      ),
    );
    expect(
      find.text('Cancelled while checking app files. Results so far:'),
      findsOneWidget,
    );
    expect(find.text('No problems found'), findsNothing);
    expect(find.text('No problems found so far'), findsNWidgets(2));
  });

  testWidgets('a local build says how its files are repaired', (tester) async {
    const note = 'This is a local build: rebuild it to repair it.';
    const lib = IntegrityFinding(
      IntegrityScope.app,
      FindingKind.appChanged,
      subject: 'lib/libapp.so',
    );
    final _ = await pump(
      tester,
      IntegrityState(report: _report([lib], appRepairNote: note)),
    );
    expect(find.text('APP'), findsOneWidget);
    expect(find.text(note), findsOneWidget);
    expect(find.text('Reinstall Modlinq'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    final _ = await pump(
      tester,
      IntegrityState(report: _report(const [], appRepairNote: note)),
    );
    expect(find.text(note), findsNothing);
  });

  testWidgets('long lists end with where the rest is', (tester) async {
    final _ = await pump(
      tester,
      IntegrityState(
        report: _report([
          for (var i = 0; i < 120; i++)
            _mod(FindingKind.gameFilesMissing, 'Mod $i', count: 1),
        ]),
      ),
    );
    expect(find.text('Put files back'), findsNWidgets(100));
    expect(
      find.text('And 20 more. The full list is in the diagnostics report.'),
      findsOneWidget,
    );
  });

  test('a release that cannot put this version back is refused', () {
    UpdateInfo release({String? installer}) => UpdateInfo(
      version: appVersion,
      tag: 'v$appVersion',
      notes: '',
      assetName: 'app.zip',
      assetUrl: 'https://dl/app',
      assetSize: 1,
      installerUrl: installer,
    );
    expect(
      reinstallProblem(null, InstallKind.portable),
      'Release v$appVersion is not on GitHub',
    );
    expect(
      reinstallProblem(release(), InstallKind.installed),
      'Release v$appVersion ships no Windows installer',
    );
    expect(reinstallProblem(release(), InstallKind.portable), isNull);
    expect(
      reinstallProblem(release(installer: 'x.exe'), InstallKind.installed),
      isNull,
    );
  });

  testWidgets('reinstalling looks up this very version first', (tester) async {
    const lib = IntegrityFinding(
      IntegrityScope.app,
      FindingKind.appChanged,
      subject: 'lib/libapp.so',
    );
    final asked = <String>[];
    var status = 404;
    Future<void> tapReinstall() => http.runWithClient(
      () async {
        await tester.tap(find.text('Reinstall Modlinq'));
        await realIo(tester);
      },
      () => MockClient((request) async {
        asked.add(request.url.path);
        return http.Response(
          jsonEncode({
            'tag_name': 'v$appVersion',
            'assets': [
              {
                'name':
                    'modlinq-$appVersion-${UpdateService.platformAssetSuffix()}',
                'browser_download_url': 'https://dl/app',
                'size': 1048576,
              },
            ],
          }),
          status,
        );
      }),
    );

    final fake = await pump(
      tester,
      IntegrityState(report: _report([lib])),
      withTexts: true,
    );
    await tapReinstall();
    expect(find.text('Release v$appVersion is not on GitHub'), findsOneWidget);

    // One message at a time: the first leaves four seconds after it is in.
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    status = 500;
    await tapReinstall();
    expect(find.text('GitHub did not answer, try again later'), findsOneWidget);

    status = 200;
    await tapReinstall();
    expect(find.text('Reinstall Modlinq $appVersion'), findsOneWidget);
    expect(asked.toSet().single, endsWith('/releases/tags/v$appVersion'));
    expect(fake.calls, isEmpty);
  });

  testWidgets('a check that could not run says why', (tester) async {
    final _ = await pump(tester, const IntegrityState(error: 'no settings'));
    expect(find.text('Check failed: no settings'), findsOneWidget);
  });

  testWidgets('the button starts the check, then looks at the packs again', (
    tester,
  ) async {
    final packs = _FakePacks();
    final fake = await pump(
      tester,
      const IntegrityState(),
      child: const MaintenanceSettingsPage(),
      packs: packs,
    );
    await tester.tap(find.byKey(const ValueKey('setting-check_files')));
    await tester.pump();
    expect(fake.calls, ['start']);
    expect(packs.refreshes, 1);
  });
}
