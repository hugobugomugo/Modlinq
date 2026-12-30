import 'dart:async';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/integrity/integrity_check.dart';
import 'package:modlinq/integrity/integrity_finding.dart';
import 'package:modlinq/integrity/integrity_provider.dart';
import 'package:modlinq/integrity/integrity_repair.dart';
import 'package:modlinq/packs/pack_installer.dart';

IntegrityFinding _found(FindingKind kind, String mod) =>
    IntegrityFinding(IntegrityScope.mods, kind, gameKey: 'zzz', subject: mod);

final _missing = _found(FindingKind.linkMissing, 'Missing');
final _findings = [
  const IntegrityFinding(
    IntegrityScope.app,
    FindingKind.appNotChecked,
    detail: 'needs network',
  ),
  _missing,
  _found(FindingKind.linkElsewhere, 'Elsewhere'),
  _found(FindingKind.notALink, 'Folder'),
  _found(FindingKind.linkedNotRecorded, 'Linked'),
];

/// A check that reports one stage and waits to be told to go on.
class _FakeCheck implements IntegrityCheck {
  final Completer<void> gate = Completer<void>();
  PackCancel? cancel;

  @override
  Future<IntegrityReport> run({
    required PackCancel cancel,
    SendPort? progress,
  }) async {
    this.cancel = cancel;
    progress?.send(const IntegrityStage('Checking app files', 0.42));
    await gate.future;
    return IntegrityReport(
      findings: _findings,
      finishedAt: DateTime.utc(2027),
      took: const Duration(seconds: 3),
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Repairs that wait to be told to go on and end with [error].
class _FakeRepairer implements IntegrityRepairer {
  final Completer<void> gate = Completer<void>();
  final List<(String, FindingAction)> asked = [];
  String? error;

  @override
  Future<String?> run(IntegrityFinding finding, FindingAction action) async {
    asked.add((finding.subject, action));
    await gate.future;
    return error;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeNotifier extends IntegrityNotifier {
  final _FakeCheck? check;
  final _FakeRepairer repairer = _FakeRepairer();
  int opened = 0;

  _FakeNotifier(this.check);

  @override
  Future<IntegrityCheck> openCheck() async {
    opened++;
    return check ?? (throw StateError('no settings'));
  }

  @override
  Future<IntegrityRepairer> openRepairer() async => repairer;
}

/// The state "Check files" shows while it runs and afterwards.
void main() {
  (_FakeNotifier, ProviderContainer) open(_FakeCheck? check) {
    final notifier = _FakeNotifier(check);
    final container = ProviderContainer(
      overrides: [integrityProvider.overrideWith(() => notifier)],
    );
    addTearDown(container.dispose);
    final _ = container.read(integrityProvider);
    return (notifier, container);
  }

  test('a run goes from its stages to the report', () async {
    final check = _FakeCheck();
    final (notifier, container) = open(check);
    final run = notifier.start();
    await pumpEventQueue();

    final running = container.read(integrityProvider);
    expect(running.running, isTrue);
    expect(running.stage?.label, 'Checking app files');
    expect(running.stage?.progress, 0.42);

    await notifier.start();
    expect(notifier.opened, 1, reason: 'one run at a time');

    check.gate.complete();
    await run;
    final done = container.read(integrityProvider);
    expect(done.running, isFalse);
    expect(done.stage, isNull);
    expect(done.report?.findings, _findings);
  });

  test('cancel reaches the run, and does nothing without one', () async {
    final check = _FakeCheck();
    final (notifier, container) = open(check);
    notifier.cancel();
    expect(container.read(integrityProvider).running, isFalse);

    final run = notifier.start();
    await pumpEventQueue();
    notifier.cancel();
    expect(check.cancel?.isCancelled, isTrue);
    check.gate.complete();
    await run;
  });

  group('repairs', () {
    late _FakeNotifier notifier;
    late ProviderContainer container;
    IntegrityState state() => container.read(integrityProvider);

    setUp(() async {
      final check = _FakeCheck()..gate.complete();
      (notifier, container) = open(check);
      await notifier.start();
      expect(state().report?.findings, _findings);
    });

    test('one finding goes from running to repaired', () async {
      final repair = notifier.repair(_missing, FindingAction.relink);
      await pumpEventQueue();
      expect(state().repairing, {_missing.id});
      expect(await notifier.repair(_missing, FindingAction.relink), isFalse);
      await notifier.start();
      expect(notifier.opened, 1, reason: 'no check during a repair');

      notifier.repairer.gate.complete();
      expect(await repair, isTrue);
      expect(state().repairing, isEmpty);
      expect(state().repaired, {_missing.id});
      expect(notifier.repairer.asked, [('Missing', FindingAction.relink)]);
    });

    test('a failed repair says why, and may be tried again', () async {
      notifier.repairer
        ..gate.complete()
        ..error = 'locked';
      expect(await notifier.repair(_missing, FindingAction.relink), isFalse);
      expect(state().repairErrors, {_missing.id: 'locked'});
      expect(state().repaired, isEmpty);

      notifier.repairer.error = null;
      expect(await notifier.repair(_missing, FindingAction.relink), isTrue);
      expect(state().repairErrors, isEmpty);
    });

    test('a scope only runs what is safe, once', () async {
      notifier.repairer.gate.complete();
      expect(await notifier.repairScope(IntegrityScope.mods), 2);
      expect(notifier.repairer.asked, [
        ('Missing', FindingAction.relink),
        ('Linked', FindingAction.recordOn),
      ]);
      expect(await notifier.repairScope(IntegrityScope.mods), 0);
      expect(await notifier.repairScope(IntegrityScope.app), 0);
    });
  });

  test('a check that cannot start says why', () async {
    final (notifier, container) = open(null);
    await notifier.start();
    final state = container.read(integrityProvider);
    expect(state.running, isFalse);
    expect(state.report, isNull);
    expect(state.error, contains('no settings'));
  });
}
