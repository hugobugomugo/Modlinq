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
}
