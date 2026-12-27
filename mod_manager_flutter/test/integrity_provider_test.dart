import 'dart:async';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/integrity/integrity_check.dart';
import 'package:modlinq/integrity/integrity_finding.dart';
import 'package:modlinq/integrity/integrity_provider.dart';
import 'package:modlinq/packs/pack_installer.dart';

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
      findings: const [
        IntegrityFinding(
          IntegrityScope.app,
          FindingKind.packMissing,
          gameKey: 'nte',
        ),
      ],
      finishedAt: DateTime.utc(2027),
      took: const Duration(seconds: 3),
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeNotifier extends IntegrityNotifier {
  final _FakeCheck? check;
  int opened = 0;

  _FakeNotifier(this.check);

  @override
  Future<IntegrityCheck> openCheck() async {
    opened++;
    return check ?? (throw StateError('no settings'));
  }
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
    expect(done.report?.findings, hasLength(1));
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

  test('a check that cannot start says why', () async {
    final (notifier, container) = open(null);
    await notifier.start();
    final state = container.read(integrityProvider);
    expect(state.running, isFalse);
    expect(state.report, isNull);
    expect(state.error, contains('no settings'));
  });
}
