import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/utils/state_providers.dart';

import 'package:modlinq/services/gamebanana_client.dart';
import 'package:modlinq/services/marketplace_queue.dart';

const _file = GameBananaFile(
  name: 'skin.zip',
  size: 10,
  downloadUrl: 'https://gamebanana.com/dl/1',
);

GameBananaMod _mod(int id) => GameBananaMod(
  id: id,
  name: 'Mod $id',
  author: 'someone',
  profileUrl: 'https://gamebanana.com/mods/$id',
  hasFiles: true,
);

void main() {
  test('a single job runs and reports the installed name', () async {
    final queue = MarketplaceQueue(
      worker: (job, _) async => 'Installed ${job.mod.id}',
    );

    queue.enqueue(_mod(1), _file, 'zzz');
    await pumpEventQueue();

    expect(queue.value.single.status, MarketplaceJobStatus.done);
    expect(queue.value.single.installedAs, 'Installed 1');
  });

  test(
    'at most three jobs run at once, started in the order they were added',
    () async {
      final started = <int>[];
      final gates = <int, Completer<String>>{};
      final queue = MarketplaceQueue(
        worker: (job, _) {
          started.add(job.mod.id);
          return (gates[job.mod.id] = Completer<String>()).future;
        },
      );

      for (var id = 1; id <= 5; id++) {
        queue.enqueue(_mod(id), _file, 'zzz');
      }
      await pumpEventQueue();

      expect(started, [1, 2, 3]);
      expect(MarketplaceQueue.maxParallel, 3);

      gates[2]!.complete('ok');
      await pumpEventQueue();
      expect(started, [1, 2, 3, 4]);

      for (final id in [1, 3, 4]) {
        gates[id]!.complete('ok');
      }
      await pumpEventQueue();
      gates[5]!.complete('ok');
      await pumpEventQueue();

      expect(started, [1, 2, 3, 4, 5]);
      expect(
        queue.value.every((job) => job.status == MarketplaceJobStatus.done),
        isTrue,
      );
    },
  );

  test(
    'a queued mod does not block the ones behind it when it fails',
    () async {
      final done = <int>[];

      final queue = MarketplaceQueue(
        worker: (job, _) async {
          if (job.mod.id == 1) throw StateError('download failed');
          done.add(job.mod.id);
          return 'ok';
        },
      );

      queue.enqueue(_mod(1), _file, 'zzz');
      queue.enqueue(_mod(2), _file, 'zzz');
      await pumpEventQueue(times: 20);

      expect(queue.jobFor(1, 'zzz')!.status, MarketplaceJobStatus.failed);
      expect(queue.jobFor(1, 'zzz')!.error, contains('download failed'));
      expect(done, [2]);
    },
  );

  test('the same mod is not queued twice while it is still pending', () async {
    final completer = Completer<String>();
    final queue = MarketplaceQueue(worker: (_, _) => completer.future);

    expect(queue.enqueue(_mod(1), _file, 'zzz'), isTrue);
    await pumpEventQueue();
    expect(queue.enqueue(_mod(1), _file, 'zzz'), isFalse);

    expect(queue.pending.length, 1);
    completer.complete('ok');
  });

  test('the same mod can be installed again once it finished', () async {
    final queue = MarketplaceQueue(worker: (_, _) async => 'ok');

    queue.enqueue(_mod(1), _file, 'zzz');
    await pumpEventQueue(times: 10);

    expect(queue.enqueue(_mod(1), _file, 'zzz'), isTrue);
  });

  test('the same mod for another game is its own job', () async {
    final completer = Completer<String>();
    final queue = MarketplaceQueue(worker: (_, _) => completer.future);

    queue.enqueue(_mod(1), _file, 'zzz');
    await pumpEventQueue();

    expect(queue.enqueue(_mod(1), _file, 'nte'), isTrue);
    expect(queue.value.length, 2);
    completer.complete('ok');
  });

  test('progress updates reach the job', () async {
    final queue = MarketplaceQueue(
      worker: (job, onProgress) async {
        onProgress(0.5);
        return 'ok';
      },
    );

    queue.enqueue(_mod(1), _file, 'zzz');
    await pumpEventQueue(times: 10);

    expect(queue.value.single.progress, 0.5);
  });

  test('the queue lives in the provider scope, not in a screen', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final first = container.read(marketplaceQueueProvider);
    final second = container.read(marketplaceQueueProvider);

    expect(identical(first, second), isTrue);

    // Would throw if a screen had disposed it on its way out, which is exactly
    // what used to cancel running downloads.
    void listener() {}
    first.addListener(listener);
    first.removeListener(listener);
  });

  test('finished jobs can be cleared, pending ones stay', () async {
    final completer = Completer<String>();
    final queue = MarketplaceQueue(
      worker: (job, _) =>
          job.mod.id == 1 ? Future.value('ok') : completer.future,
    );

    queue.enqueue(_mod(1), _file, 'zzz');
    await pumpEventQueue(times: 10);
    queue.enqueue(_mod(2), _file, 'zzz');
    await pumpEventQueue();

    queue.clearFinished();

    expect(queue.value.map((job) => job.mod.id), [2]);
    completer.complete('ok');
  });

  group('taking jobs out', () {
    late List<int> started;
    late Map<int, Completer<String>> gates;
    late Map<int, MarketplaceJob> running;
    late MarketplaceQueue queue;

    /// Runs until its gate opens or the job is cancelled, like a download.
    Future<String> work(MarketplaceJob job, void Function(double) _) {
      started.add(job.mod.id);
      running[job.mod.id] = job;
      final gate = gates[job.mod.id] = Completer<String>();
      unawaited(
        job.cancel!.done.then((_) {
          if (!gate.isCompleted) gate.completeError(StateError('stopped'));
        }),
      );
      return gate.future;
    }

    setUp(() async {
      started = [];
      gates = {};
      running = {};
      queue = MarketplaceQueue(worker: work);
      for (var id = 1; id <= 5; id++) {
        queue.enqueue(_mod(id), _file, 'zzz');
      }
      await pumpEventQueue();
      expect(started, [1, 2, 3]);
    });

    List<int> ids() => [for (final job in queue.value) job.mod.id];

    test('a waiting job is dropped and never starts', () async {
      expect(queue.remove(4, 'zzz'), isTrue);
      expect(ids(), [1, 2, 3, 5]);

      gates[1]!.complete('ok');
      await pumpEventQueue();

      expect(started, [1, 2, 3, 5]);
    });

    test('a running job is stopped, leaves at once and the next one starts', () async {
      expect(queue.remove(2, 'zzz'), isTrue);

      expect(ids(), [1, 3, 4, 5]);
      expect(running[2]!.cancel!.isCancelled, isTrue);
      expect(running[1]!.cancel!.isCancelled, isFalse);

      await pumpEventQueue();
      expect(started, [1, 2, 3, 4]);
      expect(ids(), [1, 3, 4, 5], reason: 'the stopped job does not come back as failed');
    });

    test('a job moving into the library finishes instead', () async {
      running[2]!.cancel!.seal();

      expect(queue.remove(2, 'zzz'), isFalse);
      expect(running[2]!.cancel!.isCancelled, isFalse);
      gates[2]!.complete('Two');
      await pumpEventQueue();

      expect(queue.jobFor(2, 'zzz')!.status, MarketplaceJobStatus.done);
      expect(queue.jobFor(2, 'zzz')!.installedAs, 'Two');
    });

    test('a failed job can be taken out', () async {
      gates[3]!.completeError(StateError('no space'));
      await pumpEventQueue();
      expect(queue.jobFor(3, 'zzz')!.status, MarketplaceJobStatus.failed);

      expect(queue.remove(3, 'zzz'), isTrue);
      expect(ids(), [1, 2, 4, 5]);
    });

    test('a job that is not there is not taken out', () {
      expect(queue.remove(9, 'zzz'), isFalse);
      expect(queue.remove(1, 'nte'), isFalse);
      expect(ids(), [1, 2, 3, 4, 5]);
    });

    test('clearing the waiting jobs leaves running and finished ones', () async {
      gates[1]!.complete('One');
      await pumpEventQueue();
      expect(started, [1, 2, 3, 4]);

      queue.clearWaiting();

      expect(ids(), [1, 2, 3, 4]);
      expect(queue.jobFor(1, 'zzz')!.status, MarketplaceJobStatus.done);
    });
  });

  test('a stopped job cannot touch the same mod queued again', () async {
    final gates = <Completer<String>>[];
    final reports = <void Function(double)>[];
    final queue = MarketplaceQueue(
      worker: (job, onProgress) {
        reports.add(onProgress);
        gates.add(Completer<String>());
        return gates.last.future;
      },
    );

    queue.enqueue(_mod(1), _file, 'zzz');
    await pumpEventQueue();
    expect(queue.remove(1, 'zzz'), isTrue);
    expect(queue.enqueue(_mod(1), _file, 'zzz'), isTrue);
    await pumpEventQueue();
    reports[1](0.25);

    // The first run still winds down: its reports and its end are nobody's.
    reports[0](0.9);
    gates[0].completeError(StateError('stopped'));
    await pumpEventQueue();

    expect(queue.value.single.status, MarketplaceJobStatus.running);
    expect(queue.value.single.progress, 0.25);

    gates[1].complete('One');
    await pumpEventQueue();
    expect(queue.value.single.installedAs, 'One');
  });
}
