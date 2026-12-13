import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/services/gamebanana_client.dart';
import 'package:modlinq/services/marketplace_queue.dart';

/// A download arrives in ~8 KB chunks, so a 200 MB archive reports progress
/// around 25,000 times. Each report notified the marketplace screen, which
/// rebuilt the whole grid - on the same isolate that was draining the socket.
void main() {
  const mod = GameBananaMod(
    id: 1,
    name: 'Baroness Mina',
    author: 'someone',
    profileUrl: 'https://gamebanana.com/mods/1',
    hasFiles: true,
  );
  const file = GameBananaFile(
    name: 'mina.zip',
    size: 200 * 1024 * 1024,
    downloadUrl: 'https://gamebanana.com/dl/1',
  );

  test('fine-grained progress is reported in whole percent steps', () async {
    var notifications = 0;
    const chunks = 25000;

    final queue = MarketplaceQueue(
      worker: (job, onProgress) async {
        for (var i = 1; i <= chunks; i++) {
          onProgress(i / chunks);
        }
        return 'Baroness Mina';
      },
    );
    queue.addListener(() => notifications++);

    queue.enqueue(mod, file, 'deadlock');
    await Future<void>.delayed(Duration.zero);

    // 100 percent steps, plus the enqueue, running and done transitions -
    // against 25,000 before.
    expect(notifications, lessThanOrEqualTo(110));
    expect(notifications, greaterThan(50));
    expect(queue.value.single.status, MarketplaceJobStatus.done);
    expect(queue.value.single.progress, 1.0);
  });

  test('a tiny download still reaches every step it has', () async {
    final seen = <double>[];

    final queue = MarketplaceQueue(
      worker: (job, onProgress) async {
        for (final progress in [0.25, 0.5, 0.75, 1.0]) {
          onProgress(progress);
        }
        return 'Baroness Mina';
      },
    );
    queue.addListener(() {
      final job = queue.value.single;
      if (job.status != MarketplaceJobStatus.running) return;
      if (job.progress != null) seen.add(job.progress!);
    });

    queue.enqueue(mod, file, 'deadlock');
    await Future<void>.delayed(Duration.zero);

    expect(seen, [0.25, 0.5, 0.75, 1.0]);
  });
}
