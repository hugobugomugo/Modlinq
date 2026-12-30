import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/screens/components/resume_queue_dialog.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/gamebanana_client.dart';
import 'package:modlinq/services/marketplace_queue.dart';
import 'package:modlinq/services/marketplace_queue_store.dart';

GameBananaMod _mod(int id, String name) => GameBananaMod(
  id: id,
  name: name,
  author: 'ElCajas889',
  profileUrl: 'https://gamebanana.com/mods/$id',
  hasFiles: true,
  thumbnailUrl: 'https://images.gamebanana.com/$id.jpg',
  subCategory: 'Yamato',
  likes: 5,
);

GameBananaFile _file(String name) => GameBananaFile(
  name: name,
  size: 1024,
  downloadUrl: 'https://gamebanana.com/dl/$name',
  md5: 'abc123',
);

MarketplaceJob _job(int id, String name, {String gameKey = 'deadlock'}) =>
    MarketplaceJob(
      mod: _mod(id, name),
      file: _file('$name.zip'),
      gameKey: gameKey,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  Future<MarketplaceQueueStore> storeWith([
    Map<String, Object> prefs = const {},
  ]) async {
    SharedPreferences.setMockInitialValues(prefs);
    return MarketplaceQueueStore(
      ConfigService(
        await SharedPreferences.getInstance(),
        configDirectory: tmp.path,
      ),
    );
  }

  setUp(() => tmp = Directory.systemTemp.createTempSync('queue_resume_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('store', () {
    test('a job survives the round trip', () async {
      final store = await storeWith();

      await store.write([_job(717342, 'Narita Brian as Yamato')]);
      final read = store.read();

      expect(read, hasLength(1));
      expect(read.single.mod.id, 717342);
      expect(read.single.mod.name, 'Narita Brian as Yamato');
      expect(read.single.mod.subCategory, 'Yamato');
      expect(read.single.file.downloadUrl, contains('Narita Brian as Yamato'));
      expect(read.single.file.md5, 'abc123');
      expect(read.single.gameKey, 'deadlock');
      // A resumed download starts over, so nothing half-finished is restored.
      expect(read.single.status, MarketplaceJobStatus.queued);
    });

    test('an update job remembers the mod it replaces', () async {
      final store = await storeWith();

      await store.write([
        MarketplaceJob(
          mod: _mod(696835, 'Mita over Mina'),
          file: _file('mita.zip'),
          gameKey: 'deadlock',
          replaces: 'Mita over Mina',
        ),
        _job(717342, 'Narita Brian as Yamato'),
      ]);
      final read = store.read();

      expect(read.first.replaces, 'Mita over Mina');
      expect(read.last.replaces, isNull);
    });

    test('an unreadable entry is dropped, not thrown', () async {
      final store = await storeWith({
        'flutter.marketplace_queue': ['{not json', '{"gameKey":"zzz"}'],
      });

      // The second entry is well-formed JSON but has no mod, so it fails on
      // the cast; neither may take start-up down with it.
      expect(store.read(), isEmpty);
    });

    test('clearing leaves nothing to offer', () async {
      final store = await storeWith();
      await store.write([_job(1, 'One')]);

      await store.clear();

      expect(store.read(), isEmpty);
    });

    test('a job taken out of the queue is not offered again', () async {
      final store = await storeWith();
      final queue = MarketplaceQueue(
        worker: (job, onProgress) => Completer<String>().future,
      );
      queue.restore([for (var id = 1; id <= 5; id++) _job(id, 'Mod $id')]);
      await Future<void>.delayed(Duration.zero);
      final before = MarketplaceQueueStore.signatureOf(queue.pending);

      // One running, one waiting.
      expect(queue.remove(1, 'deadlock'), isTrue);
      expect(queue.remove(5, 'deadlock'), isTrue);

      expect(MarketplaceQueueStore.signatureOf(queue.pending), isNot(before));
      await store.write(queue.pending);
      expect(store.read().map((job) => job.mod.id), [2, 3, 4]);
    });

    test('the signature follows which jobs are outstanding', () {
      final jobs = [_job(1, 'One'), _job(2, 'Two', gameKey: 'zzz')];

      expect(MarketplaceQueueStore.signatureOf(jobs), 'deadlock/1,zzz/2');
      expect(MarketplaceQueueStore.signatureOf(const []), '');
    });
  });

  group('restore', () {
    MarketplaceQueue queueThatHangs() => MarketplaceQueue(
      worker: (job, onProgress) => Completer<String>().future,
    );

    test(
      'puts interrupted jobs back and starts up to the parallel limit',
      () async {
        final queue = queueThatHangs();
        final jobs = [
          for (var id = 1; id <= MarketplaceQueue.maxParallel + 1; id++)
            _job(id, 'Mod $id'),
        ];

        queue.restore(jobs);
        await Future<void>.delayed(Duration.zero);

        expect(queue.pending, hasLength(jobs.length));
        final running = queue.value
            .where((job) => job.status == MarketplaceJobStatus.running)
            .map((job) => job.mod.id);
        expect(running, [1, 2, 3]);
        expect(queue.value.last.status, MarketplaceJobStatus.queued);
      },
    );

    test('a mod already queued this session is not duplicated', () async {
      final queue = queueThatHangs();
      queue.enqueue(_mod(1, 'One'), _file('One.zip'), 'deadlock');
      await Future<void>.delayed(Duration.zero);

      queue.restore([_job(1, 'One'), _job(2, 'Two')]);
      await Future<void>.delayed(Duration.zero);

      expect(queue.value.map((job) => job.mod.id), [1, 2]);
    });

    test('the same mod for another game is its own job', () async {
      final queue = queueThatHangs();
      queue.enqueue(_mod(1, 'One'), _file('One.zip'), 'deadlock');
      await Future<void>.delayed(Duration.zero);

      queue.restore([_job(1, 'One', gameKey: 'zzz')]);
      await Future<void>.delayed(Duration.zero);

      expect(queue.value.map((job) => job.gameKey), ['deadlock', 'zzz']);
    });

    test('nothing to restore changes nothing', () {
      final queue = queueThatHangs();

      queue.restore(const []);

      expect(queue.value, isEmpty);
    });
  });

  testWidgets('a click beside the question keeps the downloads', (tester) async {
    final store = await storeWith();
    await store.write([_job(1, 'One')]);
    final queue = MarketplaceQueue(worker: (_, _) => Completer<String>().future);
    addTearDown(queue.dispose);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final asked = ResumeQueueDialog.maybeShow(
      tester.element(find.byType(Scaffold)),
      store: store,
      queue: queue,
    );
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(ResumeQueueDialog), findsOneWidget);
    expect(store.read(), hasLength(1));

    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    await asked;
    expect(queue.value.map((job) => job.mod.id), [1]);
  });
}
