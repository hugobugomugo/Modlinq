import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/screens/components/marketplace_dialogs.dart';
import 'package:modlinq/services/gamebanana_client.dart';
import 'package:modlinq/services/marketplace_queue.dart';

import 'support/hud_screen.dart';

const _file = GameBananaFile(
  name: 'mod.zip',
  size: 1,
  downloadUrl: 'https://example.invalid/1',
);

GameBananaMod _mod(int id) => GameBananaMod(
  id: id,
  name: 'Mod $id',
  author: '',
  profileUrl: '',
  hasFiles: true,
);

void main() {
  setUpAll(loadHudFonts);

  late MarketplaceQueue queue;
  late Map<int, Completer<String>> installs;

  /// Jobs 1 to 3 run, everything after them waits.
  Future<void> open(WidgetTester tester, int count) async {
    installs = {};
    queue = MarketplaceQueue(
      worker: (job, onProgress) {
        onProgress(0.5);
        return (installs[job.mod.id] = Completer()).future;
      },
    );
    addTearDown(queue.dispose);
    for (var id = 1; id <= count; id++) {
      expect(queue.enqueue(_mod(id), _file, 'zzz'), isTrue);
    }
    await pumpHud(
      tester,
      MarketplaceQueueDialog(
        queue: queue,
        onRetry: (job) => queue.enqueue(job.mod, job.file, job.gameKey),
      ),
    );
  }

  Finder button(int id, String label) => find.descendant(
    of: find
        .ancestor(of: find.text('Mod $id'), matching: find.byType(Row))
        .first,
    matching: find.widgetWithText(OutlinedButton, label),
  );

  List<int> left() => [for (final job in queue.value) job.mod.id];

  testWidgets('waiting, running and failed jobs can be taken out', (
    tester,
  ) async {
    await open(tester, 5);
    expect(button(1, 'Cancel'), findsOneWidget);
    await tester.tap(button(5, 'Remove'));
    await tester.pump();
    expect(find.text('Mod 5'), findsNothing);

    await tester.tap(button(1, 'Cancel'));
    installs[1]!.completeError(StateError('Install cancelled'));
    await tester.pumpAndSettle();
    expect(find.text('Mod 1'), findsNothing);
    expect(button(4, 'Cancel'), findsOneWidget, reason: 'its turn now');

    installs[2]!.completeError(StateError('the server hung up'));
    await tester.pumpAndSettle();
    expect(find.text('the server hung up'), findsOneWidget);
    await tester.tap(button(2, 'Remove'));
    await tester.pump();
    expect(left(), [3, 4]);
  });

  testWidgets('all waiting jobs go at once, from two on', (tester) async {
    await open(tester, 4);
    expect(find.text('Clear waiting'), findsNothing);
    expect(queue.enqueue(_mod(5), _file, 'zzz'), isTrue);
    await tester.pump();
    await tester.tap(find.text('Clear waiting'));
    await tester.pump();
    expect(left(), [1, 2, 3]);
    expect(find.text('Clear waiting'), findsNothing);
  });

  testWidgets('a mod that is moving into the library says it finishes', (
    tester,
  ) async {
    await open(tester, 1);
    queue.value.single.cancel!.seal();
    await tester.tap(button(1, 'Cancel'));
    await tester.pump();
    final finishing = tester.widget<OutlinedButton>(button(1, 'Finishing'));
    expect(finishing.enabled, isFalse);

    installs[1]!.complete('Mod 1');
    await tester.pumpAndSettle();
    expect(find.text('Installed as "Mod 1"'), findsOneWidget);
    expect(find.text('Finishing'), findsNothing);
  });
}
